/// Recording a Non-conformance at the shared floor device (issue #207,
/// ADR-0016), driven the way a person drives it — at the floor surface's own
/// address, with the wire faked beneath.
///
/// The standard is the one AGENTS.md §5 sets for the client seam, and the one
/// `floor_technician_surface_test.dart` holds for the rest of this surface:
/// pump the real app, act through the UI, and assert on what renders and on
/// what the fake wire recorded. Nothing here inspects
/// `FloorNonconformanceBloc`'s state directly.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lean_platform/maintenance/floor_screen.dart';
import 'package:lean_platform/maintenance/floor_technician_dialog.dart';
import 'package:lean_platform/quality/floor_nonconformance_dialog.dart';

import 'harness.dart';

/// The wire every test in this file starts from: a device registered at
/// Line 1 with two Products and two Defect codes to choose from, and an empty
/// work list — an operator recording a Non-conformance is not doing so because
/// a job is open.
FakeWire _wire() => FakeWire(
      maintenance: MaintenanceWire(
        floorWorkOrders: const [],
      ),
      quality: QualityWire(
        products: [
          productJson('40', 'PRD-1', 'Gearbox'),
          productJson('41', 'PRD-2', 'Bearing'),
        ],
        defectCodes: [
          defectCodeJson('50', 'DIM-OOT', 'Out of tolerance', defaultSeverity: 'major'),
          defectCodeJson('51', 'SCR', 'Scratch', defaultSeverity: 'minor'),
        ],
      ),
    );

/// Fills the form in the way an operator at the machine does: choose the
/// Product, type the Defect code and pick the row it names, choose the
/// detection point, type how much and who they are. Leaves the dialog ready to
/// submit.
Future<void> fillForm(
  WidgetTester tester, {
  String product = 'PRD-1 · Gearbox',
  String defectCode = 'DIM-OOT',
  String defectCodeId = '50',
  String detectionPoint = 'In process',
  String quantity = '12',
}) async {
  await tester.tap(find.byKey(FloorNonconformanceDialog.productKey));
  await tester.pumpAndSettle();
  await tester.tap(find.text(product).last);
  await tester.pumpAndSettle();

  // The Defect code is a search field over the catalogue the device read, so
  // its own code is typed (or scanned) and the row it names is picked.
  await tester.enterText(find.byKey(FloorNonconformanceDialog.defectCodeFieldKey()), defectCode);
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(FloorNonconformanceDialog.defectCodeSuggestionKey(defectCodeId)));
  await tester.pumpAndSettle();

  await tester.tap(find.byKey(FloorNonconformanceDialog.detectionPointKey));
  await tester.pumpAndSettle();
  await tester.tap(find.text(detectionPoint).last);
  await tester.pumpAndSettle();

  await tester.enterText(find.byKey(FloorNonconformanceDialog.quantityKey), quantity);
  await tester.enterText(find.byKey(FloorNonconformanceDialog.employeeNoKey), 'EMP-20');
  await tester.enterText(find.byKey(FloorNonconformanceDialog.pinKey), '4321');
  await tester.pumpAndSettle();
}

/// Opens the flow from the floor Screen, which reads the two catalogues before
/// the form can be filled in.
Future<void> openFlow(WidgetTester tester) async {
  await tapIn(tester, find.byKey(FloorScreen.recordNonconformanceKey));
}

void main() {
  testWidgets('the floor surface offers recording a Non-conformance, choosing from what it read', (tester) async {
    final wire = _wire();

    await pumpApp(
      tester,
      gateway: FakeAuthGateway(),
      client: wire.client,
      initialLocation: '/floor',
    );

    // The action is on the surface even with nothing open on the line — a
    // find is exactly when there is no work order to hang it on.
    expect(find.byKey(FloorScreen.recordNonconformanceKey), findsOneWidget);

    await openFlow(tester);

    expect(find.text('Record a Non-conformance'), findsOneWidget);
    expect(find.byKey(FloorNonconformanceDialog.productKey), findsOneWidget);
    expect(find.byKey(FloorNonconformanceDialog.defectCodeFieldKey()), findsOneWidget);
    expect(find.byKey(FloorNonconformanceDialog.detectionPointKey), findsOneWidget);

    // Both catalogues were read through the device's own door, and both
    // carried the device's credential.
    expect(wire.floorCatalogueReads, hasLength(2));
    expect(wire.floorCatalogueReads, everyElement('device-credential'));

    // Every value with a known set is a choice drawn from what was read, not
    // something typed (ADR-0023) — the Defect code through a search field that
    // narrows the catalogue the device read, the rest through a menu.
    await tester.tap(find.byKey(FloorNonconformanceDialog.productKey));
    await tester.pumpAndSettle();
    expect(find.text('PRD-1 · Gearbox'), findsWidgets);
    expect(find.text('PRD-2 · Bearing'), findsWidgets);
    await tester.tap(find.text('PRD-1 · Gearbox').last);
    await tester.pumpAndSettle();

    await tester.enterText(find.byKey(FloorNonconformanceDialog.defectCodeFieldKey()), 'DIM');
    await tester.pumpAndSettle();
    expect(find.text('DIM-OOT · Out of tolerance'), findsWidgets);
    // The term narrowed the list to the one code it names.
    expect(find.text('SCR · Scratch'), findsNothing);
    await tester.tap(find.byKey(FloorNonconformanceDialog.defectCodeSuggestionKey('50')));
    await tester.pumpAndSettle();

    // The Defect code's own severity is stated rather than asked for: a
    // lowering is a Quality-authority decision this door does not reach.
    expect(find.textContaining('Starts at Major'), findsOneWidget);

    await tester.tap(find.byKey(FloorNonconformanceDialog.detectionPointKey));
    await tester.pumpAndSettle();
    expect(find.text('Incoming'), findsWidgets);
    expect(find.text('Final inspection'), findsWidgets);
    expect(find.text('Customer'), findsWidgets);
    await tester.tap(find.text('In process').last);
    await tester.pumpAndSettle();

    expect(wire.floorNonconformancePosts, isEmpty);
  });

  testWidgets('recording sends one request carrying the device credential, the identification and what was chosen', (tester) async {
    final wire = _wire();

    await pumpApp(
      tester,
      gateway: FakeAuthGateway(),
      client: wire.client,
      initialLocation: '/floor',
    );

    await openFlow(tester);
    await fillForm(tester, detectionPoint: 'Final inspection', quantity: '12');
    await tapIn(tester, find.byKey(FloorNonconformanceDialog.submitKey));

    // The technician identified themselves once, at the machine they are
    // standing at ...
    expect(wire.floorIdentifications, hasLength(1));
    expect(wire.floorIdentifications.single['employeeNo'], 'EMP-20');
    expect(wire.floorIdentifications.single['device'], 'device-credential');

    // ... and one record was written through the device's own door, carrying
    // that identification, the device's own Org Unit and the chosen values.
    expect(wire.floorNonconformancePosts, hasLength(1));
    final post = wire.floorNonconformancePosts.single;
    expect(post['device'], 'device-credential');
    expect(post['identification'], 'identification-1');

    final body = post['body'] as Map<String, dynamic>;
    expect(body['orgUnitId'], '10');
    expect(body['productId'], '40');
    expect(body['defectCodeId'], '50');
    expect(body['detectionPoint'], 'final_inspection');
    expect(body['quantity'], 12);
    // Nothing the operator did not decide is sent: no severity (the Defect
    // code's own default is the answer), no empty optional text.
    expect(body.containsKey('severity'), isFalse);
    expect(body.containsKey('lotRef'), isFalse);
    expect(body.containsKey('description'), isFalse);

    // The dialog is done with, and the number the Platform issued is what the
    // operator is left with.
    expect(find.byKey(FloorNonconformanceDialog.submitKey), findsNothing);
    expect(find.textContaining('NC-HCM-2026-'), findsOneWidget);
  });

  testWidgets("a reader's burst into the Defect code picks the code it names, and the record carries "
      'its id', (tester) async {
    final wire = _wire();

    await pumpApp(
      tester,
      gateway: FakeAuthGateway(),
      client: wire.client,
      initialLocation: '/floor',
    );

    await openFlow(tester);

    // A keyboard-wedge reader's two events: the whole code in one text-input
    // event — byte-order mark and carriage return included, and in the case the
    // reader happens to send — then `Enter` as a hardware key.
    await tester.tap(find.byKey(FloorNonconformanceDialog.defectCodeFieldKey()));
    await tester.enterText(
      find.byKey(FloorNonconformanceDialog.defectCodeFieldKey()),
      '\uFEFFdim-oot\r\n',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    // The scan was a pick, not text left sitting in a box: the field now shows
    // the record the code names, and the form reads that record — the severity
    // line is the code's own, and the submit gate is open without a tap on any
    // suggestion row.
    expect(
      tester
          .widget<TextField>(find.byKey(FloorNonconformanceDialog.defectCodeFieldKey()))
          .controller!
          .text,
      'DIM-OOT · Out of tolerance',
    );
    expect(find.textContaining('Starts at Major'), findsOneWidget);

    // The rest of the form, and the record posted carries the scanned code's id.
    await tester.tap(find.byKey(FloorNonconformanceDialog.productKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('PRD-1 · Gearbox').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(FloorNonconformanceDialog.detectionPointKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('In process').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(FloorNonconformanceDialog.quantityKey), '3');
    await tester.enterText(find.byKey(FloorNonconformanceDialog.employeeNoKey), 'EMP-20');
    await tester.enterText(find.byKey(FloorNonconformanceDialog.pinKey), '4321');
    await tester.pumpAndSettle();
    await tapIn(tester, find.byKey(FloorNonconformanceDialog.submitKey));

    final body = wire.floorNonconformancePosts.single['body'] as Map<String, dynamic>;
    expect(body['defectCodeId'], '50');
  });

  testWidgets('a scan of the tem fills the Product, the lot and the quantity in one pass', (tester) async {
    final wire = _wire();

    await pumpApp(
      tester,
      gateway: FakeAuthGateway(),
      client: wire.client,
      initialLocation: '/floor',
    );

    await openFlow(tester);

    // A reader types the tem the plant prints — one symbol carrying the
    // Product's code, the lot and the quantity — into the field that has focus
    // as the dialog opens, and ends with its own `Enter`.
    await tester.enterText(
      find.byKey(FloorNonconformanceDialog.labelScanKey),
      '*PRD-1*LOT-9*12*EA*01*\r\n',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    // One scan, three fields: the menu stands for the Product the code named,
    // and the lot and the quantity are the tem's own text.
    expect(find.text('PRD-1 · Gearbox'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(FloorNonconformanceDialog.quantityKey)).controller!.text,
      '12',
    );
    expect(
      tester.widget<TextField>(find.byKey(FloorNonconformanceDialog.lotRefKey)).controller!.text,
      'LOT-9',
    );
    // The form says what it read, so the operator can see the scan was taken.
    expect(find.text('Read: PRD-1 · lot LOT-9 · qty 12'), findsOneWidget);

    // The rest of the form, and the record carries what the scan read.
    await tester.enterText(
        find.byKey(FloorNonconformanceDialog.defectCodeFieldKey()), 'DIM-OOT');
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(FloorNonconformanceDialog.defectCodeSuggestionKey('50')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(FloorNonconformanceDialog.detectionPointKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('In process').last);
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(FloorNonconformanceDialog.employeeNoKey), 'EMP-20');
    await tester.enterText(find.byKey(FloorNonconformanceDialog.pinKey), '4321');
    await tester.pumpAndSettle();
    await tapIn(tester, find.byKey(FloorNonconformanceDialog.submitKey));

    final body = wire.floorNonconformancePosts.single['body'] as Map<String, dynamic>;
    expect(body['productId'], '40');
    expect(body['quantity'], 12);
    expect(body['lotRef'], 'LOT-9');
  });

  testWidgets('a tem naming a Product this device cannot see fills the lot and the quantity, '
      'and says which code it read', (tester) async {
    final wire = _wire();

    await pumpApp(
      tester,
      gateway: FakeAuthGateway(),
      client: wire.client,
      initialLocation: '/floor',
    );

    await openFlow(tester);
    await tester.enterText(
      find.byKey(FloorNonconformanceDialog.labelScanKey),
      '*ZZZ-9*LOT-5*7*EA*01*',
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    // The menu is still unanswered — a scan never picks a Product the device
    // cannot see (ADR-0023) — and the line under the tem field names the code
    // it read, so the operator knows what to choose.
    expect(find.text('Choose a Product'), findsOneWidget);
    expect(
      find.text('The tem names ZZZ-9, which is not a Product this form can see — choose it from the list.'),
      findsOneWidget,
    );
    // The two fields that need no catalogue are filled either way.
    expect(
      tester.widget<TextField>(find.byKey(FloorNonconformanceDialog.lotRefKey)).controller!.text,
      'LOT-5',
    );
    expect(
      tester.widget<TextField>(find.byKey(FloorNonconformanceDialog.quantityKey)).controller!.text,
      '7',
    );
  });

  testWidgets('a scan that is not a tem fills nothing and says so', (tester) async {
    final wire = _wire();

    await pumpApp(
      tester,
      gateway: FakeAuthGateway(),
      client: wire.client,
      initialLocation: '/floor',
    );

    await openFlow(tester);
    await tester.enterText(find.byKey(FloorNonconformanceDialog.labelScanKey), 'hello world');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    expect(find.text('The tem carries no Product code, lot or quantity.'), findsOneWidget);
    expect(find.text('Choose a Product'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(FloorNonconformanceDialog.quantityKey)).controller!.text,
      '',
    );
    expect(
      tester.widget<TextField>(find.byKey(FloorNonconformanceDialog.lotRefKey)).controller!.text,
      '',
    );
  });

  testWidgets('a refused record is reported on the form and nothing is written twice', (tester) async {
    final wire = _wire()
      ..floorNonconformanceStatus = 403;

    await pumpApp(
      tester,
      gateway: FakeAuthGateway(),
      client: wire.client,
      initialLocation: '/floor',
    );

    await openFlow(tester);
    await fillForm(tester);
    await tapIn(tester, find.byKey(FloorNonconformanceDialog.submitKey));

    expect(find.byKey(FloorNonconformanceDialog.failureKey), findsOneWidget);
    expect(find.textContaining("Outside the caller's granted Org Units"), findsOneWidget);
    // The form is still open with the operator's own typing in it.
    expect(find.byKey(FloorNonconformanceDialog.submitKey), findsOneWidget);
    expect(wire.floorNonconformancePosts, hasLength(1));
  });

  testWidgets('a wrong PIN writes nothing at all', (tester) async {
    final wire = _wire()
      ..floorIdentifyStatus = 401;

    await pumpApp(
      tester,
      gateway: FakeAuthGateway(),
      client: wire.client,
      initialLocation: '/floor',
    );

    await openFlow(tester);
    await fillForm(tester);
    await tapIn(tester, find.byKey(FloorNonconformanceDialog.submitKey));

    expect(find.byKey(FloorNonconformanceDialog.failureKey), findsOneWidget);
    expect(find.textContaining('not recognised'), findsOneWidget);
    expect(wire.floorNonconformancePosts, isEmpty);
  });

  testWidgets("a device that cannot read the catalogues says so, and offers no form", (tester) async {
    final wire = _wire()
      ..floorCataloguesStatus = 401;

    await pumpApp(
      tester,
      gateway: FakeAuthGateway(),
      client: wire.client,
      initialLocation: '/floor',
    );

    await openFlow(tester);

    expect(find.byKey(FloorNonconformanceDialog.productKey), findsNothing);
    expect(find.text('The floor catalogue is unavailable.'), findsOneWidget);
  });

  testWidgets('the floor surface still offers the technician prompt it always did', (tester) async {
    // The record flow is an addition, not a replacement: opening it and
    // dismissing it leaves the surface exactly as it was.
    final wire = FakeWire(
      maintenance: MaintenanceWire(
        floorWorkOrders: [workOrderJson('101', 'WO-1', 'Replace the drive belt')],
      ),
      quality: QualityWire(
        products: [productJson('40', 'PRD-1', 'Gearbox')],
        defectCodes: [defectCodeJson('50', 'DIM-OOT', 'Out of tolerance')],
      ),
    );

    await pumpApp(
      tester,
      gateway: FakeAuthGateway(),
      client: wire.client,
      initialLocation: '/floor',
    );

    await openFlow(tester);
    await tapIn(tester, find.byKey(FloorNonconformanceDialog.dismissKey));

    expect(find.byKey(FloorNonconformanceDialog.submitKey), findsNothing);
    expect(find.byKey(FloorScreen.startKey('101')), findsOneWidget);

    await tapIn(tester, find.byKey(FloorScreen.startKey('101')));
    expect(find.byKey(FloorTechnicianDialog.employeeNoKey), findsOneWidget);
  });
}
