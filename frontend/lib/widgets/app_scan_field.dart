/// `AppScanField`: the code-entry `TextField` a shop-floor scanner fills.
///
/// A DataMatrix/QR/barcode reader is, to a browser, a keyboard: it types the
/// code it read in a burst no person can type and finishes with `Enter`. So the
/// Platform does not need a camera, a plugin or a permission prompt to accept a
/// scan — it needs its code fields to be reachable without a tap and to treat
/// that closing `Enter` as "this code is committed", whatever the reader's
/// symbology was. This widget is that field, and it is the one the Platform's
/// code fields are built from, so the behaviour is identical in every dialog
/// rather than re-invented per Screen.
///
/// **Why a `Focus` wrapper and not `TextField.onSubmitted`.** Measured in the
/// pinned image (the same measurement `widgets/app_form_submit.dart` records):
/// a hardware `Enter` key event does not reach `TextField.onSubmitted`, so a
/// scanner's terminating `Enter` would be dropped and a scan would silently
/// become typed text. A `Focus.onKeyEvent` ancestor does see it. This widget
/// therefore installs one — `canRequestFocus: false`, so it adds no Tab stop and
/// no focus ring of its own — and handles `Enter`/`numpadEnter` itself, exactly
/// as `AppFormSubmit` handles the same key for a form's primary action. Both
/// paths are kept: the soft keyboard's own done action still arrives at
/// `onSubmitted` and commits by that route, so a phone and a reader do the same
/// thing.
///
/// **Two things "committed" does.** [AppScanField.normalize] is applied to what
/// the reader typed — its terminator is a control character (`CR`, `LF`, or
/// GS1's group separator `0x1D`), some readers prefix a BOM or a zero-width
/// character, and a code is never meant to carry any of them — and the cleaned
/// code is written back into the controller, so what a person sees (and what the
/// form posts) is the code itself. Then [onScanned] is called with it. The
/// callback cannot tell a scan from a typed code, and does not try: a code typed
/// by hand and finished with `Enter` is committed the same way, which is what a
/// person standing at the machine with a broken reader needs.
///
/// **The caller's `Key` lands on the `TextField`.** This widget has a private
/// field-key parameter and a factory constructor that takes `key` and hands it
/// to the field it builds. That is
/// deliberate: every existing test finds a code field by the key its dialog
/// declares (`AssetFormDialog.codeKey`, and `tester.widget<TextField>(…)` over
/// it), and a wrapper holding that key would either break those finders or make
/// one key match two widgets. The key is the field's, so the key stays on the
/// field.
///
/// **`advanceFocusOnScan`** exists for the badge-then-PIN shape the floor's own
/// prompts have (`FloorTechnicianDialog`, `FloorTrainingDialog`): scanning an
/// Employee number should leave the pointer nowhere near the badge field, and
/// `FocusScope.nextFocus()` moves to the PIN in traversal order — the same order
/// `Tab` uses, so no second notion of "the next field" is introduced.
///
/// **[burst]: a reader's symbol taken as raw keys, not as typing.** A symbol of
/// sixty characters typed through `EditableText` costs, per character, a trip
/// through the text-input path (on a tablet, the IME) plus a rebuild, layout and
/// paint of the field — and measured on the scanner scan session
/// (`dev/scan-bench/FINDINGS.md`, burst) that showed the code character by
/// character and took one to two seconds to commit. With `burst: true` the same
/// `Focus` ancestor that already sees the reader's `Enter` also takes each
/// printable key (no ctrl, alt or meta held) into an in-memory buffer and says
/// *handled*, so on the web the engine stops the key before it reaches the
/// hidden input. The buffer is shown with at most one controller write per frame
/// — the controller text when the burst began, plus the buffer — so a person
/// still watches the code arrive and a listener on the controller still sees it.
/// `Enter` writes what is still unshown, commits once, and drops the buffer and
/// the pending write, so a late frame cannot put a committed symbol back.
/// Nothing else changes: the soft keyboard and `enterText` still go through
/// `EditableText`, and `Enter` commits the controller's text plus the buffer.
/// It is opt-in because a field a person types a name into should keep the
/// platform's own text input (composition, autocorrect, selection).
library;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import 'app_camera_scan.dart';

class AppScanField extends StatefulWidget {
  const AppScanField._({
    required this.fieldKey,
    required this.controller,
    required this.label,
    this.helperText,
    this.enabled = true,
    this.autofocus = false,
    this.textCapitalization = TextCapitalization.none,
    this.onChanged,
    this.onScanned,
    this.advanceFocusOnScan = false,
    this.showCameraButton = true,
    this.focusNode,
    this.burst = false,
  });

  /// Builds the field. [key] is the `TextField`'s own key — see this class's
  /// doc comment for why it is not the widget's.
  factory AppScanField({
    Key? key,
    required TextEditingController controller,
    required String label,
    String? helperText,
    bool enabled = true,
    bool autofocus = false,
    TextCapitalization textCapitalization = TextCapitalization.none,
    ValueChanged<String>? onChanged,
    ValueChanged<String>? onScanned,
    bool advanceFocusOnScan = false,
    bool showCameraButton = true,
    FocusNode? focusNode,
    bool burst = false,
  }) {
    return AppScanField._(
      fieldKey: key,
      controller: controller,
      label: label,
      helperText: helperText,
      enabled: enabled,
      autofocus: autofocus,
      textCapitalization: textCapitalization,
      onChanged: onChanged,
      onScanned: onScanned,
      advanceFocusOnScan: advanceFocusOnScan,
      showCameraButton: showCameraButton,
      focusNode: focusNode,
      burst: burst,
    );
  }

  /// The `Key` the `TextField` carries.
  final Key? fieldKey;

  final TextEditingController controller;
  final String label;
  final String? helperText;
  final bool enabled;

  /// Whether this field takes focus as the dialog opens — what makes a scan
  /// land without the reader first tapping into the field. Set on the first
  /// field of a dialog, never on all of them: two focused fields is no focus.
  final bool autofocus;

  /// A soft keyboard's own shift state for a field whose codes are written in
  /// one case (`RoleFormDialog`'s `ROLE_STORE_ROOM`). A hint, not a rule: what
  /// a code may contain is the API's, and a reader ignores this entirely.
  final TextCapitalization textCapitalization;

  final ValueChanged<String>? onChanged;

  /// Called with the cleaned code when the field's value is committed — by the
  /// reader's closing `Enter`, or by a soft keyboard's done action, or by a
  /// person pressing `Enter` after typing. Never called for an empty field.
  final ValueChanged<String>? onScanned;

  final bool advanceFocusOnScan;

  /// Whether the field offers the phone's camera beside the text. False for a
  /// surface that is the hardware reader's own (the scanner scan session), where
  /// a camera button would be a second reader on a reader's screen.
  final bool showCameraButton;

  /// The `TextField`'s focus node, for a caller that has to put focus back
  /// itself. `null` leaves the field to manage its own, as every other caller
  /// does.
  final FocusNode? focusNode;

  /// Whether a reader's printable keys are taken as raw keys into a buffer,
  /// shown once per frame, instead of typed through `EditableText` — see this
  /// library's doc. False (every field but the scanner scan session's) leaves
  /// the field exactly as it was.
  final bool burst;

  /// What a reader adds around a code, removed before the code is used.
  ///
  /// Every rune below `0x20` and `0x7F` is a control character — a reader's
  /// terminator (`CR` `LF`), GS1's field separator (`0x1D`) and the rest are
  /// never part of a code. `U+FEFF` (a byte-order mark some readers prefix) and
  /// the zero-width characters `U+200B`–`U+200D`/`U+2060` are invisible and
  /// would otherwise travel into the form and the database. Leading and
  /// trailing whitespace goes too (`String.trim`, which is Unicode
  /// White_Space plus `U+FEFF`), because a reader configured to append a space
  /// is a configuration, not a code. Interior characters are left exactly as
  /// read: a code is the plant's, and `A 12` is not this widget's to rewrite.
  static String normalize(String raw) {
    final kept = StringBuffer();
    for (final rune in raw.runes) {
      if (rune < 0x20 || rune == 0x7F) continue;
      if (rune == 0xFEFF || rune == 0x200B || rune == 0x200C || rune == 0x200D || rune == 0x2060) {
        continue;
      }
      kept.writeCharCode(rune);
    }
    return kept.toString().trim();
  }

  @override
  State<AppScanField> createState() => _AppScanFieldState();
}

class _AppScanFieldState extends State<AppScanField> {
  /// The printable keys taken since the burst began, not yet committed.
  final StringBuffer _buffer = StringBuffer();

  /// The controller's text when the burst began; the shown text is this plus
  /// the buffer.
  String _base = '';

  /// What the last per-frame write put in the controller, `null` before the
  /// first of a burst, when the field still shows [_base]. A controller that
  /// differs from what the field last showed was edited by someone else (the
  /// soft keyboard, a paste, a test), and that edit wins.
  String? _written;

  /// The pending per-frame write, `null` when none is scheduled.
  int? _flushId;

  @override
  void dispose() {
    _cancelFlush();
    super.dispose();
  }

  void _cancelFlush() {
    final id = _flushId;
    if (id == null) return;
    SchedulerBinding.instance.cancelFrameCallbackWithId(id);
    _flushId = null;
  }

  void _resetBurst() {
    _buffer.clear();
    _written = null;
    _cancelFlush();
  }

  /// Whether [character] is something a reader typed rather than a control key.
  static bool _printable(String? character) {
    if (character == null || character.isEmpty) return false;
    for (final rune in character.runes) {
      if (rune < 0x20 || rune == 0x7F) return false;
    }
    return true;
  }

  void _take(String character) {
    final controller = widget.controller;
    if (_buffer.isEmpty || (_written ?? _base) != controller.text) {
      _buffer.clear();
      _base = controller.text;
      _written = null;
    }
    _buffer.write(character);
    _flushId ??= SchedulerBinding.instance.scheduleFrameCallback((_) {
      _flushId = null;
      _flush();
    });
  }

  /// Writes the base plus the buffer into the controller, once, cursor at the
  /// end. Nothing when the buffer is empty — after a commit there is nothing to
  /// put back.
  void _flush() {
    if (_buffer.isEmpty) return;
    final text = _base + _buffer.toString();
    if (text == _written) return;
    _written = text;
    widget.controller.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: text.length),
    );
    widget.onChanged?.call(text);
  }

  /// A closing `Enter` or the soft keyboard's done: shows what the buffer still
  /// holds, drops the buffer and the pending write, then commits the controller.
  void _submit(BuildContext context) {
    _flush();
    _resetBurst();
    _commit(context);
  }

  void _commit(BuildContext context) {
    final code = AppScanField.normalize(widget.controller.text);
    if (code.isEmpty) return;
    if (code != widget.controller.text) {
      widget.controller.value = TextEditingValue(
        text: code,
        selection: TextSelection.collapsed(offset: code.length),
      );
      // The controller write above is not an edit, so `TextField.onChanged`
      // never sees it. A caller whose submit gate watches the text
      // (`onChanged: (_) => setState(() {})`) has to be told, or it would keep
      // a stale gate shut over a value the form would now post.
      widget.onChanged?.call(code);
    }
    widget.onScanned?.call(code);
    if (widget.advanceFocusOnScan) _advanceToNextTextField(context);
  }

  /// Moves focus to the next control that takes text — the badge-then-PIN shape
  /// this is for ends on a field, not on the camera button this field now
  /// carries in its own decoration. A plain `nextFocus` would land on that
  /// button, which would leave the PIN untyped and the reader's next burst
  /// nowhere.
  void _advanceToNextTextField(BuildContext context) {
    final scope = FocusScope.of(context);
    final nodes = scope.traversalDescendants.where((node) => node.canRequestFocus).toList(growable: false);
    final current = FocusManager.instance.primaryFocus;
    final from = current == null ? -1 : nodes.indexOf(current);
    for (final node in nodes.skip(from < 0 ? 0 : from + 1)) {
      if (_holdsTextField(node)) {
        node.requestFocus();
        return;
      }
    }
    scope.nextFocus();
  }

  /// Whether [node] is the focus of a text field rather than of a button: the
  /// field's node sits under an `EditableText`, a button's does not.
  static bool _holdsTextField(FocusNode node) {
    final context = node.context;
    if (context is! Element) return false;
    return context.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  /// A code a phone's camera read (see `app_camera_scan.dart`), written into the
  /// field and committed exactly as a reader's burst is: same cleaning already
  /// applied by the button, same [onChanged] so a caller's submit gate sees it,
  /// same [onScanned].
  void _takeScanned(String code) {
    if (!widget.enabled || code.isEmpty) return;
    widget.controller.value = TextEditingValue(
      text: code,
      selection: TextSelection.collapsed(offset: code.length),
    );
    widget.onChanged?.call(code);
    widget.onScanned?.call(code);
  }

  /// Names the camera button in this field's own `Key` when it carries one, so
  /// two code fields in one dialog do not share a key.
  String get _scanName {
    final key = widget.fieldKey;
    return key is ValueKey<String> ? key.value : 'code';
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (node, event) {
        if (!widget.enabled) return KeyEventResult.ignored;
        if (widget.burst && (event is KeyDownEvent || event is KeyRepeatEvent) && _printable(event.character)) {
          final keyboard = HardwareKeyboard.instance;
          if (!keyboard.isControlPressed && !keyboard.isAltPressed && !keyboard.isMetaPressed) {
            _take(event.character!);
            // Handled so the engine stops the key before the hidden input: the
            // character is the buffer's now, not the text field's.
            return KeyEventResult.handled;
          }
        }
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final key = event.logicalKey;
        if (key != LogicalKeyboardKey.enter && key != LogicalKeyboardKey.numpadEnter) {
          return KeyEventResult.ignored;
        }
        _submit(context);
        // Handled so the reader's `Enter` stops here: it is the field's
        // terminator, not an activation of whatever control comes next.
        return KeyEventResult.handled;
      },
      child: TextField(
        key: widget.fieldKey,
        controller: widget.controller,
        enabled: widget.enabled,
        autofocus: widget.autofocus,
        focusNode: widget.focusNode,
        onChanged: widget.onChanged,
        onSubmitted: widget.enabled ? (_) => _submit(context) : null,
        textInputAction: TextInputAction.done,
        textCapitalization: widget.textCapitalization,
        decoration: InputDecoration(
          labelText: widget.label,
          helperText: widget.helperText,
          border: const OutlineInputBorder(),
          // The second reader, beside the first: a phone's camera. A field that
          // is not taking input has no business offering one.
          suffixIcon: widget.enabled && widget.showCameraButton ? AppCameraScanButton(name: _scanName, onScanned: _takeScanned) : null,
        ),
      ),
    );
  }
}
