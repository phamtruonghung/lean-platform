/// The rule that turns what a camera reads into one whole tem, one symbol at a
/// time (ADR-0070, amended).
///
/// A tem carries two disjoint symbols: the fields payload (mã, lô, quantity) and
/// the identity payload (the serial). On a glossy bag the angle that resolves the
/// big fields symbol washes out the small identity symbol and the other way
/// round, so a capture that needs both in one frame fails exactly where it is
/// used. This class is the capture protocol that does not: a half read is
/// **held**, survives whatever the camera reads next, and the tem is complete the
/// moment the other half arrives — in a later frame, or in the same frame (the
/// fast path).
///
/// The state machine is `empty` -> `holdingFields` | `holdingIdentity` ->
/// `complete`, and it has no camera, no widget and no timer: both dialogs
/// ([CameraPairScanDialog], [CameraTemSessionDialog]) drive one, so the rule
/// exists once.
///
/// **The hold is bounded.** A half held for [holdWindow] or longer is dropped,
/// so a fields symbol read from one bag is never paired with the identity of a
/// bag read a minute later. A dialog that owns a timer calls [expire] when it
/// fires; a dialog that is only handed a frame finds the same answer in [add]'s
/// [TemCaptureResult.expired]. The boundary is exact: a half whose age is
/// strictly less than [holdWindow] is held, an age of [holdWindow] or more is
/// gone.
///
/// Classification is [LabelPair]'s, not re-implemented here: a payload is the
/// fields half when [LabelScan] reads a Product code and a quantity out of it,
/// the identity half when [LabelIdentity] reads a serial out of it (the printed
/// `S15987259` counts), and anything else — `Q1800`, `7194-3475-3A` — is
/// ignored.
library;

import 'label_scan.dart';

/// What one [TemCapture.add] or [TemCapture.addFrame] changed.
enum TemCaptureResult {
  /// Nothing the capture keeps: not one of the tem's halves, or a half already
  /// held.
  ignored,

  /// A half was taken (or replaced by a newer read of the same kind) and the
  /// other is still missing.
  held,

  /// Both halves are present: [TemCapture.tem] is the whole tem.
  completed,

  /// The half that was held outlived [TemCapture.holdWindow] and was dropped.
  /// Whatever arrived with the call that found it is **not** taken: the label
  /// restarts from step 1, so a late read can never pair with a stale one.
  expired,
}

/// Where the capture stands.
enum TemCaptureStep {
  /// Nothing held: waiting for the first symbol (the prompt asks for the fields
  /// symbol).
  empty,

  /// The fields symbol is held; the identity symbol is missing.
  holdingFields,

  /// The identity symbol is held; the fields symbol is missing.
  holdingIdentity,

  /// Both halves are present.
  complete,
}

/// One tem being read, one symbol at a time. See the library comment.
class TemCapture {
  /// [now] is the clock the hold's age is read from: a test moves its own, the
  /// app uses the system's.
  TemCapture({DateTime Function()? now}) : _now = now ?? DateTime.now;

  /// How long a held half is kept. The one number the hold's life depends on.
  static const Duration holdWindow = Duration(seconds: 45);

  /// How long a camera may go without taking a new half before a dialog adds the
  /// glare hint. Both dialogs share it, beside the hold it is read against.
  static const Duration glareHintAfter = Duration(seconds: 8);

  final DateTime Function() _now;

  LabelScan? _fields;
  LabelIdentity? _identity;
  TemCaptureStep? _lastExpired;

  /// When the held half was taken (or last replaced by a different symbol of
  /// the same kind). A re-read of the same symbol
  /// does not move it: a camera left pointing at a symbol reads it many times a
  /// second, and that must not keep a stale half alive.
  DateTime? _heldAt;

  /// Which half was dropped by the last expiry ([TemCaptureStep.holdingFields]
  /// or [TemCaptureStep.holdingIdentity] — the state the capture was in), or
  /// `null` when nothing has expired since the capture was last reset or took a
  /// half. Set by [addFrame] when it finds a stale hold and by [expire] when it
  /// drops one; a dialog reads it to say *which* symbol ran out.
  TemCaptureStep? get lastExpired => _lastExpired;

  /// Where the capture stands.
  TemCaptureStep get step {
    if (_fields != null && _identity != null) return TemCaptureStep.complete;
    if (_fields != null) return TemCaptureStep.holdingFields;
    if (_identity != null) return TemCaptureStep.holdingIdentity;
    return TemCaptureStep.empty;
  }

  /// The fields half as held (mã, lô, quantity for the person to see), or
  /// `null` when it is not held.
  LabelScan? get heldFields => _fields;

  /// The identity half as held, or `null` when it is not held.
  LabelIdentity? get heldIdentity => _identity;

  /// The whole tem in canonical order — `[fields, identity]` whichever was read
  /// first — or `null` until both halves are present.
  List<String>? get tem {
    final fields = _fields;
    final identity = _identity;
    if (fields == null || identity == null) return null;
    return <String>[fields.raw, identity.raw];
  }

  /// Reads one payload. Never throws.
  TemCaptureResult add(String rawPayload) => addFrame(<String>[rawPayload]);

  /// Reads every payload of one camera frame. A frame that carries both halves
  /// completes in that frame.
  ///
  /// A hold older than [holdWindow] is dropped first and the frame is discarded
  /// with it ([TemCaptureResult.expired]). Once the tem is complete a further
  /// payload is [TemCaptureResult.ignored] until [reset].
  TemCaptureResult addFrame(Iterable<String> rawPayloads) {
    if (_isStale) {
      _lastExpired = step;
      _clear();
      return TemCaptureResult.expired;
    }
    if (step == TemCaptureStep.complete) return TemCaptureResult.ignored;

    var held = false;
    for (final raw in rawPayloads) {
      final probe = LabelPair.read(<String>[raw]);
      final fields = probe.fields;
      final identity = probe.identity;
      if (fields != null) {
        if (_fields?.raw == fields.raw) continue;
        _fields = fields;
      } else if (identity != null) {
        if (_identity?.raw == identity.raw) continue;
        _identity = identity;
      } else {
        continue;
      }
      _heldAt = _now();
      _lastExpired = null;
      held = true;
      if (step == TemCaptureStep.complete) return TemCaptureResult.completed;
    }
    return held ? TemCaptureResult.held : TemCaptureResult.ignored;
  }

  /// Drops a hold that has run out, for a caller whose own timer fired: `true`
  /// when something was held, `false` when there was nothing to drop. The timer
  /// is the caller's, so this does not look at the clock.
  bool expire() {
    final had = step == TemCaptureStep.holdingFields || step == TemCaptureStep.holdingIdentity;
    if (had) _lastExpired = step;
    _clear();
    return had;
  }

  /// Forgets everything held: after a tem was posted, or the person cancelled.
  void reset() {
    _clear();
    _lastExpired = null;
  }

  bool get _isStale {
    final heldAt = _heldAt;
    if (heldAt == null || step == TemCaptureStep.complete) return false;
    return _now().difference(heldAt) >= holdWindow;
  }

  void _clear() {
    _fields = null;
    _identity = null;
    _heldAt = null;
  }
}
