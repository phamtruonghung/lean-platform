/// The bag measurement list (issue #674, spec `docs/specs/carton-qc-check.md`
/// Q6), driven through the router against the faked wire: the filters it sends,
/// the CSV button's door, the cancelled row's mark, and the matrix Screen's way
/// in. No Bloc's state is read.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/platform/file_download.dart';
import 'package:lean_platform/platform/router.dart';
import 'package:lean_platform/production/carton_qc_measurements_screen.dart';
import 'package:lean_platform/production/carton_qc_screen.dart';

import 'harness.dart';

const _display = 'PRD_CARTON_QC_DISPLAY';

bool _isListRead(Uri uri) => uri.path == '/api/production/carton-qc/measurements';

Uri _lastRead(FakeWire wire, {bool csv = false}) => wire.productionReads
    .lastWhere((uri) => _isListRead(uri) && (uri.queryParameters['format'] == 'csv') == csv);

FakeWire _wire({List<Map<String, dynamic>> rows = const [], List<String> permissions = const [_display]}) {
  final wire = FakeWire(
    mePermissions: permissions,
    production: ProductionWire(
      cartonQcMatrix: cartonQcMatrixJson(date: '2026-06-08'),
    ),
  );
  wire.cartonQcMeasurementRows.addAll(rows);
  return wire;
}

Future<void> _open(WidgetTester tester, FakeWire wire, {String location = Routes.cartonQcMeasurements}) {
  tester.view.physicalSize = const Size(1200, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  return pumpApp(
    tester,
    gateway: FakeAuthGateway(accessToken: 'a-token'),
    client: wire.client,
    initialLocation: location,
  );
}

bool _enabled(WidgetTester tester, Key key) => tester.widget<ButtonStyleButton>(find.byKey(key)).onPressed != null;

List<(String, Uint8List, String)> _recordDownloads() {
  final saved = <(String, Uint8List, String)>[];
  final original = fileDownloader;
  fileDownloader = (filename, bytes, mimeType) async => saved.add((filename, bytes, mimeType));
  addTearDown(() => fileDownloader = original);
  return saved;
}

void main() {
  testWidgets('the list sends the filters as query parameters', (tester) async {
    final wire = _wire(rows: [cartonQcMeasurementRowJson('1')]);
    await _open(tester, wire);

    // Opened on the server's today, both ends.
    final first = _lastRead(wire);
    expect(first.queryParameters['from'], '2026-06-08');
    expect(first.queryParameters['to'], '2026-06-08');
    expect(first.queryParameters.containsKey('productCode'), isFalse);
    expect(find.byKey(CartonQcMeasurementsScreen.rowKey('1')), findsOneWidget);

    await tester.enterText(find.byKey(CartonQcMeasurementsScreen.productFieldKey), 'PE-01');
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(CartonQcMeasurementsScreen.batchFieldKey), 'L240601');
    await tester.pumpAndSettle();
    // The picker opens on the field's own month, June 2026.
    await tapIn(tester, find.byKey(CartonQcMeasurementsScreen.fromFieldKey));
    await tester.tap(find.text('1'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    final read = _lastRead(wire);
    expect(read.queryParameters['from'], '2026-06-01');
    expect(read.queryParameters['to'], '2026-06-08');
    expect(read.queryParameters['productCode'], 'PE-01');
    expect(read.queryParameters['batch'], 'L240601');
    expect(find.byKey(CartonQcMeasurementsScreen.rowKey('1')), findsOneWidget);
  });

  testWidgets('the CSV button is disabled when the list is empty', (tester) async {
    final empty = _wire();
    await _open(tester, empty);

    expect(find.byKey(CartonQcMeasurementsScreen.emptyKey), findsOneWidget);
    expect(_enabled(tester, CartonQcMeasurementsScreen.exportCsvKey), isFalse);

  });

  testWidgets('the CSV button is enabled when the list has rows', (tester) async {
    await _open(tester, _wire(rows: [cartonQcMeasurementRowJson('1')]));

    expect(find.byKey(CartonQcMeasurementsScreen.emptyKey), findsNothing);
    expect(_enabled(tester, CartonQcMeasurementsScreen.exportCsvKey), isTrue);
  });

  testWidgets('the CSV button saves the bytes the wire returned under the expected filename', (tester) async {
    final wire = _wire(rows: [cartonQcMeasurementRowJson('1')]);
    wire.cartonQcMeasurementsCsv = 'carton,bag,result\r\nC-0001,B-0001,pass\r\n';
    final saved = _recordDownloads();
    await _open(tester, wire);

    await tester.enterText(find.byKey(CartonQcMeasurementsScreen.batchFieldKey), 'L240601');
    await tester.pumpAndSettle();
    await tapIn(tester, find.byKey(CartonQcMeasurementsScreen.exportCsvKey));

    final csvRead = _lastRead(wire, csv: true);
    expect(csvRead.queryParameters['from'], '2026-06-08');
    expect(csvRead.queryParameters['batch'], 'L240601');
    expect(saved, hasLength(1));
    expect(saved.single.$1, 'bag-measurements-2026-06-08-2026-06-08.csv');
    expect(saved.single.$3, 'text/csv');
    expect(utf8.decode(saved.single.$2.sublist(3)), 'carton,bag,result\r\nC-0001,B-0001,pass\r\n');
    expect(find.byKey(CartonQcMeasurementsScreen.exportedKey), findsOneWidget);
  });

  testWidgets('a cancelled measurement is marked with its reason in the list', (tester) async {
    final wire = _wire(rows: [
      cartonQcMeasurementRowJson('1'),
      cartonQcMeasurementRowJson('2', status: 'cancelled', cancelReason: 'Wrong bag scanned', bagSerial: 'B-0002'),
    ]);
    await _open(tester, wire);

    expect(find.byKey(CartonQcMeasurementsScreen.rowKey('2')), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(CartonQcMeasurementsScreen.rowStatusKey('2')), matching: find.text('Cancelled')),
      findsOneWidget,
    );
    final mark = tester.widget<Text>(find.byKey(CartonQcMeasurementsScreen.rowCancelledKey('2')));
    expect(mark.data, contains('Wrong bag scanned'));
    expect(
      find.descendant(of: find.byKey(CartonQcMeasurementsScreen.rowStatusKey('1')), matching: find.text('Live')),
      findsOneWidget,
    );
    expect(find.byKey(CartonQcMeasurementsScreen.rowCancelledKey('1')), findsNothing);
  });

  testWidgets('the matrix Screen opens the measurement list', (tester) async {
    final wire = _wire(rows: [cartonQcMeasurementRowJson('1')]);
    await _open(tester, wire, location: Routes.cartonQc);

    await tapIn(tester, find.byKey(CartonQcMatrixScreen.measurementsKey));

    expect(find.byKey(CartonQcMeasurementsScreen.loadedKey), findsOneWidget);
  });

  testWidgets('the list is closed to an Account without PRD_CARTON_QC_DISPLAY', (tester) async {
    final wire = _wire(rows: [cartonQcMeasurementRowJson('1')], permissions: const ['PRD_OUTPUT_DISPLAY']);
    await _open(tester, wire);

    expect(find.byKey(CartonQcMeasurementsScreen.loadedKey), findsNothing);
    expect(wire.productionReads.where(_isListRead), isEmpty);
  });
}
