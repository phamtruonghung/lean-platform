/// The carton QC matrix (issue #673, spec `docs/specs/carton-qc-check.md`),
/// driven through the router against a faked wire, the same seam
/// `output_declaration_test.dart` uses: `pumpApp` with a `FakeWire`, act through
/// `WidgetTester`, assert on what renders and on what the Screen asked for. No
/// Bloc's state is read.
///
/// Covers the four tile colours and the ruler (Q1), a cancelled carton never
/// drawn, the 30-second re-read while the Screen is on top and only then (D4),
/// the day being the server's, the Destination's door (D1, D2) and the lookup by
/// one scan (Q2).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:lean_platform/platform/destinations.dart';
import 'package:lean_platform/platform/router.dart';
import 'package:lean_platform/production/carton_qc_detail_screen.dart';
import 'package:lean_platform/production/carton_qc_screen.dart';
import 'package:lean_platform/status_tone.dart';
import 'package:lean_platform/theme.dart';
import 'package:lean_platform/widgets/app_banner.dart';
import 'package:lean_platform/widgets/app_date_field.dart';

import 'harness.dart';

const _display = 'PRD_CARTON_QC_DISPLAY';
const _record = 'PRD_CARTON_QC_RECORD';

/// The matrix's own read, without the detail's (`…/cartons/:id`).
bool _isMatrixRead(Uri uri) => uri.path == '/api/production/carton-qc/cartons';

int _matrixReads(FakeWire wire) => wire.productionReads.where(_isMatrixRead).length;

FakeWire _wire({
  List<Map<String, dynamic>> carryOver = const [],
  List<Map<String, dynamic>>? shifts,
  List<String> permissions = const [_display, _record],
}) =>
    FakeWire(
      mePermissions: permissions,
      production: ProductionWire(
        cartonQcMatrix: cartonQcMatrixJson(
          carryOver: carryOver,
          shifts: shifts ?? [cartonQcShiftGroupJson([cartonQcTileJson('1')])],
        ),
        cartonQcDetails: {
          '1': cartonQcDetailJson('1'),
          '2': cartonQcDetailJson('2', status: 'complete', scannedBags: 18),
        },
      ),
    );

Future<void> _open(WidgetTester tester, FakeWire wire, {String location = Routes.cartonQc}) => pumpApp(
      tester,
      gateway: FakeAuthGateway(accessToken: 'a-token'),
      client: wire.client,
      initialLocation: location,
    );

/// A tile's own `Material`: its fill and its outline.
Material _tile(WidgetTester tester, String id) =>
    tester.widget<Material>(find.byKey(CartonQcMatrixScreen.tileKey(id)));

AppPalette _palette(WidgetTester tester, String id) =>
    AppColors.of(tester.element(find.byKey(CartonQcMatrixScreen.tileKey(id))));

BorderSide _outline(Material tile) => (tile.shape! as RoundedRectangleBorder).side;

void main() {
  // -------------------------------------------------------------------------
  // The tile (Q1).
  // -------------------------------------------------------------------------

  testWidgets('tile colour: open carton is red', (tester) async {
    await _open(tester, _wire());

    final palette = _palette(tester, '1');
    expect(_tile(tester, '1').color, palette.statusFill(StatusTone.danger));
    expect(find.byKey(CartonQcMatrixScreen.tileCheckKey('1')), findsNothing);
    expect(find.byKey(CartonQcMatrixScreen.tileCrossKey('1')), findsNothing);
    // The colour is never alone: the status is printed, with the bag progress.
    expect(find.descendant(of: find.byKey(CartonQcMatrixScreen.tileKey('1')), matching: find.text('Open')),
        findsOneWidget);
    expect(tester.widget<Text>(find.byKey(CartonQcMatrixScreen.tileBagsKey('1'))).data, '4/18 bags');
  });

  testWidgets('tile colour: complete is green', (tester) async {
    final wire = _wire(shifts: [
      cartonQcShiftGroupJson([cartonQcTileJson('2', status: 'complete', scannedBags: 18)]),
    ]);
    await _open(tester, wire);

    expect(_tile(tester, '2').color, _palette(tester, '2').statusFill(StatusTone.success));
    expect(find.byKey(CartonQcMatrixScreen.tileCheckKey('2')), findsNothing);
    expect(find.descendant(of: find.byKey(CartonQcMatrixScreen.tileKey('2')), matching: find.text('Complete')),
        findsOneWidget);
  });

  testWidgets('tile colour: live pass is blue with a check', (tester) async {
    final wire = _wire(shifts: [
      cartonQcShiftGroupJson([cartonQcTileJson('3', status: 'complete', scannedBags: 18, qc: 'pass')]),
    ]);
    await _open(tester, wire);

    expect(_tile(tester, '3').color, _palette(tester, '3').statusFill(StatusTone.info));
    expect(find.byKey(CartonQcMatrixScreen.tileCheckKey('3')), findsOneWidget);
    expect(tester.widget<Icon>(find.byKey(CartonQcMatrixScreen.tileCheckKey('3'))).icon, Icons.check_circle);
    expect(find.byKey(CartonQcMatrixScreen.tileCrossKey('3')), findsNothing);
  });

  testWidgets('tile colour: live fail is amber outline with a cross', (tester) async {
    final wire = _wire(shifts: [
      cartonQcShiftGroupJson([cartonQcTileJson('4', qc: 'fail')]),
    ]);
    await _open(tester, wire);

    final palette = _palette(tester, '4');
    final tile = _tile(tester, '4');
    // A warning-tint fill under a warning outline: neither is the red of a
    // carton that is merely not full.
    expect(tile.color, palette.statusFill(StatusTone.warning));
    expect(tile.color, isNot(palette.statusFill(StatusTone.danger)));
    expect(_outline(tile).color, palette.statusForeground(StatusTone.warning));
    expect(_outline(tile).color, isNot(palette.statusForeground(StatusTone.danger)));
    expect(tester.widget<Icon>(find.byKey(CartonQcMatrixScreen.tileCrossKey('4'))).icon, Icons.cancel);
    expect(_outline(tile).width, greaterThan(0));
    expect(find.byKey(CartonQcMatrixScreen.tileCrossKey('4')), findsOneWidget);
    expect(find.byKey(CartonQcMatrixScreen.tileCheckKey('4')), findsNothing);
  });

  testWidgets('tile shows a ruler when a live measurement exists', (tester) async {
    final wire = _wire(shifts: [
      cartonQcShiftGroupJson([
        cartonQcTileJson('5', hasMeasurement: true),
        cartonQcTileJson('6'),
      ]),
    ]);
    await _open(tester, wire);

    expect(find.byKey(CartonQcMatrixScreen.tileRulerKey('5')), findsOneWidget);
    expect(find.byKey(CartonQcMatrixScreen.tileRulerKey('6')), findsNothing);
  });

  testWidgets('a cancelled carton never renders', (tester) async {
    final wire = _wire(
      carryOver: [cartonQcTileJson('7', status: 'cancelled')],
      shifts: [
        cartonQcShiftGroupJson([
          cartonQcTileJson('1'),
          cartonQcTileJson('8', status: 'cancelled'),
        ]),
      ],
    );
    await _open(tester, wire);

    expect(find.byKey(CartonQcMatrixScreen.tileKey('1')), findsOneWidget);
    expect(find.byKey(CartonQcMatrixScreen.tileKey('7')), findsNothing);
    expect(find.byKey(CartonQcMatrixScreen.tileKey('8')), findsNothing);
    // With the cancelled one gone the carry-over has nothing to say.
    expect(find.byKey(CartonQcMatrixScreen.carryOverKey), findsNothing);
  });

  testWidgets('earlier days\' open cartons come first, then each shift', (tester) async {
    final wire = _wire(
      carryOver: [cartonQcTileJson('9', productionDate: '2026-06-07')],
      shifts: [
        cartonQcShiftGroupJson([cartonQcTileJson('1')]),
        cartonQcShiftGroupJson([cartonQcTileJson('2', shiftId: '2', shiftName: 'Ca chiều', shiftStart: '14:00')],
            id: '2', name: 'Ca chiều', startTime: '14:00'),
      ],
    );
    // Tall enough that the ListView builds all three groups.
    await tester.binding.setSurfaceSize(const Size(1000, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _open(tester, wire);

    expect(find.text('Still open from earlier days'), findsOneWidget);
    expect(find.text('Ca sáng · 06:00'), findsOneWidget);
    expect(find.text('Ca chiều · 14:00'), findsOneWidget);
    final carry = tester.getTopLeft(find.byKey(CartonQcMatrixScreen.tileKey('9'))).dy;
    final morning = tester.getTopLeft(find.byKey(CartonQcMatrixScreen.tileKey('1'))).dy;
    final afternoon = tester.getTopLeft(find.byKey(CartonQcMatrixScreen.tileKey('2'))).dy;
    expect(carry, lessThan(morning));
    expect(morning, lessThan(afternoon));
  });

  // -------------------------------------------------------------------------
  // The day is the server's.
  // -------------------------------------------------------------------------

  testWidgets('the first read sends no date and the field shows the server\'s day', (tester) async {
    final wire = _wire();
    await _open(tester, wire);

    final first = wire.productionReads.firstWhere(_isMatrixRead);
    expect(first.queryParameters.containsKey('date'), isFalse);
    final field = tester.widget<TextField>(find.byKey(AppDateField.fieldKey(CartonQcMatrixScreen.dateFieldName)));
    expect(field.controller!.text, '2026-06-08');
  });

  // -------------------------------------------------------------------------
  // The 30-second re-read (D4).
  // -------------------------------------------------------------------------

  testWidgets('the matrix re-reads every 30 seconds while visible', (tester) async {
    final wire = _wire();
    await _open(tester, wire);
    expect(_matrixReads(wire), 1);

    await tester.pump(const Duration(seconds: 29));
    expect(_matrixReads(wire), 1);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    expect(_matrixReads(wire), 2);

    // What the next read answers is what is drawn.
    wire.cartonQcMatrix = cartonQcMatrixJson(shifts: [
      cartonQcShiftGroupJson([cartonQcTileJson('1'), cartonQcTileJson('11', batch: 'NEW')]),
    ]);
    await tester.pump(const Duration(seconds: 30));
    await tester.pump();
    expect(_matrixReads(wire), 3);
    expect(find.byKey(CartonQcMatrixScreen.tileKey('11')), findsOneWidget);
  });

  testWidgets('the 30-second timer stops after the Screen is disposed', (tester) async {
    final wire = _wire();
    await _open(tester, wire);
    expect(_matrixReads(wire), 1);

    GoRouter.of(tester.element(find.byKey(CartonQcMatrixScreen.loadedKey))).go(Routes.settings);
    await tester.pumpAndSettle();
    expect(find.byKey(CartonQcMatrixScreen.loadedKey), findsNothing);
    final before = _matrixReads(wire);

    await tester.pump(const Duration(seconds: 60));
    await tester.pump();
    expect(_matrixReads(wire), before);
    expect(tester.takeException(), isNull);

    // And with the whole tree gone, a timer left behind would fail the test.
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 60));
    expect(_matrixReads(wire), before);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the timer waits while the detail covers the matrix, and reads again when it is back', (tester) async {
    final wire = _wire();
    await _open(tester, wire);
    expect(_matrixReads(wire), 1);

    await tapIn(tester, find.byKey(CartonQcMatrixScreen.tileKey('1')));
    expect(find.byKey(CartonQcDetailScreen.loadedKey), findsOneWidget);
    final covered = _matrixReads(wire);

    await tester.pump(const Duration(seconds: 90));
    await tester.pump();
    expect(_matrixReads(wire), covered);

    await tapIn(tester, find.byKey(CartonQcDetailScreen.backKey));
    expect(find.byKey(CartonQcMatrixScreen.loadedKey), findsOneWidget);
    expect(_matrixReads(wire), covered + 1);
  });

  // -------------------------------------------------------------------------
  // The tile opens the detail; the scan opens it too (Q2).
  // -------------------------------------------------------------------------

  testWidgets('tapping a tile opens that carton\'s detail', (tester) async {
    await _open(tester, _wire());

    await tapIn(tester, find.byKey(CartonQcMatrixScreen.tileKey('1')));

    expect(find.byKey(CartonQcDetailScreen.loadedKey), findsOneWidget);
    expect(find.descendant(of: find.byKey(CartonQcDetailScreen.productCodeKey), matching: find.text('PLAS8NN005TU120')),
        findsOneWidget);
    expect(find.descendant(of: find.byKey(CartonQcDetailScreen.bagsKey), matching: find.text('4/18')), findsOneWidget);
  });

  testWidgets('a scanned serial opens the carton it belongs to', (tester) async {
    final wire = _wire();
    wire.cartonQcLookups['S0001'] = cartonQcDetailJson('2', scannedBag: '77');
    wire.cartonQcDetails['2'] = cartonQcDetailJson('2');
    await _open(tester, wire);

    await tester.enterText(find.byKey(CartonQcMatrixScreen.scanFieldKey), 'S0001');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(find.byKey(CartonQcDetailScreen.loadedKey), findsOneWidget);
    expect(wire.productionReads.any((uri) => uri.path.endsWith('/carton-qc/lookup') && uri.queryParameters['serial'] == 'S0001'),
        isTrue);
    expect(wire.productionReads.any((uri) => uri.path.endsWith('/carton-qc/cartons/2')), isTrue);
  });

  testWidgets('a scanned serial that matches nothing shows a clear message', (tester) async {
    final wire = _wire();
    await _open(tester, wire);

    await tester.enterText(find.byKey(CartonQcMatrixScreen.scanFieldKey), 'S9999');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(find.byKey(CartonQcMatrixScreen.lookupRefusalKey), findsOneWidget);
    expect(find.text('No carton or bag has that serial.'), findsOneWidget);
    // Still on the matrix, with the tiles as they were.
    expect(find.byKey(CartonQcMatrixScreen.loadedKey), findsOneWidget);
    expect(find.byKey(CartonQcMatrixScreen.tileKey('1')), findsOneWidget);
  });

  testWidgets('a scanned serial of a cancelled carton says it was cancelled', (tester) async {
    final wire = _wire();
    wire.cartonQcCancelledSerials.add('S0002');
    await _open(tester, wire);

    await tester.enterText(find.byKey(CartonQcMatrixScreen.scanFieldKey), 'S0002');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();

    expect(find.text('That carton was cancelled, so it can no longer be checked.'), findsOneWidget);
    expect(find.byType(AppBanner), findsOneWidget);
  });

  // -------------------------------------------------------------------------
  // The Destination (D1, D2).
  // -------------------------------------------------------------------------

  testWidgets('the Destination appears in the Quality group for a holder of PRD_CARTON_QC_DISPLAY', (tester) async {
    final wire = _wire(permissions: const ['PPL_DIRECTORY_DISPLAY', _display]);
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

    expect(
      platformDestinations.any((d) => d.path == Routes.cartonQc && d.group == DestinationGroupNames.quality),
      isTrue,
    );
    final item = find.byKey(const ValueKey<String>('nav-item-Carton QC check'));
    expect(item, findsOneWidget);
    expect(find.text('QUALITY'), findsOneWidget);
    expect(tester.getTopLeft(find.text('QUALITY')).dy, lessThan(tester.getTopLeft(item).dy));
    // The Directory is People's, above Quality.
    expect(
      tester.getTopLeft(find.byKey(const ValueKey<String>('nav-item-Directory'))).dy,
      lessThan(tester.getTopLeft(find.text('QUALITY')).dy),
    );
  });

  testWidgets('the Destination does not appear without PRD_CARTON_QC_DISPLAY', (tester) async {
    final wire = _wire(permissions: const ['PPL_DIRECTORY_DISPLAY', _record]);
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

    expect(find.byKey(const ValueKey<String>('nav-item-Carton QC check')), findsNothing);
    expect(find.text('QUALITY'), findsNothing);
  });

  testWidgets('the address is locked without PRD_CARTON_QC_DISPLAY', (tester) async {
    await _open(tester, _wire(permissions: const ['PPL_DIRECTORY_DISPLAY']));

    expect(find.byKey(CartonQcMatrixScreen.loadedKey), findsNothing);
    expect(find.text('Not available to you'), findsOneWidget);
  });
}
