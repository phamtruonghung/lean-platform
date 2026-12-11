/// `ScannerTemSessionDialog`: the Output scan session read by a hardware reader.
///
/// A USB or Bluetooth reader is a keyboard (see `app_scan_field.dart`): it types
/// one symbol and presses `Enter`. This dialog is the second surface of
/// [TemSession], beside `CameraTemSessionDialog` — the same bar, the same status,
/// the same rules — with a text field where the camera's preview is. Nothing of
/// the session's logic lives here: one `Enter` is one symbol, handed to
/// [TemSession.collect] as a one-element list, and the controller's `TemCapture`
/// joins the two halves exactly as it joins two camera frames.
///
/// The field is built with `burst: true`, so a symbol of sixty characters is
/// taken as raw keys and shown once per frame, not typed through the text input
/// one character at a time (see `app_scan_field.dart`).
///
/// **A reader types where focus is, so focus is the thing to keep.** The field is
/// emptied and focused again after every commit and after every change of the
/// session (an answer, a refusal, the "already scanned" note), and a tap anywhere
/// on the surface gives it back. When focus is lost anyway — a tap on the mute
/// button, a browser chrome — the surface says so in words and a tap on those
/// words restores it, because a reader whose output lands nowhere looks exactly
/// like a reader that is broken.
///
/// No camera, no plugin, no permission and no secure-context probe: a keyboard
/// works on plain `http`, which is the point of offering it.
library;

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import '../platform/tem_capture.dart';
import '../platform/tem_feedback.dart';
import '../theme.dart';
import 'app_scan_field.dart';
import 'tem_session.dart';

/// The catalogue when the tree provides one, and `null` in the bare
/// `MaterialApp`s of the widget tests (the English fallbacks are for them).
AppLocalizations? _catalogue(BuildContext context) =>
    Localizations.of<AppLocalizations>(context, AppLocalizations);

/// The full-screen scan session whose reader is a keyboard-wedge scanner.
class ScannerTemSessionDialog extends StatefulWidget {
  const ScannerTemSessionDialog({
    super.key,
    required this.startsWithCarton,
    required this.submit,
    this.feedback,
  });

  /// True when the first tem to read is a carton's own, false for a session that
  /// goes straight to bags.
  final bool startsWithCarton;

  final TemSessionSubmit submit;

  /// The scan cues, opened by the caller inside the tap. The dialog owns them and
  /// closes them when it goes. `null` (a test, a probe) is silent.
  final TemFeedback? feedback;

  /// The field the reader types into.
  static const ValueKey<String> fieldKey = ValueKey<String>('scanner-tem-session-field');

  /// The words shown while the field has no focus; tapping them gives it back.
  static const ValueKey<String> focusLostKey = ValueKey<String>('scanner-tem-session-focus-lost');

  /// The area between the bar and the status: a tap anywhere on it gives the
  /// field focus.
  static const ValueKey<String> surfaceKey = ValueKey<String>('scanner-tem-session-surface');

  @override
  State<ScannerTemSessionDialog> createState() => _ScannerTemSessionDialogState();
}

class _ScannerTemSessionDialogState extends State<ScannerTemSessionDialog> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode(debugLabel: 'scanner-tem-session-field');

  /// Focus was had and is gone. False before the field's first focus, so the
  /// words do not flash while the dialog opens.
  bool _focusLost = false;

  late final TemSession _session = TemSession(
    submit: widget.submit,
    startsWithCarton: widget.startsWithCarton,
    feedback: widget.feedback,
    nameStrayCodes: true,
    strayCodeSentence: ({required bool repeat, required bool carton, required TemCaptureStep step}) =>
        temReaderStrayText(_catalogue(context), repeat: repeat, carton: carton, step: step),
    alreadyScanned: () => _catalogue(context)?.cameraSessionAlreadyScanned ?? 'Already scanned',
    onComplete: () => Navigator.of(context).pop(),
    onCancel: () => Navigator.of(context).pop(),
  );

  @override
  void initState() {
    super.initState();
    _session.start();
    _session.addListener(_refocus);
    _focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    _session.removeListener(_refocus);
    _focusNode.removeListener(_onFocusChanged);
    _session.dispose();
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _onFocusChanged() {
    final lost = !_focusNode.hasFocus;
    if (!mounted || lost == _focusLost) return;
    setState(() => _focusLost = lost);
  }

  /// Gives the field focus again, unless the session has ended.
  void _refocus() {
    if (!mounted || _session.closed) return;
    _focusNode.requestFocus();
  }

  void _commit(String code) {
    _controller.clear();
    _session.collect(<String>[code]);
    _refocus();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = _catalogue(context);
    final theme = Theme.of(context);
    return Dialog.fullscreen(
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TemSessionBar(session: _session),
            Expanded(
              child: GestureDetector(
                key: ScannerTemSessionDialog.surfaceKey,
                behavior: HitTestBehavior.opaque,
                onTap: _refocus,
                child: Padding(
                  padding: const EdgeInsets.all(Spacing.lg),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 640),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          AppScanField(
                            key: ScannerTemSessionDialog.fieldKey,
                            controller: _controller,
                            focusNode: _focusNode,
                            autofocus: true,
                            showCameraButton: false,
                            burst: true,
                            label: l10n?.scannerSessionHint ??
                                'Scan the tem with the reader — both codes, one after the other.',
                            onScanned: _commit,
                          ),
                          if (_focusLost)
                            Padding(
                              padding: const EdgeInsets.only(top: Spacing.md),
                              child: Semantics(
                                container: true,
                                liveRegion: true,
                                child: Text(
                                  l10n?.scannerSessionFocusLost ??
                                      'The reader is not connected to this screen — tap here to scan again.',
                                  key: ScannerTemSessionDialog.focusLostKey,
                                  style: theme.textTheme.bodyLarge?.copyWith(
                                    color: AppColors.of(context).statusDanger,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.sm, Spacing.lg, Spacing.sm),
              child: TemSessionStatus(session: _session, showGlareHint: false, readerWording: true),
            ),
          ],
        ),
      ),
    );
  }
}
