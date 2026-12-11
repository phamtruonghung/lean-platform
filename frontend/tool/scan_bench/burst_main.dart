/// Bench-only web entry: mounts the REAL `ScannerTemSessionDialog` with a fake
/// submit and no backend, no login, so `dev/scan-bench` can type a DataMatrix
/// burst into it with CDP `Input.dispatchKeyEvent` and time every stage.
///
///     flutter build web -t tool/scan_bench/burst_main.dart --release
///     (dev/scan-bench/build-burst.sh does this in the pinned image)
///
/// It is never part of the shipped app: nothing under `lib/` imports it.
///
/// The page exposes `globalThis.__burst`, all timestamps `performance.now()` of
/// the page:
///
///  * `ready()`            true once the field's `EditableText` has primary focus
///  * `textEvents`         `{t, text}` — every change of the field's controller text
///                         (what "a char seen by the app" means); the commit's
///                         `clear()` shows up as `text: ''`
///  * `domKeydowns`        `{t, key}` — capture-phase `keydown` on window
///  * `domInputs`          `{t, value}` — capture-phase `input` on document
///  * `submits`            `{t, codes, carton}` — the fake submit being called
///  * `clear()`            empties the four arrays (not the session)
///  * `burstReset()`       pops and re-pushes the dialog: a fresh session
///  * `submitDelayMs`      number, default 0: latency of the fake backend
///
/// The fake submit accepts every tem and never completes the session, so the
/// dialog stays open and ready for the next tem. A tem already accepted in this
/// session is answered "already scanned" and not submitted, and an answer pauses
/// the session for `TemSession.pause` (800 ms): use a new serial per run, wait
/// out the pause, or call `burstReset()`.
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/material.dart';
import 'package:lean_platform/l10n/app_localizations.dart';
import 'package:lean_platform/widgets/scanner_tem_session.dart';
import 'package:lean_platform/widgets/tem_session.dart';
import 'package:web/web.dart' as web;

final GlobalKey<NavigatorState> _navigator = GlobalKey<NavigatorState>();

double _now() => web.window.performance.now();

JSObject _object(Map<String, JSAny?> fields) {
  final o = JSObject();
  fields.forEach((k, v) => o.setProperty(k.toJS, v));
  return o;
}

late final JSArray<JSAny?> _textEvents;
late final JSArray<JSAny?> _domKeydowns;
late final JSArray<JSAny?> _domInputs;
late final JSArray<JSAny?> _submits;
late final JSObject _burst;

void _push(JSArray<JSAny?> array, JSObject entry) {
  array.callMethod<JSAny?>('push'.toJS, entry);
}

void _empty(JSArray<JSAny?> array) {
  array.length = 0;
}

double _submitDelayMs() {
  final v = _burst.getProperty<JSAny?>('submitDelayMs'.toJS);
  return v.isA<JSNumber>() ? (v as JSNumber).toDartDouble : 0;
}

Future<TemSessionStep> _fakeSubmit(
  List<String> codes, {
  required bool carton,
  String? cartonId,
}) async {
  _push(
    _submits,
    _object({
      't': _now().toJS,
      'codes': [for (final c in codes) c.toJS].toJS,
      'carton': carton.toJS,
    }),
  );
  final delay = _submitDelayMs();
  if (delay > 0) await Future<void>.delayed(Duration(microseconds: (delay * 1000).round()));
  return const TemSessionStep.accepted(
    scannedBags: 1,
    expectedBags: 1000000,
    cartonLabel: 'BENCH',
    cartonId: 'bench-carton',
  );
}

Element? _find(Element root, bool Function(Element) test) {
  Element? found;
  void visit(Element e) {
    if (found != null) return;
    if (test(e)) {
      found = e;
      return;
    }
    e.visitChildren(visit);
  }

  visit(root);
  return found;
}

/// The `EditableText` under the dialog's field, or null while it is not mounted.
EditableTextState? _editable() {
  final root = WidgetsBinding.instance.rootElement;
  if (root == null) return null;
  final field = _find(root, (e) => e.widget.key == ScannerTemSessionDialog.fieldKey);
  if (field == null) return null;
  final editable = _find(field, (e) => e is StatefulElement && e.state is EditableTextState);
  return editable == null ? null : (editable as StatefulElement).state as EditableTextState;
}

TextEditingController? _attached;
String _lastText = '';

void _onText() {
  final c = _attached;
  if (c == null || c.text == _lastText) return;
  _lastText = c.text;
  _push(_textEvents, _object({'t': _now().toJS, 'text': c.text.toJS}));
}

/// Puts the listener on the live controller; called from `ready()` and after
/// every (re)mount, never from a timer.
EditableTextState? _sync() {
  final state = _editable();
  final controller = state?.widget.controller;
  if (!identical(controller, _attached)) {
    _attached?.removeListener(_onText);
    _attached = controller;
    _lastText = controller?.text ?? '';
    controller?.addListener(_onText);
  }
  return state;
}

bool _ready() {
  final state = _sync();
  return state != null && state.widget.focusNode.hasFocus;
}

void _showDialog() {
  final context = _navigator.currentContext;
  if (context == null) return;
  unawaited(
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      useSafeArea: false,
      builder: (_) => ScannerTemSessionDialog(startsWithCarton: true, submit: _fakeSubmit),
    ),
  );
}

void _reset() {
  final nav = _navigator.currentState;
  if (nav == null) return;
  nav.popUntil((route) => route.isFirst);
  // One frame for the old dialog to leave before the new one is pushed.
  WidgetsBinding.instance.addPostFrameCallback((_) {
    _showDialog();
    _syncAfterNextFrame();
  });
  WidgetsBinding.instance.scheduleFrame();
}

/// Re-attaches the listener once the freshly pushed dialog has been built. No
/// timer: `ready()` also re-attaches, so a poll from the harness is enough.
void _syncAfterNextFrame() {
  WidgetsBinding.instance.addPostFrameCallback((_) => _sync());
  WidgetsBinding.instance.scheduleFrame();
}

void _install() {
  _textEvents = JSArray<JSAny?>();
  _domKeydowns = JSArray<JSAny?>();
  _domInputs = JSArray<JSAny?>();
  _submits = JSArray<JSAny?>();
  _burst = _object({
    'textEvents': _textEvents,
    'domKeydowns': _domKeydowns,
    'domInputs': _domInputs,
    'submits': _submits,
    'submitDelayMs': 0.toJS,
    'ready': (() => _ready().toJS).toJS,
    'clear': (() {
      _empty(_textEvents);
      _empty(_domKeydowns);
      _empty(_domInputs);
      _empty(_submits);
    }).toJS,
    'burstReset': _reset.toJS,
  });
  web.window.setProperty('__burst'.toJS, _burst);

  web.window.addEventListener(
    'keydown',
    ((web.Event e) {
      _push(
        _domKeydowns,
        _object({'t': _now().toJS, 'key': (e as web.KeyboardEvent).key.toJS}),
      );
    }).toJS,
    true.toJS,
  );
  web.document.addEventListener(
    'input',
    ((web.Event e) {
      final target = e.target as JSObject?;
      final value = target?.getProperty<JSAny?>('value'.toJS);
      _push(_domInputs, _object({'t': _now().toJS, 'value': value}));
    }).toJS,
    true.toJS,
  );
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  _install();
  runApp(
    MaterialApp(
      navigatorKey: _navigator,
      debugShowCheckedModeBanner: false,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: const Scaffold(body: SizedBox.expand()),
    ),
  );
  WidgetsBinding.instance.addPostFrameCallback((_) {
    _showDialog();
    _syncAfterNextFrame();
  });
}
