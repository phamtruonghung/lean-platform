/// The output declaration's client (the "khai báo sản lượng" card), driven
/// through the router against a faked wire — the same seam
/// `shift_handover_test.dart` uses: `pumpApp` with a `FakeWire`, act through
/// `WidgetTester`, and assert on what renders and on what the Screen sent. No
/// Bloc's state is read.
///
/// Covers the card's own flow: a carton's tem opens a carton whose bag count
/// comes from the quantity printed on it, each bag's tem fills one bag, the
/// carton is complete when its printed count is reached, and the serial the
/// identity symbol carries is what stops a tem being counted twice. The camera
/// is faked at `AppCameraScan.pairReader`, so a "scan" is the two payloads the
/// owner's own tem photographs decoded to.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/production/output_declaration_screen.dart';
import 'package:lean_platform/production/section_board_screen.dart';
import 'package:lean_platform/widgets/app_camera_scan.dart';

import 'harness.dart';

const _section = '30';
const _shift = '500';
const _outputsAddress = '/production/sections/$_section/outputs/$_shift?date=2026-05-05';
const _boardAddress = '/production/sections/$_section/board?date=2026-05-05';

/// The two symbols one scan of the carton tem the owner photographed decodes
/// to: the fields payload, then the identity payload.
const _cartonTem = '*PLAS8NN005TU120*095L-32824*1800*PC*09*';
const _cartonId = '*CX-40 X 30 X26*15987259*';

/// One bag's tem: the same fields at a bag's quantity, and its own serial.
const _bagTem = '*PLAS8NN005TU120*095L-32824*100*PC*09*';
const _bagId = '*CX-40 X 30 X26*15987101*';

/// The declaration this test's wire answers: one carton two bags into its
/// eighteen, opened by a named Account, with the two bags in it.
FakeWire _wire({Map<String, dynamic>? declaration, int scanStatus = 201, String? refusal}) {
  final cartons = [
    outputCartonJson(
      'c1',
      scannedBags: 2,
      openedByDisplayName: 'Nguyễn Văn An',
      warehouseCode: '09',
      bags: [
        outputBagJson('b1', cartonId: 'c1', labelId: '15987001'),
        outputBagJson('b2', cartonId: 'c1', labelId: '15987002'),
      ],
    ),
  ];
  return FakeWire(
    sites: [siteJson('1', 'HCM', 'Ho Chi Minh')],
    sectionDays: {
      _section: sectionDayJson(_section, shifts: [sectionShiftJson(_shift)]),
    },
    outputDeclarations: {
      _shift: declaration ??
          outputDeclarationJson(orgUnitId: _section, shiftInstanceId: _shift, cartons: cartons),
    },
    outputScanStatus: scanStatus,
    outputScanMessage: refusal ?? 'This carton tem was already scanned on 2026-05-05',
  );
}

Future<void> _pump(WidgetTester tester, FakeWire wire, String location) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1200, 2400);
  addTearDown(tester.view.reset);

  await pumpApp(
    tester,
    gateway: FakeAuthGateway(accessToken: 'a-token'),
    client: wire.client,
    initialLocation: location,
  );
}

/// Replaces the camera for one test with a stub that "reads" [codes] — the two
/// payloads one scan of one tem produced.
void _cameraReads(List<String> codes) {
  AppCameraScan.pairReader = (_) async => codes;
  addTearDown(() => AppCameraScan.pairReader = AppCameraScan.readPairWithCamera);
}

/// The Authorization header the fake wire holds for the signed-in Account's
/// production reads — the token is this test's own, so only the address is
/// interesting.
void main() {
  testWidgets('a shift\'s declaration renders its cartons, their progress and their bags', (tester) async {
    final wire = _wire();
    await _pump(tester, wire, _outputsAddress);
    // ignore: avoid_print
    // ignore: avoid_print

    expect(find.byKey(OutputDeclarationScreen.loadedKey), findsOneWidget);
    expect(find.textContaining('PLAS8NN005TU120'), findsWidgets);
    // The server's own count, rendered as sent: two bags of eighteen.
    expect(find.byKey(OutputDeclarationScreen.cartonProgressKey('c1')), findsOneWidget);
    expect(find.text('2 / 18 bags'), findsOneWidget);
    // The bags are named by their own serials, which is what the scan stored.
    expect(find.byKey(OutputDeclarationScreen.bagKey('b1')), findsOneWidget);
    expect(find.byKey(OutputDeclarationScreen.bagKey('b2')), findsOneWidget);
    expect(find.textContaining('15987001'), findsOneWidget);
    // Who opened it, and where the tem says it sits.
    expect(find.textContaining('Nguyễn Văn An'), findsOneWidget);
    expect(find.textContaining('warehouse 09'), findsOneWidget);
  });

  testWidgets('scanning a carton tem posts both symbols from the one scan', (tester) async {
    final wire = _wire();
    _cameraReads([_cartonTem, _cartonId]);
    await _pump(tester, wire, _outputsAddress);

    await tester.tap(find.byKey(OutputDeclarationScreen.scanCartonKey));
    await tester.pumpAndSettle();

    final write = wire.productionWrites.last;
    expect(write.$1, 'POST');
    expect(write.$2, '/api/production/sections/$_section/shift-instances/$_shift/outputs');
    expect(write.$3?['codes'], [_cartonTem, _cartonId]);
  });

  testWidgets('scanning a bag tem posts its two symbols to the bag route', (tester) async {
    final wire = _wire();
    _cameraReads([_bagTem, _bagId]);
    await _pump(tester, wire, _outputsAddress);

    await tester.tap(find.byKey(OutputDeclarationScreen.scanBagKey));
    await tester.pumpAndSettle();

    final write = wire.productionWrites.last;
    expect(write.$2, '/api/production/sections/$_section/shift-instances/$_shift/outputs/bags');
    expect(write.$3?['codes'], [_bagTem, _bagId]);
    // The Screen does not name a carton: the server matches the bag's mã and
    // lô to the oldest open carton, which is the floor's own rule.
    expect(write.$3?.containsKey('cartonId'), isFalse);
  });

  testWidgets('a refused scan shows the record\'s own sentence and keeps the declaration', (tester) async {
    final wire = _wire(
      scanStatus: 409,
      refusal: 'This bag tem was already scanned on 2026-05-05: PLAS8NN005TU120, batch 095L-32824',
    );
    _cameraReads([_bagTem, _bagId]);
    await _pump(tester, wire, _outputsAddress);

    await tester.tap(find.byKey(OutputDeclarationScreen.scanBagKey));
    await tester.pumpAndSettle();

    expect(find.byKey(OutputDeclarationScreen.refusalKey), findsOneWidget);
    expect(find.textContaining('already scanned on 2026-05-05'), findsOneWidget);
    // The box the person is holding is still the one on screen.
    expect(find.byKey(OutputDeclarationScreen.cartonKey('c1')), findsOneWidget);
  });

  testWidgets('a complete carton renders as complete, with its bag count reached', (tester) async {
    final wire = _wire(
      declaration: outputDeclarationJson(
        orgUnitId: _section,
        shiftInstanceId: _shift,
        cartons: [
          outputCartonJson(
            'c9',
            declaredQuantity: 200,
            expectedBags: 2,
            scannedBags: 2,
            status: 'complete',
            completedAt: '2026-05-05T03:40:00.000Z',
            bags: [
              outputBagJson('b9', cartonId: 'c9', labelId: '15988901'),
              outputBagJson('b10', cartonId: 'c9', labelId: '15988902'),
            ],
          ),
        ],
      ),
    );
    await _pump(tester, wire, _outputsAddress);

    expect(find.byKey(OutputDeclarationScreen.cartonStatusKey('c9')), findsOneWidget);
    expect(find.text('2 / 2 bags'), findsOneWidget);
    expect(find.text('Complete'), findsWidgets);
  });

  testWidgets('a shift with nothing declared says so, instead of drawing an empty list', (tester) async {
    final wire = _wire(
      declaration: outputDeclarationJson(orgUnitId: _section, shiftInstanceId: _shift),
    );
    await _pump(tester, wire, _outputsAddress);

    expect(find.byKey(OutputDeclarationScreen.emptyKey), findsOneWidget);
    expect(find.text('Nothing declared yet'), findsOneWidget);
  });

  testWidgets('the Section board offers the declaration for each shift, and it opens', (tester) async {
    final wire = _wire();
    await _pump(tester, wire, _boardAddress);

    final entry = find.byKey(SectionBoardScreen.outputDeclarationKey(_shift));
    expect(entry, findsOneWidget);

    await tester.tap(entry);
    await tester.pumpAndSettle();

    expect(find.byKey(OutputDeclarationScreen.loadedKey), findsOneWidget);
    expect(find.text('Output declaration'), findsWidgets);
  });
}
