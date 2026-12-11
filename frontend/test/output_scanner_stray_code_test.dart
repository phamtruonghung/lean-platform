/// The hardware-reader Output session names a code the tem does not take: a decoy
/// or the half already held read again gets a sentence (what it was, what is still
/// needed) and one cue, then silence for [TemSession.strayWindow]. The camera
/// surface keeps ignoring such codes without a word.
///
/// The visible sentences are read off the scanner dialog opened the way the Output
/// screen opens it; the window is driven on a bare [TemSession] with an injected
/// clock, since `DateTime.now` is not moved by `tester.pump`.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/l10n/app_localizations.dart';
import 'package:lean_platform/platform/tem_capture.dart';
import 'package:lean_platform/theme.dart';
import 'package:lean_platform/widgets/app_camera_scan.dart';
import 'package:lean_platform/widgets/notice_text.dart';
import 'package:lean_platform/widgets/scanner_tem_session.dart';
import 'package:lean_platform/widgets/tem_session.dart';

import 'tem_feedback_recorder.dart';

const _openKey = ValueKey<String>('open-session');

const _fields = '*PLAS8NN005TU120*095L-32824*1800*PC*09*';
const _identity = '*CX-40 X 30 X26*15987259*';

const _notPart = 'This code is not part of the tem — ';
const _already = 'This code was already read — ';
const _needsIdentityCarton =
    'Carton tem: the bag symbol (small DataMatrix) is still needed.';
const _needsIdentityBag = 'Bag tem: the bag symbol (small DataMatrix) is still needed.';
const _needsFieldsBag = 'Bag tem: the fields symbol (large DataMatrix) is still needed.';
const _needsBothCarton =
    'Carton tem: the fields symbol (large DataMatrix) and the bag symbol (small DataMatrix) are still needed.';

class _Host {
  final List<List<String>> calls = [];

  Future<TemSessionStep> submit(List<String> codes, {required bool carton, String? cartonId}) async {
    calls.add(codes);
    return const TemSessionStep.accepted(scannedBags: 0, expectedBags: 18, cartonId: 'c1');
  }
}

Future<void> _open(
  WidgetTester tester,
  _Host host,
  RecordingFeedback feedback, {
  bool startsWithCarton = true,
}) async {
  AppCameraScan.feedbackFactory = () => feedback;
  addTearDown(() => AppCameraScan.feedbackFactory = null);
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          key: _openKey,
          onPressed: () => AppCameraScan.readSession(
            context,
            reader: TemReader.scanner,
            startsWithCarton: startsWithCarton,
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

Future<void> _type(WidgetTester tester, String code) async {
  await tester.enterText(find.byKey(ScannerTemSessionDialog.fieldKey), code);
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
}

String _strayText(WidgetTester tester) => tester.widget<NoticeText>(find.byKey(TemSessionKeys.stray)).message;

/// Every string under the key, the key's own widget included.
String _textUnder(WidgetTester tester, Key key) => tester
    .widgetList<Text>(find.descendant(of: find.byKey(key), matching: find.byType(Text), matchRoot: true))
    .map((t) => t.data ?? t.textSpan?.toPlainText() ?? '')
    .join(' | ');

String _bar(WidgetTester tester) => _textUnder(tester, TemSessionKeys.barKey);

/// A bare session on an injected clock.
class _Clock {
  DateTime now = DateTime(2026, 1, 1, 8);
  DateTime read() => now;
}

TemSession _session(
  RecordingFeedback feedback, {
  required bool nameStray,
  bool carton = true,
  _Clock? clock,
  bool autoDispose = false,
}) {
  final session = TemSession(
    submit: (codes, {required carton, cartonId}) async =>
        const TemSessionStep.accepted(scannedBags: 0, expectedBags: 18, cartonId: 'c1'),
    startsWithCarton: carton,
    alreadyScanned: () => 'Already scanned',
    onComplete: () {},
    onCancel: () {},
    feedback: feedback,
    nameStrayCodes: nameStray,
    now: clock?.read,
  );
  if (autoDispose) addTearDown(session.dispose);
  return session;
}

/// Unmounts the status and disposes the session inside the test body, so the
/// hold timer of a held half is cancelled before the binding checks for timers.
Future<void> _end(WidgetTester tester, TemSession session) async {
  await tester.pumpWidget(const SizedBox());
  session.dispose();
}

Future<void> _pumpStatus(WidgetTester tester, TemSession session, {Locale? locale, bool reader = true}) {
  return tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    locale: locale,
    localizationsDelegates: locale == null ? null : AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: TemSessionStatus(session: session, showGlareHint: false, readerWording: reader)),
  ));
}

void main() {
  group('the scanner dialog names a stray code', () {
    testWidgets('a decoy Q1800: the "not part of the tem" sentence, one cue, nothing posted', (tester) async {
      final host = _Host();
      final feedback = RecordingFeedback();
      await _open(tester, host, feedback);
      final before = _bar(tester);

      await _type(tester, 'Q1800');

      expect(_strayText(tester), '$_notPart$_needsBothCarton');
      expect(host.calls, isEmpty);
      expect(_bar(tester), before);
      expect(feedback.cues.where((c) => c == 'strayCode'), hasLength(1));
      expect(feedback.cues, ['strayCode']);
    });

    testWidgets('a decoy 7194-3475-3A: the same sentence, one cue, nothing posted', (tester) async {
      final host = _Host();
      final feedback = RecordingFeedback();
      await _open(tester, host, feedback);
      final before = _bar(tester);

      await _type(tester, '7194-3475-3A');

      expect(_strayText(tester), '$_notPart$_needsBothCarton');
      expect(host.calls, isEmpty);
      expect(_bar(tester), before);
      expect(feedback.cues, ['strayCode']);
    });

    testWidgets('the held half read again: the "already read" sentence naming the other half', (tester) async {
      final host = _Host();
      final feedback = RecordingFeedback();
      await _open(tester, host, feedback);

      await _type(tester, _fields);
      expect(find.byKey(TemSessionKeys.stray), findsNothing);
      expect(feedback.cues, ['symbolHeld']);
      final before = _bar(tester);

      await _type(tester, _fields);

      expect(_strayText(tester), '$_already$_needsIdentityCarton');
      expect(host.calls, isEmpty);
      expect(_bar(tester), before);
      expect(feedback.cues, ['symbolHeld', 'strayCode']);
    });

    testWidgets('a real half after a stray clears the stray sentence', (tester) async {
      final host = _Host();
      final feedback = RecordingFeedback();
      await _open(tester, host, feedback);

      await _type(tester, 'Q1800');
      expect(find.byKey(TemSessionKeys.stray), findsOneWidget);

      await _type(tester, _fields);

      expect(find.byKey(TemSessionKeys.stray), findsNothing);
      expect(find.textContaining('This code'), findsNothing);
      expect(feedback.cues, ['strayCode', 'symbolHeld']);
    });

    testWidgets('a completed tem after a stray clears it and posts once', (tester) async {
      final host = _Host();
      final feedback = RecordingFeedback();
      await _open(tester, host, feedback);

      await _type(tester, '7194-3475-3A');
      await _type(tester, _fields);
      await _type(tester, _identity);

      expect(host.calls, hasLength(1));
      expect(find.byKey(TemSessionKeys.stray), findsNothing);
      await tester.pump(TemSession.pause);
    });
  });

  group('the stray window, on an injected clock', () {
    test('one cue and one notify per burst outside the window; silent inside it', () {
      final feedback = RecordingFeedback();
      final clock = _Clock();
      final session = _session(feedback, nameStray: true, clock: clock);
      var notified = 0;
      session.addListener(() => notified++);

      session.collect(['Q1800']);
      expect(feedback.cues, ['strayCode']);
      expect(notified, 1);
      final sentence = session.message;
      expect(sentence, '$_notPart$_needsBothCarton');
      expect(session.messageIsStray, isTrue);
      expect(session.messageIsRefusal, isFalse);

      // Inside the window: another decoy and a repeat of it, fully silent.
      clock.now = clock.now.add(const Duration(milliseconds: 1500));
      session.collect(['7194-3475-3A']);
      session.collect(['Q1800']);
      expect(feedback.cues, ['strayCode']);
      expect(notified, 1);
      expect(session.message, sentence);

      // Past the window: cues again.
      clock.now = clock.now.add(const Duration(milliseconds: 600));
      session.collect(['7194-3475-3A']);
      expect(feedback.cues, ['strayCode', 'strayCode']);
      expect(notified, 2);
    });

    test('the window is counted from the last stray, and a repeat obeys it too', () {
      final feedback = RecordingFeedback();
      final clock = _Clock();
      final session = _session(feedback, nameStray: true, clock: clock);

      session.collect([_fields]);
      expect(feedback.cues, ['symbolHeld']);

      session.collect([_fields]);
      expect(feedback.cues, ['symbolHeld', 'strayCode']);
      expect(session.message, '$_already$_needsIdentityCarton');

      clock.now = clock.now.add(TemSession.strayWindow - const Duration(milliseconds: 1));
      session.collect([_fields]);
      expect(feedback.cues, ['symbolHeld', 'strayCode']);

      clock.now = clock.now.add(const Duration(milliseconds: 1));
      session.collect([_fields]);
      expect(feedback.cues, ['symbolHeld', 'strayCode', 'strayCode']);
    });

    test('a held half clears the stray message', () {
      final feedback = RecordingFeedback();
      final session = _session(feedback, nameStray: true, clock: _Clock());

      session.collect(['Q1800']);
      expect(session.messageIsStray, isTrue);
      session.collect([_identity]);

      expect(session.message, isNull);
      expect(session.messageIsStray, isFalse);
    });

    testWidgets('a hold that expires clears the stray sentence and keeps the restart one', (tester) async {
      final clock = _Clock();
      final session = _session(RecordingFeedback(), nameStray: true, clock: clock);
      await _pumpStatus(tester, session);

      session.collect([_fields]);
      session.collect(['Q1800']);
      await tester.pump();
      expect(session.messageIsStray, isTrue);
      expect(find.byKey(TemSessionKeys.stray), findsOneWidget);

      clock.now = clock.now.add(TemCapture.holdWindow + const Duration(seconds: 1));
      await tester.pump(TemCapture.holdWindow + const Duration(seconds: 1));

      expect(session.message, isNull);
      expect(find.byKey(TemSessionKeys.stray), findsNothing);
      expect(
        find.text('Time ran out holding the fields symbol — scan this label again from the start.'),
        findsOneWidget,
      );
      await _end(tester, session);
    });
  });

  group('the sentence names the half still missing', () {
    testWidgets('carton phase, fields held: the carton tem needs the bag symbol', (tester) async {
      final session = _session(RecordingFeedback(), nameStray: true, clock: _Clock());
      await _pumpStatus(tester, session);
      session.collect([_fields]);
      await tester.pump();

      final progress = _textUnder(tester, TemSessionKeys.progressKey);
      expect(progress, contains(_needsIdentityCarton));
      expect(progress, isNot(contains('phone')));
      await _end(tester, session);
    });

    testWidgets('bag phase, fields held: the bag tem needs the bag symbol', (tester) async {
      final session = _session(RecordingFeedback(), nameStray: true, carton: false, clock: _Clock());
      await _pumpStatus(tester, session);
      session.collect([_fields]);
      await tester.pump();

      final progress = _textUnder(tester, TemSessionKeys.progressKey);
      expect(progress, contains(_needsIdentityBag));
      expect(progress, isNot(contains('phone')));
      await _end(tester, session);
    });

    testWidgets('bag phase, identity held: the bag tem needs the fields symbol', (tester) async {
      final session = _session(RecordingFeedback(), nameStray: true, carton: false, clock: _Clock());
      await _pumpStatus(tester, session);
      session.collect([_identity]);
      await tester.pump();

      final progress = _textUnder(tester, TemSessionKeys.progressKey);
      expect(progress, contains(_needsFieldsBag));
      expect(progress, isNot(contains('phone')));
      await _end(tester, session);
    });

    testWidgets('nothing held: both symbols, in both phases', (tester) async {
      final carton = _session(RecordingFeedback(), nameStray: true, clock: _Clock());
      await _pumpStatus(tester, carton);
      expect(_textUnder(tester, TemSessionKeys.progressKey), contains(_needsBothCarton));
      expect(_textUnder(tester, TemSessionKeys.progressKey), isNot(contains('phone')));

      final bag = _session(RecordingFeedback(), nameStray: true, carton: false, clock: _Clock());
      await _pumpStatus(tester, bag);
      expect(
        _textUnder(tester, TemSessionKeys.progressKey),
        contains('Bag tem: the fields symbol (large DataMatrix) and the bag symbol (small DataMatrix) are still needed.'),
      );
      await _end(tester, bag);
    });

    testWidgets('carton phase, identity held: the carton tem needs the fields symbol', (tester) async {
      final session = _session(RecordingFeedback(), nameStray: true, clock: _Clock());
      await _pumpStatus(tester, session);
      session.collect([_identity]);
      await tester.pump();

      expect(
        _textUnder(tester, TemSessionKeys.progressKey),
        contains('Carton tem: the fields symbol (large DataMatrix) is still needed.'),
      );
      await _end(tester, session);
    });

    testWidgets('in Vietnamese, the progress line and the stray sentence name the right symbol',
        (tester) async {
      final session = _session(RecordingFeedback(), nameStray: true, clock: _Clock());
      await _pumpStatus(tester, session, locale: const Locale('vi'));
      await tester.pumpAndSettle();
      session.collect([_fields]);
      await tester.pump();

      final progress = _textUnder(tester, TemSessionKeys.progressKey);
      expect(progress, contains('Tem thùng: còn thiếu mã bao (DataMatrix nhỏ).'));
      expect(progress, isNot(contains('xê máy')));
      expect(progress, isNot(contains('move the phone')));
      await _end(tester, session);
    });

    testWidgets('in Vietnamese, the scanner dialog sentence is the catalogue\'s', (tester) async {
      final l10n = await AppLocalizations.delegate.load(const Locale('vi'));
      final session = TemSession(
        submit: (codes, {required carton, cartonId}) async =>
            const TemSessionStep.accepted(scannedBags: 0, expectedBags: 18),
        startsWithCarton: false,
        alreadyScanned: () => 'Already scanned',
        onComplete: () {},
        onCancel: () {},
        nameStrayCodes: true,
        now: _Clock().read,
        strayCodeSentence: ({required repeat, required carton, required step}) =>
            temReaderStrayText(l10n, repeat: repeat, carton: carton, step: step),
      );
      await _pumpStatus(tester, session, locale: const Locale('vi'));
      await tester.pumpAndSettle();

      session.collect(['Q1800']);
      await tester.pump();
      expect(
        _strayText(tester),
        'Mã này không thuộc tem — Tem bao: còn thiếu mã hàng (DataMatrix lớn) và mã bao (DataMatrix nhỏ).',
      );

      session.collect([_identity]);
      await tester.pump();
      expect(find.byKey(TemSessionKeys.stray), findsNothing);
      await _end(tester, session);
    });
  });

  group('the camera surface is unchanged', () {
    testWidgets('a session without the flag ignores a decoy and a repeat in silence', (tester) async {
      final feedback = RecordingFeedback();
      final session = _session(feedback, nameStray: false, clock: _Clock());
      var notified = 0;
      await _pumpStatus(tester, session, reader: false);
      session.addListener(() => notified++);

      session.collect(['Q1800']);
      session.collect(['7194-3475-3A']);
      await tester.pump();

      expect(session.message, isNull);
      expect(session.messageIsStray, isFalse);
      expect(find.byKey(TemSessionKeys.stray), findsNothing);
      expect(find.byKey(TemSessionKeys.messageKey), findsNothing);
      expect(feedback.cues, isEmpty);
      expect(notified, 0);

      session.collect([_fields]);
      session.collect([_fields]);
      await tester.pump();
      expect(feedback.cues, ['symbolHeld']);
      expect(session.message, isNull);
      expect(find.byKey(TemSessionKeys.stray), findsNothing);
      expect(_textUnder(tester, TemSessionKeys.progressKey), contains('phone'));
      await _end(tester, session);
    });
  });
}
