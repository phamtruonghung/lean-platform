/// `TemCapture`: the rule that turns what a camera reads into one whole tem.
///
/// The class has no camera and no widget, so these tests drive it with payload
/// strings and a clock they move by hand. What they pin is the pairing
/// guarantee of ADR-0070 (amended): one symbol at a time is enough, a held half
/// survives what the camera reads next, a tem is only ever the two halves, and a
/// half held for longer than the window is never paired with a later label.
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/platform/tem_capture.dart';

const _fields = '*PLAS8NN005TU120*095L-32824*1800*PC*09*';
const _otherFields = '*PLAS8NN005TU120*095L-99999*1800*PC*09*';
const _identity = '*CX-40 X 30 X26*15987259*';
const _printedSerial = 'S15987259';
const _quantity = 'Q1800';
const _lot = '7194-3475-3A';

/// A clock the test moves.
class _Clock {
  DateTime _now = DateTime.utc(2026, 12, 3, 8);
  DateTime call() => _now;
  void advance(Duration by) => _now = _now.add(by);
}

void main() {
  late _Clock clock;
  late TemCapture capture;

  setUp(() {
    clock = _Clock();
    capture = TemCapture(now: clock.call);
  });

  test('the fields symbol is held, and the identity symbol then completes the tem', () {
    expect(capture.step, TemCaptureStep.empty);

    expect(capture.add(_fields), TemCaptureResult.held);
    expect(capture.step, TemCaptureStep.holdingFields);
    expect(capture.heldFields?.productCode, 'PLAS8NN005TU120');
    expect(capture.heldFields?.batch, '095L-32824');
    expect(capture.heldFields?.quantity, '1800');
    expect(capture.tem, isNull);

    expect(capture.add(_identity), TemCaptureResult.completed);
    expect(capture.step, TemCaptureStep.complete);
    expect(capture.tem, <String>[_fields, _identity]);
  });

  test('the identity symbol first is held, and the fields symbol completes it in canonical order', () {
    expect(capture.add(_identity), TemCaptureResult.held);
    expect(capture.step, TemCaptureStep.holdingIdentity);
    expect(capture.heldIdentity?.id, '15987259');
    expect(capture.tem, isNull);

    expect(capture.add(_fields), TemCaptureResult.completed);
    expect(capture.tem, <String>[_fields, _identity]);
  });

  test('the printed serial holds as the identity, too', () {
    expect(capture.add(_printedSerial), TemCaptureResult.held);
    expect(capture.step, TemCaptureStep.holdingIdentity);
    expect(capture.add(_fields), TemCaptureResult.completed);
    expect(capture.tem, <String>[_fields, _printedSerial]);
  });

  test('both symbols in one frame complete in that frame', () {
    expect(capture.addFrame(<String>[_quantity, _identity, _fields]), TemCaptureResult.completed);
    expect(capture.tem, <String>[_fields, _identity]);
  });

  test('the same payload twice is one half, not two', () {
    expect(capture.add(_fields), TemCaptureResult.held);
    expect(capture.add(_fields), TemCaptureResult.ignored);
    expect(capture.step, TemCaptureStep.holdingFields);
    expect(capture.tem, isNull);

    expect(capture.add(_identity), TemCaptureResult.completed);
  });

  test('the label\'s quantity and lot fragments are ignored, and the held half survives them', () {
    expect(capture.add(_quantity), TemCaptureResult.ignored);
    expect(capture.add(_lot), TemCaptureResult.ignored);
    expect(capture.add('   '), TemCaptureResult.ignored);
    expect(capture.step, TemCaptureStep.empty);

    expect(capture.add(_fields), TemCaptureResult.held);
    expect(capture.add(_quantity), TemCaptureResult.ignored);
    expect(capture.add(_lot), TemCaptureResult.ignored);
    expect(capture.step, TemCaptureStep.holdingFields);
    expect(capture.heldFields?.raw, _fields);

    expect(capture.add(_identity), TemCaptureResult.completed);
    expect(capture.tem, <String>[_fields, _identity]);
  });

  test('a different symbol of the held kind replaces it: the latest read is the label under the camera', () {
    capture.add(_fields);
    expect(capture.add(_otherFields), TemCaptureResult.held);
    expect(capture.add(_identity), TemCaptureResult.completed);
    expect(capture.tem, <String>[_otherFields, _identity]);
  });

  test('reset clears the held half', () {
    capture.add(_fields);
    capture.reset();
    expect(capture.step, TemCaptureStep.empty);
    expect(capture.heldFields, isNull);
    expect(capture.heldIdentity, isNull);

    // The identity alone is now only a first half, not a tem.
    expect(capture.add(_identity), TemCaptureResult.held);
    expect(capture.tem, isNull);
  });

  test('reset after a whole tem starts the next label from nothing', () {
    capture.add(_fields);
    capture.add(_identity);
    capture.reset();
    expect(capture.step, TemCaptureStep.empty);
    expect(capture.tem, isNull);
    expect(capture.add(_fields), TemCaptureResult.held);
  });

  test('a held half expires exactly at the window and not before', () {
    expect(TemCapture.holdWindow, const Duration(seconds: 45));
    capture.add(_fields);

    clock.advance(TemCapture.holdWindow - const Duration(milliseconds: 1));
    // One millisecond short of the window: still held, and still pairs.
    expect(capture.add(_quantity), TemCaptureResult.ignored);
    expect(capture.step, TemCaptureStep.holdingFields);

    clock.advance(const Duration(milliseconds: 1));
    // Exactly the window: gone. The payload that finds it gone is not paired.
    expect(capture.add(_identity), TemCaptureResult.expired);
    expect(capture.step, TemCaptureStep.empty);
    expect(capture.heldFields, isNull);
    expect(capture.tem, isNull);

    // The restart is from step 1: the next symbol is a fresh first half.
    expect(capture.add(_identity), TemCaptureResult.held);
    expect(capture.add(_fields), TemCaptureResult.completed);
  });

  test('a frame that finds a stale half pairs nothing, even with both symbols in it', () {
    capture.add(_fields);
    clock.advance(TemCapture.holdWindow);
    expect(capture.addFrame(<String>[_identity]), TemCaptureResult.expired);
    expect(capture.tem, isNull);
  });

  test('expire drops a stale hold the caller\'s own timer found, and says whether there was one', () {
    expect(capture.expire(), isFalse);
    capture.add(_identity);
    expect(capture.expire(), isTrue);
    expect(capture.step, TemCaptureStep.empty);
    expect(capture.expire(), isFalse);
  });

  test('re-reading the held symbol does not extend its life', () {
    capture.add(_fields);
    clock.advance(const Duration(seconds: 30));
    expect(capture.add(_fields), TemCaptureResult.ignored);
    clock.advance(const Duration(seconds: 15));
    expect(capture.add(_fields), TemCaptureResult.expired);
  });

  test('an expiry names the half that was held: the fields, or the identity', () {
    expect(capture.lastExpired, isNull);

    capture.add(_fields);
    clock.advance(TemCapture.holdWindow);
    expect(capture.add(_identity), TemCaptureResult.expired);
    expect(capture.lastExpired, TemCaptureStep.holdingFields);

    // The next half taken is a new hold: the old expiry is no longer news.
    capture.add(_identity);
    expect(capture.lastExpired, isNull);
    clock.advance(TemCapture.holdWindow);
    expect(capture.add(_fields), TemCaptureResult.expired);
    expect(capture.lastExpired, TemCaptureStep.holdingIdentity);

    capture.reset();
    expect(capture.lastExpired, isNull);
  });

  test('expire() names the half it dropped, and an expire with nothing held leaves it unset', () {
    expect(capture.expire(), isFalse);
    expect(capture.lastExpired, isNull);

    capture.add(_identity);
    expect(capture.expire(), isTrue);
    expect(capture.lastExpired, TemCaptureStep.holdingIdentity);

    capture.add(_fields);
    expect(capture.lastExpired, isNull);
    expect(capture.expire(), isTrue);
    expect(capture.lastExpired, TemCaptureStep.holdingFields);
  });
}
