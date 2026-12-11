/// Anonymising a former Employee (ADR-0075), with the wire faked — the one
/// client seam (ADR-0012).
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:lean_platform/people/employee_anonymise_dialog.dart';
import 'package:lean_platform/people/employee_detail_screen.dart';

import 'harness.dart';

const _change = ['ADM_ACCOUNTS_CHANGE'];

FakeWire _wire({
  bool isActive = false,
  String? anonymisedAt,
  List<String> permissions = _change,
  int anonymiseStatus = 200,
  String anonymiseMessage = 'refused',
}) {
  final detail = {
    ...employeeDetailJson('7', 'E-7', 'Alice Nguyen', isActive: isActive),
    'anonymisedAt': anonymisedAt,
  };
  return FakeWire(
    mePermissions: permissions,
    people: PeopleWire(
      employees: [employeeJson('7', 'E-7', 'Alice Nguyen', isActive: isActive)],
      employeeDetails: {'7': detail},
      anonymiseEmployeeStatus: anonymiseStatus,
      anonymiseEmployeeMessage: anonymiseMessage,
    ),
  );
}

Future<void> _open(WidgetTester tester, FakeWire wire) => pumpApp(
      tester,
      gateway: FakeAuthGateway(accessToken: 'a-token'),
      client: wire.client,
      initialLocation: '/directory/7',
    );

void main() {
  testWidgets('an administrator sees Anonymise on a former Employee not yet anonymised',
      (tester) async {
    await _open(tester, _wire());
    expect(find.byKey(EmployeeDetailScreen.anonymiseKey), findsOneWidget);
  });

  testWidgets('Anonymise is not offered for an active Employee', (tester) async {
    await _open(tester, _wire(isActive: true));
    expect(find.byType(EmployeeDetailScreen), findsOneWidget);
    expect(find.byKey(EmployeeDetailScreen.anonymiseKey), findsNothing);
  });

  testWidgets('Anonymise is not offered once the Employee is anonymised', (tester) async {
    await _open(tester, _wire(anonymisedAt: '2026-12-06T00:00:00.000Z'));
    expect(find.byType(EmployeeDetailScreen), findsOneWidget);
    expect(find.byKey(EmployeeDetailScreen.anonymiseKey), findsNothing);
  });

  testWidgets('Anonymise is not offered without ADM_ACCOUNTS_CHANGE', (tester) async {
    await _open(tester, _wire(permissions: const ['ADM_ACCOUNTS_DISPLAY']));
    expect(find.byType(EmployeeDetailScreen), findsOneWidget);
    expect(find.byKey(EmployeeDetailScreen.anonymiseKey), findsNothing);
  });

  testWidgets('confirming sends the anonymise request and cancelling does not', (tester) async {
    final wire = _wire();
    await _open(tester, wire);

    await tapIn(tester, find.byKey(EmployeeDetailScreen.anonymiseKey));
    expect(find.byType(EmployeeAnonymiseDialog), findsOneWidget);
    await tapIn(tester, find.byKey(EmployeeAnonymiseDialog.cancelKey));
    expect(find.byType(EmployeeAnonymiseDialog), findsNothing);
    expect(wire.anonymised, isEmpty);

    await tapIn(tester, find.byKey(EmployeeDetailScreen.anonymiseKey));
    await tapIn(tester, find.byKey(EmployeeAnonymiseDialog.submitKey));
    expect(wire.anonymised, ['7']);
    expect(find.byType(EmployeeAnonymiseDialog), findsNothing);
    // The detail was re-read: the record is anonymised, so the action is gone.
    expect(find.byKey(EmployeeDetailScreen.anonymiseKey), findsNothing);
  });

  testWidgets("a refused anonymise shows the API's reason", (tester) async {
    final wire = _wire(anonymiseStatus: 403, anonymiseMessage: 'You cannot anonymise your own record.');
    await _open(tester, wire);

    await tapIn(tester, find.byKey(EmployeeDetailScreen.anonymiseKey));
    await tapIn(tester, find.byKey(EmployeeAnonymiseDialog.submitKey));

    expect(wire.anonymised, ['7']);
    expect(find.byType(EmployeeAnonymiseDialog), findsOneWidget);
    expect(find.byKey(EmployeeAnonymiseDialog.failureKey), findsOneWidget);
    expect(find.text('You cannot anonymise your own record.'), findsOneWidget);
  });
}
