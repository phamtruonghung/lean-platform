/// The cue a tem scan gives at each moment (ADR-0073, #667): one symbol held, one
/// tem read, a refusal or a hold that ran out. A recorder stands in for the
/// speaker and the buzz; what is asserted is the exact list of cues one scan
/// produced, because "one cue per moment" is the whole rule.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/platform/tem_capture.dart';
import 'package:lean_platform/theme.dart';
import 'package:lean_platform/widgets/app_camera_scan.dart';

import 'tem_feedback_recorder.dart';

const _fields = '*PLAS8NN005TU120*095L-32824*1800*PC*09*';
const _identity = '*CX-40 X 30 X26*15987259*';
const _quantity = 'Q1800';

Future<void> _open(WidgetTester tester, Stream<List<String>> frames, RecordingFeedback feedback) async {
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
            key: const ValueKey<String>('open'),
            onPressed: () => showDialog<List<String>>(
              context: context,
              builder: (_) => CameraPairScanDialog(frames: frames, feedback: feedback),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey<String>('open')));
  await tester.pumpAndSettle();
}

void main() {
  late StreamController<List<String>> frames;
  late RecordingFeedback feedback;

  setUp(() {
    frames = StreamController<List<String>>();
    feedback = RecordingFeedback();
  });
  tearDown(() => frames.close());

  testWidgets('fields then identity: one beep for the held symbol, then the tem is done', (tester) async {
    await _open(tester, frames.stream, feedback);
    frames.add(<String>[_fields]);
    await tester.pumpAndSettle();
    frames.add(<String>[_identity]);
    await tester.pumpAndSettle();

    expect(feedback.cues, ['symbolHeld', 'labelDone']);
  });

  testWidgets('identity then fields gives the same two cues', (tester) async {
    await _open(tester, frames.stream, feedback);
    frames.add(<String>[_identity]);
    await tester.pumpAndSettle();
    frames.add(<String>[_fields]);
    await tester.pumpAndSettle();

    expect(feedback.cues, ['symbolHeld', 'labelDone']);
  });

  testWidgets('both symbols in one frame: only the tem-done cue', (tester) async {
    await _open(tester, frames.stream, feedback);
    frames.add(<String>[_fields, _identity]);
    await tester.pumpAndSettle();

    expect(feedback.cues, ['labelDone']);
  });

  testWidgets('a half that goes stale: held, then refused when the window runs out', (tester) async {
    await _open(tester, frames.stream, feedback);
    frames.add(<String>[_fields]);
    await tester.pump();
    await tester.pump(TemCapture.holdWindow);

    expect(feedback.cues, ['symbolHeld', 'refused']);
  });

  testWidgets('an expired half is refused once, however long the dialog stays open', (tester) async {
    await _open(tester, frames.stream, feedback);
    frames.add(<String>[_fields]);
    await tester.pump();
    await tester.pump(TemCapture.holdWindow);
    await tester.pump(TemCapture.holdWindow);

    expect(feedback.cues, ['symbolHeld', 'refused']);
  });

  testWidgets('the label\'s own quantity code alone makes no sound', (tester) async {
    await _open(tester, frames.stream, feedback);
    frames.add(<String>[_quantity]);
    await tester.pumpAndSettle();

    expect(feedback.cues, isEmpty);
  });

  testWidgets('re-reading the held symbol makes no second sound', (tester) async {
    await _open(tester, frames.stream, feedback);
    frames.add(<String>[_fields]);
    await tester.pumpAndSettle();
    frames.add(<String>[_fields]);
    await tester.pumpAndSettle();

    expect(feedback.cues, ['symbolHeld']);
  });

  testWidgets('the dialog closes its feedback exactly once when it goes', (tester) async {
    await _open(tester, frames.stream, feedback);
    expect(feedback.closed, 0);

    frames.add(<String>[_fields, _identity]);
    await tester.pumpAndSettle();

    expect(find.byType(CameraPairScanDialog), findsNothing);
    expect(feedback.closed, 1);
  });

  testWidgets('muted: no cue at all, and the step text is still there', (tester) async {
    await _open(tester, frames.stream, feedback);
    await tester.tap(find.byKey(CameraPairScanDialog.muteKey));
    await tester.pump();

    frames.add(<String>[_fields]);
    await tester.pumpAndSettle();
    expect(find.byKey(CameraPairScanDialog.heldKey), findsOneWidget);
    frames.add(<String>[_identity]);
    await tester.pumpAndSettle();

    expect(feedback.cues, isEmpty);
  });
}
