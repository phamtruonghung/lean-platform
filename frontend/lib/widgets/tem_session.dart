/// The scan session: the rules for reading tem after tem into one carton, apart
/// from whichever device reads them.
///
/// A session is a camera dialog today and a keyboard-wedge reader's dialog next.
/// What a person is told, and when, must not depend on which one is in their hand,
/// so the rules live once, here: the phase (a carton's tem, then bags), the counter
/// the server answered with, the pause after an answer, the dedupe of a tem read
/// twice, the two-step hold of [TemCapture] and what `complete` does. A surface
/// only feeds [TemSession.collect] the payloads it read and draws the bar and the
/// status from the controller.
///
/// **The phase is what the server accepted, never a guess.** The session starts on
/// a carton's tem, or on bags with no carton named; the first accepted carton moves
/// it to bags, into that carton, and a refusal keeps the phase.
library;

import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../platform/label_scan.dart';
import '../platform/tem_capture.dart';
import '../platform/tem_feedback.dart';
import '../theme.dart';
import 'app_scan_field.dart';
import 'notice_text.dart';

/// Which device reads the tems of a session: the phone's own [camera], or a
/// dedicated keyboard-wedge [scanner].
enum TemReader { camera, scanner }

/// The catalogue when the tree provides one, and `null` in the bare
/// `MaterialApp`s of the widget tests (the English fallbacks are for them).
AppLocalizations? _catalogue(BuildContext context) =>
    Localizations.of<AppLocalizations>(context, AppLocalizations);

/// What a scan session's host answered for one tem: accepted, with the carton as
/// the server now counts it, or refused, with the sentence to show.
class TemSessionStep {
  /// The tem was accepted. [scannedBags] and [expectedBags] are the server's
  /// numbers for the carton — the session never counts for itself. [cartonId] is
  /// the carton the tem went into, so a session that began without one can name it
  /// from now on. [complete] ends the session.
  const TemSessionStep.accepted({
    this.scannedBags,
    this.expectedBags,
    this.complete = false,
    this.cartonLabel,
    this.cartonId,
  }) : refusal = null;

  /// The tem was refused; [refusal] is the sentence, already in the reader's
  /// language. The session stays open.
  const TemSessionStep.refused(String this.refusal)
      : scannedBags = null,
        expectedBags = null,
        complete = false,
        cartonLabel = null,
        cartonId = null;

  final int? scannedBags;
  final int? expectedBags;
  final bool complete;

  /// What names the carton on the bar: product code and batch.
  final String? cartonLabel;
  final String? cartonId;
  final String? refusal;

  bool get isAccepted => refusal == null;
}

/// How a session hands one whole tem to its host: [codes] are exactly the tem's
/// two halves. [carton] is true while the session is still waiting for the
/// carton's own tem, and [cartonId] names the carton once the server has
/// accepted one (or `null` for a session that began on bags and has not been
/// told yet — the server then resolves the oldest open carton).
typedef TemSessionSubmit = Future<TemSessionStep> Function(
  List<String> codes, {
  required bool carton,
  String? cartonId,
});

/// The keys of the session's bar and status, shared by every surface that draws
/// them. `CameraTemSessionDialog` re-exports these values under its own names.
abstract final class TemSessionKeys {
  static const ValueKey<String> barKey = ValueKey<String>('camera-tem-session-bar');
  static const ValueKey<String> counterKey = ValueKey<String>('camera-tem-session-counter');
  static const ValueKey<String> phaseKey = ValueKey<String>('camera-tem-session-phase');
  static const ValueKey<String> cancelKey = ValueKey<String>('camera-tem-session-cancel');
  static const ValueKey<String> messageKey = ValueKey<String>('camera-tem-session-message');
  static const ValueKey<String> progressKey = ValueKey<String>('camera-tem-session-progress');
  static const ValueKey<String> heldKey = ValueKey<String>('camera-tem-session-held');
  static const ValueKey<String> expiredKey = ValueKey<String>('camera-tem-session-expired');
  static const ValueKey<String> hintKey = ValueKey<String>('camera-tem-session-hint');
  static const ValueKey<String> muteKey = ValueKey<String>('camera-tem-session-mute');

  /// The reader session's stray-code sentence: a code that is not part of the tem,
  /// or the half already held read again. Distinct from [messageKey], which is a
  /// refusal or the "already scanned" note.
  static const ValueKey<String> stray = ValueKey<String>('tem-session-stray');
}

/// The reader session's "what is still missing" sentence, from the phase and the
/// half held ([TemCaptureStep.holdingFields] needs the identity, and so on).
String temReaderNeedsText(AppLocalizations? l10n, {required bool carton, required TemCaptureStep step}) {
  final phase = carton ? 'carton' : 'bag';
  final half = switch (step) {
    TemCaptureStep.holdingFields => 'identity',
    TemCaptureStep.holdingIdentity => 'fields',
    _ => 'both',
  };
  if (l10n != null) return l10n.temReaderNeeds(phase, half);
  final who = carton ? 'Carton tem' : 'Bag tem';
  final what = switch (half) {
    'fields' => 'the fields symbol (large DataMatrix) is',
    'identity' => 'the bag symbol (small DataMatrix) is',
    _ => 'the fields symbol (large DataMatrix) and the bag symbol (small DataMatrix) are',
  };
  return '$who: $what still needed.';
}

/// The reader session's stray-code sentence: [repeat] is the half already held
/// read again, otherwise the code is not part of the tem at all.
String temReaderStrayText(
  AppLocalizations? l10n, {
  required bool repeat,
  required bool carton,
  required TemCaptureStep step,
}) {
  final needs = temReaderNeedsText(l10n, carton: carton, step: step);
  if (l10n != null) return l10n.temReaderStray(repeat ? 'repeat' : 'stray', needs);
  return '${repeat ? 'This code was already read' : 'This code is not part of the tem'} — $needs';
}

/// The cues of a surface built without any: every call does nothing, so a call
/// site never carries a null check.
class SilentTemFeedback implements TemFeedback {
  const SilentTemFeedback();

  @override
  Future<void> symbolHeld() async {}

  @override
  Future<void> labelDone() async {}

  @override
  Future<void> cartonDone() async {}

  @override
  Future<void> refused() async {}

  @override
  Future<void> strayCode() async {}

  @override
  Future<void> close() async {}
}

/// A [TemCapture] and the two timers its dialog owns: the hold's window and the
/// glare hint's quiet period. Every dialog that reads a tem drives one, so the
/// step the person sees, the restart sentence and the hint are the same in the
/// single-tem dialog and in the session.
///
/// The timers are the dialog's own `Timer`s (not the clock's age check alone) so
/// a half that is never followed by another frame still expires on screen, and
/// so a widget test can expire it by pumping time.
class TemCaptureDriver {
  TemCaptureDriver({required this.onChanged, this.onHoldExpired});

  /// Called when something the dialog shows changed because a timer fired.
  final VoidCallback onChanged;

  /// Called when the hold's own timer ran a half out (the other expiry path is
  /// the [TemCaptureResult.expired] a frame returns).
  final VoidCallback? onHoldExpired;

  final TemCapture capture = TemCapture();

  /// The hold ran out and nothing has been read since: the restart sentence.
  bool expired = false;

  /// Which half ran out while [expired]: picks the restart sentence's words.
  TemCaptureStep? expiredHalf;

  /// No new half for [TemCapture.glareHintAfter]: the glare hint.
  bool glare = false;

  Timer? _holdTimer;
  Timer? _hintTimer;

  /// The dialog is on screen: the quiet period of the glare hint starts.
  void start() => _armHint();

  /// Reads one camera frame. The caller acts on [TemCaptureResult.completed]
  /// (the whole tem is [TemCapture.tem]) and redraws on anything but `ignored`.
  TemCaptureResult addFrame(Iterable<String> payloads) {
    final result = capture.addFrame([
      for (final raw in payloads) AppScanField.normalize(raw),
    ]);
    switch (result) {
      case TemCaptureResult.ignored:
        break;
      case TemCaptureResult.held:
        expired = false;
        glare = false;
        _holdTimer?.cancel();
        _holdTimer = Timer(TemCapture.holdWindow, _onHoldExpired);
        _armHint();
      case TemCaptureResult.completed:
        expired = false;
        glare = false;
        _holdTimer?.cancel();
        _hintTimer?.cancel();
      case TemCaptureResult.expired:
        _onExpired();
    }
    return result;
  }

  /// A tem was handed on: the next bag is a new label, from step 1.
  void reset() {
    capture.reset();
    expired = false;
    glare = false;
    _holdTimer?.cancel();
    _armHint();
  }

  void _armHint() {
    _hintTimer?.cancel();
    _hintTimer = Timer(TemCapture.glareHintAfter, () {
      glare = true;
      onChanged();
    });
  }

  void _onHoldExpired() {
    if (!capture.expire()) return;
    _onExpired();
    onHoldExpired?.call();
    onChanged();
  }

  void _onExpired() {
    expiredHalf = capture.lastExpired;
    capture.reset();
    expired = true;
    glare = false;
    _holdTimer?.cancel();
    _armHint();
  }

  void dispose() {
    _holdTimer?.cancel();
    _hintTimer?.cancel();
  }
}

/// The two-step progress every tem dialog shows: which step the capture is on and
/// what it wants next, the half already taken, the restart sentence when the hold
/// ran out, and the glare hint after a quiet while. No literal string: every word
/// is the catalogue's (the English fallbacks are for the bare `MaterialApp`s of
/// the widget tests).
///
/// [showGlareHint] is false for a reader that is not a camera: "tilt the phone"
/// is advice for a phone and no one else.
class TemCaptureProgress extends StatelessWidget {
  const TemCaptureProgress({
    super.key,
    required this.driver,
    required this.progressKey,
    required this.heldKey,
    required this.expiredKey,
    required this.hintKey,
    this.showGlareHint = true,
    this.readerWording = false,
    this.cartonPhase = false,
  });

  final TemCaptureDriver driver;
  final Key progressKey;
  final Key heldKey;
  final Key expiredKey;
  final Key hintKey;
  final bool showGlareHint;

  /// The reader session's words: the step prompt names the symbol still missing
  /// instead of telling a person to move a phone. Off for the camera surfaces.
  final bool readerWording;

  /// Whether the tem being read is a carton's (the reader wording names it).
  final bool cartonPhase;

  @override
  Widget build(BuildContext context) {
    final l10n = _catalogue(context);
    final theme = Theme.of(context);
    final capture = driver.capture;
    final prompt = readerWording
        ? temReaderNeedsText(l10n, carton: cartonPhase, step: capture.step)
        : switch (capture.step) {
          TemCaptureStep.holdingFields =>
            l10n?.cameraPairStepIdentity ??
                'STEP 2/2 — move the phone to the bag symbol (small DataMatrix), 15–20 cm from the label',
          TemCaptureStep.holdingIdentity =>
            l10n?.cameraPairStepFieldsLast ?? 'STEP 2/2 — move the phone to the fields symbol (large DataMatrix)',
          _ => l10n?.cameraPairStepFields ?? 'STEP 1/2 — scan the fields symbol',
          };
    final fields = capture.heldFields;
    final identity = capture.heldIdentity;
    final held = fields != null
        ? (l10n?.cameraPairHeldFields(fields.productCode ?? '–', fields.batch ?? '–', fields.quantity ?? '–') ??
            'Fields symbol read: ${fields.productCode ?? '–'} · lot ${fields.batch ?? '–'} · qty ${fields.quantity ?? '–'}')
        : identity != null
            ? (l10n?.cameraPairHeldIdentity(identity.id) ?? 'Bag symbol read: ${identity.id}')
            : null;
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (driver.expired)
          Padding(
            padding: const EdgeInsets.only(bottom: Spacing.xxs),
            child: Semantics(
              container: true,
              liveRegion: true,
              child: Text(
                driver.expiredHalf == TemCaptureStep.holdingIdentity
                    ? (l10n?.cameraPairHoldExpiredIdentity ??
                        'Time ran out holding the bag symbol — scan this label again from the start.')
                    : (l10n?.cameraPairHoldExpiredFields ??
                        'Time ran out holding the fields symbol — scan this label again from the start.'),
                key: expiredKey,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: AppColors.of(context).statusDanger,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        Text(prompt, key: progressKey, style: theme.textTheme.bodyMedium),
        if (held != null)
          Padding(
            padding: const EdgeInsets.only(top: Spacing.xxs),
            child: Text(held, key: heldKey, style: muted),
          ),
        if (showGlareHint && driver.glare)
          Padding(
            padding: const EdgeInsets.only(top: Spacing.xxs),
            child: Text(
              l10n?.cameraPairGlareHint ??
                  'Glossy labels reflect the light — tilt the phone 30–45° or change the direction of the light.',
              key: hintKey,
              style: muted,
            ),
          ),
      ],
    );
  }
}

/// The speaker button every tem dialog carries: switches the scan sounds off for
/// this dialog only (the choice is never stored).
Widget temMuteButton({
  required Key buttonKey,
  required bool muted,
  required VoidCallback onPressed,
  required AppLocalizations? l10n,
}) {
  final label = muted
      ? (l10n?.cameraFeedbackUnmute ?? 'Turn scan sounds on')
      : (l10n?.cameraFeedbackMute ?? 'Mute scan sounds');
  return Semantics(
    container: true,
    label: label,
    button: true,
    excludeSemantics: true,
    onTap: onPressed,
    child: IconButton(
      key: buttonKey,
      tooltip: label,
      icon: Icon(muted ? Icons.volume_off : Icons.volume_up),
      style: IconButton.styleFrom(minimumSize: const Size(48, 48)),
      onPressed: onPressed,
    ),
  );
}

/// The state machine of one scan session, owned by whichever dialog reads the
/// tems. It notifies its listeners after every change a surface draws.
///
/// **After a tem, the reader is moved.** Every accepted tem clears the halves read
/// so far (the next bag is a new tem, not the rest of the last one), and for
/// [pause] after an answer — accepted or refused — payloads are ignored. A tem
/// accepted earlier in the session is never posted again (it is the same physical
/// bag still under the reader); the server's own 409 stays the authority across
/// sessions. A refused tem is not remembered: it may be read again.
class TemSession extends ChangeNotifier {
  TemSession({
    required this.submit,
    required this.startsWithCarton,
    required this.alreadyScanned,
    required this.onComplete,
    required this.onCancel,
    TemFeedback? feedback,
    this.nameStrayCodes = false,
    this.strayCodeSentence,
    DateTime Function()? now,
  })  : _feedback = feedback ?? const SilentTemFeedback(),
        _now = now ?? DateTime.now,
        cartonPhase = startsWithCarton {
    driver = TemCaptureDriver(onChanged: _redraw, onHoldExpired: _onHoldExpired);
  }

  /// How long payloads are ignored after an answer — long enough to move the
  /// reader to the next tem, short enough not to be felt as lag.
  static const Duration pause = Duration(milliseconds: 800);

  /// How a whole tem is handed to the host.
  final TemSessionSubmit submit;

  /// True when the first tem to read is a carton's own, false for a session that
  /// goes straight to bags.
  final bool startsWithCarton;

  /// The short "already scanned" sentence, in the reader's language. A callback
  /// because the controller has no `BuildContext`.
  final String Function() alreadyScanned;

  /// The carton is full: the surface closes itself. Called once, with the
  /// session already [closed].
  final VoidCallback onComplete;

  /// The person pressed cancel: the surface closes itself. Called with the
  /// session already [closed].
  final VoidCallback onCancel;

  final TemFeedback _feedback;

  /// The clock the stray-code window is read from; a test injects its own.
  final DateTime Function() _now;

  /// The reader session names a code the tem does not take (a decoy, or the half
  /// already held read again) with a word and a cue, instead of ignoring it. Off
  /// for the camera, which keeps seeing the same symbols many times a second.
  final bool nameStrayCodes;

  /// The stray sentence, in the reader's language ([repeat]: the half held was
  /// read again; [carton]: the carton's tem is being read; [step]: what is held).
  /// A callback because the controller has no `BuildContext`; without one the
  /// English fallback is used.
  final String Function({required bool repeat, required bool carton, required TemCaptureStep step})?
      strayCodeSentence;

  /// A stray code inside this window after the last one is silent.
  static const Duration strayWindow = Duration(seconds: 2);

  DateTime? _lastStrayAt;

  /// The half held since the last answer, its window and the hint.
  late final TemCaptureDriver driver;

  /// The identity serials accepted in this session.
  final Set<String> _accepted = <String>{};

  bool cartonPhase;
  String? cartonId;
  int? scanned;
  int? expected;
  String? cartonLabel;

  /// The last refusal, or the short "already scanned" note; null when there is
  /// nothing to say.
  String? message;
  bool messageIsRefusal = false;

  /// [message] is a stray-code sentence (a warning, not a refusal).
  bool messageIsStray = false;

  /// A tem is with the host: payloads are ignored until it answers.
  bool busy = false;

  /// An answer was just given: payloads are ignored until [pause] has passed.
  bool paused = false;
  Timer? _pauseTimer;

  /// The sounds are off for this session. Never stored: the next one starts on.
  bool muted = false;

  /// The session has ended (complete, cancelled or disposed).
  bool closed = false;
  bool _disposed = false;

  void _cue(Future<void> Function() cue) {
    if (!muted) unawaited(cue());
  }

  void _onHoldExpired() {
    _clearStray();
    _cue(_feedback.refused);
  }

  void _redraw() {
    if (!_disposed && !closed) notifyListeners();
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  /// The surface is on screen: the quiet period of the glare hint starts.
  void start() => driver.start();

  /// Switches the scan sounds off or on again, for this session only.
  void toggleMute() {
    muted = !muted;
    _changed();
  }

  /// The person ended the session.
  void cancel() {
    closed = true;
    onCancel();
  }

  void _startPause() {
    paused = true;
    _pauseTimer?.cancel();
    _pauseTimer = Timer(pause, () => paused = false);
  }

  /// One report from the reader: every payload it saw at once (a camera frame, a
  /// wedge's burst). Only a payload that is one of the tem's two halves is kept;
  /// the rule is [TemCapture]'s.
  void collect(List<String> payloads) {
    if (closed || _disposed || busy || paused) return;
    final result = driver.addFrame(payloads);
    switch (result) {
      case TemCaptureResult.ignored:
        if (nameStrayCodes) _nameStray(payloads);
        return;
      case TemCaptureResult.held:
        _clearStray();
        _cue(_feedback.symbolHeld);
        _changed();
        return;
      case TemCaptureResult.expired:
        _clearStray();
        _cue(_feedback.refused);
        _changed();
        return;
      case TemCaptureResult.completed:
        // No cue yet: the host's answer decides which one (see [_submit]).
        break;
    }
    _clearStray();
    final tem = driver.capture.tem!;
    final serial = driver.capture.heldIdentity!.id;
    // The next bag is a new label: the hold starts empty, whatever the answer.
    driver.reset();
    final codes = tem;
    if (_accepted.contains(serial)) {
      // The same physical tem, still under the reader: never posted twice, and
      // silent, since a tone at every pause would be noise.
      message = alreadyScanned();
      messageIsRefusal = false;
      messageIsStray = false;
      _changed();
      _startPause();
      return;
    }
    _submit(codes, serial);
  }

  void _clearStray() {
    if (!messageIsStray) return;
    message = null;
    messageIsStray = false;
  }

  /// A payload the capture did not keep: say so, once per [strayWindow]. It is
  /// the half already held when it parses as that half, otherwise not a tem code.
  void _nameStray(List<String> payloads) {
    final at = _now();
    final last = _lastStrayAt;
    if (last != null && at.difference(last) < strayWindow) return;
    final capture = driver.capture;
    var repeat = false;
    for (final raw in payloads) {
      final probe = LabelPair.read(<String>[AppScanField.normalize(raw)]);
      final fields = probe.fields;
      final identity = probe.identity;
      if ((fields != null && capture.heldFields?.raw == fields.raw) ||
          (identity != null && capture.heldIdentity?.raw == identity.raw)) {
        repeat = true;
      }
    }
    _lastStrayAt = at;
    final sentence = strayCodeSentence;
    message = sentence != null
        ? sentence(repeat: repeat, carton: cartonPhase, step: capture.step)
        : temReaderStrayText(null, repeat: repeat, carton: cartonPhase, step: capture.step);
    messageIsRefusal = false;
    messageIsStray = true;
    _cue(_feedback.strayCode);
    _changed();
  }

  Future<void> _submit(List<String> codes, String serial) async {
    busy = true;
    _changed();
    final TemSessionStep step;
    try {
      step = await submit(codes, carton: cartonPhase, cartonId: cartonId);
    } catch (_) {
      if (_disposed) return;
      busy = false;
      _changed();
      rethrow;
    }
    if (_disposed || closed) return;
    if (step.isAccepted) {
      _accepted.add(serial);
      cartonPhase = false;
      cartonId = step.cartonId ?? cartonId;
      scanned = step.scannedBags ?? scanned;
      expected = step.expectedBags ?? expected;
      cartonLabel = step.cartonLabel ?? cartonLabel;
      if (step.complete) {
        closed = true;
        _cue(_feedback.cartonDone);
        onComplete();
        return;
      }
      _cue(_feedback.labelDone);
      busy = false;
      message = null;
      messageIsRefusal = false;
      messageIsStray = false;
      _changed();
    } else {
      _cue(_feedback.refused);
      busy = false;
      message = step.refusal;
      messageIsRefusal = true;
      messageIsStray = false;
      _changed();
    }
    _startPause();
  }

  @override
  void dispose() {
    _disposed = true;
    closed = true;
    _pauseTimer?.cancel();
    driver.dispose();
    unawaited(_feedback.close());
    super.dispose();
  }
}

/// The bar above a session's reader: the counter (or, before the first
/// acceptance, the phase), the carton's label line, the mute button and the
/// cancel button. It listens to [session] itself, so a surface need not rebuild
/// it.
class TemSessionBar extends StatelessWidget {
  const TemSessionBar({
    super.key,
    required this.session,
    this.barKey = TemSessionKeys.barKey,
    this.counterKey = TemSessionKeys.counterKey,
    this.phaseKey = TemSessionKeys.phaseKey,
    this.muteKey = TemSessionKeys.muteKey,
    this.cancelKey = TemSessionKeys.cancelKey,
  });

  final TemSession session;
  final Key barKey;
  final Key counterKey;
  final Key phaseKey;
  final Key muteKey;
  final Key cancelKey;

  @override
  Widget build(BuildContext context) {
    final l10n = _catalogue(context);
    final theme = Theme.of(context);
    final palette = AppColors.of(context);
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final scanned = session.scanned;
        final expected = session.expected;
        final counter = scanned != null && expected != null
            ? (l10n?.cameraSessionCounter(scanned, expected) ?? '$scanned / $expected bags')
            : null;
        final phase = session.cartonPhase
            ? (l10n?.outputDeclarationScanCarton ?? 'Scan carton label')
            : (l10n?.outputDeclarationScanBag ?? 'Scan bag label');
        return Material(
          key: barKey,
          color: theme.colorScheme.surface,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: Spacing.lg, vertical: Spacing.sm),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (counter != null)
                        Text(counter, key: counterKey, style: theme.textTheme.titleLarge)
                      else
                        Text(phase, key: phaseKey, style: theme.textTheme.titleLarge),
                      if (counter != null)
                        Text(
                          [?session.cartonLabel, phase].join(' · '),
                          style: theme.textTheme.bodyMedium?.copyWith(color: palette.textMuted),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: Spacing.md),
                temMuteButton(
                  buttonKey: muteKey,
                  muted: session.muted,
                  onPressed: session.toggleMute,
                  l10n: l10n,
                ),
                const SizedBox(width: Spacing.sm),
                OutlinedButton(
                  key: cancelKey,
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
                  onPressed: session.cancel,
                  child: Text(l10n?.cameraSessionCancel ?? 'Cancel scan'),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// What a session says under its reader: the last refusal (or the "already
/// scanned" note) in a live region, then the read progress. [showGlareHint] is
/// false for a reader that is not a camera.
class TemSessionStatus extends StatelessWidget {
  const TemSessionStatus({
    super.key,
    required this.session,
    this.showGlareHint = true,
    this.readerWording = false,
    this.strayKey = TemSessionKeys.stray,
    this.messageKey = TemSessionKeys.messageKey,
    this.progressKey = TemSessionKeys.progressKey,
    this.heldKey = TemSessionKeys.heldKey,
    this.expiredKey = TemSessionKeys.expiredKey,
    this.hintKey = TemSessionKeys.hintKey,
  });

  final TemSession session;
  final bool showGlareHint;

  /// The reader session's words (see [TemCaptureProgress.readerWording]).
  final bool readerWording;
  final Key strayKey;
  final Key messageKey;
  final Key progressKey;
  final Key heldKey;
  final Key expiredKey;
  final Key hintKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final palette = AppColors.of(context);
    return ListenableBuilder(
      listenable: session,
      builder: (context, _) {
        final message = session.message;
        final isRefusal = session.messageIsRefusal;
        final isStray = session.messageIsStray;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (message != null)
              Semantics(
                container: true,
                liveRegion: true,
                child: NoticeText(
                  message,
                  key: isStray ? strayKey : messageKey,
                  style: theme.textTheme.bodyLarge?.copyWith(
                    color: isRefusal
                        ? palette.statusDanger
                        : isStray
                            ? palette.statusWarning
                            : palette.textMuted,
                    fontWeight: isRefusal || isStray ? FontWeight.w600 : null,
                  ),
                ),
              ),
            TemCaptureProgress(
              driver: session.driver,
              progressKey: progressKey,
              heldKey: heldKey,
              expiredKey: expiredKey,
              hintKey: hintKey,
              showGlareHint: showGlareHint,
              readerWording: readerWording,
              cartonPhase: session.cartonPhase,
            ),
          ],
        );
      },
    );
  }
}
