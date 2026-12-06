/// The bag measurement dialog (Đo bao, issue #674, spec
/// `docs/specs/carton-qc-check.md` Q4, Q5), driven through the carton detail
/// against a faked wire: the committed serial, the ten readings, the live stats,
/// what is refused client-side (and so never posted) and what the server refuses.
/// Assertions are on what renders and on the requests the fake recorded.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/platform/router.dart';
import 'package:lean_platform/production/carton_qc_detail_screen.dart';
import 'package:lean_platform/production/carton_qc_measurement_dialog.dart';

import 'harness.dart';

const _display = 'PRD_CARTON_QC_DISPLAY';
const _record = 'PRD_CARTON_QC_RECORD';

typedef _Dialog = CartonQcMeasurementDialog;

FakeWire _wire({
  List<String> permissions = const [_display, _record],
  String? scannedBag,
  String status = 'complete',
}) =>
    FakeWire(
      mePermissions: permissions,
      production: ProductionWire(
        cartonQcMatrix: cartonQcMatrixJson(
          shifts: [
            cartonQcShiftGroupJson([cartonQcTileJson('2', status: status, scannedBags: 18)]),
          ],
        ),
        cartonQcDetails: {
          '2': cartonQcDetailJson(
            '2',
            status: status,
            scannedBags: 18,
            bags: [
              cartonQcBagJson('10', serial: 'BAG-A'),
              cartonQcBagJson('11', serial: 'BAG-B'),
            ],
            scannedBag: scannedBag,
          ),
        },
      ),
    );

Future<void> _open(WidgetTester tester, FakeWire wire) {
  tester.view.physicalSize = const Size(1280, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  return pumpApp(
    tester,
    gateway: FakeAuthGateway(accessToken: 'a-token'),
    client: wire.client,
    initialLocation: Routes.cartonQcCarton('2'),
  );
}

Future<void> _openDialog(WidgetTester tester, FakeWire wire) async {
  await _open(tester, wire);
  await tapIn(tester, find.byKey(CartonQcDetailScreen.measureKey));
}

Future<void> _scan(WidgetTester tester, String serial) async {
  await tester.enterText(find.byKey(_Dialog.scanKey), serial);
  await tester.testTextInput.receiveAction(TextInputAction.done);
  await tester.pumpAndSettle();
}

Future<void> _type(WidgetTester tester, Key key, String text) async {
  await tester.enterText(find.byKey(key), text);
  await tester.pump();
}

/// Fills the 2 + 8 cells with [overlap] and [length], skipping a null.
Future<void> _fill(
  WidgetTester tester, {
  List<String?> overlap = const ['20.5', '21.5'],
  List<String?> length = const ['100', '101', '102', '103', '104', '105', '106', '107'],
}) async {
  for (var i = 0; i < overlap.length; i++) {
    final value = overlap[i];
    if (value != null) await _type(tester, _Dialog.overlapCellKey(i + 1), value);
  }
  for (var i = 0; i < length.length; i++) {
    final value = length[i];
    if (value != null) await _type(tester, _Dialog.lengthCellKey(i + 1), value);
  }
}

List<(String, String, Map<String, dynamic>?)> _posts(FakeWire wire) =>
    wire.productionWrites.where((write) => write.$2 == '/api/production/carton-qc/measurements').toList();

Future<void> _save(WidgetTester tester) => tapIn(tester, find.byKey(_Dialog.saveKey));

String _stats(WidgetTester tester, Key key) => tester.widget<Text>(find.byKey(key)).data!;

bool _cellEnabled(WidgetTester tester, Key key) => tester.widget<TextField>(find.byKey(key)).enabled ?? true;

String _message(WidgetTester tester) =>
    tester.widget<Text>(find.descendant(of: find.byKey(_Dialog.messageKey), matching: find.byType(Text)).first).data!;

void main() {
  testWidgets('Measure a bag is disabled with a named reason without PRD_CARTON_QC_RECORD', (tester) async {
    await _open(tester, _wire(permissions: const [_display]));

    expect(tester.widget<ButtonStyleButton>(find.byKey(CartonQcDetailScreen.measureKey)).onPressed, isNull);
    expect(
      tester.widget<Text>(find.byKey(CartonQcDetailScreen.measureReasonKey)).data,
      'You do not hold the permission to record a QC check.',
    );
  });

  testWidgets('inputs are disabled before a bag is committed', (tester) async {
    final wire = _wire();
    await _openDialog(tester, wire);

    expect(find.byKey(_Dialog.scanKey), findsOneWidget);
    for (var i = 1; i <= 2; i++) {
      expect(_cellEnabled(tester, _Dialog.overlapCellKey(i)), isFalse);
    }
    for (var i = 1; i <= 8; i++) {
      expect(_cellEnabled(tester, _Dialog.lengthCellKey(i)), isFalse);
    }

    // Typing a serial without committing it opens nothing.
    await _type(tester, _Dialog.scanKey, 'BAG-A');
    expect(_cellEnabled(tester, _Dialog.lengthCellKey(1)), isFalse);

    await _scan(tester, 'BAG-A');
    expect(find.byKey(_Dialog.bagKey), findsOneWidget);
    expect(_cellEnabled(tester, _Dialog.overlapCellKey(1)), isTrue);
    expect(_cellEnabled(tester, _Dialog.lengthCellKey(8)), isTrue);
    expect(_posts(wire), isEmpty);
  });

  testWidgets('the cells sit as one row of two and two rows of four, on a tablet', (tester) async {
    tester.view.physicalSize = const Size(1024, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final wire = _wire();
    await pumpApp(
      tester,
      gateway: FakeAuthGateway(accessToken: 'a-token'),
      client: wire.client,
      initialLocation: Routes.cartonQcCarton('2'),
    );
    await tapIn(tester, find.byKey(CartonQcDetailScreen.measureKey));

    double top(Key key) => tester.getTopLeft(find.byKey(key)).dy;
    expect(top(_Dialog.overlapCellKey(1)), top(_Dialog.overlapCellKey(2)));
    for (var i = 2; i <= 4; i++) {
      expect(top(_Dialog.lengthCellKey(i)), top(_Dialog.lengthCellKey(1)));
    }
    for (var i = 6; i <= 8; i++) {
      expect(top(_Dialog.lengthCellKey(i)), top(_Dialog.lengthCellKey(5)));
    }
    expect(top(_Dialog.lengthCellKey(5)), greaterThan(top(_Dialog.lengthCellKey(1))));
    final bounds = tester.getRect(find.byKey(_Dialog.lengthCellKey(4)));
    expect(bounds.right, lessThanOrEqualTo(1024));
    expect(find.text('Overlap 1'), findsOneWidget);
    expect(find.text('Length 8'), findsOneWidget);
  });

  testWidgets('the POST carries the committed scanned serial', (tester) async {
    final wire = _wire();
    await _openDialog(tester, wire);

    await _scan(tester, 'BAG-B');
    await _fill(tester);
    // Typing over the field afterwards withdraws the commitment: only Enter commits.
    await _type(tester, _Dialog.scanKey, 'BAG-B-typo');
    expect(find.byKey(_Dialog.bagKey), findsNothing);
    expect(_cellEnabled(tester, _Dialog.lengthCellKey(1)), isFalse);
    await _scan(tester, 'BAG-B');
    await _save(tester);

    final posts = _posts(wire);
    expect(posts, hasLength(1));
    expect(posts.single.$3!['serial'], 'BAG-B');
  });

  testWidgets('a bag the inspector arrived by scanning is already committed', (tester) async {
    final wire = _wire(scannedBag: '11');
    await _openDialog(tester, wire);

    expect(tester.widget<Text>(find.byKey(_Dialog.bagKey)).data, 'Bag BAG-B');
    expect(_cellEnabled(tester, _Dialog.overlapCellKey(1)), isTrue);
    await _fill(tester);
    await _save(tester);
    expect(_posts(wire).single.$3!['serial'], 'BAG-B');
  });

  testWidgets('a bag serial not in this carton is refused in the dialog', (tester) async {
    final wire = _wire();
    await _openDialog(tester, wire);

    await _scan(tester, 'BAG-ELSEWHERE');

    expect(_message(tester), "Bag BAG-ELSEWHERE is not one of this carton's bags.");
    expect(find.byKey(_Dialog.bagKey), findsNothing);
    expect(_cellEnabled(tester, _Dialog.lengthCellKey(1)), isFalse);
    expect(_posts(wire), isEmpty);
  });

  testWidgets('submitting with a blank cell is refused and the message names which cell', (tester) async {
    final wire = _wire();
    await _openDialog(tester, wire);
    await _scan(tester, 'BAG-A');
    await _fill(tester, overlap: const ['20.5', null], length: const ['100', '101', null, '103', '104', '105', '106', '107']);

    await _save(tester);

    expect(_message(tester), 'Overlap 2 is empty\nLength 3 is empty');
    expect(_posts(wire), isEmpty);
    expect(find.byKey(_Dialog.saveKey), findsOneWidget, reason: 'the dialog stays open');
  });

  testWidgets('a cell that is not a number above 0 with one decimal is refused by name', (tester) async {
    final wire = _wire();
    await _openDialog(tester, wire);
    await _scan(tester, 'BAG-A');
    await _fill(tester, length: const ['100', '101', '0', '103', '104.55', '105', '106', '107']);

    await _save(tester);

    expect(_message(tester), contains('Length 3 must be a number above 0'));
    expect(_message(tester), contains('Length 5 must be a number above 0'));
    expect(_posts(wire), isEmpty);
  });

  testWidgets('min, max and average update as values are typed', (tester) async {
    final wire = _wire();
    await _openDialog(tester, wire);
    await _scan(tester, 'BAG-A');

    expect(_stats(tester, _Dialog.overlapStatsKey), 'min — · max — · avg —');
    expect(_stats(tester, _Dialog.lengthStatsKey), 'min — · max — · avg —');

    await _type(tester, _Dialog.lengthCellKey(1), '100');
    expect(_stats(tester, _Dialog.lengthStatsKey), 'min 100.0 · max 100.0 · avg 100.0');
    await _type(tester, _Dialog.lengthCellKey(2), '101,5');
    expect(_stats(tester, _Dialog.lengthStatsKey), 'min 100.0 · max 101.5 · avg 100.8');
    await _type(tester, _Dialog.lengthCellKey(3), '99.9');
    expect(_stats(tester, _Dialog.lengthStatsKey), 'min 99.9 · max 101.5 · avg 100.5');
    // An invalid cell is left out of the figures.
    await _type(tester, _Dialog.lengthCellKey(4), '0');
    expect(_stats(tester, _Dialog.lengthStatsKey), 'min 99.9 · max 101.5 · avg 100.5');
    await _type(tester, _Dialog.overlapCellKey(1), '20');
    await _type(tester, _Dialog.overlapCellKey(2), '21.5');
    expect(_stats(tester, _Dialog.overlapStatsKey), 'min 20.0 · max 21.5 · avg 20.8');
    await _type(tester, _Dialog.lengthCellKey(1), '');
    expect(_stats(tester, _Dialog.lengthStatsKey), 'min 99.9 · max 101.5 · avg 100.7');
  });

  testWidgets('a fail result without a note is refused', (tester) async {
    final wire = _wire();
    await _openDialog(tester, wire);
    await _scan(tester, 'BAG-A');
    await _fill(tester);
    await tapIn(tester, find.descendant(of: find.byKey(_Dialog.resultKey), matching: find.text('Fail')));

    await _save(tester);

    expect(_message(tester), 'A Không đạt needs a note saying why.');
    expect(_posts(wire), isEmpty);
    await _type(tester, _Dialog.noteKey, '   ');
    await _save(tester);
    expect(_posts(wire), isEmpty);
  });

  testWidgets('a fail result with a note posts serial, overlapMm, lengthMm, result and note', (tester) async {
    final wire = _wire();
    await _openDialog(tester, wire);
    await _scan(tester, 'BAG-A');
    await _fill(tester);
    await tapIn(tester, find.descendant(of: find.byKey(_Dialog.resultKey), matching: find.text('Fail')));
    await _type(tester, _Dialog.noteKey, '  seam open  ');

    await _save(tester);

    final posts = _posts(wire);
    expect(posts, hasLength(1));
    expect(posts.single.$1, 'POST');
    expect(posts.single.$3, {
      'serial': 'BAG-A',
      'overlapMm': [20.5, 21.5],
      'lengthMm': [100, 101, 102, 103, 104, 105, 106, 107],
      'result': 'fail',
      'note': 'seam open',
    });
    // Closed, and the sheet has the row.
    expect(find.byKey(_Dialog.saveKey), findsNothing);
    expect(find.text('Note: seam open'), findsOneWidget);
  });

  testWidgets('a pass posts with no note and the row appears in Phiếu đo', (tester) async {
    final wire = _wire();
    await _openDialog(tester, wire);
    await _scan(tester, 'BAG-A');
    await _fill(tester);

    await _save(tester);

    expect(_posts(wire).single.$3, {
      'serial': 'BAG-A',
      'overlapMm': [20.5, 21.5],
      'lengthMm': [100, 101, 102, 103, 104, 105, 106, 107],
      'result': 'pass',
    });
    expect(find.byKey(_Dialog.saveKey), findsNothing);
    expect(find.byKey(CartonQcDetailScreen.noMeasurementsKey), findsNothing);
    expect(find.text('Bag BAG-A'), findsOneWidget);
  });

  testWidgets('a comma is accepted as the decimal mark', (tester) async {
    final wire = _wire();
    await _openDialog(tester, wire);
    await _scan(tester, 'BAG-A');
    await _fill(tester, overlap: const ['12,5', '13'], length: const ['100,1', '101', '102', '103', '104', '105', '106', '107']);

    await _save(tester);

    final body = _posts(wire).single.$3!;
    expect(body['overlapMm'], [12.5, 13]);
    expect((body['lengthMm'] as List).first, 100.1);
  });

  testWidgets('a server 400 keeps the dialog open with a message, said once', (tester) async {
    final wire = _wire();
    await _openDialog(tester, wire);
    await _scan(tester, 'BAG-A');
    await _fill(tester);
    wire.cartonQcWriteRefusal = (400, 'lengthMm must be exactly 8 numbers', 'LENGTH_INVALID');

    await _save(tester);

    expect(_posts(wire), hasLength(1));
    expect(find.byKey(_Dialog.saveKey), findsOneWidget, reason: 'the dialog stays open');
    expect(
      _message(tester),
      'The length readings were refused: 8 numbers above 0, at most 1 decimal each.',
    );
    expect(find.byKey(CartonQcDetailScreen.refusalKey), findsNothing, reason: 'not said twice');
    // What was typed is still there, and a second try goes through.
    expect(tester.widget<TextField>(find.byKey(_Dialog.lengthCellKey(1))).controller!.text, '100');
    await _save(tester);
    expect(_posts(wire), hasLength(2));
    expect(find.byKey(_Dialog.saveKey), findsNothing);
  });
}
