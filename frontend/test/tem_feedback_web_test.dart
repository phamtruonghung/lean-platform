/// The real Web Audio cues, in a real browser: `flutter test --platform chrome`.
/// The VM run skips this file. It plays every cue through the real
/// [openTemFeedback], and counts the graph it built.
@TestOn('browser')
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/platform/tem_feedback.dart';
import 'package:lean_platform/platform/tem_feedback_web.dart' show TemFeedbackCounters;

void main() {
  setUp(TemFeedbackCounters.reset);

  test('every cue plays without throwing, and the context closes only after the last tone has ended', () async {
    expect(temFeedbackSupported, isTrue);
    final feedback = openTemFeedback();

    await feedback.symbolHeld();
    await feedback.labelDone();
    await feedback.cartonDone();
    await feedback.refused();
    await feedback.close();
    await feedback.close(); // idempotent

    // 1 + 2 + 3 + 1 tones; one context, still open: the last tone is sounding.
    expect(TemFeedbackCounters.tonesStarted, 7);
    expect(TemFeedbackCounters.contextsOpened, 1);
    expect(TemFeedbackCounters.contextsClosed, 0);

    // Nothing sounds after close.
    await feedback.refused();
    expect(TemFeedbackCounters.tonesStarted, 7);

    await Future<void>.delayed(const Duration(seconds: 2));
    expect(TemFeedbackCounters.contextsClosed, 1);
  });
}
