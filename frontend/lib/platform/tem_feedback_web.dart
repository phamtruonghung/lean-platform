/// The tem's cues on the web: tones on a Web Audio context, and
/// `navigator.vibrate` where the browser has it.
///
/// Only compiled where `dart.library.js_interop` exists; `tem_feedback.dart`
/// chooses between this file and `tem_feedback_stub.dart`.
///
/// **Gesture.** A browser starts audio only from a user gesture, so
/// [openTemFeedback] builds the one `AudioContext` and `resume()`s it at once:
/// the callers invoke it inside the tap that opens the dialog, long before the
/// first frame is read. This is the only place in `lib/` that constructs an
/// `AudioContext`.
///
/// **A cue is never cut off.** The pair dialog pops (and disposes) on the very
/// frame it plays `labelDone`, and the session pops on `cartonDone`. [close]
/// therefore lets the last scheduled tone end before it closes the context.
///
/// **Vibration is Android's.** iOS Safari has no `navigator.vibrate`, so the
/// property is looked up before it is called.
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;

import 'tem_feedback.dart';

/// What the graph has done, so a browser test can count it.
@visibleForTesting
class TemFeedbackCounters {
  const TemFeedbackCounters._();

  /// Oscillators started.
  static int tonesStarted = 0;

  /// `AudioContext`s constructed.
  static int contextsOpened = 0;

  /// `AudioContext`s actually closed (after the deferral).
  static int contextsClosed = 0;

  static void reset() {
    tonesStarted = 0;
    contextsOpened = 0;
    contextsClosed = 0;
  }
}

/// A tone: its pitch and how long it holds before the release.
typedef _Tone = ({double hz, int ms});

const double _peakGain = 0.18;
const double _attack = 0.008;
const double _release = 0.040;

const List<_Tone> _heldTones = [(hz: 880, ms: 70)];
const List<_Tone> _labelTones = [(hz: 1046, ms: 70), (hz: 1318, ms: 70)];
const List<_Tone> _cartonTones = [(hz: 784, ms: 80), (hz: 988, ms: 80), (hz: 1318, ms: 80)];
const List<_Tone> _refusedTones = [(hz: 220, ms: 180)];
const List<_Tone> _strayTones = [(hz: 523, ms: 50), (hz: 523, ms: 50)];

bool get temFeedbackSupported => globalContext.has('AudioContext');

TemFeedback openTemFeedback() => _WebTemFeedback();

class _WebTemFeedback implements TemFeedback {
  _WebTemFeedback() {
    if (!temFeedbackSupported) return;
    try {
      final context = web.AudioContext();
      _context = context;
      TemFeedbackCounters.contextsOpened++;
      unawaited(context.resume().toDart.then<void>((_) {}, onError: (Object _) {}));
    } on Object {
      _context = null;
    }
  }

  web.AudioContext? _context;
  bool _closed = false;
  Timer? _closeTimer;

  /// When the last scheduled tone ends, on [_clock].
  int _soundingUntilMs = 0;
  final Stopwatch _clock = Stopwatch()..start();

  @override
  Future<void> symbolHeld() async {
    _play(_heldTones, gapMs: 0);
    _vibrate(35.toJS);
  }

  @override
  Future<void> labelDone() async {
    _play(_labelTones, gapMs: 40);
    _vibrate(_pattern(const [40, 60, 40]));
  }

  @override
  Future<void> cartonDone() async {
    _play(_cartonTones, gapMs: 60);
    _vibrate(_pattern(const [80, 60, 60, 80, 60, 160]));
  }

  @override
  Future<void> refused() async {
    _play(_refusedTones, gapMs: 0);
    _vibrate(120.toJS);
  }

  @override
  Future<void> strayCode() async {
    _play(_strayTones, gapMs: 70);
    _vibrate(_pattern(const [30, 50, 30]));
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    final remaining = _soundingUntilMs - _clock.elapsedMilliseconds;
    if (remaining <= 0) {
      _closeContext();
      return;
    }
    _closeTimer = Timer(Duration(milliseconds: remaining), _closeContext);
  }

  void _closeContext() {
    _closeTimer?.cancel();
    final context = _context;
    if (context == null) return;
    _context = null;
    try {
      TemFeedbackCounters.contextsClosed++;
      unawaited(context.close().toDart.then<void>((_) {}, onError: (Object _) {}));
    } on Object {
      // Closing is best effort.
    }
  }

  JSAny _pattern(List<int> pattern) => <JSAny>[for (final ms in pattern) ms.toJS].toJS;

  void _vibrate(JSAny pattern) {
    if (_closed) return;
    try {
      final navigator = web.window.navigator as JSObject;
      if (!navigator.has('vibrate')) return;
      navigator.callMethod('vibrate'.toJS, pattern);
    } on Object {
      // No buzz is not an error.
    }
  }

  void _play(List<_Tone> tones, {required int gapMs}) {
    final context = _context;
    if (_closed || context == null) return;
    try {
      // The context may still be `suspended` if the tap that opened it was not a
      // gesture the browser accepts; its clock then stands still and the tones
      // wait, which is silence, not an error.
      var at = context.currentTime + 0.005;
      var offsetMs = 5;
      for (final tone in tones) {
        _tone(context, tone, at);
        final spanSeconds = tone.ms / 1000 + _release;
        at += spanSeconds + gapMs / 1000;
        offsetMs += tone.ms + (_release * 1000).round() + gapMs;
      }
      final endsMs = _clock.elapsedMilliseconds + offsetMs + 20;
      if (endsMs > _soundingUntilMs) _soundingUntilMs = endsMs;
    } on Object {
      // A cue never fails a scan.
    }
  }

  void _tone(web.AudioContext context, _Tone tone, double at) {
    final oscillator = context.createOscillator();
    final gain = context.createGain();
    oscillator.frequency.value = tone.hz;
    final holdUntil = at + tone.ms / 1000;
    gain.gain
      ..setValueAtTime(0, at)
      ..linearRampToValueAtTime(_peakGain, at + _attack)
      ..setValueAtTime(_peakGain, holdUntil)
      ..linearRampToValueAtTime(0, holdUntil + _release);
    oscillator.connect(gain);
    gain.connect(context.destination);
    oscillator.start(at);
    oscillator.stop(holdUntil + _release + 0.01);
    TemFeedbackCounters.tonesStarted++;
  }
}
