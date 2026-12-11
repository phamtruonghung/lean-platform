/// A hardware reader's burst taken as raw keys on the scanner scan session.
///
/// The session's field is built with `AppScanField(burst: true)`: each printable
/// key is taken into a buffer and handled, the buffer is shown once per frame,
/// and the closing `Enter` commits the whole symbol once. These tests type a
/// 60-character half the way a reader does — key events with a `character`, not
/// `enterText` — and assert what reached the host and what a person sees. The
/// session's own rules (halves, dedupe, pause) are `output_scanner_session_test`'s.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/theme.dart';
import 'package:lean_platform/widgets/app_camera_scan.dart';
import 'package:lean_platform/widgets/app_scan_field.dart';
import 'package:lean_platform/widgets/scanner_tem_session.dart';
import 'package:lean_platform/widgets/tem_session.dart';

const _openKey = ValueKey<String>('open-session');

/// A fields half of exactly 60 characters: the head parses, the rest is filler
/// (the same payload `dev/scan-bench/burst.mjs` types).
String _fieldsHalf([String product = 'PLAS8NN010']) =>
    '*$product*0949-62995*100*PC*09*K1A2B3C4D5E6F7G8H9J0LMNPQR*';

const _identity = 'S15987259';

/// The host: records what it was handed, answers when [gate] (if any) completes.
class _Host {
  final List<List<String>> calls = [];
  Completer<TemSessionStep>? gate;

  Future<TemSessionStep> submit(List<String> codes, {required bool carton, String? cartonId}) {
    calls.add(codes);
    final held = gate;
    if (held != null) return held.future;
    return Future.value(const TemSessionStep.accepted(scannedBags: 0, expectedBags: 18, cartonId: 'c1'));
  }
}

Future<void> _open(WidgetTester tester, _Host host) async {
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          key: _openKey,
          onPressed: () => AppCameraScan.readSession(
            context,
            reader: TemReader.scanner,
            startsWithCarton: true,
            submit: host.submit,
          ),
          child: const Text('open'),
        ),
      ),
    ),
  ));
  await tester.tap(find.byKey(_openKey));
  await tester.pumpAndSettle();
}

/// One key as a reader sends it: down with its character, then up. The logical
/// key is the character's own code unit; the physical key is a fixed one, which
/// is all the focus tree's handler looks past.
Future<bool> _key(WidgetTester tester, String char) async {
  final logical = LogicalKeyboardKey(char.toLowerCase().codeUnitAt(0));
  final handled = await tester.sendKeyDownEvent(logical, physicalKey: PhysicalKeyboardKey.keyA, character: char);
  await tester.sendKeyUpEvent(logical, physicalKey: PhysicalKeyboardKey.keyA);
  return handled;
}

/// What a reader does with one symbol: every character, then `Enter`.
Future<void> _burst(WidgetTester tester, String code) async {
  for (final char in code.split('')) {
    await _key(tester, char);
  }
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
}

String _fieldText(WidgetTester tester) => tester
    .widget<EditableText>(find.descendant(
      of: find.byKey(ScannerTemSessionDialog.fieldKey),
      matching: find.byType(EditableText),
    ))
    .controller
    .text;

TextEditingController _controller(WidgetTester tester) => tester
    .widget<EditableText>(find.descendant(
      of: find.byKey(ScannerTemSessionDialog.fieldKey),
      matching: find.byType(EditableText),
    ))
    .controller;

void main() {
  test('the half the burst types is 60 characters', () {
    expect(_fieldsHalf(), hasLength(60));
  });

  testWidgets('a 60-character half typed as raw keys is one symbol, byte for byte', (tester) async {
    final host = _Host();
    await _open(tester, host);

    for (final char in _fieldsHalf().split('')) {
      await _key(tester, char);
    }
    // A person watches the code arrive: the buffer is in the field, written by
    // the next frame, before Enter.
    await tester.pump();
    expect(_fieldText(tester), _fieldsHalf());
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(host.calls, isEmpty);
    expect(_fieldText(tester), isEmpty);

    await _burst(tester, _identity);

    expect(host.calls, hasLength(1));
    expect(host.calls.single, [_fieldsHalf(), _identity]);
    expect(_fieldText(tester), isEmpty);
    await tester.pump(TemSession.pause);
  });

  testWidgets('Enter on an empty buffer and field commits nothing, and a second Enter does not double a symbol',
      (tester) async {
    final host = _Host();
    await _open(tester, host);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await _burst(tester, _fieldsHalf());
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(host.calls, isEmpty);

    await _burst(tester, _identity);
    expect(host.calls, hasLength(1));
    expect(host.calls.single, [_fieldsHalf(), _identity]);
    await tester.pump(TemSession.pause);
  });

  testWidgets('a burst typed while the session is busy is dropped and leaves nothing behind', (tester) async {
    final host = _Host()..gate = Completer<TemSessionStep>();
    await _open(tester, host);

    await _burst(tester, _fieldsHalf());
    await _burst(tester, _identity);
    expect(host.calls, hasLength(1));

    // Busy: the host has not answered. This whole tem is dropped.
    await _burst(tester, _fieldsHalf('PLAS8NN011'));
    await _burst(tester, 'S10000001');
    expect(host.calls, hasLength(1));
    expect(_fieldText(tester), isEmpty);

    host.gate!.complete(const TemSessionStep.accepted(scannedBags: 0, expectedBags: 18, cartonId: 'c1'));
    await tester.pump();
    await tester.pump(TemSession.pause);

    host.gate = null;
    await _burst(tester, _fieldsHalf('PLAS8NN012'));
    expect(_fieldText(tester), isEmpty);
    await _burst(tester, 'S10000002');

    expect(host.calls, hasLength(2));
    expect(host.calls.last, [_fieldsHalf('PLAS8NN012'), 'S10000002']);
    await tester.pump(TemSession.pause);
  });

  testWidgets('a burst typed during the pause after an answer is dropped, and the next one commits whole',
      (tester) async {
    final host = _Host();
    await _open(tester, host);

    await _burst(tester, _fieldsHalf());
    await _burst(tester, _identity);
    expect(host.calls, hasLength(1));

    // Paused: the answer was just given, so this whole tem is dropped.
    await _burst(tester, _fieldsHalf('PLAS8NN011'));
    await _burst(tester, 'S10000001');
    expect(host.calls, hasLength(1));
    expect(_fieldText(tester), isEmpty);

    await tester.pump(TemSession.pause);

    await _burst(tester, _fieldsHalf('PLAS8NN012'));
    await _burst(tester, 'S10000002');

    expect(host.calls, hasLength(2));
    expect(host.calls.last, [_fieldsHalf('PLAS8NN012'), 'S10000002']);
    await tester.pump(TemSession.pause);
  });

  testWidgets('an edit before the first flush wins over the keys taken before it', (tester) async {
    final host = _Host();
    await _open(tester, host);

    await _key(tester, 'A');
    await _key(tester, 'B');
    _controller(tester).text = _fieldsHalf().substring(0, 59);
    await _key(tester, _fieldsHalf()[59]);
    await tester.pump();
    expect(_fieldText(tester), _fieldsHalf());
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(_fieldText(tester), isEmpty);

    await _burst(tester, _identity);
    expect(host.calls.single, [_fieldsHalf(), _identity]);
    await tester.pump(TemSession.pause);
  });

  testWidgets('an edit after the first flush wins over the keys taken before it', (tester) async {
    final host = _Host();
    await _open(tester, host);

    await _key(tester, 'A');
    await _key(tester, 'B');
    await tester.pump();
    expect(_fieldText(tester), 'AB');
    _controller(tester).text = _fieldsHalf().substring(0, 59);
    await _key(tester, _fieldsHalf()[59]);
    await tester.pump();
    expect(_fieldText(tester), _fieldsHalf());
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    await _burst(tester, _identity);
    expect(host.calls.single, [_fieldsHalf(), _identity]);
    await tester.pump(TemSession.pause);
  });

  testWidgets('enterText still commits through the text field beside the burst', (tester) async {
    final host = _Host();
    await _open(tester, host);

    await tester.enterText(find.byKey(ScannerTemSessionDialog.fieldKey), _fieldsHalf());
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    await _burst(tester, _identity);

    expect(host.calls.single, [_fieldsHalf(), _identity]);
    await tester.pump(TemSession.pause);
  });

  // Stand Mode with Multiple Labels per Frame: one presentation delivers the
  // tem's two halves as two bursts back to back, each closed by its own Enter.
  testWidgets('Stand Mode: two halves 50 ms apart both reach the session as one pair', (tester) async {
    final host = _Host();
    await _open(tester, host);

    await _burst(tester, _fieldsHalf());
    await tester.pump(const Duration(milliseconds: 50));
    expect(host.calls, isEmpty);
    await _burst(tester, _identity);

    expect(host.calls, hasLength(1));
    expect(host.calls.single, [_fieldsHalf(), _identity]);
    expect(_fieldText(tester), isEmpty);
    await tester.pump(TemSession.pause);
    expect(host.calls, hasLength(1));
  });

  testWidgets('Stand Mode: the second burst typed right after the first Enter, with no frame between, is not lost',
      (tester) async {
    final host = _Host();
    await _open(tester, host);

    for (final char in _fieldsHalf().split('')) {
      await _key(tester, char);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    for (final char in _identity.split('')) {
      await _key(tester, char);
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(host.calls, hasLength(1));
    expect(host.calls.single, [_fieldsHalf(), _identity]);
    expect(_fieldText(tester), isEmpty);
    await tester.pump(TemSession.pause);
    expect(host.calls, hasLength(1));
  });

  testWidgets('a half read alone is held, and the other half read later completes the pair', (tester) async {
    final host = _Host();
    await _open(tester, host);

    await _burst(tester, _fieldsHalf());
    // Well inside TemCapture.holdWindow (45 s): a curved bag gave one half this pass.
    await tester.pump(const Duration(seconds: 1));
    expect(host.calls, isEmpty);
    await _burst(tester, _identity);

    expect(host.calls, hasLength(1));
    expect(host.calls.single, [_fieldsHalf(), _identity]);
    expect(_fieldText(tester), isEmpty);
    await tester.pump(TemSession.pause);
  });

  testWidgets('the identity half first, then the fields half 1 s later, is the same pair', (tester) async {
    final host = _Host();
    await _open(tester, host);

    await _burst(tester, _identity);
    // Inside TemCapture.holdWindow (45 s); TemCapture holds either half first.
    await tester.pump(const Duration(seconds: 1));
    expect(host.calls, isEmpty);
    await _burst(tester, _fieldsHalf());

    expect(host.calls, hasLength(1));
    expect(host.calls.single, unorderedEquals([_fieldsHalf(), _identity]));
    expect(_fieldText(tester), isEmpty);
    await tester.pump(TemSession.pause);
  });

  group('an AppScanField', () {
    Future<List<String?>> pumpField(WidgetTester tester, {required bool burst}) async {
      final seen = <String?>[];
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Focus(
            onKeyEvent: (node, event) {
              if (event is KeyDownEvent) seen.add(event.character);
              return KeyEventResult.ignored;
            },
            child: AppScanField(
              key: const ValueKey<String>('probe'),
              controller: TextEditingController(),
              label: 'Code',
              autofocus: true,
              showCameraButton: false,
              burst: burst,
            ),
          ),
        ),
      ));
      await tester.pump();
      return seen;
    }

    testWidgets('by default does not take a character key', (tester) async {
      final seen = await pumpField(tester, burst: false);
      await _key(tester, 'A');
      expect(seen, ['A']);
    });

    testWidgets('with burst takes it before any ancestor sees it', (tester) async {
      final seen = await pumpField(tester, burst: true);
      expect(await _key(tester, 'A'), isTrue);
      expect(seen, isEmpty);
    });
  });
}
