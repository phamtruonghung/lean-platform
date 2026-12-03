/// `CameraPairScanDialog`: what one scan hands on, and what it refuses to.
///
/// The dialog has no camera in a widget test, so it takes its frames from a
/// stream (`CameraPairScanDialog.frames`) — the same payloads a camera reports,
/// one list per frame. What the test pins is the rule the dialog exists for: a
/// scan is finished when the tem's two halves are present, not when two codes
/// have been seen. The owner's tem also prints its quantity and its serial as
/// Code 128, so "two codes" is exactly the wrong condition — it hands the
/// declaration `[S15987259, Q1800]`, which is not a tem.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/platform/tem_capture.dart';
import 'package:lean_platform/theme.dart';
import 'package:lean_platform/widgets/app_camera_scan.dart';
import 'package:lean_platform/widgets/app_dialog.dart';

const _fields = '*PLAS8NN005TU120*095L-32824*1800*PC*09*';
const _identity = '*CX-40 X 30 X26*15987259*';
const _printedSerial = 'S15987259';
const _quantity = 'Q1800';
const _lot = '7194-3475-3A';

String _textOf(Key key) => (find.byKey(key).evaluate().single.widget as Text).data!;
String _progress() => _textOf(CameraPairScanDialog.progressKey);
String _held() => _textOf(CameraPairScanDialog.heldKey);

const _invokerKey = ValueKey<String>('test-open-pair-scan');

/// Mounts an app whose only button opens the dialog over [frames], and returns
/// the handle the dialog's answer lands in (`null` until it closes with one).
Future<List<String>? Function()> _open(WidgetTester tester, Stream<List<String>> frames) async {
  List<String>? answer;
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1000, 1100);
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light),
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Builder(
          builder: (context) => FilledButton(
            key: _invokerKey,
            onPressed: () async {
              answer = await showDialog<List<String>>(
                context: context,
                builder: (_) => CameraPairScanDialog(frames: frames),
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(_invokerKey));
  await tester.pumpAndSettle();
  return () => answer;
}

void main() {
  testWidgets('the label\'s own linear codes are not a tem, however many arrive', (tester) async {
    final frames = StreamController<List<String>>();
    addTearDown(frames.close);
    final answer = await _open(tester, frames.stream);

    frames.add(<String>[_quantity, _lot]);
    await tester.pumpAndSettle();

    // Two codes have been read and the dialog has not closed: neither is a
    // fields payload, so the tem is still half-read (or less).
    expect(find.byType(CameraPairScanDialog), findsOneWidget);
    expect(answer(), isNull);
  });

  testWidgets('before anything is read the dialog asks for step 1 of 2: the fields symbol', (tester) async {
    final frames = StreamController<List<String>>();
    addTearDown(frames.close);
    await _open(tester, frames.stream);

    expect(_progress(), 'STEP 1/2 — scan the fields symbol');
    expect(find.byKey(CameraPairScanDialog.heldKey), findsNothing);
  });

  testWidgets('the fields symbol alone keeps the dialog open at step 2 of 2 and shows the held mã and lô',
      (tester) async {
    final frames = StreamController<List<String>>();
    addTearDown(frames.close);
    final answer = await _open(tester, frames.stream);

    frames.add(<String>[_fields]);
    await tester.pumpAndSettle();

    expect(find.byType(CameraPairScanDialog), findsOneWidget);
    expect(answer(), isNull);
    expect(_progress(), startsWith('STEP 2/2 — move the phone to the bag symbol'));
    expect(find.byKey(CameraPairScanDialog.heldKey), findsOneWidget);
    expect(_held(), allOf(contains('PLAS8NN005TU120'), contains('095L-32824'), contains('1800')));
  });

  testWidgets('the identity symbol alone is held too, and step 2 of 2 asks for the fields symbol',
      (tester) async {
    final frames = StreamController<List<String>>();
    addTearDown(frames.close);
    final answer = await _open(tester, frames.stream);

    frames.add(<String>[_identity]);
    await tester.pumpAndSettle();

    expect(find.byType(CameraPairScanDialog), findsOneWidget);
    expect(answer(), isNull);
    expect(_progress(), startsWith('STEP 2/2 — move the phone to the fields symbol'));
    expect(_held(), contains('15987259'));
  });

  testWidgets('the identity first and the fields next hand back the same order: [fields, identity]',
      (tester) async {
    final frames = StreamController<List<String>>();
    addTearDown(frames.close);
    final answer = await _open(tester, frames.stream);

    frames.add(<String>[_identity]);
    await tester.pumpAndSettle();
    expect(answer(), isNull);
    // Unrelated payloads between the two reads change nothing.
    frames.add(<String>[_quantity, _lot]);
    await tester.pumpAndSettle();
    expect(answer(), isNull);

    frames.add(<String>[_fields]);
    await tester.pumpAndSettle();

    expect(find.byType(CameraPairScanDialog), findsNothing);
    expect(answer(), <String>[_fields, _identity]);
  });

  testWidgets('both symbols in one frame finish the scan in that frame', (tester) async {
    final frames = StreamController<List<String>>();
    addTearDown(frames.close);
    final answer = await _open(tester, frames.stream);

    frames.add(<String>[_identity, _fields]);
    await tester.pumpAndSettle();

    expect(find.byType(CameraPairScanDialog), findsNothing);
    expect(answer(), <String>[_fields, _identity]);
  });

  testWidgets('a held half expires at the window: the restart sentence, and the next symbol is a first half',
      (tester) async {
    final frames = StreamController<List<String>>();
    addTearDown(frames.close);
    final answer = await _open(tester, frames.stream);

    // `pump()`, not `pumpAndSettle`: the settle's own 100 ms would eat into the window.
    frames.add(<String>[_fields]);
    await tester.pump();
    await tester.pump(TemCapture.holdWindow - const Duration(milliseconds: 1));
    expect(find.byKey(CameraPairScanDialog.expiredKey), findsNothing);
    expect(_progress(), startsWith('STEP 2/2'));

    await tester.pump(const Duration(milliseconds: 1));
    expect(find.byKey(CameraPairScanDialog.expiredKey), findsOneWidget);
    expect(
      find.text('Time ran out holding the fields symbol — scan this label again from the start.'),
      findsOneWidget,
    );
    expect(_progress(), 'STEP 1/2 — scan the fields symbol');
    expect(find.byKey(CameraPairScanDialog.heldKey), findsNothing);

    // The stale fields half is gone: the identity cannot complete with it.
    frames.add(<String>[_identity]);
    await tester.pumpAndSettle();
    expect(answer(), isNull);
    expect(find.byType(CameraPairScanDialog), findsOneWidget);
    expect(find.byKey(CameraPairScanDialog.expiredKey), findsNothing);
  });

  testWidgets('an identity half that expires names the bag symbol, not the fields symbol', (tester) async {
    final frames = StreamController<List<String>>();
    addTearDown(frames.close);
    await _open(tester, frames.stream);

    frames.add(<String>[_identity]);
    await tester.pump();
    await tester.pump(TemCapture.holdWindow);

    expect(find.byKey(CameraPairScanDialog.expiredKey), findsOneWidget);
    expect(
      find.text('Time ran out holding the bag symbol — scan this label again from the start.'),
      findsOneWidget,
    );
    expect(
      find.text('Time ran out holding the fields symbol — scan this label again from the start.'),
      findsNothing,
    );
    expect(_progress(), 'STEP 1/2 — scan the fields symbol');
  });

  testWidgets('with no new read for 8 seconds the progress line gains the glare hint', (tester) async {
    final frames = StreamController<List<String>>();
    addTearDown(frames.close);
    await _open(tester, frames.stream);

    // The quiet period starts when the dialog opens (its opening animation has
    // already run a little of it), so the boundaries are read with a second's slack.
    await tester.pump(TemCapture.glareHintAfter - const Duration(seconds: 1));
    expect(find.byKey(CameraPairScanDialog.hintKey), findsNothing);

    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(CameraPairScanDialog.hintKey), findsOneWidget);
    expect(find.textContaining('tilt the phone 30–45°'), findsOneWidget);

    // A new read clears it, and it comes back after another quiet 8 seconds.
    frames.add(<String>[_fields]);
    await tester.pump();
    expect(find.byKey(CameraPairScanDialog.hintKey), findsNothing);
    await tester.pump(TemCapture.glareHintAfter - const Duration(milliseconds: 1));
    expect(find.byKey(CameraPairScanDialog.hintKey), findsNothing);
    await tester.pump(const Duration(milliseconds: 1));
    expect(find.byKey(CameraPairScanDialog.hintKey), findsOneWidget);
  });

  testWidgets('the two DataMatrix symbols finish the scan, and the quantity code is not handed on',
      (tester) async {
    final frames = StreamController<List<String>>();
    addTearDown(frames.close);
    final answer = await _open(tester, frames.stream);

    // The frame that reads the tem can also read the printed quantity code,
    // which is what the old "two distinct codes" rule popped on.
    frames.add(<String>[_quantity, _fields]);
    await tester.pumpAndSettle();
    expect(answer(), isNull);

    frames.add(<String>[_identity]);
    await tester.pumpAndSettle();

    expect(find.byType(CameraPairScanDialog), findsNothing);
    expect(answer(), <String>[_fields, _identity]);
  });

  testWidgets('the printed serial is an identity when the small symbol did not read', (tester) async {
    final frames = StreamController<List<String>>();
    addTearDown(frames.close);
    final answer = await _open(tester, frames.stream);

    frames.add(<String>[_fields, _quantity]);
    await tester.pumpAndSettle();
    expect(answer(), isNull);

    frames.add(<String>[_printedSerial]);
    await tester.pumpAndSettle();

    expect(find.byType(CameraPairScanDialog), findsNothing);
    expect(answer(), <String>[_fields, _printedSerial]);
  });

  testWidgets('a dialog with no camera of its own has no torch button — never one that does nothing',
      (tester) async {
    final frames = StreamController<List<String>>();
    addTearDown(frames.close);
    await _open(tester, frames.stream);

    expect(find.byKey(CameraPairScanDialog.torchKey), findsNothing);
  });

  testWidgets('Close hands back nothing at all', (tester) async {
    final frames = StreamController<List<String>>();
    addTearDown(frames.close);
    final answer = await _open(tester, frames.stream);

    frames.add(<String>[_fields]);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(AppDialog.actionKey(CameraPairScanDialog.closeId)));
    await tester.pumpAndSettle();

    expect(find.byType(CameraPairScanDialog), findsNothing);
    expect(answer(), isNull);
  });

  group('the mute button', () {
    Icon icon(WidgetTester tester) =>
        tester.widget<Icon>(find.descendant(of: find.byKey(CameraPairScanDialog.muteKey), matching: find.byType(Icon)));
    String? tooltip(WidgetTester tester) =>
        tester.widget<IconButton>(find.byKey(CameraPairScanDialog.muteKey)).tooltip;

    testWidgets('sits in the title row, says what it does, and flips its icon and words when tapped',
        (tester) async {
      final frames = StreamController<List<String>>();
      addTearDown(frames.close);
      await _open(tester, frames.stream);

      expect(find.byKey(CameraPairScanDialog.muteKey), findsOneWidget);
      expect(icon(tester).icon, Icons.volume_up);
      expect(tooltip(tester), 'Mute scan sounds');
      expect(find.bySemanticsLabel('Mute scan sounds'), findsOneWidget);

      await tester.tap(find.byKey(CameraPairScanDialog.muteKey));
      await tester.pump();

      expect(icon(tester).icon, Icons.volume_off);
      expect(tooltip(tester), 'Turn scan sounds on');
      expect(find.bySemanticsLabel('Turn scan sounds on'), findsOneWidget);

      await tester.tap(find.byKey(CameraPairScanDialog.muteKey));
      await tester.pump();
      expect(icon(tester).icon, Icons.volume_up);
    });

    testWidgets('a screen reader gets a button with a tap action, and performing it mutes', (tester) async {
      final handle = tester.ensureSemantics();
      final frames = StreamController<List<String>>();
      addTearDown(frames.close);
      await _open(tester, frames.stream);

      final node = tester.getSemantics(find.bySemanticsLabel('Mute scan sounds'));
      expect(node, isSemantics(isButton: true, hasTapAction: true, label: 'Mute scan sounds'));
      expect(icon(tester).icon, Icons.volume_up);

      tester.semantics.tap(find.semantics.byLabel('Mute scan sounds'));
      await tester.pump();

      expect(icon(tester).icon, Icons.volume_off);
      expect(find.bySemanticsLabel('Turn scan sounds on'), findsOneWidget);
      handle.dispose();
    });

    testWidgets('is a touch target of at least 48 px', (tester) async {
      final frames = StreamController<List<String>>();
      addTearDown(frames.close);
      await _open(tester, frames.stream);

      final size = tester.getSize(find.byKey(CameraPairScanDialog.muteKey));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    });

    testWidgets('a muted choice is not kept: the next dialog starts with sound on', (tester) async {
      final frames = StreamController<List<String>>.broadcast();
      addTearDown(frames.close);
      await _open(tester, frames.stream);
      await tester.tap(find.byKey(CameraPairScanDialog.muteKey));
      await tester.pump();
      expect(icon(tester).icon, Icons.volume_off);

      await tester.tap(find.byKey(AppDialog.actionKey(CameraPairScanDialog.closeId)));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(_invokerKey));
      await tester.pumpAndSettle();

      expect(icon(tester).icon, Icons.volume_up);
      expect(tooltip(tester), 'Mute scan sounds');
    });
  });
}
