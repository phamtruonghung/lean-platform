/// The Output screen's reader selector: which surface the two scan doors open —
/// the camera or a hardware scanner — chosen on the Screen, remembered across a
/// reload, and independent of whether the page is a secure context.
///
/// Driven the way `output_declaration_test.dart` drives the Screen: `pumpApp` with
/// a `FakeWire`, act through `WidgetTester`, assert on what renders and on what
/// the Screen sent. The camera is faked as the session's `frames` stream; the
/// scanner is the keyboard wedge's typed symbol plus `Enter`.
library;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lean_platform/platform/camera_availability.dart';
import 'package:lean_platform/production/output_declaration_screen.dart';
import 'package:lean_platform/production/output_reader_cubit.dart';
import 'package:lean_platform/widgets/app_camera_scan.dart';
import 'package:lean_platform/widgets/scanner_tem_session.dart';

import 'harness.dart';

const _section = '30';
const _shift = '500';
const _outputsAddress = '/production/outputs';

const _cartonTem = '*PLAS8NN005TU120*095L-32824*1800*PC*09*';
const _cartonId = '*CX-40 X 30 X26*15987259*';

class _Availability implements CameraAvailability {
  const _Availability({required this.isSecureContext, required this.hasCameraApi});

  @override
  final bool isSecureContext;
  @override
  final bool hasCameraApi;
}

FakeWire _wire() => FakeWire(
      sites: [siteJson('1', 'HCM', 'Ho Chi Minh')],
      selfEmployeeId: '7',
      people: PeopleWire(employees: [employeeJson('7', 'E007', 'Nguyễn Văn An')]),
      production: ProductionWire(
        sectionDays: {
          _section: sectionDayJson(_section, shifts: [sectionShiftJson(_shift)]),
        },
        outputsMine: outputsMineJson(
          shift: outputShiftJson(_shift),
          cartons: [outputCartonJson('c1', scannedBags: 12)],
          totals: {'cartons': 3, 'bags': 41, 'pcs': 4100},
        ),
        outputDeclarations: {
          _shift: outputDeclarationJson(
            orgUnitId: _section,
            shiftInstanceId: _shift,
            cartons: [outputCartonJson('c1', scannedBags: 12)],
          ),
        },
      ),
    );

/// Pumps the Screen with [stored] as the reader the browser remembers.
Future<FakeWire> _pump(WidgetTester tester, {Object? stored}) async {
  SharedPreferences.setMockInitialValues(
    stored == null ? <String, Object>{} : {OutputReaderCubit.storageKey: stored},
  );
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1200, 2400);
  addTearDown(tester.view.reset);
  final wire = _wire();
  await pumpApp(
    tester,
    gateway: FakeAuthGateway(accessToken: 'a-token'),
    client: wire.client,
    initialLocation: _outputsAddress,
  );
  return wire;
}

/// Replaces the camera for one test with a stream nobody feeds.
void _fakeCamera() {
  final frames = Stream<List<String>>.empty();
  AppCameraScan.sessionFrames = frames;
}

Future<void> _chooseScanner(WidgetTester tester) async {
  await tester.tap(find.byKey(OutputDeclarationScreen.readerSelectorKey));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Scanner').last);
  await tester.pumpAndSettle();
}

Future<void> _openCartonDoor(WidgetTester tester) async {
  await tester.tap(find.byKey(OutputDeclarationScreen.scanCartonKey));
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, String code) async {
  await tester.enterText(find.byKey(ScannerTemSessionDialog.fieldKey), code);
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
}

Future<String?> _stored() async => (await SharedPreferences.getInstance()).getString(OutputReaderCubit.storageKey);

void main() {
  setUp(_fakeCamera);
  tearDown(() {
    AppCameraScan.sessionFrames = null;
    cameraAvailability = createCameraAvailability();
  });

  testWidgets('choosing the scanner opens the scanner session from the carton door', (tester) async {
    await _pump(tester);

    await _chooseScanner(tester);
    await _openCartonDoor(tester);

    expect(find.byType(ScannerTemSessionDialog), findsOneWidget);
    expect(find.byType(CameraTemSessionDialog), findsNothing);
  });

  testWidgets('a remembered scanner survives a fresh Screen, and choosing it stores it', (tester) async {
    await _pump(tester, stored: 'scanner');
    await _openCartonDoor(tester);
    expect(find.byType(ScannerTemSessionDialog), findsOneWidget);
  });

  testWidgets('choosing the scanner writes it to the store', (tester) async {
    await _pump(tester);

    await _chooseScanner(tester);

    expect(await _stored(), 'scanner');
  });

  testWidgets('with nothing stored the carton door opens the camera session', (tester) async {
    await _pump(tester);
    await _openCartonDoor(tester);

    expect(find.byType(CameraTemSessionDialog), findsOneWidget);
    expect(find.byType(ScannerTemSessionDialog), findsNothing);
  });

  testWidgets('a garbage stored value reads as the camera', (tester) async {
    await _pump(tester, stored: 'banana');
    await _openCartonDoor(tester);

    expect(find.byType(CameraTemSessionDialog), findsOneWidget);
    expect(find.byType(ScannerTemSessionDialog), findsNothing);
  });

  group('on a page that is not a secure context', () {
    setUp(() {
      cameraAvailability = const _Availability(isSecureContext: false, hasCameraApi: false);
    });

    testWidgets('the scanner session opens and a typed tem is posted', (tester) async {
      final wire = await _pump(tester, stored: 'scanner');

      await _openCartonDoor(tester);
      expect(find.byKey(CameraScanDialog.failureKey), findsNothing);
      await _type(tester, _cartonTem);
      await _type(tester, _cartonId);
      await tester.pump(const Duration(seconds: 5));

      final write = wire.productionWrites.last;
      expect(write.$1, 'POST');
      expect(write.$2, '/api/production/sections/$_section/shift-instances/$_shift/outputs');
      expect(write.$3?['codes'], [_cartonTem, _cartonId]);
    });

    testWidgets('the camera still shows the insecure refusal', (tester) async {
      await _pump(tester, stored: 'camera');
      // The faked frames would stand in for a camera the page cannot open.
      AppCameraScan.sessionFrames = null;

      await _openCartonDoor(tester);

      expect(find.byKey(CameraScanDialog.failureKey), findsOneWidget);
      expect(find.byType(ScannerTemSessionDialog), findsNothing);
    });
  });
}
