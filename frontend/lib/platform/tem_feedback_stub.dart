/// The tem's cues where there is no web runtime: the platform's own haptics.
///
/// `SystemSound.click` is silent on platforms that have no such sound (the
/// desktop builds and most Android phones with touch sounds off), so the buzz is
/// the cue that always lands; the click is a bonus where it exists.
library;

import 'package:flutter/services.dart';

import 'tem_feedback.dart';

bool get temFeedbackSupported => true;

TemFeedback openTemFeedback() => _NativeTemFeedback();

class _NativeTemFeedback implements TemFeedback {
  Future<void> _safely(Future<void> Function() cue) async {
    try {
      await cue();
    } on Object {
      // A cue never fails a scan.
    }
  }

  @override
  Future<void> symbolHeld() => _safely(() async {
        await SystemSound.play(SystemSoundType.click);
        await HapticFeedback.lightImpact();
      });

  @override
  Future<void> labelDone() => _safely(HapticFeedback.mediumImpact);

  @override
  Future<void> cartonDone() => _safely(HapticFeedback.heavyImpact);

  @override
  Future<void> refused() => _safely(HapticFeedback.vibrate);

  @override
  Future<void> strayCode() => _safely(HapticFeedback.selectionClick);

  @override
  Future<void> close() async {}
}
