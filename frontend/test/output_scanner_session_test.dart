/// The Output scan session read by a hardware scanner (a keyboard wedge): the
/// reader types one symbol and presses `Enter`, and the session is the same one
/// the camera drives — same phase, counter, pause, dedupe and `complete`.
///
/// The surface is opened the way the Output screen opens it,
/// `AppCameraScan.readSession(..., reader: TemReader.scanner)`, from a button in a
/// bare `MaterialApp`; the host's answer is a scripted `submit`. Everything
/// asserted is what a person sees (the sentence, whether the surface is up, where
/// focus is) and what reached the host.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/platform/camera_availability.dart';
import 'package:lean_platform/theme.dart';
import 'package:lean_platform/widgets/app_camera_scan.dart';
import 'package:lean_platform/widgets/scanner_tem_session.dart';
import 'package:lean_platform/widgets/tem_session.dart';

const _openKey = ValueKey<String>('open-session');

/// A carton's tem: the fields payload, then the identity payload.
const _cartonTem = ['*PLAS8NN005TU120*095L-32824*1800*PC*09*', '*CX-40 X 30 X26*15987259*'];

/// The host: records what it was handed and answers with [answer].
class _Host {
  final List<({List<String> codes, bool carton, String? cartonId})> calls = [];
  TemSessionStep answer = const TemSessionStep.accepted(scannedBags: 0, expectedBags: 18, cartonId: 'c1');

  Future<TemSessionStep> submit(List<String> codes, {required bool carton, String? cartonId}) async {
    calls.add((codes: codes, carton: carton, cartonId: cartonId));
    return answer;
  }
}

Future<void> _open(
  WidgetTester tester,
  _Host host, {
  TemReader reader = TemReader.scanner,
  bool startsWithCarton = true,
}) async {
  await tester.pumpWidget(MaterialApp(
    theme: buildAppTheme(),
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          key: _openKey,
          onPressed: () => AppCameraScan.readSession(
            context,
            reader: reader,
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

/// One symbol: what the reader types, then its closing `Enter`.
Future<void> _type(WidgetTester tester, String code) async {
  await tester.enterText(find.byKey(ScannerTemSessionDialog.fieldKey), code);
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
}

/// A whole tem, both symbols, and the pause after the answer.
Future<void> _readTem(WidgetTester tester, List<String> tem) async {
  await _type(tester, tem[0]);
  await _type(tester, tem[1]);
  await tester.pump(TemSession.pause);
}

bool _surfaceOpen() => find.byKey(TemSessionKeys.cancelKey).evaluate().isNotEmpty;

bool _fieldHasFocus(WidgetTester tester) => tester
    .widget<EditableText>(find.descendant(
      of: find.byKey(ScannerTemSessionDialog.fieldKey),
      matching: find.byType(EditableText),
    ))
    .focusNode
    .hasFocus;

String _fieldText(WidgetTester tester) => tester
    .widget<EditableText>(find.descendant(
      of: find.byKey(ScannerTemSessionDialog.fieldKey),
      matching: find.byType(EditableText),
    ))
    .controller
    .text;

class _Availability implements CameraAvailability {
  const _Availability({required this.isSecureContext, required this.hasCameraApi});

  @override
  final bool isSecureContext;
  @override
  final bool hasCameraApi;
}

void main() {
  testWidgets('a carton tem typed as two symbols is one submit, with the carton flag', (tester) async {
    final host = _Host();
    await _open(tester, host);

    expect(find.byKey(ScannerTemSessionDialog.fieldKey), findsOneWidget);
    await _type(tester, _cartonTem[0]);
    expect(host.calls, isEmpty);
    await _type(tester, _cartonTem[1]);

    expect(host.calls, hasLength(1));
    expect(host.calls.single.codes, _cartonTem);
    expect(host.calls.single.carton, isTrue);
    await tester.pump(TemSession.pause);
  });

  testWidgets('a refusal keeps the dialog open with its sentence, the field empty and focused',
      (tester) async {
    final host = _Host()..answer = const TemSessionStep.refused('This tem was refused for a test');
    await _open(tester, host);

    await _readTem(tester, _cartonTem);

    expect(_surfaceOpen(), isTrue);
    expect(find.text('This tem was refused for a test'), findsOneWidget);
    expect(_fieldText(tester), isEmpty);
    expect(_fieldHasFocus(tester), isTrue);
  });

  testWidgets('re-reading an accepted tem says "Already scanned" and posts nothing', (tester) async {
    final host = _Host();
    await _open(tester, host, startsWithCarton: false);

    await _readTem(tester, _cartonTem);
    expect(host.calls, hasLength(1));
    await _readTem(tester, _cartonTem);

    expect(host.calls, hasLength(1));
    expect(find.text('Already scanned'), findsOneWidget);
    expect(_surfaceOpen(), isTrue);
  });

  testWidgets('the carton being complete closes the dialog', (tester) async {
    final host = _Host()
      ..answer = const TemSessionStep.accepted(scannedBags: 18, expectedBags: 18, complete: true);
    await _open(tester, host);

    await _readTem(tester, _cartonTem);
    await tester.pumpAndSettle();

    expect(host.calls, hasLength(1));
    expect(_surfaceOpen(), isFalse);
    expect(find.byKey(ScannerTemSessionDialog.fieldKey), findsNothing);
  });

  testWidgets('a payload that is not one of the tem\'s halves posts nothing', (tester) async {
    final host = _Host();
    await _open(tester, host);

    await _type(tester, 'hello');
    await _type(tester, 'hello');

    expect(host.calls, isEmpty);
    expect(_surfaceOpen(), isTrue);
  });

  testWidgets('focus returns to the field after a commit, and a tap on the surface restores it when lost',
      (tester) async {
    final host = _Host();
    await _open(tester, host);
    expect(_fieldHasFocus(tester), isTrue);
    expect(find.byKey(ScannerTemSessionDialog.focusLostKey), findsNothing);

    await _type(tester, _cartonTem[0]);
    expect(_fieldHasFocus(tester), isTrue);
    expect(_fieldText(tester), isEmpty);

    FocusManager.instance.primaryFocus?.unfocus();
    await tester.pumpAndSettle();
    expect(_fieldHasFocus(tester), isFalse);
    expect(find.byKey(ScannerTemSessionDialog.focusLostKey), findsOneWidget);
    expect(find.text('The reader is not connected to this screen — tap here to scan again.'), findsOneWidget);

    // A corner of the surface, away from the field itself.
    await tester.tapAt(tester.getTopLeft(find.byKey(ScannerTemSessionDialog.surfaceKey)) + const Offset(8, 8));
    await tester.pumpAndSettle();
    expect(_fieldHasFocus(tester), isTrue);
    expect(find.byKey(ScannerTemSessionDialog.focusLostKey), findsNothing);
  });

  testWidgets('the camera reader still opens the camera session, not the scanner field', (tester) async {
    final host = _Host();
    await _open(tester, host, reader: TemReader.camera);

    expect(find.byKey(ScannerTemSessionDialog.fieldKey), findsNothing);
    expect(find.byKey(CameraTemSessionDialog.previewKey), findsOneWidget);
  });

  group('on a page that is not a secure context', () {
    setUp(() {
      cameraAvailability = const _Availability(isSecureContext: false, hasCameraApi: false);
    });
    tearDown(() => cameraAvailability = createCameraAvailability());

    testWidgets('the scanner session opens and posts', (tester) async {
      final host = _Host();
      await _open(tester, host);

      expect(find.byKey(CameraScanDialog.failureKey), findsNothing);
      await _readTem(tester, _cartonTem);
      expect(host.calls, hasLength(1));
    });

    testWidgets('the camera session still shows the insecure refusal', (tester) async {
      final host = _Host();
      await _open(tester, host, reader: TemReader.camera);

      expect(find.byKey(CameraScanDialog.failureKey), findsOneWidget);
      expect(find.byKey(ScannerTemSessionDialog.fieldKey), findsNothing);
    });
  });
}
