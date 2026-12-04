/// `AppCameraScan`: a phone's own camera as one of the Platform's readers.
///
/// A dedicated shop-floor reader is a keyboard — it needs no library, only a
/// field willing to take a burst and its closing `Enter` (`AppScanField`). A
/// phone is a camera, and a camera needs a decoder. This file is that decoder's
/// one door: a button a code field or a picker carries, a dialog that shows the
/// camera, and the first code the camera recognises handed back as text.
///
/// **Why a package rather than the browser's own `BarcodeDetector`.** The
/// Platform ships as a web bundle, so a browser API would be the cheapest
/// decoder — and it was the first choice here. It is absent exactly where a
/// phone matters: `BarcodeDetector` is behind an off-by-default flag in Safari
/// on iPhone, and Firefox and Chrome on Windows and Linux do not implement it at
/// all. A reader that works on one Android phone and refuses on an iPhone is not
/// a reader the plant can standardise on. `mobile_scanner` puts one widget over
/// decoders that are there everywhere (ML Kit and Apple Vision on the native
/// builds, ZXing on web), so the same button serves whichever device a person
/// carries.
///
/// **The two web decoders are both vendored, and that is deliberate.** Left to
/// itself the package loads ZXing's script from unpkg (and its WebAssembly
/// reader from jsDelivr). This Platform is deployed on the plant's own network
/// (`frontend/Dockerfile` already bundles CanvasKit and Roboto rather than reach
/// a CDN), so a decoder fetched from the public internet is one that works in
/// the office and not on the floor.
///
/// - `frontend/web/vendor/zxing/` carries the JS build the package pins, for
///   [CameraScanDialog]; `setBarcodeLibraryScriptUrl` points the package at it
///   and `setWebBarcodeReader(WebBarcodeReader.zxingJs)` selects that reader.
/// - `frontend/web/vendor/zxing-wasm/` carries zxing-cpp compiled to
///   WebAssembly, for [CameraPairScanDialog]. The JS port reads neither
///   DataMatrix symbol on the owner's photographs at any scale; this one reads
///   both, and the dialog's own camera ([openTemCamera]) drives it so the
///   binarizer can be the one the tem needs (ADR-0070).
///
/// **The page is asked before the camera is, and the answer picks the words.**
/// `mobile_scanner` reports one `unsupported` for two unrelated situations: a
/// page served over plain `http` (an insecure context, where the browser removes
/// `navigator.mediaDevices`) and a browser too old to have media capture at all.
/// Saying "this browser cannot read a code" to the first reader is the app
/// blaming the machine for its own address. `platform/camera_availability.dart`
/// asks the document which of the two holds; the dialog then either never builds
/// a scanner (no permission prompt, no black preview), or names the cause that
/// does hold when the package reports `unsupported` anyway.
///
/// **What is scanned is a code, not an intent.** A QR code can carry a URL, a
/// contact card or a Wi-Fi credential — `mobile_scanner` decodes all of them —
/// but the Platform's fields take codes, so this widget reads `rawValue` only
/// and never follows, dials or joins anything it finds inside one. It is the
/// same value the reader's keyboard path produces, cleaned by the same
/// `AppScanField.normalize`, so a scanned code and a typed one are
/// indistinguishable to every caller downstream.
///
/// **A scan session keeps the camera open across many tems** (#648). A carton of
/// twenty bags used to be twenty-one taps and twenty-one camera opens, with the
/// phone pointed at a dark screen in between. [CameraTemSessionDialog] reads a
/// tem exactly as [CameraPairScanDialog] does, but instead of closing it hands
/// each whole tem to its host, shows the answer, and reads the next one.
///
/// **`AppCameraScan.reader` is the seam a test replaces.** A widget test has no
/// camera: it substitutes a function returning a code, and asserts what the
/// field did with it. Nothing outside a test ever assigns to it.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../l10n/app_localizations.dart';
import '../platform/camera_availability.dart';
import '../platform/label_scan.dart';
import '../platform/tem_capture.dart';
import '../platform/tem_camera.dart';
import '../platform/tem_feedback.dart';
import '../theme.dart';
import 'app_dialog.dart';
import 'app_scan_field.dart';
import 'notice_text.dart';

/// Reads a code off a camera, or returns `null` when the person closed the
/// dialog without one.
typedef CameraScanReader = Future<String?> Function(BuildContext context);

/// Reads a whole tem's symbols off a camera — the fields payload and the
/// identity payload — or returns `null` when the person closed the dialog
/// without them.
typedef CameraPairReader = Future<List<String>?> Function(BuildContext context);

/// The camera reader, behind a seam a test can replace (see this library's doc
/// comment).
class AppCameraScan {
  const AppCameraScan._();

  /// How a code is read. A test assigns a function that returns a fixed code;
  /// nothing in the app assigns to it.
  static CameraScanReader reader = readWithCamera;

  /// Opens the camera and returns the first code it reads, or `null`.
  static Future<String?> read(BuildContext context) => reader(context);

  /// The real reader: the camera dialog below.
  static Future<String?> readWithCamera(BuildContext context) {
    return showDialog<String>(
      context: context,
      builder: (_) => const CameraScanDialog(),
    );
  }

  /// How a whole tem is read: every symbol one scan of one label produced.
  /// A test assigns a function that returns a fixed list; nothing in the app
  /// assigns to it.
  static CameraPairReader pairReader = readPairWithCamera;

  /// Opens the camera and returns the symbols one tem's scan produced — the
  /// fields payload and the identity payload — or `null` when the person closed
  /// the dialog. Empty is never returned: a closed dialog is `null`.
  static Future<List<String>?> readPair(BuildContext context) => pairReader(context);

  /// The real reader: the two-symbol camera dialog below.
  static Future<List<String>?> readPairWithCamera(BuildContext context) {
    // Opened here, synchronously, because this runs inside the tap: a browser
    // starts audio only from a user gesture. The dialog owns it from now on.
    final feedback = (feedbackFactory ?? openTemFeedback)();
    return showDialog<List<String>>(
      context: context,
      builder: (_) => CameraPairScanDialog(feedback: feedback),
    );
  }

  /// The payloads a camera reports, one list per frame, when a test drives a scan
  /// session instead of a camera. `null` in the app — nothing in the app assigns
  /// to it. A test assigns a broadcast stream, pumps the real
  /// [CameraTemSessionDialog] and adds frames to it.
  static Stream<List<String>>? sessionFrames;

  /// How the scan cues are opened, when a test records them instead of playing
  /// them. `null` in the app — nothing in the app assigns to it.
  static TemFeedback Function()? feedbackFactory;

  /// The camera a test opens instead of [openTemCamera] (and treats as
  /// supported), so it can give the dialogs a preview of its own. `null` in the
  /// app — nothing in the app assigns to it.
  static Future<TemCamera?> Function({
    required TemCodesListener onRead,
    required TemCameraFailure onFailure,
  })? cameraFactory;

  /// Opens a full-screen scan session and completes when it closes — because the
  /// host said the carton is complete, or because the person pressed `Hủy quét`.
  /// [submit] is awaited once per whole tem; see [TemSessionSubmit].
  static Future<void> readSession(
    BuildContext context, {
    required bool startsWithCarton,
    required TemSessionSubmit submit,
  }) {
    // Opened inside the tap, before the dialog: see [readPairWithCamera].
    final feedback = (feedbackFactory ?? openTemFeedback)();
    return showDialog<void>(
      context: context,
      // Closing is the dialog's own `Hủy quét`: a tap outside, or a stray back
      // gesture mid-scan, must not be one more way to lose the camera.
      barrierDismissible: false,
      builder: (_) => CameraTemSessionDialog(
        frames: sessionFrames,
        startsWithCarton: startsWithCarton,
        submit: submit,
        feedback: feedback,
      ),
    );
  }
}

/// The catalogue when the tree provides one — every Screen's `MaterialApp` does
/// — and `null` when it does not, which is the case for the bare `MaterialApp`s
/// the widget tests in this suite build. Those tests are about what a control
/// does, not what it says; the English words below are the fallback for them,
/// and the trait they share with `AppSearchField`'s own strings.
AppLocalizations? _catalogue(BuildContext context) =>
    Localizations.of<AppLocalizations>(context, AppLocalizations);

/// The cues of a dialog built without any: every call does nothing, so a call
/// site never carries a null check.
class _SilentFeedback implements TemFeedback {
  const _SilentFeedback();

  @override
  Future<void> symbolHeld() async {}

  @override
  Future<void> labelDone() async {}

  @override
  Future<void> cartonDone() async {}

  @override
  Future<void> refused() async {}

  @override
  Future<void> close() async {}
}

/// The speaker button both dialogs carry: switches the scan sounds off for this
/// dialog only (the choice is never stored).
Widget _muteButton({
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

/// The icon control a code field or a picker carries: opens the camera and
/// reports the code it read.
class AppCameraScanButton extends StatelessWidget {
  const AppCameraScanButton({
    super.key,
    required this.name,
    required this.onScanned,
  });

  /// Identifies this button among any others in the same dialog, the same way
  /// `AppSearchField`'s own `name` does — a picker over Assets and a picker over
  /// Parts can sit in one form.
  final String name;

  /// Called with the code the camera read, already cleaned. Never called with
  /// an empty string, and never when the person simply closed the dialog.
  final ValueChanged<String> onScanned;

  /// The button's own `Key` (AGENTS.md §7).
  static ValueKey<String> keyOf(String name) => ValueKey<String>('app-camera-scan-$name');

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: keyOf(name),
      icon: const Icon(Icons.qr_code_scanner),
      tooltip: _catalogue(context)?.cameraScanButton ?? 'Scan with the camera',
      onPressed: () async {
        final raw = await AppCameraScan.read(context);
        if (raw == null) return;
        final code = AppScanField.normalize(raw);
        if (code.isEmpty) return;
        onScanned(code);
      },
    );
  }
}

/// A [TemCapture] and the two timers its dialog owns: the hold's window and the
/// glare hint's quiet period. Both dialogs drive one, so the step the person
/// sees, the restart sentence and the hint are the same in the single-tem dialog
/// and in the session.
///
/// The timers are the dialog's own `Timer`s (not the clock's age check alone) so
/// a half that is never followed by another frame still expires on screen, and
/// so a widget test can expire it by pumping time.
class _CaptureDriver {
  _CaptureDriver({required this.onChanged, this.onHoldExpired});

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

/// The two-step progress both dialogs show: which step the capture is on and what
/// it wants next, the half already taken, the restart sentence when the hold ran
/// out, and the glare hint after a quiet while. No literal string: every word is
/// the catalogue's (the English fallbacks are for the bare `MaterialApp`s of the
/// widget tests).
class _CaptureProgress extends StatelessWidget {
  const _CaptureProgress({
    required this.driver,
    required this.progressKey,
    required this.heldKey,
    required this.expiredKey,
    required this.hintKey,
  });

  final _CaptureDriver driver;
  final Key progressKey;
  final Key heldKey;
  final Key expiredKey;
  final Key hintKey;

  @override
  Widget build(BuildContext context) {
    final l10n = _catalogue(context);
    final theme = Theme.of(context);
    final capture = driver.capture;
    final prompt = switch (capture.step) {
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
        if (driver.glare)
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

/// The preview rectangle, and nothing outside it.
///
/// A web camera is a platform view: its `<video>` is a real DOM element drawn
/// beside the CanvasKit canvas, not a Flutter layer, and nothing on the way up
/// from it — `video → host div → flt-platform-view → slot` — clips (#686
/// measured the escape on a tablet: the video painted over the dialog's
/// footer). A Flutter clip is the one that applies, and it has to be exactly
/// the preview's own rectangle: a wider clip simply moves the escape to a
/// different edge.
class _ClippedPreview extends StatelessWidget {
  const _ClippedPreview({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => ClipRect(child: child);
}

/// The preview with a torch button on its edge, when the camera has a torch.
///
/// A glossy label throws the phone's own reflection back, and a light the person
/// can switch is one of the glare aids (ADR-0073). The button exists only where
/// the camera says it has a torch — the web track's capability probe, or a
/// `mobile_scanner` controller whose torch state is not `unavailable` — and the
/// callers wrap only a real camera, so a test's frames or a camera still opening
/// get no button. Never a button that does nothing.
Widget _withTorch({
  required Widget preview,
  required TemCamera? camera,
  required MobileScannerController? controller,
  required Key buttonKey,
  required AppLocalizations? l10n,
}) {
  return Stack(
    fit: StackFit.expand,
    children: [
      _ClippedPreview(child: preview),
      Positioned(
        right: Spacing.xs,
        bottom: Spacing.xs,
        child: _TorchButton(buttonKey: buttonKey, camera: camera, controller: controller, l10n: l10n),
      ),
    ],
  );
}

class _TorchButton extends StatefulWidget {
  const _TorchButton({
    required this.buttonKey,
    required this.camera,
    required this.controller,
    required this.l10n,
  });

  final Key buttonKey;
  final TemCamera? camera;
  final MobileScannerController? controller;
  final AppLocalizations? l10n;

  @override
  State<_TorchButton> createState() => _TorchButtonState();
}

class _TorchButtonState extends State<_TorchButton> {
  /// The web camera's answer; `false` until it says otherwise.
  bool _cameraHasTorch = false;
  bool _cameraTorchOn = false;

  @override
  void initState() {
    super.initState();
    final camera = widget.camera;
    if (camera != null) {
      camera.torchAvailable.then((available) {
        if (mounted && available) setState(() => _cameraHasTorch = true);
      });
    }
  }

  Future<void> _toggleCamera() async {
    final camera = widget.camera!;
    await camera.toggleTorch();
    if (mounted) setState(() => _cameraTorchOn = camera.torchOn);
  }

  Widget _button({required bool on, required VoidCallback onPressed}) {
    final label = on
        ? (widget.l10n?.cameraPairTorchOff ?? 'Turn the light off')
        : (widget.l10n?.cameraPairTorchOn ?? 'Turn the light on');
    final scheme = Theme.of(context).colorScheme;
    return IconButton.filledTonal(
      key: widget.buttonKey,
      tooltip: label,
      isSelected: on,
      icon: const Icon(Icons.flashlight_off_outlined),
      selectedIcon: const Icon(Icons.flashlight_on),
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        backgroundColor: scheme.surface.withValues(alpha: 0.85),
      ),
      onPressed: onPressed,
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    if (controller != null) {
      return ValueListenableBuilder<MobileScannerState>(
        valueListenable: controller,
        builder: (context, state, _) {
          final torch = state.torchState;
          if (torch == TorchState.unavailable) return const SizedBox.shrink();
          return _button(on: torch == TorchState.on, onPressed: () => controller.toggleTorch());
        },
      );
    }
    if (!_cameraHasTorch) return const SizedBox.shrink();
    return _button(on: _cameraTorchOn, onPressed: _toggleCamera);
  }
}

/// The camera, filling a dialog until it reads a whole tem: both halves, then it
/// hands them back.
///
/// **Why a second dialog rather than a flag on [CameraScanDialog].** A code
/// field wants one code and the first one is the answer; a tem carries two
/// halves that belong together — the fields payload and the identity payload —
/// and returning either alone would be half a tem. So this dialog keeps what the
/// camera reads, frame after frame, and only closes when [TemCapture] says both
/// halves are present — read one symbol at a time (ADR-0070, amended): a half
/// read is held, and the tem is whole when the other arrives, in the same frame
/// or a later one. What comes back is exactly those two payloads: a frame
/// that also read the label's quantity code (`Q1800`) does not hand it on.
///
/// **A camera reports codes; this dialog decides what they are.** The tem's two
/// symbols are DataMatrix, and the same serial is printed beside them as Code
/// 128. The camera is therefore asked for both symbologies and the dialog
/// accepts a payload only when [LabelPair] can read it as one of the tem's two
/// halves — the identity half may be the identity symbol or the printed
/// `S<serial>` when the small symbol did not resolve (ADR-0070).
///
/// `Close` is the one way out that changes nothing, and it is always on screen.
///
/// **This dialog asks the page before it asks the camera, too.** On plain
/// `http` the browser removes `navigator.mediaDevices` entirely, and both
/// cameras below report that as `unsupported` — the same code they use for a
/// browser too old to have media capture at all. `initState` reads
/// `cameraAvailability` first, so an insecure page is told which address does
/// work instead of being shown a preview that can never open, and the
/// `unsupported` fallback names the cause that actually holds.
class CameraPairScanDialog extends StatefulWidget {
  const CameraPairScanDialog({super.key, this.frames, this.feedback});

  /// The payloads a camera reports, one list per frame, when a test drives the
  /// dialog instead of a camera. `null` in the app.
  final Stream<List<String>>? frames;

  /// The scan cues, opened by the caller inside the tap. The dialog owns them and
  /// closes them when it goes. `null` (a test, a probe) is silent.
  final TemFeedback? feedback;

  static const ValueKey<String> previewKey = ValueKey<String>('camera-pair-preview');
  static const ValueKey<String> progressKey = ValueKey<String>('camera-pair-progress');
  static const ValueKey<String> heldKey = ValueKey<String>('camera-pair-held');
  static const ValueKey<String> expiredKey = ValueKey<String>('camera-pair-expired');
  static const ValueKey<String> hintKey = ValueKey<String>('camera-pair-hint');
  static const ValueKey<String> torchKey = ValueKey<String>('camera-pair-torch');
  static const ValueKey<String> muteKey = ValueKey<String>('camera-pair-mute');

  /// The one way out that changes nothing.
  static const String closeId = 'camera-pair-close';

  @override
  State<CameraPairScanDialog> createState() => _CameraPairScanDialogState();
}

class _CameraPairScanDialogState extends State<CameraPairScanDialog> {
  /// The `mobile_scanner` camera, on the native builds.
  MobileScannerController? _controller;

  /// The Platform's own web camera (the vendored zxing-wasm reader).
  TemCamera? _camera;

  StreamSubscription<List<String>>? _frames;

  /// Why the camera could not be used — the same three answers
  /// [CameraScanDialog] gives, and read from the page itself before any camera
  /// is constructed. Once it is set the dialog shows `_describe`'s words in its
  /// own frame and keeps no preview at all.
  _CameraRefusal? _refusal;

  /// What has been read so far: the held half, its window and the hint.
  late final _CaptureDriver _driver = _CaptureDriver(onChanged: _redraw, onHoldExpired: _onHoldExpired);

  late final TemFeedback _feedback = widget.feedback ?? const _SilentFeedback();

  /// The sounds are off for this dialog. Never stored: the next one starts on.
  bool _muted = false;

  void _cue(Future<void> Function() cue) {
    if (!_muted) unawaited(cue());
  }

  void _onHoldExpired() => _cue(_feedback.refused);

  /// Set once the two halves have been handed back, so a late frame cannot pop
  /// the dialog a second time.
  bool _returned = false;

  void _redraw() {
    if (mounted && !_returned) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _driver.start();
    final frames = widget.frames;
    if (frames != null) {
      _frames = frames.listen(_collect);
      return;
    }
    // The page is asked before the camera is — the same pre-check
    // [CameraScanDialog] makes, for the same reason: both cameras below answer
    // an insecure page with the same `unsupported` code they use for an old
    // browser. A refusal here builds no camera at all, so there is no permission
    // prompt and no black preview on a page that can never open one.
    final refusal = _probeRefusal(cameraAvailability);
    if (refusal != null) {
      _refusal = refusal;
      return;
    }
    if (AppCameraScan.cameraFactory != null || temCameraSupported) {
      _open();
      return;
    }
    _controller = MobileScannerController(
      // Both symbologies on purpose: the tem's halves are DataMatrix, and its
      // identity is also printed as Code 128. Not `noDuplicates`: that filter is
      // keyed on what has been returned, and this dialog is waiting for a
      // *second*, different payload on the same label. De-duplication happens
      // here, where the whole tem is in view.
      formats: const <BarcodeFormat>[BarcodeFormat.dataMatrix, BarcodeFormat.code128],
      detectionSpeed: DetectionSpeed.normal,
      facing: CameraFacing.back,
      autoTorch: false,
    );
  }

  Future<void> _open() async {
    final camera = await (AppCameraScan.cameraFactory ?? openTemCamera)(
      onRead: _collect,
      onFailure: (code) {
        if (mounted && !_returned) setState(() => _refusal = _refusalFrom(code));
      },
    );
    if (!mounted) {
      await camera?.close();
      return;
    }
    if (camera == null) return;
    setState(() => _camera = camera);
  }

  @override
  void dispose() {
    _driver.dispose();
    _frames?.cancel();
    _camera?.close();
    _controller?.dispose();
    unawaited(_feedback.close());
    super.dispose();
  }

  void _collect(List<String> payloads) {
    if (_returned || !mounted) return;
    // Only a payload that is one of the tem's two halves is kept: the camera is
    // asked for Code 128 as well, and the label's quantity (`Q1800`) and lot
    // fragment (`7194-3475-3A`) are not part of a tem. The rule is
    // [TemCapture]'s, shared with the scan session.
    final result = _driver.addFrame(payloads);
    switch (result) {
      case TemCaptureResult.ignored:
        return;
      case TemCaptureResult.completed:
        _returned = true;
        _cue(_feedback.labelDone);
        // Exactly the two halves, `[fields, identity]` whichever was read first:
        // the label's quantity and lot codes are not something the declaration
        // can use.
        Navigator.of(context).pop(_driver.capture.tem);
      case TemCaptureResult.held:
        _cue(_feedback.symbolHeld);
        setState(() {});
      case TemCaptureResult.expired:
        _cue(_feedback.refused);
        setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = _catalogue(context);
    final refusal = _refusal;
    // A refused page gets the words for the cause, in the dialog's own frame —
    // no preview box at all, so nothing on screen looks like a camera that is
    // about to open. Same shape as [CameraScanDialog].
    final (String title, String? description) = refusal == null
        ? (l10n?.cameraPairTitle ?? 'Scan a tem', null)
        : _describe(refusal, l10n);
    final Widget? body = refusal != null
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                key: CameraPairScanDialog.previewKey,
                height: 240,
                child: Semantics(
                  label: l10n?.cameraPairTitle ?? 'Scan a tem',
                  child: _preview(l10n),
                ),
              ),
              const SizedBox(height: Spacing.sm),
              _CaptureProgress(
                driver: _driver,
                progressKey: CameraPairScanDialog.progressKey,
                heldKey: CameraPairScanDialog.heldKey,
                expiredKey: CameraPairScanDialog.expiredKey,
                hintKey: CameraPairScanDialog.hintKey,
              ),
            ],
          );
    return AppDialog(
      title: title,
      description: description,
      size: AppDialogSize.picker,
      trailing: refusal != null
          ? null
          : _muteButton(
              buttonKey: CameraPairScanDialog.muteKey,
              muted: _muted,
              onPressed: () => setState(() => _muted = !_muted),
              l10n: l10n,
            ),
      actions: [
        AppDialogAction(
          id: CameraPairScanDialog.closeId,
          label: l10n?.cameraScanClose ?? 'Close',
          kind: AppDialogActionKind.dismiss,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
      child: body,
    );
  }

  Widget _preview(AppLocalizations? l10n) {
    final camera = _camera;
    if (camera != null) {
      return _withTorch(
        preview: camera.view,
        camera: camera,
        controller: null,
        buttonKey: CameraPairScanDialog.torchKey,
        l10n: l10n,
      );
    }
    final controller = _controller;
    if (controller != null) {
      return _withTorch(
        preview: MobileScanner(
          controller: controller,
          fit: BoxFit.cover,
          onDetect: (capture) => _collect(<String>[
            for (final barcode in capture.barcodes)
              if (barcode.rawValue != null) barcode.rawValue!,
          ]),
          errorBuilder: (context, error) => _refused(l10n, _refusalForError(error)),
        ),
        camera: null,
        controller: controller,
        buttonKey: CameraPairScanDialog.torchKey,
        l10n: l10n,
      );
    }
    // A test's frames, or the camera still opening: nothing to show yet.
    return const SizedBox.expand();
  }

  /// The refusal a package error means. `unsupported` is the coarse one — the
  /// package cannot tell an insecure page from an old browser — so the probe
  /// decides which sentence is true, exactly as [CameraScanDialog] does.
  static _CameraRefusal _refusalForError(MobileScannerException error) => switch (error.errorCode) {
        MobileScannerErrorCode.permissionDenied => _CameraRefusal.refused,
        MobileScannerErrorCode.unsupported =>
          _probeRefusal(cameraAvailability) ?? _CameraRefusal.oldBrowser,
        _ => _CameraRefusal.refused,
      };

  /// The same answer for the web camera's own failure code
  /// (`tem_camera.dart`): `permission`, `unsupported` or `failed`.
  static _CameraRefusal _refusalFrom(String code) => switch (code) {
        'unsupported' => _probeRefusal(cameraAvailability) ?? _CameraRefusal.oldBrowser,
        _ => _CameraRefusal.refused,
      };

  /// What a person sees inside a preview that has already started when the
  /// package reports a failure — the dialog-level refusal (the pre-check, and
  /// the web camera's own answer) is rendered by [build] instead.
  Widget _refused(AppLocalizations? l10n, _CameraRefusal refusal) {
    final (title, message) = _describe(refusal, l10n);
    final theme = Theme.of(context);
    return Semantics(
      key: CameraScanDialog.failureKey,
      container: true,
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.all(Spacing.md),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.videocam_off_outlined, size: 32, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: Spacing.sm),
            Text(title, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
            const SizedBox(height: Spacing.xs),
            NoticeText(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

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

/// The camera, filling the screen, reading tem after tem until the carton is full
/// or the person presses `Hủy quét` (#648).
///
/// **The phase is what the server accepted, never a guess.** The session starts
/// on a carton's tem, or on bags with no carton named. The first accepted carton
/// moves it to bags, into that carton; a session that began on bags adopts the
/// carton the first accepted bag names. A refusal keeps the phase.
///
/// **After a tem, the phone is moved.** Every accepted tem clears the halves read
/// so far (the next bag is a new tem, not the rest of the last one), and for
/// [pause] after an answer — accepted or refused — frames are ignored. A tem
/// accepted earlier in the session is never posted again (it is the same
/// physical bag still under the camera); the server's own 409 stays the authority
/// across sessions. A refused tem is not remembered: it may be read again.
///
/// **One bar, never over the preview.** The counter (or, before the first
/// acceptance, the phase) and `Hủy quét` sit in a bar above the preview, which
/// takes the rest of the screen; the last refusal and the read progress sit
/// under it. Nothing is stacked on the camera.
///
/// The page is asked before the camera is, exactly as in [CameraPairScanDialog].
class CameraTemSessionDialog extends StatefulWidget {
  const CameraTemSessionDialog({
    super.key,
    required this.startsWithCarton,
    required this.submit,
    this.frames,
    this.feedback,
  });

  /// True when the first tem to read is a carton's own, false for a session that
  /// goes straight to bags.
  final bool startsWithCarton;

  final TemSessionSubmit submit;

  /// The payloads a camera reports, when a test drives the dialog. `null` in the
  /// app.
  final Stream<List<String>>? frames;

  /// The scan cues, opened by the caller inside the tap. The dialog owns them and
  /// closes them when it goes. `null` (a test, a probe) is silent.
  final TemFeedback? feedback;

  /// How long frames are ignored after an answer — long enough to move the phone
  /// to the next tem, short enough not to be felt as lag.
  static const Duration pause = Duration(milliseconds: 800);

  static const ValueKey<String> barKey = ValueKey<String>('camera-tem-session-bar');
  static const ValueKey<String> counterKey = ValueKey<String>('camera-tem-session-counter');
  static const ValueKey<String> phaseKey = ValueKey<String>('camera-tem-session-phase');
  static const ValueKey<String> cancelKey = ValueKey<String>('camera-tem-session-cancel');
  static const ValueKey<String> previewKey = ValueKey<String>('camera-tem-session-preview');
  static const ValueKey<String> messageKey = ValueKey<String>('camera-tem-session-message');
  static const ValueKey<String> progressKey = ValueKey<String>('camera-tem-session-progress');
  static const ValueKey<String> heldKey = ValueKey<String>('camera-tem-session-held');
  static const ValueKey<String> expiredKey = ValueKey<String>('camera-tem-session-expired');
  static const ValueKey<String> hintKey = ValueKey<String>('camera-tem-session-hint');
  static const ValueKey<String> torchKey = ValueKey<String>('camera-tem-session-torch');
  static const ValueKey<String> muteKey = ValueKey<String>('camera-tem-session-mute');

  @override
  State<CameraTemSessionDialog> createState() => _CameraTemSessionDialogState();
}

class _CameraTemSessionDialogState extends State<CameraTemSessionDialog> {
  MobileScannerController? _controller;
  TemCamera? _camera;
  StreamSubscription<List<String>>? _frames;
  _CameraRefusal? _cameraRefusal;

  /// The half held since the last answer, its window and the hint.
  late final _CaptureDriver _driver = _CaptureDriver(onChanged: _redraw, onHoldExpired: _onHoldExpired);

  late final TemFeedback _feedback = widget.feedback ?? const _SilentFeedback();

  /// The sounds are off for this dialog. Never stored: the next one starts on.
  bool _muted = false;

  void _cue(Future<void> Function() cue) {
    if (!_muted) unawaited(cue());
  }

  void _onHoldExpired() => _cue(_feedback.refused);

  /// The identity serials accepted in this session.
  final Set<String> _accepted = <String>{};

  late bool _cartonPhase = widget.startsWithCarton;
  String? _cartonId;
  int? _scanned;
  int? _expected;
  String? _cartonLabel;

  /// The last refusal, or the short "already scanned" note; null when there is
  /// nothing to say.
  String? _message;
  bool _messageIsRefusal = false;

  /// A tem is with the host: frames are ignored until it answers.
  bool _busy = false;

  /// An answer was just given: frames are ignored until [CameraTemSessionDialog.pause]
  /// has passed.
  bool _paused = false;
  Timer? _pauseTimer;
  bool _closed = false;

  void _redraw() {
    if (mounted && !_closed) setState(() {});
  }

  @override
  void initState() {
    super.initState();
    _driver.start();
    final frames = widget.frames;
    if (frames != null) {
      _frames = frames.listen(_collect);
      return;
    }
    final refusal = _probeRefusal(cameraAvailability);
    if (refusal != null) {
      _cameraRefusal = refusal;
      return;
    }
    if (AppCameraScan.cameraFactory != null || temCameraSupported) {
      _open();
      return;
    }
    _controller = MobileScannerController(
      formats: const <BarcodeFormat>[BarcodeFormat.dataMatrix, BarcodeFormat.code128],
      detectionSpeed: DetectionSpeed.normal,
      facing: CameraFacing.back,
      autoTorch: false,
    );
  }

  Future<void> _open() async {
    final camera = await (AppCameraScan.cameraFactory ?? openTemCamera)(
      onRead: _collect,
      onFailure: (code) {
        if (mounted && !_closed) setState(() => _cameraRefusal = _CameraPairRefusal.from(code));
      },
    );
    if (!mounted) {
      await camera?.close();
      return;
    }
    if (camera == null) return;
    setState(() => _camera = camera);
  }

  @override
  void dispose() {
    _closed = true;
    _pauseTimer?.cancel();
    _driver.dispose();
    _frames?.cancel();
    _camera?.close();
    _controller?.dispose();
    unawaited(_feedback.close());
    super.dispose();
  }

  void _startPause() {
    _paused = true;
    _pauseTimer?.cancel();
    _pauseTimer = Timer(CameraTemSessionDialog.pause, () => _paused = false);
  }

  void _collect(List<String> payloads) {
    if (_closed || !mounted || _busy || _paused) return;
    final result = _driver.addFrame(payloads);
    switch (result) {
      case TemCaptureResult.ignored:
        return;
      case TemCaptureResult.held:
        _cue(_feedback.symbolHeld);
        setState(() {});
        return;
      case TemCaptureResult.expired:
        _cue(_feedback.refused);
        setState(() {});
        return;
      case TemCaptureResult.completed:
        // No cue yet: the host's answer decides which one (see [_submit]).
        break;
    }
    final tem = _driver.capture.tem!;
    final serial = _driver.capture.heldIdentity!.id;
    // The next bag is a new label: the hold starts empty, whatever the answer.
    _driver.reset();
    final codes = tem;
    if (_accepted.contains(serial)) {
      // The same physical tem, still under the camera: never posted twice, and
      // silent, since a tone at every pause would be noise.
      setState(() {
        _message = _catalogue(context)?.cameraSessionAlreadyScanned ?? 'Already scanned';
        _messageIsRefusal = false;
      });
      _startPause();
      return;
    }
    _submit(codes, serial);
  }

  Future<void> _submit(List<String> codes, String serial) async {
    setState(() => _busy = true);
    final TemSessionStep step;
    try {
      step = await widget.submit(codes, carton: _cartonPhase, cartonId: _cartonId);
    } catch (_) {
      if (!mounted) return;
      setState(() => _busy = false);
      rethrow;
    }
    if (!mounted || _closed) return;
    if (step.isAccepted) {
      _accepted.add(serial);
      _cartonPhase = false;
      _cartonId = step.cartonId ?? _cartonId;
      _scanned = step.scannedBags ?? _scanned;
      _expected = step.expectedBags ?? _expected;
      _cartonLabel = step.cartonLabel ?? _cartonLabel;
      if (step.complete) {
        _closed = true;
        _cue(_feedback.cartonDone);
        Navigator.of(context).pop();
        return;
      }
      _cue(_feedback.labelDone);
      setState(() {
        _busy = false;
        _message = null;
      });
    } else {
      _cue(_feedback.refused);
      setState(() {
        _busy = false;
        _message = step.refusal;
        _messageIsRefusal = true;
      });
    }
    _startPause();
  }

  void _cancel() {
    _closed = true;
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = _catalogue(context);
    final theme = Theme.of(context);
    final palette = AppColors.of(context);
    final cameraRefusal = _cameraRefusal;

    final counter = _scanned != null && _expected != null
        ? (l10n?.cameraSessionCounter(_scanned!, _expected!) ?? '$_scanned / $_expected bags')
        : null;
    final phase = _cartonPhase
        ? (l10n?.outputDeclarationScanCarton ?? 'Scan carton label')
        : (l10n?.outputDeclarationScanBag ?? 'Scan bag label');

    final bar = Material(
      key: CameraTemSessionDialog.barKey,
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
                    Text(counter, key: CameraTemSessionDialog.counterKey, style: theme.textTheme.titleLarge)
                  else
                    Text(phase, key: CameraTemSessionDialog.phaseKey, style: theme.textTheme.titleLarge),
                  if (counter != null)
                    Text(
                      [?_cartonLabel, phase].join(' · '),
                      style: theme.textTheme.bodyMedium?.copyWith(color: palette.textMuted),
                    ),
                ],
              ),
            ),
            const SizedBox(width: Spacing.md),
            _muteButton(
              buttonKey: CameraTemSessionDialog.muteKey,
              muted: _muted,
              onPressed: () => setState(() => _muted = !_muted),
              l10n: l10n,
            ),
            const SizedBox(width: Spacing.sm),
            OutlinedButton(
              key: CameraTemSessionDialog.cancelKey,
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
              onPressed: _cancel,
              child: Text(l10n?.cameraSessionCancel ?? 'Cancel scan'),
            ),
          ],
        ),
      ),
    );

    final Widget middle;
    if (cameraRefusal != null) {
      middle = _refusedBody(context, cameraRefusal, l10n);
    } else {
      middle = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ColoredBox(
              key: CameraTemSessionDialog.previewKey,
              color: theme.colorScheme.scrim,
              child: Semantics(
                label: l10n?.cameraPairTitle ?? 'Scan a tem',
                child: _preview(l10n),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.lg, Spacing.sm),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_message != null)
                  Semantics(
                    container: true,
                    liveRegion: true,
                    child: NoticeText(
                      _message!,
                      key: CameraTemSessionDialog.messageKey,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: _messageIsRefusal ? palette.statusDanger : palette.textMuted,
                        fontWeight: _messageIsRefusal ? FontWeight.w600 : null,
                      ),
                    ),
                  ),
                _CaptureProgress(
                  driver: _driver,
                  progressKey: CameraTemSessionDialog.progressKey,
                  heldKey: CameraTemSessionDialog.heldKey,
                  expiredKey: CameraTemSessionDialog.expiredKey,
                  hintKey: CameraTemSessionDialog.hintKey,
                ),
              ],
            ),
          ),
        ],
      );
    }

    return Dialog.fullscreen(
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            bar,
            Expanded(child: middle),
          ],
        ),
      ),
    );
  }

  Widget _preview(AppLocalizations? l10n) {
    final camera = _camera;
    if (camera != null) {
      return _withTorch(
        preview: camera.view,
        camera: camera,
        controller: null,
        buttonKey: CameraTemSessionDialog.torchKey,
        l10n: l10n,
      );
    }
    final controller = _controller;
    if (controller != null) {
      return _withTorch(
        preview: MobileScanner(
          controller: controller,
          fit: BoxFit.cover,
          onDetect: (capture) => _collect(<String>[
            for (final barcode in capture.barcodes)
              if (barcode.rawValue != null) barcode.rawValue!,
          ]),
          // The package's code is coarse; the page decides which sentence is true.
          errorBuilder: (context, error) => _refusedBody(context, _CameraPairRefusal.fromError(error), l10n),
        ),
        camera: null,
        controller: controller,
        buttonKey: CameraTemSessionDialog.torchKey,
        l10n: l10n,
      );
    }
    return const SizedBox.expand();
  }

  /// The words for a camera that cannot be used, in the session's own frame —
  /// the same copy and live region [CameraPairScanDialog] gives it.
  static Widget _refusedBody(BuildContext context, _CameraRefusal refusal, AppLocalizations? l10n) {
    final (title, body) = _describe(refusal, l10n);
    final theme = Theme.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(Spacing.lg),
        child: Semantics(
          key: CameraScanDialog.failureKey,
          container: true,
          liveRegion: true,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.videocam_off_outlined, size: 32, color: AppColors.of(context).textMuted),
              const SizedBox(height: Spacing.sm),
              Text(title, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
              const SizedBox(height: Spacing.xs),
              NoticeText(body, textAlign: TextAlign.center, style: theme.textTheme.bodyMedium),
            ],
          ),
        ),
      ),
    );
  }
}

/// The refusal a camera failure means, shared by the dialogs that read a tem.
abstract final class _CameraPairRefusal {
  static _CameraRefusal from(String code) => switch (code) {
        'unsupported' => _probeRefusal(cameraAvailability) ?? _CameraRefusal.oldBrowser,
        _ => _CameraRefusal.refused,
      };

  static _CameraRefusal fromError(MobileScannerException error) => switch (error.errorCode) {
        MobileScannerErrorCode.permissionDenied => _CameraRefusal.refused,
        MobileScannerErrorCode.unsupported =>
          _probeRefusal(cameraAvailability) ?? _CameraRefusal.oldBrowser,
        _ => _CameraRefusal.refused,
      };
}

/// The camera, filling a dialog until it reads something.
class CameraScanDialog extends StatefulWidget {
  const CameraScanDialog({super.key});

  static const ValueKey<String> previewKey = ValueKey<String>('camera-scan-preview');
  static const ValueKey<String> failureKey = ValueKey<String>('camera-scan-failure');

  /// The one way out that changes nothing.
  static const String closeId = 'camera-scan-close';

  @override
  State<CameraScanDialog> createState() => _CameraScanDialogState();
}

class _CameraScanDialogState extends State<CameraScanDialog> {
  /// Null when the page itself rules the camera out: the pre-check below refused
  /// before anything was constructed, so there is nothing to start — no
  /// permission prompt, no black preview, and no `MobileScanner` in the tree.
  MobileScannerController? _controller;

  /// The cause that keeps the camera closed on this page, or null when it may
  /// open. Read once, in `initState`: the answer cannot change while a dialog is
  /// up, and a rebuild must not re-decide it.
  _CameraRefusal? _refusal;

  /// Set once a code has been handed back, so the second frame of the same code
  /// (a QR code is read many times a second) cannot pop a second dialog.
  bool _returned = false;

  @override
  void initState() {
    super.initState();
    // The question the whole dialog turns on, asked before a camera exists: an
    // insecure page (plain `http`) or a browser with no media API can never
    // open one, and `mobile_scanner` would report both as the same
    // `unsupported` afterwards — see `platform/camera_availability.dart`.
    final refusal = _probeRefusal(cameraAvailability);
    if (refusal != null) {
      _refusal = refusal;
      return;
    }
    _controller = MobileScannerController(
      // One code is all this dialog is for: hold each new value rather than
      // report the same one every frame.
      detectionSpeed: DetectionSpeed.noDuplicates,
      facing: CameraFacing.back,
      autoTorch: false,
    );
    if (kIsWeb) {
      // The vendored decoder, not the package's own script URLs: see this
      // library's doc comment. Both calls must precede `start()`, which the
      // `MobileScanner` widget runs in its own `initState`.
      final platform = MobileScannerPlatform.instance;
      platform.setBarcodeLibraryScriptUrl('vendor/zxing/zxing-library-0.23.0.js');
      platform.setWebBarcodeReader(WebBarcodeReader.zxingJs);
    }
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  void _handOver(BarcodeCapture capture) {
    if (_returned) return;
    for (final barcode in capture.barcodes) {
      final raw = barcode.rawValue;
      if (raw == null) continue;
      final code = AppScanField.normalize(raw);
      if (code.isEmpty) continue;
      _returned = true;
      Navigator.of(context).pop(code);
      return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = _catalogue(context);
    final refusal = _refusal;
    // A page that rules the camera out keeps the dialog's own frame — heading,
    // the body that names the cause, and `Close` — and gets no preview area at
    // all: there is nothing to preview, and a black box would read as a crash.
    final (title, body) = refusal == null
        ? (
            l10n?.cameraScanTitle ?? 'Scan a code',
            l10n?.cameraScanPointAtCode ??
                'Point the camera at the code — it is read as soon as it is recognised.',
          )
        : _describe(refusal, l10n);
    return AppDialog(
      title: title,
      description: body,
      size: AppDialogSize.picker,
      actions: [
        AppDialogAction(
          id: CameraScanDialog.closeId,
          label: l10n?.cameraScanClose ?? 'Close',
          kind: AppDialogActionKind.dismiss,
          onPressed: () => Navigator.of(context).pop(),
        ),
      ],
      child: refusal != null
          ? null
          : SizedBox(
              key: CameraScanDialog.previewKey,
              height: 280,
              child: _ClippedPreview(
                child: Semantics(
                  label: l10n?.cameraScanTitle ?? 'Scan a code',
                  child: MobileScanner(
                    controller: _controller!,
                    fit: BoxFit.cover,
                    onDetect: _handOver,
                    errorBuilder: (context, error) => _refused(l10n, error),
                  ),
                ),
              ),
            ),
    );
  }

  /// What a person sees instead of a preview when the camera cannot be used —
  /// and why, in the words for the case that actually happened.
  ///
  /// No retry button: a browser without a decoder has none to offer, a refused
  /// permission is granted in the browser's own chrome rather than here, and the
  /// one thing this dialog can do about either is get out of the way. `Close` is
  /// that way out, and it is always on screen.
  Widget _refused(AppLocalizations? l10n, MobileScannerException error) {
    final (title, message) = switch (error.errorCode) {
      MobileScannerErrorCode.permissionDenied => _describe(_CameraRefusal.refused, l10n),
      // The package cannot tell "this page is not https" from "this browser is
      // too old" — both surface as `unsupported`. The probe can, so the sentence
      // names the cause that actually holds rather than guessing the browser is
      // at fault. `oldBrowser` is only the fallback for a probe that says the
      // camera should have been there.
      MobileScannerErrorCode.unsupported => _describe(
          _probeRefusal(cameraAvailability) ?? _CameraRefusal.oldBrowser,
          l10n,
        ),
      _ => _describe(_CameraRefusal.refused, l10n),
    };
    final theme = Theme.of(context);
    return Semantics(
      key: CameraScanDialog.failureKey,
      container: true,
      liveRegion: true,
      child: Padding(
        padding: const EdgeInsets.all(Spacing.md),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.videocam_off_outlined, size: 32, color: theme.colorScheme.onSurfaceVariant),
            const SizedBox(height: Spacing.sm),
            Text(title, textAlign: TextAlign.center, style: theme.textTheme.titleMedium),
            const SizedBox(height: Spacing.xs),
            NoticeText(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// The reasons a camera cannot be opened on this page — three causes that used
/// to arrive as one sentence.
enum _CameraRefusal {
  /// The page is not a secure context: plain `http`, where the browser removes
  /// `navigator.mediaDevices` entirely. The fix is an `https://` address, and it
  /// is the person's to make.
  insecure,

  /// A secure page and a browser with no media-capture API: too old. Nothing the
  /// person can change from this screen.
  oldBrowser,

  /// Everything was there and the browser still refused — permission denied, or
  /// no camera on the machine.
  refused,
}

/// Which refusal holds for [availability], or null when the camera may open.
///
/// One function, asked from both places that need the answer: the pre-check that
/// stops a camera being built, and `_refused`'s `unsupported` branch, which has
/// only the package's coarse code to go on.
_CameraRefusal? _probeRefusal(CameraAvailability availability) {
  if (!availability.isSecureContext) return _CameraRefusal.insecure;
  if (!availability.hasCameraApi) return _CameraRefusal.oldBrowser;
  return null;
}

/// The heading and body for [refusal]: what happened, and what the person can do
/// about it — including, for [insecure], the address that does work.
///
/// The `??` fallbacks are the words for a bare `MaterialApp` with no catalogue
/// (see `_catalogue`), matching every other string in this file.
(String, String) _describe(_CameraRefusal refusal, AppLocalizations? l10n) => switch (refusal) {
      _CameraRefusal.insecure => (
          l10n?.cameraScanInsecureTitle ??
              'This page is not HTTPS, so the camera cannot open',
          l10n?.cameraScanInsecureBody ??
              'The camera only works on an https:// address. Open '
                  'https://192.168.15.164 (on the company network) or '
                  'https://relats-lean-platform.digitalciapp.com, type the code, '
                  'or use the shop-floor reader.',
        ),
      _CameraRefusal.oldBrowser => (
          l10n?.cameraScanUnsupportedTitle ??
              'This browser cannot read a code with the camera',
          l10n?.cameraScanUnsupportedBrowserBody ??
              'This browser is too old to give a page the camera. Type the code '
                  'instead, or use the shop-floor reader.',
        ),
      _CameraRefusal.refused => (
          l10n?.cameraScanRefusedTitle ?? 'The camera could not be opened',
          l10n?.cameraScanRefusedBody ??
              'Allow this site to use the camera in the browser, then try again.',
        ),
    };
