/// The Output scan session (#648, slice 1), driven through the router against a
/// faked wire: one tap opens the camera, and the same surface reads the carton's
/// tem and then every bag's, until the carton is full or `Hủy quét`.
///
/// The camera is the session's `frames` stream (`AppCameraScan.sessionFrames`):
/// each frame is the payloads a camera read at once, so a "tem" is the two
/// DataMatrix payloads the owner's photographs decoded to. Everything asserted
/// is what a person sees (the counter, the sentence, the banner, whether the
/// surface is still up) and what reached the wire. `FakeWire` counts bags the
/// way the server does, so the counter under test is the server's.
///
/// Two goldens, `goldens/output_scan_session_800x1280.png` and
/// `goldens/output_scan_session_1280x800.png`, hold the surface over the Output
/// screen on the owner's tablet in both orientations; the layout tests beside
/// them say the same in rectangles at text scale 1.3 (see `GOLDENS.md`).
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/platform/tem_capture.dart';
import 'package:lean_platform/production/output_declaration_screen.dart';
import 'package:lean_platform/widgets/app_camera_scan.dart';

import 'harness.dart';
import 'tem_feedback_recorder.dart';

const _section = '30';
const _shift = '500';
const _outputsAddress = '/production/outputs';
const _bagsPath = '/api/production/sections/$_section/shift-instances/$_shift/outputs/bags';
const _cartonPath = '/api/production/sections/$_section/shift-instances/$_shift/outputs';

/// A carton's tem: the fields payload, then the identity payload.
const _cartonTem = ['*PLAS8NN005TU120*095L-32824*1800*PC*09*', '*CX-40 X 30 X26*15987259*'];

/// Bags' tems: the same fields at a bag's quantity, each with its own serial.
List<String> _bagTem(int serial) => ['*PLAS8NN005TU120*095L-32824*100*PC*09*', '*CX-40 X 30 X26*$serial*'];

FakeWire _wire({int openedExpectedBags = 18, bool withOpenCarton = true}) {
  final cartons = withOpenCarton ? [outputCartonJson('c1', scannedBags: 12)] : <Map<String, dynamic>>[];
  return FakeWire(
    sites: [siteJson('1', 'HCM', 'Ho Chi Minh')],
    selfEmployeeId: '7',
    people: PeopleWire(
      employees: [employeeJson('7', 'E007', 'Nguyen Van An')],
    ),
    production: ProductionWire(
      sectionDays: {
        _section: sectionDayJson(_section, shifts: [sectionShiftJson(_shift)]),
      },
      outputsMine: outputsMineJson(shift: outputShiftJson(_shift), cartons: cartons, canCancelCartons: true),
      outputDeclarations: {
        _shift: outputDeclarationJson(orgUnitId: _section, shiftInstanceId: _shift, cartons: cartons),
      },
    ),
  )..outputOpenedExpectedBags = openedExpectedBags;
}

Future<void> _pump(WidgetTester tester, FakeWire wire, {Size size = const Size(1200, 2400)}) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);
  await pumpApp(
    tester,
    gateway: FakeAuthGateway(accessToken: 'a-token'),
    client: wire.client,
    initialLocation: _outputsAddress,
  );
}

StreamController<List<String>> _camera() {
  final frames = StreamController<List<String>>.broadcast();
  AppCameraScan.sessionFrames = frames.stream;
  addTearDown(() {
    AppCameraScan.sessionFrames = null;
    frames.close();
  });
  return frames;
}

/// Routes the session's cues to a recorder for the test.
RecordingFeedback _recorder() {
  final feedback = RecordingFeedback();
  AppCameraScan.feedbackFactory = () => feedback;
  addTearDown(() => AppCameraScan.feedbackFactory = null);
  return feedback;
}

/// Opens the session from the page's own button.
Future<void> _open(WidgetTester tester, {required bool carton}) async {
  await tester.tap(
    find.byKey(carton ? OutputDeclarationScreen.scanCartonKey : OutputDeclarationScreen.scanBagKey),
  );
  await tester.pumpAndSettle();
}

/// One tem read: the frame, the request it causes, and the pause after the answer.
Future<void> _read(WidgetTester tester, StreamController<List<String>> frames, List<String> codes) async {
  frames.add(codes);
  await tester.pumpAndSettle();
  await tester.pump(CameraTemSessionDialog.pause);
}

List<(String, String, Map<String, dynamic>?)> _writesTo(FakeWire wire, String path) =>
    wire.productionWrites.where((write) => write.$2 == path).toList();

/// The counter on the session's bar (the page behind shows the same carton's
/// own progress, re-read from the record after every accepted tem).
Finder _counter(String text) =>
    find.descendant(of: find.byKey(CameraTemSessionDialog.barKey), matching: find.text(text));

String _progress() =>
    (find.byKey(CameraTemSessionDialog.progressKey).evaluate().single.widget as Text).data!;

bool _surfaceOpen() => find.byKey(CameraTemSessionDialog.cancelKey).evaluate().isNotEmpty;

void main() {
  setUpAll(loadAppFonts);

  testWidgets('a session with no camera of its own has no torch button', (tester) async {
    final wire = _wire(openedExpectedBags: 3);
    _camera();
    await _pump(tester, wire);
    await _open(tester, carton: true);

    expect(_surfaceOpen(), isTrue);
    expect(find.byKey(CameraTemSessionDialog.torchKey), findsNothing);
  });

  testWidgets('a carton tem and two bags are read in one session: one carton request, two bag requests '
      'into the carton the server opened', (tester) async {
    final wire = _wire(openedExpectedBags: 3);
    final camera = _camera();
    await _pump(tester, wire);
    await _open(tester, carton: true);

    // Before anything is accepted the bar says which tem it waits for.
    expect(find.byKey(CameraTemSessionDialog.phaseKey), findsOneWidget);
    expect(find.text('Scan carton label'), findsOneWidget);

    await _read(tester, camera, _cartonTem);
    await _read(tester, camera, _bagTem(15987101));
    await _read(tester, camera, _bagTem(15987102));

    expect(_writesTo(wire, _cartonPath), hasLength(1));
    final bags = _writesTo(wire, _bagsPath);
    expect(bags, hasLength(2));
    final opened = wire.outputDeclarations[_shift]!['cartons'].last['id'] as String;
    expect(opened, isNot('c1'));
    expect(bags[0].$3?['cartonId'], opened);
    expect(bags[1].$3?['cartonId'], opened);
    expect(bags[0].$3?['codes'], _bagTem(15987101));
    // Still open: the carton wants a third bag.
    expect(_surfaceOpen(), isTrue);
  });

  testWidgets('a 100-pcs tem on the carton door is warned inside the session and posts nothing', (tester) async {
    final wire = _wire();
    final camera = _camera();
    await _pump(tester, wire);
    await _open(tester, carton: true);

    await _read(tester, camera, _bagTem(15987301));

    expect(
      find.descendant(
        of: find.byKey(CameraTemSessionDialog.messageKey),
        matching: find.text('This is a bag tem (100 pcs). A carton must hold more than 100 pcs — scan the carton tem.'),
      ),
      findsOneWidget,
    );
    expect(_writesTo(wire, _cartonPath), isEmpty);
    expect(_writesTo(wire, _bagsPath), isEmpty);
    // The camera keeps running and the session still waits for a carton tem.
    expect(_surfaceOpen(), isTrue);
    expect(find.text('Scan carton label'), findsOneWidget);

    await _read(tester, camera, _cartonTem);
    expect(_writesTo(wire, _cartonPath), hasLength(1));
  });

  testWidgets('the counter is the server\'s: 0 / 18 once the carton is open, then one more per accepted bag',
      (tester) async {
    final wire = _wire();
    final camera = _camera();
    await _pump(tester, wire);
    await _open(tester, carton: true);

    await _read(tester, camera, _cartonTem);
    expect(_counter('0 / 18 bags'), findsOneWidget);
    expect(find.byKey(CameraTemSessionDialog.phaseKey), findsNothing);

    await _read(tester, camera, _bagTem(15987101));
    expect(_counter('1 / 18 bags'), findsOneWidget);
  });

  testWidgets('the carton filling closes the surface and the page names the carton on its banner',
      (tester) async {
    final wire = _wire(openedExpectedBags: 2);
    final camera = _camera();
    await _pump(tester, wire);
    await _open(tester, carton: true);

    await _read(tester, camera, _cartonTem);
    await _read(tester, camera, _bagTem(15987101));
    expect(_surfaceOpen(), isTrue);
    await _read(tester, camera, _bagTem(15987102));
    await tester.pumpAndSettle();

    expect(_surfaceOpen(), isFalse);
    expect(find.byKey(OutputDeclarationScreen.completedKey), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(OutputDeclarationScreen.completedKey),
        matching: find.textContaining('PLAS8NN005TU120 · 095L-32824'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('a refused bag leaves the surface open with the sentence, and the next frame is still read',
      (tester) async {
    final wire = _wire();
    final camera = _camera();
    await _pump(tester, wire);
    await _open(tester, carton: false);

    wire
      ..outputScanStatus = 409
      ..outputScanMessage = 'This bag tem was already scanned on 2026-05-05';
    await _read(tester, camera, _bagTem(15987101));
    expect(_surfaceOpen(), isTrue);
    expect(
      find.descendant(
        of: find.byKey(CameraTemSessionDialog.messageKey),
        matching: find.textContaining('already scanned on 2026-05-05'),
      ),
      findsOneWidget,
    );

    // The same tem, read again after the pause: a refusal is not remembered.
    wire.outputScanStatus = 201;
    await _read(tester, camera, _bagTem(15987101));
    expect(_writesTo(wire, _bagsPath), hasLength(2));
    expect(find.byKey(CameraTemSessionDialog.messageKey), findsNothing);
    expect(_counter('13 / 18 bags'), findsOneWidget);
  });

  testWidgets('frames inside the pause after an answer are ignored', (tester) async {
    final wire = _wire();
    final camera = _camera();
    await _pump(tester, wire);
    await _open(tester, carton: false);

    camera.add(_bagTem(15987101));
    await tester.pumpAndSettle();
    // Not yet 800 ms: the next tem is not read.
    camera.add(_bagTem(15987102));
    await tester.pumpAndSettle();
    expect(_writesTo(wire, _bagsPath), hasLength(1));

    await tester.pump(CameraTemSessionDialog.pause);
    camera.add(_bagTem(15987102));
    await tester.pumpAndSettle();
    expect(_writesTo(wire, _bagsPath), hasLength(2));
    await tester.pump(CameraTemSessionDialog.pause);
  });

  testWidgets('the same tem arriving twice in one session is posted once', (tester) async {
    final wire = _wire();
    final camera = _camera();
    await _pump(tester, wire);
    await _open(tester, carton: false);

    await _read(tester, camera, _bagTem(15987101));
    await _read(tester, camera, _bagTem(15987101));

    expect(_writesTo(wire, _bagsPath), hasLength(1));
    expect(find.text('Already scanned'), findsOneWidget);
    expect(_surfaceOpen(), isTrue);
  });

  testWidgets('Huy quet closes the surface, makes no request, and the accepted bags stay', (tester) async {
    final wire = _wire();
    final camera = _camera();
    await _pump(tester, wire);
    await _open(tester, carton: true);
    await _read(tester, camera, _cartonTem);
    final before = wire.productionWrites.length;

    await tester.tap(find.byKey(CameraTemSessionDialog.cancelKey));
    await tester.pumpAndSettle();

    expect(_surfaceOpen(), isFalse);
    expect(wire.productionWrites, hasLength(before));
    expect(find.byKey(OutputDeclarationScreen.completedKey), findsNothing);
    expect(find.byKey(OutputDeclarationScreen.loadedKey), findsOneWidget);
  });

  testWidgets('Quet tiep bao starts on bags: the first request names no carton, the next names the one '
      'the server chose', (tester) async {
    final wire = _wire();
    final camera = _camera();
    await _pump(tester, wire);
    await _open(tester, carton: false);

    expect(find.text('Scan bag label'), findsOneWidget);
    await _read(tester, camera, _bagTem(15987101));
    await _read(tester, camera, _bagTem(15987102));

    final bags = _writesTo(wire, _bagsPath);
    expect(_writesTo(wire, _cartonPath), isEmpty);
    expect(bags, hasLength(2));
    expect(bags[0].$3?.containsKey('cartonId'), isFalse);
    expect(bags[1].$3?['cartonId'], 'c1');
    expect(_counter('14 / 18 bags'), findsOneWidget);
  });

  testWidgets('the session asks for step 1 of 2, holds the first symbol, and is back at step 1 after the '
      'accepted bag', (tester) async {
    final wire = _wire();
    final camera = _camera();
    await _pump(tester, wire);
    await _open(tester, carton: false);
    expect(_progress(), 'STEP 1/2 — scan the fields symbol');

    // The small symbol alone: held, and the session asks for the other half.
    camera.add([_bagTem(15987101)[1]]);
    await tester.pumpAndSettle();
    expect(_progress(), startsWith('STEP 2/2 — move the phone to the fields symbol'));
    expect(_writesTo(wire, _bagsPath), isEmpty);

    // The big symbol arrives in a later frame: one tem, one request.
    await _read(tester, camera, [_bagTem(15987101)[0]]);
    expect(_writesTo(wire, _bagsPath), hasLength(1));
    expect(_writesTo(wire, _bagsPath).single.$3?['codes'], _bagTem(15987101));

    // After the accepted bag nothing is held and the next bag starts at step 1.
    expect(_progress(), 'STEP 1/2 — scan the fields symbol');
    expect(find.byKey(CameraTemSessionDialog.heldKey), findsNothing);
  });

  testWidgets('a held half of an accepted bag is not carried into the next bag', (tester) async {
    final wire = _wire();
    final camera = _camera();
    await _pump(tester, wire);
    await _open(tester, carton: false);

    await _read(tester, camera, _bagTem(15987101));
    // Only the next bag's fields symbol: held, not paired with anything.
    await _read(tester, camera, [_bagTem(15987102)[0]]);
    expect(_writesTo(wire, _bagsPath), hasLength(1));
    expect(_progress(), startsWith('STEP 2/2 — move the phone to the bag symbol'));
    expect(find.byKey(CameraTemSessionDialog.heldKey), findsOneWidget);
  });

  testWidgets('a held half that expires mid-session shows the restart sentence and posts nothing',
      (tester) async {
    final wire = _wire();
    final camera = _camera();
    await _pump(tester, wire);
    await _open(tester, carton: false);

    // `pump()`, not `pumpAndSettle`: the settle's own 100 ms would eat into the window.
    camera.add([_bagTem(15987101)[0]]);
    await tester.pump();
    await tester.pump(TemCapture.holdWindow - const Duration(milliseconds: 1));
    expect(find.byKey(CameraTemSessionDialog.expiredKey), findsNothing);

    await tester.pump(const Duration(milliseconds: 1));
    expect(find.byKey(CameraTemSessionDialog.expiredKey), findsOneWidget);
    expect(
      find.text('Time ran out holding the fields symbol — scan this label again from the start.'),
      findsOneWidget,
    );
    expect(_progress(), 'STEP 1/2 — scan the fields symbol');

    // The identity of the next bag cannot pair with the stale fields half.
    camera.add([_bagTem(15987102)[1]]);
    await tester.pumpAndSettle();
    expect(_writesTo(wire, _bagsPath), isEmpty);
    expect(_writesTo(wire, _cartonPath), isEmpty);
    expect(_surfaceOpen(), isTrue);
  });

  testWidgets('a carton of 20 bags never closes at 19 scans: the server\'s complete is the only end',
      (tester) async {
    final wire = _wire(openedExpectedBags: 20);
    final camera = _camera();
    await _pump(tester, wire);
    await _open(tester, carton: true);

    await _read(tester, camera, _cartonTem);
    for (var serial = 1; serial <= 19; serial++) {
      await _read(tester, camera, _bagTem(15987200 + serial));
    }
    expect(_counter('19 / 20 bags'), findsOneWidget);
    expect(_surfaceOpen(), isTrue);
    expect(_writesTo(wire, _bagsPath), hasLength(19));

    await _read(tester, camera, _bagTem(15987220));
    await tester.pumpAndSettle();
    expect(_surfaceOpen(), isFalse);
    expect(_writesTo(wire, _bagsPath), hasLength(20));
  });

  testWidgets('with no new read for 8 seconds the session\'s progress line gains the glare hint',
      (tester) async {
    final wire = _wire();
    final camera = _camera();
    await _pump(tester, wire);
    await _open(tester, carton: false);

    // The quiet period starts when the dialog opens: read with a second's slack.
    await tester.pump(TemCapture.glareHintAfter - const Duration(seconds: 1));
    expect(find.byKey(CameraTemSessionDialog.hintKey), findsNothing);
    await tester.pump(const Duration(seconds: 1));
    expect(find.byKey(CameraTemSessionDialog.hintKey), findsOneWidget);

    camera.add([_bagTem(15987101)[0]]);
    await tester.pumpAndSettle();
    expect(find.byKey(CameraTemSessionDialog.hintKey), findsNothing);
  });

  group('the cue a session gives', () {
    testWidgets('a carton tem then a bag: accepted tems are each a tem-done cue', (tester) async {
      final wire = _wire(openedExpectedBags: 3);
      final camera = _camera();
      final feedback = _recorder();
      await _pump(tester, wire);
      await _open(tester, carton: true);

      await _read(tester, camera, _cartonTem);
      await _read(tester, camera, _bagTem(15987101));

      expect(feedback.cues, ['labelDone', 'labelDone']);
    });

    testWidgets('the last bag closing the carton is the carton cue and not the tem cue', (tester) async {
      final wire = _wire(openedExpectedBags: 2);
      final camera = _camera();
      final feedback = _recorder();
      await _pump(tester, wire);
      await _open(tester, carton: true);

      await _read(tester, camera, _cartonTem);
      await _read(tester, camera, _bagTem(15987101));
      feedback.cues.clear();
      await _read(tester, camera, _bagTem(15987102));
      await tester.pumpAndSettle();

      expect(_surfaceOpen(), isFalse);
      expect(feedback.cues, ['cartonDone']);
      expect(feedback.closed, 1);
    });

    testWidgets('a server refusal is the refusal cue', (tester) async {
      final wire = _wire();
      final camera = _camera();
      final feedback = _recorder();
      await _pump(tester, wire);
      await _open(tester, carton: false);

      wire
        ..outputScanStatus = 409
        ..outputScanMessage = 'This bag tem was already scanned on 2026-05-05';
      await _read(tester, camera, _bagTem(15987101));

      expect(feedback.cues, ['refused']);
    });

    testWidgets('the host\'s own 100-pcs refusal on the carton door is the refusal cue', (tester) async {
      final wire = _wire();
      final camera = _camera();
      final feedback = _recorder();
      await _pump(tester, wire);
      await _open(tester, carton: true);

      await _read(tester, camera, _bagTem(15987301));

      expect(feedback.cues, ['refused']);
    });

    testWidgets('a half symbol is held with one beep, and its re-read is silent', (tester) async {
      final wire = _wire();
      final camera = _camera();
      final feedback = _recorder();
      await _pump(tester, wire);
      await _open(tester, carton: false);

      camera.add([_bagTem(15987101)[0]]);
      await tester.pumpAndSettle();
      camera.add([_bagTem(15987101)[0]]);
      await tester.pumpAndSettle();

      expect(feedback.cues, ['symbolHeld']);
    });

    testWidgets('the same bag still under the camera is silent: it says "Already scanned" and nothing else',
        (tester) async {
      final wire = _wire();
      final camera = _camera();
      final feedback = _recorder();
      await _pump(tester, wire);
      await _open(tester, carton: false);

      await _read(tester, camera, _bagTem(15987101));
      feedback.cues.clear();
      await _read(tester, camera, _bagTem(15987101));

      expect(find.text('Already scanned'), findsOneWidget);
      expect(feedback.cues, isEmpty);
    });

    testWidgets('a held half that runs out is the refusal cue, from the hold timer', (tester) async {
      final wire = _wire();
      final camera = _camera();
      final feedback = _recorder();
      await _pump(tester, wire);
      await _open(tester, carton: false);

      camera.add([_bagTem(15987101)[0]]);
      await tester.pump();
      await tester.pump(TemCapture.holdWindow);

      expect(feedback.cues, ['symbolHeld', 'refused']);
    });

    testWidgets('muted: no cue for a held symbol or a finished bag, and the step text is still shown',
        (tester) async {
      final wire = _wire();
      final camera = _camera();
      final feedback = _recorder();
      await _pump(tester, wire);
      await _open(tester, carton: false);

      expect(find.byKey(CameraTemSessionDialog.muteKey), findsOneWidget);
      expect(tester.getSize(find.byKey(CameraTemSessionDialog.muteKey)).shortestSide, greaterThanOrEqualTo(48));
      await tester.tap(find.byKey(CameraTemSessionDialog.muteKey));
      await tester.pump();

      camera.add([_bagTem(15987101)[0]]);
      await tester.pumpAndSettle();
      expect(_progress(), startsWith('STEP 2/2 — move the phone to the bag symbol'));
      await _read(tester, camera, [_bagTem(15987101)[1]]);
      expect(_counter('13 / 18 bags'), findsOneWidget);
      expect(_progress(), 'STEP 1/2 — scan the fields symbol');

      expect(feedback.cues, isEmpty);
    });

    testWidgets('a screen reader gets a mute button with a tap action, and performing it mutes',
        (tester) async {
      final handle = tester.ensureSemantics();
      final wire = _wire();
      _camera();
      _recorder();
      await _pump(tester, wire);
      await _open(tester, carton: false);

      Icon icon() => tester.widget<Icon>(
          find.descendant(of: find.byKey(CameraTemSessionDialog.muteKey), matching: find.byType(Icon)));

      final node = tester.getSemantics(find.bySemanticsLabel('Mute scan sounds'));
      expect(node, isSemantics(isButton: true, hasTapAction: true, label: 'Mute scan sounds'));
      expect(icon().icon, Icons.volume_up);

      tester.semantics.tap(find.semantics.byLabel('Mute scan sounds'));
      await tester.pump();

      expect(icon().icon, Icons.volume_off);
      expect(find.bySemanticsLabel('Turn scan sounds on'), findsOneWidget);
      handle.dispose();
    });
  });

  group('the surface at the owner\'s tablet', () {
    Future<void> sessionWithRefusal(WidgetTester tester, Size size, {double textScale = 1.0}) async {
      tester.platformDispatcher.textScaleFactorTestValue = textScale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final wire = _wire();
      final camera = _camera();
      await _pump(tester, wire, size: size);
      await _open(tester, carton: true);
      await _read(tester, camera, _cartonTem);
      wire
        ..outputScanStatus = 409
        ..outputScanMessage = 'This bag tem was already scanned on 2026-05-05';
      await _read(tester, camera, _bagTem(15987101));
    }

    for (final (name, size) in [
      ('800x1280', const Size(800, 1280)),
      ('1280x800', const Size(1280, 800)),
    ]) {
      testWidgets('$name: one accepted carton and a refusal sentence, as pixels', (tester) async {
        await sessionWithRefusal(tester, size);

        expect(_counter('0 / 18 bags'), findsOneWidget);
        expect(find.byKey(CameraTemSessionDialog.messageKey), findsOneWidget);
        await expectLater(
          find.byType(MaterialApp),
          matchesGoldenFile('goldens/output_scan_session_$name.png'),
        );
      });

      testWidgets('$name at text scale 1.3: nothing overflows and the bar never touches the preview',
          (tester) async {
        await sessionWithRefusal(tester, size, textScale: 1.3);

        expect(tester.takeException(), isNull);
        final bar = tester.getRect(find.byKey(CameraTemSessionDialog.barKey));
        final preview = tester.getRect(find.byKey(CameraTemSessionDialog.previewKey));
        expect(bar.overlaps(preview), isFalse);
        // The bar is on screen whole, and so is the way out.
        final screen = Offset.zero & size;
        expect(screen.expandToInclude(bar), screen);
        final cancel = tester.getRect(find.byKey(CameraTemSessionDialog.cancelKey));
        expect(cancel.overlaps(preview), isFalse);
        expect(bar.expandToInclude(cancel), bar);
      });
    }
  });
}
