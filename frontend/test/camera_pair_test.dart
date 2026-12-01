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

import 'package:lean_platform/theme.dart';
import 'package:lean_platform/widgets/app_camera_scan.dart';
import 'package:lean_platform/widgets/app_dialog.dart';

const _fields = '*PLAS8NN005TU120*095L-32824*1800*PC*09*';
const _identity = '*CX-40 X 30 X26*15987259*';
const _printedSerial = 'S15987259';
const _quantity = 'Q1800';
const _lot = '7194-3475-3A';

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

  testWidgets('the fields symbol alone keeps the dialog open and says so', (tester) async {
    final frames = StreamController<List<String>>();
    addTearDown(frames.close);
    final answer = await _open(tester, frames.stream);

    frames.add(<String>[_fields]);
    await tester.pumpAndSettle();

    expect(find.byType(CameraPairScanDialog), findsOneWidget);
    expect(answer(), isNull);
    expect(find.byKey(CameraPairScanDialog.progressKey), findsOneWidget);
    expect(find.textContaining('One of the two codes'), findsOneWidget);
    expect(find.text(_fields), findsOneWidget);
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
}
