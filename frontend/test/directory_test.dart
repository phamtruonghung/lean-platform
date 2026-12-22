/// The Employee directory (issue #86), with the wire faked — the one client
/// seam (ADR-0012). The real app, the real router, the real Blocs,
/// `MockClient` at the HTTP boundary and `FakeAuthGateway` at the auth
/// boundary.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lean_platform/people/directory_org_unit_filter_dialog.dart';
import 'package:lean_platform/people/directory_screen.dart';
import 'package:lean_platform/people/employee.dart';
import 'package:lean_platform/people/employee_detail_screen.dart';
import 'package:lean_platform/platform/access_denied_screen.dart';
import 'package:lean_platform/platform/destinations.dart';
import 'package:lean_platform/platform/shell.dart';
import 'package:lean_platform/widgets/app_search_field.dart';
import 'package:lean_platform/widgets/empty_state.dart';

import 'harness.dart';

Future<void> openDirectory(WidgetTester tester, FakeWire wire, {String location = '/directory'}) =>
    pumpApp(
      tester,
      gateway: FakeAuthGateway(accessToken: 'a-token'),
      client: wire.client,
      initialLocation: location,
    );

/// Scrolls the Directory's page down until the Employee's register row is on
/// screen, and pumps the frame that builds it.
///
/// The page's header scrolls with its register (t_9c6f0b38), so at the default
/// 800x600 surface — where an open suggestion panel makes the header taller
/// than the body — the register sits below the fold, and a lazily-built
/// `SliverList` only builds a row once the page has been scrolled to it. The
/// page's own [Scrollable] is the first inside its [CustomScrollView]; the
/// suggestion panel's list is the second, so `.first` is never the panel.
Future<void> scrollToRow(WidgetTester tester, String employeeId) async {
  await tester.scrollUntilVisible(
    find.byKey(DirectoryScreen.rowKey(employeeId)),
    120,
    scrollable: find
        .descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable))
        .first,
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('the Directory renders the Employees it is given, Departed excluded by default',
      (tester) async {
    final wire = FakeWire(
      people: PeopleWire(
        employees: [
          employeeJson('7', 'E-7', 'Alice Nguyen'),
          employeeJson('8', 'E-8', 'Bao Tran', isActive: false),
        ],
      ),
    );
    await openDirectory(tester, wire);

    expect(find.byType(DirectoryScreen), findsOneWidget);
    expect(find.text('Alice Nguyen'), findsOneWidget);
    expect(find.byKey(DirectoryScreen.rowKey('7')), findsOneWidget);
    // Departed by default: excluded, not silently mixed in.
    expect(find.text('Bao Tran'), findsNothing);
  });

  testWidgets('searching narrows the list and sends exactly one request carrying "search"',
      (tester) async {
    final wire = FakeWire(
      people: PeopleWire(
        employees: [
          employeeJson('7', 'E-7', 'Alice Nguyen'),
          employeeJson('8', 'E-8', 'Bob Le'),
        ],
      ),
    );
    await openDirectory(tester, wire);

    expect(find.text('Alice Nguyen'), findsOneWidget);
    expect(find.text('Bob Le'), findsOneWidget);

    await tester.enterText(find.byKey(DirectoryScreen.searchFieldKey), 'Alice');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('Alice Nguyen'), findsOneWidget);
    expect(find.text('Bob Le'), findsNothing);
    expect(wire.employeeRequests.where((r) => r['search'] == 'Alice').length, 1);
  });

  group('search suggestions (issue #128, ADR-0023)', () {
    testWidgets('the search box is an AppSearchField', (tester) async {
      final wire = FakeWire(people: PeopleWire(employees: [employeeJson('7', 'E-7', 'Alice Nguyen')]));
      await openDirectory(tester, wire);

      expect(find.byType(AppSearchField<Employee>), findsOneWidget);
      expect(find.byKey(DirectoryScreen.searchFieldKey), findsOneWidget);
    });

    testWidgets(
        'typing 2+ characters suggests matching Employees, each naming the Employee, '
        'their job role and their Org Unit', (tester) async {
      final wire = FakeWire(
        people: PeopleWire(
          employees: [
            employeeJson(
              '7',
              'E-7',
              'Alice Nguyen',
              orgUnit: {'id': '10', 'name': 'Assembly'},
              jobRole: {'id': '5', 'name': 'Welder'},
            ),
            employeeJson('8', 'E-8', 'Bob Le'),
          ],
        ),
      );
      await openDirectory(tester, wire);

      await tester.enterText(find.byKey(DirectoryScreen.searchFieldKey), 'Al');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();

      final suggestion = find.byKey(DirectoryScreen.searchSuggestionKey('7'));
      expect(suggestion, findsOneWidget);
      expect(find.descendant(of: suggestion, matching: find.text('Alice Nguyen')), findsOneWidget);
      expect(
        find.descendant(of: suggestion, matching: find.text('Welder · Assembly')),
        findsOneWidget,
      );
      // Bob Le does not match "Al" at all — no suggestion row for him.
      expect(find.byKey(DirectoryScreen.searchSuggestionKey('8')), findsNothing);
    });

    testWidgets("picking a suggestion navigates to that Employee's detail route",
        (tester) async {
      final wire = FakeWire(people: PeopleWire(employees: [employeeJson('7', 'E-7', 'Alice Nguyen')]));
      await openDirectory(tester, wire);

      await tester.enterText(find.byKey(DirectoryScreen.searchFieldKey), 'Ali');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();

      await tester.tap(find.byKey(DirectoryScreen.searchSuggestionKey('7')));
      await tester.pumpAndSettle();

      expect(find.byType(EmployeeDetailScreen), findsOneWidget);
      expect(locationOf(tester, find.byType(EmployeeDetailScreen)), '/directory/7');
    });

    testWidgets('the suggestion fetch carries the limit parameter', (tester) async {
      final wire = FakeWire(people: PeopleWire(employees: [employeeJson('7', 'E-7', 'Alice Nguyen')]));
      await openDirectory(tester, wire);

      await tester.enterText(find.byKey(DirectoryScreen.searchFieldKey), 'Ali');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();

      expect(wire.employeeRequests.last['search'], 'Ali');
      expect(wire.employeeRequests.last['limit'], isNotNull);
    });

    testWidgets(
        'a term matching nobody renders EmptyState in the suggestions, without disturbing '
        'the listing beneath', (tester) async {
      final wire = FakeWire(people: PeopleWire(employees: [employeeJson('7', 'E-7', 'Alice Nguyen')]));
      await openDirectory(tester, wire);

      await tester.enterText(find.byKey(DirectoryScreen.searchFieldKey), 'zzz');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump();

      expect(find.byType(PlatformEmptyState), findsOneWidget);
      // The listing beneath is untouched — still every Employee, unfiltered.
      await scrollToRow(tester, '7');
      expect(find.byKey(DirectoryScreen.rowKey('7')), findsOneWidget);
      expect(find.text('Alice Nguyen'), findsOneWidget);
    });

    // "pressing Enter without picking still filters the listing, sending
    // exactly one request carrying 'search'" is the criterion the pre-existing
    // 'searching narrows the list…' test above already covers — it exercises
    // the exact same `enterText` + `receiveAction(TextInputAction.search)` +
    // `pumpAndSettle()` sequence against the very `AppSearchField` this group
    // introduces, so it is not repeated here.
  });

  testWidgets(
      'a short window (the default 800x600 surface, a 540x600 body) lays the Directory out '
      'without overflowing, and the register stays reachable beneath an open suggestion panel',
      (tester) async {
    final wire = FakeWire(people: PeopleWire(employees: [employeeJson('7', 'E-7', 'Alice Nguyen')]));
    await openDirectory(tester, wire);

    await tester.enterText(find.byKey(DirectoryScreen.searchFieldKey), 'zzz');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();

    // The defect this pins: the page used to be `Column([_Header,
    // Expanded(register)])`, and at this surface the header alone — with its
    // wrapped actions, search field, open suggestion panel and a toolbar that
    // wraps to three lines — is taller than the body it sits in (605px into
    // 600), so the Column overflowed by 5px and the register was never laid
    // out. The header now scrolls with the rows instead.
    expect(tester.takeException(), isNull);

    // Not merely in the tree: the row can be brought fully into view by the
    // page's own scroll.
    await scrollToRow(tester, '7');
    final row = tester.getRect(find.byKey(DirectoryScreen.rowKey('7')));
    final viewport = tester.view.physicalSize.height / tester.view.devicePixelRatio;
    expect(row.top, greaterThanOrEqualTo(0));
    expect(row.bottom, lessThanOrEqualTo(viewport));
    expect(tester.takeException(), isNull);
  });

  testWidgets('the Org Unit filter sends orgUnitId, chosen by browsing the tree', (tester) async {
    final wire = FakeWire(
      people: PeopleWire(
        employees: [employeeJson('7', 'E-7', 'Alice Nguyen')],
      ),
      sites: [siteJson('1', 'HCM', 'Ho Chi Minh')],
      orgUnits: {
        null: [orgUnitJson('10', 'Assembly')],
      },
    );
    await openDirectory(tester, wire);

    await tapIn(tester, find.byKey(DirectoryScreen.orgUnitFilterKey));
    expect(find.byKey(DirectoryOrgUnitFilterDialog.rowKey('10')), findsOneWidget);
    await tapIn(tester, find.byKey(DirectoryOrgUnitFilterDialog.rowKey('10')));

    expect(find.byType(DirectoryOrgUnitFilterDialog), findsNothing);
    expect(wire.employeeRequests.last['orgUnitId'], '10');
    expect(find.text('Assembly'), findsOneWidget);
  });

  testWidgets('clearing the Org Unit filter sends no orgUnitId', (tester) async {
    final wire = FakeWire(
      people: PeopleWire(
        employees: [employeeJson('7', 'E-7', 'Alice Nguyen')],
      ),
      sites: [siteJson('1', 'HCM', 'Ho Chi Minh')],
      orgUnits: {
        null: [orgUnitJson('10', 'Assembly')],
      },
    );
    await openDirectory(tester, wire);

    await tapIn(tester, find.byKey(DirectoryScreen.orgUnitFilterKey));
    await tapIn(tester, find.byKey(DirectoryOrgUnitFilterDialog.rowKey('10')));
    expect(wire.employeeRequests.last['orgUnitId'], '10');

    await tapIn(tester, find.byKey(DirectoryScreen.orgUnitFilterKey));
    await tapIn(tester, find.byKey(DirectoryOrgUnitFilterDialog.allOrgUnitsKey));

    expect(wire.employeeRequests.last['orgUnitId'], isNull);
    expect(find.text('All Org Units'), findsOneWidget);
  });

  testWidgets('the job role filter sends jobRoleId', (tester) async {
    final wire = FakeWire(
      people: PeopleWire(
        employees: [employeeJson('7', 'E-7', 'Alice Nguyen')],
        jobRoles: [jobRoleJson('20', 'WELD', 'Welder')],
      ),
    );
    await openDirectory(tester, wire);

    await tapIn(tester, find.byKey(DirectoryScreen.jobRoleFilterKey));
    await tapIn(tester, find.text('Welder').last);

    expect(wire.employeeRequests.last['jobRoleId'], '20');
  });

  testWidgets('the departed toggle sends includeDeparted=true and reveals the Departed row',
      (tester) async {
    final wire = FakeWire(
      people: PeopleWire(
        employees: [
          employeeJson('7', 'E-7', 'Alice Nguyen'),
          employeeJson('8', 'E-8', 'Bao Tran', isActive: false),
        ],
      ),
    );
    await openDirectory(tester, wire);

    expect(find.text('Bao Tran'), findsNothing);

    await tapIn(tester, find.byKey(DirectoryScreen.includeDepartedKey));

    expect(wire.employeeRequests.last['includeDeparted'], 'true');
    expect(find.text('Bao Tran'), findsOneWidget);
    expect(find.byKey(DirectoryScreen.departedChipKey('8')), findsOneWidget);
    expect(find.byKey(DirectoryScreen.departedChipKey('7')), findsNothing);
  });

  testWidgets(
      'a row opens the Employee detail Screen: the Assignment history, current distinguished '
      'from past, and skills', (tester) async {
    final wire = FakeWire(
      people: PeopleWire(
        employees: [employeeJson('7', 'E-7', 'Alice Nguyen')],
        employeeDetails: {
          '7': employeeDetailJson(
            '7',
            'E-7',
            'Alice Nguyen',
            jobRole: {'id': '5', 'code': 'WELD', 'name': 'Welder'},
            assignments: [
              employeeAssignmentJson(
                '100',
                orgUnitId: '10',
                orgUnitName: 'Assembly',
                jobRoleId: '5',
                jobRoleName: 'Welder',
                isCurrent: true,
                effectiveFrom: '2024-06-01',
              ),
              employeeAssignmentJson(
                '99',
                orgUnitId: '11',
                orgUnitName: 'Line 1',
                isCurrent: false,
                effectiveFrom: '2022-01-01',
                effectiveTo: '2024-06-01',
              ),
            ],
            skills: [employeeSkillJson('200', '30', 'WELD-CERT', 'Welding Certificate')],
          ),
        },
      ),
    );
    // Tall enough to build every section: the header now also names the
    // direct manager, which wraps the subtitle onto more lines.
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(800, 900);
    addTearDown(tester.view.reset);
    await openDirectory(tester, wire);

    await tapIn(tester, find.byKey(DirectoryScreen.rowKey('7')));

    expect(find.byType(EmployeeDetailScreen), findsOneWidget);
    expect(find.text('Alice Nguyen'), findsOneWidget);
    expect(find.byKey(EmployeeDetailScreen.assignmentRowKey('100')), findsOneWidget);
    expect(find.byKey(EmployeeDetailScreen.assignmentRowKey('99')), findsOneWidget);
    // The current Assignment is distinguished; the past one is not.
    expect(find.byKey(EmployeeDetailScreen.currentAssignmentKey('100')), findsOneWidget);
    expect(find.byKey(EmployeeDetailScreen.currentAssignmentKey('99')), findsNothing);
    expect(find.text('Assembly · Welder'), findsOneWidget);
    expect(find.text('Line 1'), findsOneWidget);
    // The skills held.
    expect(find.byKey(EmployeeDetailScreen.skillChipKey('30')), findsOneWidget);
    expect(find.text('Welding Certificate'), findsOneWidget);
  });

  testWidgets(
      'a lapsed qualification is shown as lapsed, not omitted, isLapsed read off the wire',
      (tester) async {
    final wire = FakeWire(
      people: PeopleWire(
        employees: [employeeJson('7', 'E-7', 'Alice Nguyen')],
        employeeDetails: {
          '7': employeeDetailJson(
            '7',
            'E-7',
            'Alice Nguyen',
            skills: [
              employeeSkillJson('200', '30', 'WELD-CERT', 'Welding Certificate'),
              // isLapsed: true sent explicitly (issue #91) — the server now
              // derives it, so this fixture is not something the client could
              // work out from expiresOn alone: PeopleApi._isLapsed is gone, so
              // if this were read any other way the row would show current.
              employeeSkillJson('201', '31', 'FORK', 'Forklift', expiresOn: '2000-01-01', isLapsed: true),
            ],
          ),
        },
      ),
    );
    await openDirectory(tester, wire);
    await tapIn(tester, find.byKey(DirectoryScreen.rowKey('7')));

    // The current one carries no lapsed marker.
    expect(find.byKey(EmployeeDetailScreen.skillChipKey('30')), findsOneWidget);
    expect(find.byKey(EmployeeDetailScreen.lapsedSkillChipKey('30')), findsNothing);
    // The expired one is distinguished, not left out.
    expect(find.byKey(EmployeeDetailScreen.skillChipKey('31')), findsOneWidget);
    expect(find.byKey(EmployeeDetailScreen.lapsedSkillChipKey('31')), findsOneWidget);
    expect(find.text('Forklift · Lapsed'), findsOneWidget);
  });

  testWidgets('the list rows render the Org Unit and the job role', (tester) async {
    final wire = FakeWire(
      people: PeopleWire(
        employees: [
          employeeJson(
            '7',
            'E-7',
            'Alice Nguyen',
            orgUnit: {'id': '10', 'name': 'Assembly'},
            jobRole: {'id': '5', 'name': 'Welder'},
          ),
          // No current Assignment and no defaultOrgUnitId either — reads as
          // having no job role, not a blank the reader has to interpret
          // (issue #91's own criterion).
          employeeJson('8', 'E-8', 'Bao Tran'),
        ],
      ),
    );
    await openDirectory(tester, wire);

    expect(find.text('Welder · Assembly'), findsOneWidget);
    expect(find.text('No job role'), findsOneWidget);
  });

  testWidgets("a Member reaches their own record via My record, with no edit control on it",
      (tester) async {
    final wire = FakeWire(
      role: Roles.operator,
      people: PeopleWire(
        employees: [employeeJson('9', 'E-9', 'Operator One')],
        employeeDetails: {
          'me': employeeDetailJson('9', 'E-9', 'Operator One'),
        },
      ),
    );
    await openDirectory(tester, wire);

    await tapIn(tester, find.byKey(DirectoryScreen.myRecordKey));

    expect(find.byType(EmployeeDetailScreen), findsOneWidget);
    expect(find.text('Operator One'), findsOneWidget);
    expect(wire.requests, contains('GET /api/people/employees/me'));
    // No edit affordance anywhere on this Screen — writes are a separate
    // ticket, and a Member must see none even once they land.
    expect(find.byIcon(Icons.edit), findsNothing);
    expect(find.widgetWithText(FilledButton, 'Edit'), findsNothing);
    expect(find.widgetWithText(OutlinedButton, 'Edit'), findsNothing);
  });

  testWidgets('the own-record address works directly too, and reports plainly when there is none',
      (tester) async {
    final wire = FakeWire(role: Roles.operator, people: PeopleWire(employeeDetailStatus: 404));
    await openDirectory(tester, wire, location: '/directory/me');

    expect(find.byKey(EmployeeDetailScreen.failedKey), findsOneWidget);
  });

  testWidgets('the Directory destination is offered to every approved Account, operator included',
      (tester) async {
    final wire = FakeWire(role: Roles.operator, people: PeopleWire(employees: []));
    await openDirectory(tester, wire);

    expect(find.byType(DirectoryScreen), findsOneWidget);
    expect(find.byType(AccessDeniedScreen), findsNothing);
    // 'Directory' also appears as the Screen's own header, so this looks
    // specifically inside the sidebar rather than matching either occurrence.
    expect(
      find.descendant(of: find.byKey(PlatformShell.sidebarKey), matching: find.text('Directory')),
      findsOneWidget,
    );
  });
}
