/// A fake [TemFeedback] for the widget tests: the speaker and the buzz replaced
/// by a list of the cues that would have played.
library;

import 'package:lean_platform/platform/tem_feedback.dart';

/// Appends each cue's name to [cues]; counts how often it was closed.
class RecordingFeedback implements TemFeedback {
  final List<String> cues = <String>[];
  int closed = 0;

  @override
  Future<void> symbolHeld() async => cues.add('symbolHeld');

  @override
  Future<void> labelDone() async => cues.add('labelDone');

  @override
  Future<void> cartonDone() async => cues.add('cartonDone');

  @override
  Future<void> refused() async => cues.add('refused');

  @override
  Future<void> strayCode() async => cues.add('strayCode');

  @override
  Future<void> close() async => closed++;
}
