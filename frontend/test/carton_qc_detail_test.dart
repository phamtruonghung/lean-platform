/// The carton QC detail Screen (issue #673, spec `docs/specs/carton-qc-check.md`
/// Q2, Q3, D3), driven through the router against a faked wire: `pumpApp` with a
/// `FakeWire`, act through `WidgetTester`, assert on what renders and on the
/// requests the fake recorded. No Bloc's state is read.
///
/// Covers the bag list, the check list (a cancelled check keeps who, when and
/// why), the three controls and the named reason each is disabled with, the
/// dialogs' rules (a note for Không đạt, 3 to 200 characters to cancel), the
/// detail re-reading after a write and the matrix re-reading once it is back.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/platform/router.dart';
import 'package:lean_platform/production/carton_qc_detail_screen.dart';
import 'package:lean_platform/production/carton_qc_screen.dart';
import 'package:lean_platform/widgets/app_banner.dart';

import 'harness.dart';

const _display = 'PRD_CARTON_QC_DISPLAY';
const _record = 'PRD_CARTON_QC_RECORD';

const _carton = '/api/production/carton-qc/cartons/2';

FakeWire _wire({
  List<Map<String, dynamic>> bags = const [],
  List<Map<String, dynamic>> checks = const [],
  String status = 'complete',
  List<String> permissions = const [_display, _record],
}) =>
    FakeWire(
      mePermissions: permissions,
      production: ProductionWire(
        cartonQcMatrix: cartonQcMatrixJson(
          shifts: [
            cartonQcShiftGroupJson([cartonQcTileJson('2', status: status, scannedBags: status == 'complete' ? 18 : 4)]),
          ],
        ),
        cartonQcDetails: {
          '2': cartonQcDetailJson(
            '2',
            status: status,
            scannedBags: status == 'complete' ? 18 : 4,
            bags: bags,
            checks: checks,
          ),
        },
      ),
    );

/// A tall surface: the detail has grown a measurement sheet below the checks, so
/// the default 800x600 would leave the controls beyond what the list builds.
Future<void> _open(WidgetTester tester, FakeWire wire, {String? location}) {
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  return pumpApp(
    tester,
    gateway: FakeAuthGateway(accessToken: 'a-token'),
    client: wire.client,
    initialLocation: location ?? Routes.cartonQcCarton('2'),
  );
}

List<(String, String, Map<String, dynamic>?)> _writes(FakeWire wire) =>
    wire.productionWrites.where((write) => write.$2.contains('/carton-qc/')).toList();

int _detailReads(FakeWire wire) => wire.productionReads.where((uri) => uri.path == _carton).length;

int _matrixReads(FakeWire wire) =>
    wire.productionReads.where((uri) => uri.path == '/api/production/carton-qc/cartons').length;

bool _enabled(WidgetTester tester, Key key) {
  final button = tester.widget<ButtonStyleButton>(find.byKey(key));
  return button.onPressed != null;
}

Finder _text(Key within, String text) => find.descendant(of: find.byKey(within), matching: find.text(text));

/// The words of a disabled reason, whose `Text` carries the key itself.
String _reasonOf(WidgetTester tester, Key key) => tester.widget<Text>(find.byKey(key)).data!;

void main() {
  testWidgets('the detail\'s bag list renders a cancelled bag as cancelled', (tester) async {
    final wire = _wire(bags: [
      cartonQcBagJson('10', serial: 'BAG-A', employeeName: 'Lan Worker'),
      cartonQcBagJson('11', serial: 'BAG-B', cancelledAt: '2026-06-08T03:30:00.000Z'),
    ]);
    await _open(tester, wire);

    expect(find.byKey(CartonQcDetailScreen.bagKey('10')), findsOneWidget);
    expect(_text(CartonQcDetailScreen.bagKey('10'), 'BAG-A'), findsOneWidget);
    expect(find.descendant(of: find.byKey(CartonQcDetailScreen.bagKey('10')), matching: find.textContaining('Lan Worker')),
        findsOneWidget);
    expect(find.byKey(CartonQcDetailScreen.bagCancelledKey('10')), findsNothing);

    expect(_text(CartonQcDetailScreen.bagKey('11'), 'BAG-B'), findsOneWidget);
    expect(find.byKey(CartonQcDetailScreen.bagCancelledKey('11')), findsOneWidget);
    expect(_text(CartonQcDetailScreen.bagCancelledKey('11'), 'Cancelled'), findsOneWidget);
  });

  testWidgets('Đạt is disabled with its named reason when the carton is open', (tester) async {
    await _open(tester, _wire(status: 'open'));

    expect(_enabled(tester, CartonQcDetailScreen.passKey), isFalse);
    expect(_reasonOf(tester, CartonQcDetailScreen.passReasonKey), 'The carton is not complete yet.');
    // Không đạt does not need a full carton.
    expect(_enabled(tester, CartonQcDetailScreen.failKey), isTrue);
    expect(find.byKey(CartonQcDetailScreen.failReasonKey), findsNothing);
  });

  testWidgets('Đạt and Không đạt are disabled while a live check exists', (tester) async {
    await _open(tester, _wire(checks: [cartonQcCheckJson('5', cartonId: '2')]));

    expect(_enabled(tester, CartonQcDetailScreen.passKey), isFalse);
    expect(_enabled(tester, CartonQcDetailScreen.failKey), isFalse);
    expect(_reasonOf(tester, CartonQcDetailScreen.passReasonKey), 'Cancel the current check first.');
    expect(_reasonOf(tester, CartonQcDetailScreen.failReasonKey), 'Cancel the current check first.');
    expect(_enabled(tester, CartonQcDetailScreen.cancelCheckKey), isTrue);
  });

  testWidgets('the controls are disabled without PRD_CARTON_QC_RECORD', (tester) async {
    final wire = _wire(checks: [cartonQcCheckJson('5', cartonId: '2')], permissions: const [_display]);
    await _open(tester, wire);

    const reason = 'You do not hold the permission to record a QC check.';
    expect(_enabled(tester, CartonQcDetailScreen.passKey), isFalse);
    expect(_enabled(tester, CartonQcDetailScreen.failKey), isFalse);
    expect(_enabled(tester, CartonQcDetailScreen.cancelCheckKey), isFalse);
    expect(_reasonOf(tester, CartonQcDetailScreen.passReasonKey), reason);
    expect(_reasonOf(tester, CartonQcDetailScreen.failReasonKey), reason);
    expect(_reasonOf(tester, CartonQcDetailScreen.cancelReasonKey), reason);
    expect(_writes(wire), isEmpty);
  });

  testWidgets('Đạt records a pass and the detail re-reads', (tester) async {
    final wire = _wire();
    await _open(tester, wire);
    expect(find.byKey(CartonQcDetailScreen.noChecksKey), findsOneWidget);
    final reads = _detailReads(wire);

    await tapIn(tester, find.byKey(CartonQcDetailScreen.passKey));
    expect(_writes(wire), isEmpty, reason: 'the dialog asks first');
    await tapIn(tester, find.byKey(CartonQcDetailScreen.passConfirmKey));

    final writes = _writes(wire);
    expect(writes, hasLength(1));
    expect(writes.single.$1, 'POST');
    expect(writes.single.$2, '$_carton/checks');
    expect(writes.single.$3, {'result': 'pass'});
    expect(_detailReads(wire), reads + 1);
    expect(find.byKey(CartonQcDetailScreen.noChecksKey), findsNothing);
    expect(_text(CartonQcDetailScreen.checkKey('900'), 'Pass'), findsOneWidget);
    // The live check now blocks another one.
    expect(_enabled(tester, CartonQcDetailScreen.passKey), isFalse);
  });

  testWidgets('the fail dialog cannot be submitted without a note', (tester) async {
    final wire = _wire();
    await _open(tester, wire);

    await tapIn(tester, find.byKey(CartonQcDetailScreen.failKey));
    expect(find.byKey(CartonQcDetailScreen.failNoteFieldKey), findsOneWidget);

    bool submittable() => tester.widget<ButtonStyleButton>(find.byKey(CartonQcDetailScreen.failConfirmKey)).onPressed != null;
    expect(submittable(), isFalse);

    await tester.enterText(find.byKey(CartonQcDetailScreen.failNoteFieldKey), '   ');
    await tester.pump();
    expect(submittable(), isFalse);

    await tester.enterText(find.byKey(CartonQcDetailScreen.failNoteFieldKey), '  torn seam  ');
    await tester.pump();
    expect(submittable(), isTrue);
    expect(_writes(wire), isEmpty);

    await tapIn(tester, find.byKey(CartonQcDetailScreen.failConfirmKey));

    final writes = _writes(wire);
    expect(writes, hasLength(1));
    expect(writes.single.$2, '$_carton/checks');
    expect(writes.single.$3, {'result': 'fail', 'note': 'torn seam'});
    expect(_text(CartonQcDetailScreen.checkKey('900'), 'Fail'), findsOneWidget);
    expect(find.text('Note: torn seam'), findsOneWidget);
  });

  testWidgets('the cancel dialog needs a reason of 3 to 200 characters', (tester) async {
    final wire = _wire(checks: [cartonQcCheckJson('5', cartonId: '2')]);
    await _open(tester, wire);

    await tapIn(tester, find.byKey(CartonQcDetailScreen.cancelCheckKey));
    bool submittable() =>
        tester.widget<ButtonStyleButton>(find.byKey(CartonQcDetailScreen.cancelConfirmKey)).onPressed != null;
    Future<void> type(String text) async {
      await tester.enterText(find.byKey(CartonQcDetailScreen.cancelReasonFieldKey), text);
      await tester.pump();
    }

    expect(submittable(), isFalse);
    await type('ab');
    expect(submittable(), isFalse);
    await type('  a  ');
    expect(submittable(), isFalse);
    await type('abc');
    expect(submittable(), isTrue);
    await type('x' * 200);
    expect(submittable(), isTrue);
    // The field itself stops at 200, so a longer paste cannot get through.
    await type('x' * 201);
    expect(tester.widget<TextField>(find.byKey(CartonQcDetailScreen.cancelReasonFieldKey)).controller!.text.length, 200);

    await type('  wrong carton  ');
    await tapIn(tester, find.byKey(CartonQcDetailScreen.cancelConfirmKey));

    final writes = _writes(wire);
    expect(writes, hasLength(1));
    expect(writes.single.$2, '/api/production/carton-qc/checks/5/cancel');
    expect(writes.single.$3, {'reason': 'wrong carton'});
    // Re-read: the check is cancelled and a new one may be recorded.
    expect(find.byKey(CartonQcDetailScreen.checkCancelledKey('5')), findsOneWidget);
    expect(_enabled(tester, CartonQcDetailScreen.passKey), isTrue);
  });

  testWidgets('a cancelled check shows who cancelled it, when and why', (tester) async {
    final wire = _wire(checks: [
      cartonQcCheckJson('5', cartonId: '2', status: 'cancelled', cancelReason: 'wrong carton'),
      cartonQcCheckJson('6', cartonId: '2', result: 'fail', note: 'torn seam'),
    ]);
    await _open(tester, wire);

    expect(_text(CartonQcDetailScreen.checkStatusKey('5'), 'Cancelled'), findsOneWidget);
    expect(find.byKey(CartonQcDetailScreen.checkCancelledKey('5')), findsOneWidget);
    final line = tester.widget<Text>(find.byKey(CartonQcDetailScreen.checkCancelledKey('5'))).data!;
    expect(line, contains('Quynh Inspector'));
    expect(line, contains('wrong carton'));
    expect(line, matches(RegExp(r'\d\d:\d\d')));

    // The live one carries no cancellation line, but its note.
    expect(find.byKey(CartonQcDetailScreen.checkCancelledKey('6')), findsNothing);
    expect(_text(CartonQcDetailScreen.checkStatusKey('6'), 'Live'), findsOneWidget);
    expect(find.text('Note: torn seam'), findsOneWidget);
  });

  testWidgets('a cancelled measurement renders in Phiếu đo as cancelled with its reason', (tester) async {
    final wire = FakeWire(
      mePermissions: const [_display, _record],
      production: ProductionWire(
        cartonQcMatrix: cartonQcMatrixJson(
          shifts: [
            cartonQcShiftGroupJson([cartonQcTileJson('2', status: 'complete', scannedBags: 18)]),
          ],
        ),
        cartonQcDetails: {
          '2': cartonQcDetailJson(
            '2',
            status: 'complete',
            scannedBags: 18,
            bags: [cartonQcBagJson('10', serial: 'BAG-A')],
            measurements: [
              // Sent out of order: the sheet reads oldest first.
              cartonQcMeasurementJson('8', measuredAt: '2026-06-08T05:00:00.000Z', result: 'fail', note: 'loose seam'),
              cartonQcMeasurementJson('7', status: 'cancelled', cancelReason: 'wrong bag'),
            ],
          ),
        },
      ),
    );
    await _open(tester, wire);

    expect(find.byKey(CartonQcDetailScreen.measurementListKey), findsOneWidget);
    expect(find.text('Measurements'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(CartonQcDetailScreen.measurementKey('7'))).dy,
      lessThan(tester.getTopLeft(find.byKey(CartonQcDetailScreen.measurementKey('8'))).dy),
    );
    expect(tester.widget<Text>(find.byKey(CartonQcDetailScreen.measurementBagKey('7'))).data, 'Bag BAG-A');
    expect(_text(CartonQcDetailScreen.measurementStatusKey('7'), 'Cancelled'), findsOneWidget);
    final line = tester.widget<Text>(find.byKey(CartonQcDetailScreen.measurementCancelledKey('7'))).data!;
    expect(line, contains('Quynh Inspector'));
    expect(line, contains('wrong bag'));
    expect(line, matches(RegExp(r'\d\d:\d\d')));
    expect(find.byKey(CartonQcDetailScreen.measurementCancelKey('7')), findsNothing);
    expect(find.textContaining('Overlap (mm): 20.5 · 21.5'), findsWidgets);
    expect(find.textContaining('min 100.0 · max 107.0 · avg 103.5'), findsWidgets);

    // The live one: its result, its note and a Cancel action.
    expect(_text(CartonQcDetailScreen.measurementStatusKey('8'), 'Live'), findsOneWidget);
    expect(_text(CartonQcDetailScreen.measurementResultKey('8'), 'Fail'), findsOneWidget);
    expect(find.text('Note: loose seam'), findsOneWidget);
    expect(find.byKey(CartonQcDetailScreen.measurementCancelledKey('8')), findsNothing);
    expect(find.byKey(CartonQcDetailScreen.measurementCancelKey('8')), findsOneWidget);
  });

  testWidgets('cancelling a live measurement posts its reason to /measurements/:id/cancel', (tester) async {
    final wire = FakeWire(
      mePermissions: const [_display, _record],
      production: ProductionWire(
        cartonQcMatrix: cartonQcMatrixJson(
          shifts: [
            cartonQcShiftGroupJson([cartonQcTileJson('2', status: 'complete', scannedBags: 18)]),
          ],
        ),
        cartonQcDetails: {
          '2': cartonQcDetailJson(
            '2',
            status: 'complete',
            scannedBags: 18,
            bags: [cartonQcBagJson('10', serial: 'BAG-A')],
            measurements: [cartonQcMeasurementJson('7')],
          ),
        },
      ),
    );
    await _open(tester, wire);

    await tapIn(tester, find.byKey(CartonQcDetailScreen.measurementCancelKey('7')));
    await tester.enterText(find.byKey(CartonQcDetailScreen.cancelReasonFieldKey), '  wrong bag  ');
    await tester.pump();
    expect(_writes(wire), isEmpty);
    await tapIn(tester, find.byKey(CartonQcDetailScreen.cancelConfirmKey));

    final writes = _writes(wire);
    expect(writes, hasLength(1));
    expect(writes.single.$1, 'POST');
    expect(writes.single.$2, '/api/production/carton-qc/measurements/7/cancel');
    expect(writes.single.$3, {'reason': 'wrong bag'});
    expect(find.byKey(CartonQcDetailScreen.measurementCancelledKey('7')), findsOneWidget);
    expect(find.byKey(CartonQcDetailScreen.measurementCancelKey('7')), findsNothing);
  });

  testWidgets('an Account without PRD_CARTON_QC_RECORD sees no Cancel on a live measurement', (tester) async {
    final wire = FakeWire(
      mePermissions: const [_display],
      production: ProductionWire(
        cartonQcMatrix: cartonQcMatrixJson(
          shifts: [
            cartonQcShiftGroupJson([cartonQcTileJson('2', status: 'complete', scannedBags: 18)]),
          ],
        ),
        cartonQcDetails: {
          '2': cartonQcDetailJson('2', status: 'complete', scannedBags: 18, measurements: [cartonQcMeasurementJson('7')]),
        },
      ),
    );
    await _open(tester, wire);

    expect(find.byKey(CartonQcDetailScreen.measurementKey('7')), findsOneWidget);
    expect(find.byKey(CartonQcDetailScreen.measurementCancelKey('7')), findsNothing);
  });

  testWidgets('a refused write is said on the Screen and the detail shows the truth', (tester) async {
    final wire = _wire();
    await _open(tester, wire);
    wire.cartonQcWriteRefusal = (409, 'This carton already has a live QC check', 'CHECK_ALREADY_LIVE');

    await tapIn(tester, find.byKey(CartonQcDetailScreen.passKey));
    await tapIn(tester, find.byKey(CartonQcDetailScreen.passConfirmKey));

    expect(find.byKey(CartonQcDetailScreen.refusalKey), findsOneWidget);
    expect(find.byType(AppBanner), findsOneWidget);
    expect(
      find.text('This carton already has a live QC check: cancel it first to record another.'),
      findsOneWidget,
    );
  });

  testWidgets('after a write the matrix re-reads when the detail is closed', (tester) async {
    final wire = _wire();
    await _open(tester, wire, location: Routes.cartonQc);
    await tapIn(tester, find.byKey(CartonQcMatrixScreen.tileKey('2')));
    expect(find.byKey(CartonQcDetailScreen.loadedKey), findsOneWidget);
    final covered = _matrixReads(wire);

    await tapIn(tester, find.byKey(CartonQcDetailScreen.passKey));
    await tapIn(tester, find.byKey(CartonQcDetailScreen.passConfirmKey));
    expect(_writes(wire), hasLength(1));
    expect(_matrixReads(wire), covered, reason: 'the matrix waits while the detail covers it');

    // The list scrolled to the buttons; the link back is above the fold.
    await tester.ensureVisible(find.byKey(CartonQcDetailScreen.backKey, skipOffstage: false));
    await tester.pumpAndSettle();
    await tapIn(tester, find.byKey(CartonQcDetailScreen.backKey));
    expect(find.byKey(CartonQcMatrixScreen.loadedKey), findsOneWidget);
    expect(_matrixReads(wire), covered + 1);
  });
}
