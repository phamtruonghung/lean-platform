/// Home (issue #101): a role-scoped "your work" surface, with the wire faked
/// — the one client seam (ADR-0012). The real app, the real router, the real
/// Blocs, `MockClient` at the HTTP boundary and `FakeAuthGateway` at the auth
/// boundary.
///
/// What these tests claim and what they do not: that the right cards appear
/// for a given role, that a role earning neither section renders the
/// deliberate empty state rather than a blank Screen, that each card carries
/// to the right address, and that one section's own failure or loading never
/// hides the other's. Not that the server enforces who earns what — that is
/// proved wherever each read's own Screen test already proves it
/// (`work_orders_test.dart`, `approval_queue_test.dart`), and neither
/// substitutes for the other.
library;

import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/home_screen.dart';
import 'package:lean_platform/maintenance/work_orders_screen.dart';
import 'package:lean_platform/people/approval_queue_screen.dart';
import 'package:lean_platform/people/assessment_marking_queue_screen.dart';
import 'package:lean_platform/people/assessment_marking_screen.dart';
import 'package:lean_platform/people/assessment_sitting_screen.dart';
import 'package:lean_platform/actions/actions_screen.dart';
import 'package:lean_platform/platform/destinations.dart';
import 'package:lean_platform/theme.dart';
import 'package:lean_platform/widgets/skeleton_list.dart';

import 'harness.dart';

FakeWire wireWith({
  String role = Roles.admin,
  Map<String, dynamic>? orgUnitScope,
  List<Map<String, dynamic>>? sites,
  Map<String, List<Map<String, dynamic>>>? workOrders,
  int workOrdersStatus = 200,
  List<Map<String, dynamic>>? queue,
  int queueStatus = 200,
  Map<String, List<Map<String, dynamic>>>? actions,
  // The caller's own Employee record, under the key `/employees/me` is served
  // from. Absent by default, which is the Account-with-no-link case the card
  // has its own wording for (`employeeDetailStatus` 404s it).
  Map<String, Map<String, dynamic>>? employeeDetails,
  int employeeDetailStatus = 200,
  String employeeDetailMessage = 'This Account has no linked Employee record',
  List<String> mePermissions = const <String>[],
  List<Map<String, dynamic>>? myAssessmentAttempts,
  int myAssessmentAttemptsStatus = 200,
  List<Map<String, dynamic>>? assessmentMarkingQueue,
  int assessmentMarkingQueueStatus = 200,
}) =>
    FakeWire(
      role: role,
      orgUnitScope: orgUnitScope,
      sites: sites ?? [siteJson('1', 'HCM', 'Ho Chi Minh')],
      maintenance: MaintenanceWire(
        workOrders: workOrders ?? {'1': []},
        workOrdersStatus: workOrdersStatus,
      ),
      people: PeopleWire(
        queue: queue ?? [],
        queueStatus: queueStatus,
        employeeDetails: employeeDetails ?? const {},
        employeeDetailStatus: employeeDetailStatus,
        employeeDetailMessage: employeeDetailMessage,
      ),
      actionsWire: ActionsWire(
        actions: actions ?? {'1': []},
      ),
      mePermissions: mePermissions,
    )
      ..myAssessmentAttempts = myAssessmentAttempts ?? []
      ..myAssessmentAttemptsStatus = myAssessmentAttemptsStatus
      ..assessmentMarkingQueue = assessmentMarkingQueue ?? []
      ..assessmentMarkingQueueStatus = assessmentMarkingQueueStatus;

void main() {
  testWidgets('an operator sees what is assigned to them and nothing else, and their Account '
      'carries no Employee link — which the card says rather than showing a zero', (tester) async {
    // Issue #185. Home used to have a deliberate no-cards empty state for this
    // role (#99 user story 6); the Actions Destination belongs to every role
    // (ADR-0032), so there is no such role left and this card is what an
    // operator's Home shows instead.
    final wire = wireWith(role: Roles.operator);
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

    // The welcome line survives from the placeholder this Screen used to be —
    // still rendered above the cards by every role alike.
    expect(find.text('Welcome, A B'), findsOneWidget);
    expect(find.text('admin@b.c · operator'), findsOneWidget);
    expect(find.byKey(HomeScreen.myActionsCardKey), findsOneWidget);
    expect(find.text('Assigned to you'), findsOneWidget);
    expect(find.byKey(HomeScreen.openWorkOrdersCardKey), findsNothing);
    expect(find.byKey(HomeScreen.unassignedCardKey), findsNothing);
    expect(find.byKey(HomeScreen.approvalsCardKey), findsNothing);
    // A zero would be a lie here: the Account cannot be assigned anything at
    // all until it is linked to an Employee.
    expect(
      find.textContaining('not linked to an Employee record, so no Action can be assigned'),
      findsOneWidget,
    );
    // The reads this section makes, and no others: the caller's own Employee,
    // and nothing beyond it — with no link there is no owner to filter by, so
    // the Sites and the log are not read at all. (The default fixture serves
    // `/employees/me` the way the server does for this Account: a 404 saying
    // 'This Account has no linked Employee record'.)
    expect(wire.requests, [
      'GET /api/people/me',
      'GET /api/people/privacy-notice/acknowledgement',
      'GET /api/people/employees/me',
      // The Training-to-confirm card (issue #289) is read for every role.
      'GET /api/people/training/to-confirm',
      // The Assessments section (permissions empty = may sit) reads `/mine`.
      'GET /api/people/assessment-attempts/mine',
    ]);
  });

  testWidgets('an Account link to an Employee turns the card into a count of what is assigned',
      (tester) async {
    final wire = wireWith(
      role: Roles.operator,
      employeeDetails: {'me': employeeDetailJson('7', 'EMP-007', 'Nour Haddad')},
      actions: {
        '1': [
          actionJson('501', 'AC-HCM-2026-00001', 'Guard keeps working loose'),
          actionJson('502', 'AC-HCM-2026-00002', 'Pallet wrapper jams'),
        ],
      },
    );
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

    expect(find.byKey(HomeScreen.myActionsCardKey), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    expect(find.text('Open Actions whose owner is you'), findsOneWidget);
    // The read names the caller's own Employee: what is counted is what is
    // assigned to *them*, not what the Site holds (ADR-0009 lets the register
    // return everything). Asserted on the recorded URI — the fake's own
    // `requests` list records paths without their query.
    expect(wire.actionReads, isNotEmpty);
    expect(wire.actionReads.last.queryParameters['ownerEmployeeId'], '7');
  });

  testWidgets('the assigned-to-you card carries to the action log', (tester) async {
    final wire = wireWith(
      role: Roles.operator,
      employeeDetails: {'me': employeeDetailJson('7', 'EMP-007', 'Nour Haddad')},
    );
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

    await tapIn(tester, find.byKey(HomeScreen.myActionsCardKey));

    expect(find.byType(ActionsScreen), findsOneWidget);
  });

  testWidgets('a failed read of what is assigned to you is its own failure, and hides nothing',
      (tester) async {
    final wire = wireWith(
      role: Roles.admin,
      employeeDetailStatus: 503,
      employeeDetailMessage: 'The Directory is unavailable',
      queue: [pendingJson('7', 'new@b.c', DateTime.now())],
    );
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

    expect(find.text('Your Actions are unavailable'), findsOneWidget);
    expect(find.text('The Directory is unavailable'), findsOneWidget);
    // The Approvals section read on regardless.
    expect(find.byKey(HomeScreen.approvalsCardKey), findsOneWidget);

    // And its own retry asks again, rather than reloading the whole Screen.
    await tapIn(tester, find.byKey(HomeScreen.myActionsRetryKey));
    expect(wire.requests.where((r) => r.contains('employees/me')).length, 2);
  });

  testWidgets(
      'a supervisor sees only the Work order cards, scoped to their own Org Units, and the '
      'awaiting-assignment card says so rather than claiming completeness', (tester) async {
    final wire = wireWith(
      role: Roles.supervisor,
      orgUnitScope: {'everywhere': false, 'grants': [scopeGrantJson('10')]},
      workOrders: {
        '1': [
          // Unassigned, and on the granted Org Unit: counted.
          workOrderJson('101', 'WO-101', 'Belt is slipping', orgUnitId: '10'),
          // Unassigned, but on an Org Unit this Grant does not reach — the
          // wire here reports a reach of only '10' (no `orgUnitIds`), so '11'
          // is outside it and is not counted. A Grant that *did* reach '11'
          // would count it; see the beneath-a-grant test below.
          workOrderJson('102', 'WO-102', 'Guard is loose', orgUnitId: '11'),
          // Already has an assignee: open, but not "awaiting assignment".
          workOrderJson('103', 'WO-103', 'Bearing noise', orgUnitId: '10', assignedTo: '9', assigneeName: 'Jo'),
        ],
      },
    );
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

    expect(find.byKey(HomeScreen.openWorkOrdersCardKey), findsOneWidget);
    expect(find.byKey(HomeScreen.unassignedCardKey), findsOneWidget);
    expect(find.byKey(HomeScreen.approvalsCardKey), findsNothing);
    expect(find.text('Open work orders'), findsOneWidget);
    expect(find.text('3'), findsOneWidget);
    expect(find.text('Awaiting assignment'), findsOneWidget);
    expect(find.text('1'), findsOneWidget);
    // A scoped Account must never be told it is seeing every unassigned Work
    // order — it is only seeing what its Grants reach. Since issue #110 that
    // reach includes everything beneath a granted Org Unit, so the old "not
    // what sits beneath them" caveat is gone and the card says what the number
    // truly is (`HomeWorkSummary.unassignedCount`'s own doc comment).
    expect(find.text('On the Org Units granted to you, and everything beneath them'), findsOneWidget);
    expect(find.text('Open, with nobody holding them yet'), findsNothing);
  });

  testWidgets(
      'a Work order beneath a granted Org Unit is counted — the awaiting-assignment number reaches '
      'downward the way the Grant does (issue #110)', (tester) async {
    final wire = wireWith(
      role: Roles.supervisor,
      orgUnitScope: {
        'everywhere': false,
        'grants': [
          scopeGrantJson('10', orgUnitIds: ['10', '11']),
        ],
      },
      workOrders: {
        '1': [
          // On the granted Org Unit itself.
          workOrderJson('101', 'WO-101', 'Belt is slipping', orgUnitId: '10'),
          // Beneath the granted Org Unit — the case the old count dropped.
          workOrderJson('102', 'WO-102', 'Guard is loose', orgUnitId: '11'),
          // Outside the Grant's reach: still not counted.
          workOrderJson('103', 'WO-103', 'Bearing noise', orgUnitId: '12'),
        ],
      },
    );
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

    expect(find.byKey(HomeScreen.unassignedCardKey), findsOneWidget);
    // 101 and 102 count; 103 does not.
    expect(find.text('2'), findsOneWidget);
    expect(
      find.text('On the Org Units granted to you, and everything beneath them'),
      findsOneWidget,
    );
  });

  testWidgets('an administrator sees both the Work order cards and the Approvals card, and the '
      'awaiting-assignment card claims completeness — their scope really is everywhere',
      (tester) async {
    final wire = wireWith(
      workOrders: {
        '1': [workOrderJson('101', 'WO-101', 'Belt is slipping')],
      },
      queue: [pendingJson('7', 'new@b.c', DateTime.now())],
    );
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

    expect(find.byKey(HomeScreen.openWorkOrdersCardKey), findsOneWidget);
    expect(find.byKey(HomeScreen.unassignedCardKey), findsOneWidget);
    expect(find.byKey(HomeScreen.approvalsCardKey), findsOneWidget);
    expect(find.text('Accounts awaiting Approval'), findsOneWidget);
    // An administrator's own scope is `everywhere` (default in this harness),
    // so unlike the supervisor above, the unscoped wording is honest here.
    expect(find.text('Open, with nobody holding them yet'), findsOneWidget);
    expect(
      find.text('On the Org Units granted to you, and everything beneath them'),
      findsNothing,
    );
  });

  testWidgets('the open Work orders card carries to the Work orders Destination', (tester) async {
    final wire = wireWith(workOrders: {'1': [workOrderJson('101', 'WO-101', 'Belt is slipping')]});
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

    await tapIn(tester, find.byKey(HomeScreen.openWorkOrdersCardKey));

    expect(find.byType(WorkOrdersScreen), findsOneWidget);
  });

  testWidgets('the awaiting-assignment card carries to the Work orders Destination too', (tester) async {
    final wire = wireWith(workOrders: {'1': [workOrderJson('101', 'WO-101', 'Belt is slipping')]});
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

    await tapIn(tester, find.byKey(HomeScreen.unassignedCardKey));

    expect(find.byType(WorkOrdersScreen), findsOneWidget);
  });

  testWidgets('the Approvals card carries to the Approval queue Destination', (tester) async {
    final wire = wireWith(queue: [pendingJson('7', 'new@b.c', DateTime.now())]);
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

    await tapIn(tester, find.byKey(HomeScreen.approvalsCardKey));

    expect(find.byType(ApprovalQueueScreen), findsOneWidget);
  });

  testWidgets('a failed Work order read renders the shared failure state, without hiding a '
      'working Approvals count', (tester) async {
    final wire = wireWith(
      workOrdersStatus: 503,
      queue: [pendingJson('7', 'new@b.c', DateTime.now())],
    );
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

    expect(find.byKey(HomeScreen.workRetryKey), findsOneWidget);
    expect(find.text('Work orders are unavailable'), findsOneWidget);
    expect(find.byKey(HomeScreen.openWorkOrdersCardKey), findsNothing);
    // The Approvals section is untouched by the Work order section's own
    // failure — it loaded fine and still shows its count.
    expect(find.byKey(HomeScreen.approvalsCardKey), findsOneWidget);
    expect(find.text('1'), findsOneWidget);

    wire.workOrdersStatus = 200;
    wire.workOrders = {
      '1': [workOrderJson('101', 'WO-101', 'Belt is slipping')],
    };
    await tapIn(tester, find.byKey(HomeScreen.workRetryKey));

    expect(find.byKey(HomeScreen.workRetryKey), findsNothing);
    expect(find.byKey(HomeScreen.openWorkOrdersCardKey), findsOneWidget);
  });

  testWidgets('a failed Approvals read renders the shared failure state, without hiding a '
      'working Work order count', (tester) async {
    final wire = wireWith(
      workOrders: {
        '1': [workOrderJson('101', 'WO-101', 'Belt is slipping')],
      },
      queueStatus: 503,
    );
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

    expect(find.byKey(HomeScreen.approvalsRetryKey), findsOneWidget);
    expect(find.byKey(HomeScreen.approvalsCardKey), findsNothing);
    expect(find.byKey(HomeScreen.openWorkOrdersCardKey), findsOneWidget);
  });

  testWidgets('the Work order section shows the shared skeleton while its own read is in flight, '
      'without waiting on the Approvals section', (tester) async {
    final wire = wireWith(
      workOrders: {'1': []},
      queue: [pendingJson('7', 'new@b.c', DateTime.now())],
    )..workOrdersGate = Completer<void>();
    await pumpApp(
      tester,
      gateway: FakeAuthGateway(accessToken: 'a-token'),
      client: wire.client,
      settle: false,
    );

    expect(find.byType(SkeletonGrid), findsWidgets);
    expect(find.byKey(HomeScreen.openWorkOrdersCardKey), findsNothing);
    // The Approvals section does not wait on the gated Work order read.
    expect(find.byKey(HomeScreen.approvalsCardKey), findsOneWidget);

    wire.workOrdersGate!.complete();
    await tester.pumpAndSettle();

    expect(find.byKey(HomeScreen.openWorkOrdersCardKey), findsOneWidget);
  });

  // The cards are one grid (issue #188). What these tests claim is the geometry
  // a reader can see — cards side by side at equal widths and equal heights, a
  // next row starting at the left edge the previous one did, a lone card
  // filling its own row instead of sitting at a column width, and one column
  // when the page is narrow — never a particular pixel value beyond the surface
  // each test pins for itself.
  //
  // The window width is what makes a column count here, and it is not the page
  // width: the Shell takes 260px of it above its own 700px breakpoint and 64px
  // below it, so a 1200px window leaves Home its full 900px page and a 620px
  // window leaves it ~500px. Both numbers are asserted through what renders
  // rather than recomputed here, so a Shell width change fails these tests as a
  // layout change rather than silently re-flowing the grid.

  /// The four cards an administrator's Home carries, at a window wide enough
  /// for Home's own 900px page — the surface the grid is judged on.
  Future<FakeWire> pumpWideAdminHome(WidgetTester tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 1400);
    addTearDown(tester.view.reset);

    final wire = wireWith(
      workOrders: {
        '1': [workOrderJson('101', 'WO-101', 'Belt is slipping')],
      },
      queue: [pendingJson('7', 'new@b.c', DateTime.now())],
    );
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);
    return wire;
  }

  testWidgets('each Module group lays its cards two across, one left edge, and groups stack',
      (tester) async {
    await pumpWideAdminHome(tester);

    // Three Module groups (#395), in card order: Actions (one card), Maintenance
    // (the Work order pair), People (Approvals, then Training to confirm).
    final myActions = tester.getRect(find.byKey(HomeScreen.myActionsCardKey));
    final openOrders = tester.getRect(find.byKey(HomeScreen.openWorkOrdersCardKey));
    final unassigned = tester.getRect(find.byKey(HomeScreen.unassignedCardKey));
    final approvals = tester.getRect(find.byKey(HomeScreen.approvalsCardKey));
    final training = tester.getRect(find.byKey(HomeScreen.trainingToConfirmCardKey));

    // Equal widths within a row: two columns of the same 900px page.
    expect(unassigned.width, openOrders.width);
    expect(training.width, approvals.width);
    expect(approvals.width, openOrders.width);

    // Equal heights within a row, although one card's context line is three
    // times the length of its neighbour's — a row shares the height of its
    // tallest card rather than leaving a ragged bottom edge.
    expect(unassigned.height, openOrders.height);
    expect(training.height, approvals.height);

    // One left edge: each row's first card starts where the page's content does,
    // and the second column sits right of the first at the same top.
    expect(openOrders.left, myActions.left);
    expect(approvals.left, myActions.left);
    expect(unassigned.left, greaterThan(openOrders.right));
    expect(unassigned.top, openOrders.top);
    expect(training.left, greaterThan(approvals.right));
    expect(training.top, approvals.top);

    // Groups stack in card order, and each heading sits above its own first card.
    expect(openOrders.top, greaterThan(myActions.bottom));
    expect(approvals.top, greaterThan(unassigned.bottom));
    final maintenanceHeading = tester.getRect(find.byKey(HomeScreen.groupKey('Maintenance')));
    expect(maintenanceHeading.left, myActions.left);
    expect(maintenanceHeading.bottom, lessThan(openOrders.top));
    expect(tester.getRect(find.byKey(HomeScreen.groupKey('People'))).left, myActions.left);
  });

  testWidgets("a group's lone card fills its row rather than sitting at a column width",
      (tester) async {
    // An administrator's Home carries five cards (#289) in three groups: the
    // Actions group holds one, so it takes the whole row; Maintenance and
    // People hold two each.
    await pumpWideAdminHome(tester);

    // Half of Home's 900px page would be ~420px; the whole content box is 852.
    expect(tester.getSize(find.byKey(HomeScreen.myActionsCardKey)).width, greaterThan(800));
    expect(tester.getSize(find.byKey(HomeScreen.trainingToConfirmCardKey)).width, lessThan(500));
  });

  testWidgets('a narrow page lays the cards out in one column', (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(620, 1600);
    addTearDown(tester.view.reset);

    final wire = wireWith(
      workOrders: {
        '1': [workOrderJson('101', 'WO-101', 'Belt is slipping')],
      },
      queue: [pendingJson('7', 'new@b.c', DateTime.now())],
    );
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

    final left = tester.getTopLeft(find.byKey(HomeScreen.myActionsCardKey)).dx;
    for (final key in [
      HomeScreen.openWorkOrdersCardKey,
      HomeScreen.unassignedCardKey,
      HomeScreen.approvalsCardKey,
      HomeScreen.trainingToConfirmCardKey,
    ]) {
      expect(tester.getTopLeft(find.byKey(key)).dx, left);
    }
    // One column means each card is the full content width, not half of it.
    expect(
      tester.getSize(find.byKey(HomeScreen.openWorkOrdersCardKey)).width,
      tester.getSize(find.byKey(HomeScreen.myActionsCardKey)).width,
    );
    expect(
      tester.getTopLeft(find.byKey(HomeScreen.unassignedCardKey)).dy,
      greaterThan(tester.getTopLeft(find.byKey(HomeScreen.openWorkOrdersCardKey)).dy),
    );
  });

  // The stat tile and the header (issue #375). What these claim is what a
  // person sees and does: a rule under the header, a quieter zero, a hover fill
  // and a keyboard ring that really draw, motion that obeys reduced motion, and
  // a 320px window that overflows nowhere.

  /// An administrator whose only open Work order is already assigned: Open work
  /// orders reads 1 and Awaiting assignment reads 0, so one Home carries a real
  /// number and a zero side by side.
  Future<void> pumpOneAndZero(WidgetTester tester, {Size size = const Size(1200, 1400)}) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final wire = wireWith(
      workOrders: {
        '1': [workOrderJson('101', 'WO-101', 'Belt', assignedTo: '9', assigneeName: 'Jo')],
      },
    );
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);
  }

  Text countIn(WidgetTester tester, Key card, String count) => tester.widget<Text>(
        find.descendant(of: find.byKey(card), matching: find.text(count)),
      );

  testWidgets('a hairline rule sits under the email and role line, above the grid, from the '
      "title's left edge", (tester) async {
    await pumpOneAndZero(tester);

    final title = tester.getTopLeft(find.text('Welcome, A B'));
    final line = tester.getBottomLeft(find.text('admin@b.c · admin'));
    final rule = find.byKey(HomeScreen.headerRuleKey);
    expect(rule, findsOneWidget);
    expect(tester.getTopLeft(rule).dy, greaterThanOrEqualTo(line.dy));
    expect(tester.getTopLeft(rule).dy,
        lessThan(tester.getTopLeft(find.byKey(HomeScreen.myActionsCardKey)).dy));
    expect(tester.getTopLeft(rule).dx, title.dx);
    expect(tester.getSize(rule).height, 1);
  });

  testWidgets('the greeting is a semantic header', (tester) async {
    await pumpOneAndZero(tester);
    final handle = tester.ensureSemantics();
    expect(
      tester.getSemantics(find.text('Welcome, A B')),
      matchesSemantics(label: 'Welcome, A B', isHeader: true),
    );
    handle.dispose();
  });

  testWidgets('a zero count is quieter than a real one, and its card still has its label, '
      'caption and link', (tester) async {
    await pumpOneAndZero(tester);
    final palette = AppColors.of(tester.element(find.byType(Scaffold).first));

    final real = countIn(tester, HomeScreen.openWorkOrdersCardKey, '1').style!;
    final zero = countIn(tester, HomeScreen.unassignedCardKey, '0').style!;
    expect(zero.fontSize!, lessThan(real.fontSize!));
    expect(zero.fontWeight!.value, lessThan(real.fontWeight!.value));
    expect(zero.color, palette.textMuted);

    final zeroCard = find.byKey(HomeScreen.unassignedCardKey);
    expect(find.descendant(of: zeroCard, matching: find.text('Awaiting assignment')), findsOneWidget);
    expect(find.descendant(of: zeroCard, matching: find.text('Open, with nobody holding them yet')),
        findsOneWidget);
    await tapIn(tester, zeroCard);
    expect(find.byType(WorkOrdersScreen), findsOneWidget);
  });

  testWidgets('every tile shows a chevron, and hovering one paints the row hover fill',
      (tester) async {
    await pumpOneAndZero(tester);
    final palette = AppColors.of(tester.element(find.byType(Scaffold).first));
    final card = find.byKey(HomeScreen.openWorkOrdersCardKey);

    expect(find.descendant(of: card, matching: find.byIcon(Icons.chevron_right)), findsOneWidget);
    expect(find.byIcon(Icons.chevron_right), findsNWidgets(find.byType(Card).evaluate().length));

    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    addTearDown(mouse.removePointer);
    await mouse.addPointer(location: Offset.zero);
    await tester.pump();
    final ink = find.descendant(of: card, matching: find.byType(InkWell));
    final material = tester.renderObject(
      find.descendant(of: find.descendant(of: card, matching: find.byType(Card)), matching: find.byType(Material)).first,
    );
    expect(material, isNot(paints..rrect(color: palette.rowHoverFill)));

    await mouse.moveTo(tester.getCenter(card));
    await tester.pumpAndSettle();
    expect(material, paints..rrect(color: palette.rowHoverFill));
    expect(tester.widget<InkWell>(ink).hoverColor, palette.rowHoverFill);
  });

  testWidgets('a keyboard focus draws a two pixel ring and moves nothing', (tester) async {
    FocusManager.instance.highlightStrategy = FocusHighlightStrategy.alwaysTraditional;
    addTearDown(() => FocusManager.instance.highlightStrategy = FocusHighlightStrategy.automatic);
    await pumpOneAndZero(tester);
    final palette = AppColors.of(tester.element(find.byType(Scaffold).first));
    final key = HomeScreen.openWorkOrdersCardKey;
    final cardOf = find.descendant(of: find.byKey(key), matching: find.byType(Card));

    RoundedRectangleBorder shape() => tester.widget<Card>(cardOf).shape! as RoundedRectangleBorder;
    expect(tester.widget<Card>(cardOf).shape, isNull);
    final before = tester.getSize(cardOf);

    var focused = false;
    for (var i = 0; i < 80 && !focused; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      // The ring itself is the signal: `AppStatTile` draws it by swapping the
      // card's shape when its own ink well takes keyboard focus, so the ring
      // appearing *is* the tile having focus — no widget-internal node read.
      focused = tester.widget<Card>(cardOf).shape != null;
    }
    expect(focused, isTrue, reason: 'Tab never reached the card');

    expect(shape().side.color, palette.focusRing);
    expect(shape().side.width, 2);
    expect(tester.getSize(cardOf), before);
  });

  testWidgets('the hover fade is 200ms, nothing under reduced motion, and there is no ink ripple',
      (tester) async {
    await pumpOneAndZero(tester);
    Finder tileOf(Key key) => find.descendant(of: find.byKey(key), matching: find.byType(InkWell));
    final tile = tester.widget<InkWell>(tileOf(HomeScreen.myActionsCardKey));
    expect(tile.hoverDuration, const Duration(milliseconds: 200));
    // A ripple runs far longer than the 150-250ms a tile's motion is held to,
    // and takes no notice of the reduced-motion setting.
    expect(tile.splashFactory, NoSplash.splashFactory);

    tester.platformDispatcher.accessibilityFeaturesTestValue =
        const FakeAccessibilityFeatures(disableAnimations: true);
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpAndSettle();
    expect(tester.widget<InkWell>(tileOf(HomeScreen.myActionsCardKey)).hoverDuration,
        Duration.zero);
  });

  testWidgets('no tile overflows at a 320px window', (tester) async {
    await pumpOneAndZero(tester, size: const Size(320, 1800));

    expect(tester.takeException(), isNull);
    for (final key in [
      HomeScreen.myActionsCardKey,
      HomeScreen.openWorkOrdersCardKey,
      HomeScreen.unassignedCardKey,
    ]) {
      expect(tester.getRect(find.byKey(key)).right, lessThanOrEqualTo(320));
    }
  });

  // Issue #395: the page's two-column switch now reads the text scale as well as
  // the box (`AppBreakpoints.effective`), so these three cases pin the geometry
  // a reader can measure at the two ends of the width range and at twice the
  // text — not that the page merely renders.

  /// Home for an administrator at [size] and [textScale], wires settled.
  Future<void> pumpHomeAt(WidgetTester tester, Size size, {double textScale = 1.0}) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = size;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    final wire = wireWith(
      workOrders: {
        '1': [workOrderJson('101', 'WO-101', 'Belt is slipping')],
      },
      queue: [pendingJson('7', 'new@b.c', DateTime.now())],
    );
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);
    await tester.pumpAndSettle();
  }

  testWidgets('at a 1280px window the groups still run two across, one column per pair',
      (tester) async {
    await pumpHomeAt(tester, const Size(1280, 1600));

    final openOrders = tester.getRect(find.byKey(HomeScreen.openWorkOrdersCardKey));
    final unassigned = tester.getRect(find.byKey(HomeScreen.unassignedCardKey));
    final approvals = tester.getRect(find.byKey(HomeScreen.approvalsCardKey));

    // A pair shares a row: same top, the second card starting right of the
    // first — and the next group begins below both of them.
    expect(unassigned.top, openOrders.top);
    expect(unassigned.left, greaterThan(openOrders.right));
    expect(approvals.left, openOrders.left);
    expect(approvals.top, greaterThan(unassigned.bottom));

    // Home's page is still 900 wide inside a 1280 window, however much room the
    // Shell gives it: the page is capped, so the content box is the same width
    // as it was at 1200.
    expect(openOrders.left, approvals.left);
    expect(unassigned.right - openOrders.left, lessThanOrEqualTo(900));
  });

  testWidgets('at a 700px window every card is one column wide and stacked', (tester) async {
    await pumpHomeAt(tester, const Size(700, 2000));

    final myActions = tester.getRect(find.byKey(HomeScreen.myActionsCardKey));
    final openOrders = tester.getRect(find.byKey(HomeScreen.openWorkOrdersCardKey));
    final unassigned = tester.getRect(find.byKey(HomeScreen.unassignedCardKey));

    // One column: one left edge, one width, each card under the one before it.
    expect(openOrders.left, myActions.left);
    expect(unassigned.left, myActions.left);
    expect(openOrders.width, myActions.width);
    expect(unassigned.width, myActions.width);
    expect(openOrders.top, greaterThan(myActions.bottom));
    expect(unassigned.top, greaterThan(openOrders.bottom));

    // Nothing runs off the page, and every group heading keeps the same edge.
    expect(unassigned.right, lessThanOrEqualTo(700));
    expect(tester.getTopLeft(find.byKey(HomeScreen.groupKey('Maintenance'))).dx, myActions.left);
  });

  testWidgets('at twice the text a 1280px window gives one column, and nothing is lost',
      (tester) async {
    await pumpHomeAt(tester, const Size(1280, 2400), textScale: 2.0);

    final openOrders = tester.getRect(find.byKey(HomeScreen.openWorkOrdersCardKey));
    final unassigned = tester.getRect(find.byKey(HomeScreen.unassignedCardKey));
    final approvals = tester.getRect(find.byKey(HomeScreen.approvalsCardKey));

    // 852px of content at 200% text is compared against 640 * 2 = 1280, so the
    // pair stacks instead of squeezing two tiles into one row.
    expect(unassigned.top, greaterThan(openOrders.bottom));
    expect(unassigned.left, openOrders.left);
    expect(openOrders.width, unassigned.width);
    expect(approvals.top, greaterThan(unassigned.bottom));

    // Every card and every heading is still on the page, and nothing overflowed.
    expect(tester.takeException(), isNull);
    for (final key in [
      HomeScreen.myActionsCardKey,
      HomeScreen.openWorkOrdersCardKey,
      HomeScreen.unassignedCardKey,
      HomeScreen.approvalsCardKey,
      HomeScreen.trainingToConfirmCardKey,
    ]) {
      expect(find.byKey(key), findsOneWidget);
      expect(tester.getRect(find.byKey(key)).right, lessThanOrEqualTo(1280));
    }
  });

  testWidgets('every count at zero says nothing is waiting, once every section has loaded',
      (tester) async {
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1200, 1400);
    addTearDown(tester.view.reset);
    final wire = wireWith(
      // A linked Employee, so the assigned-to-you section is a real zero rather
      // than the "no Employee record" wording it has its own card for.
      employeeDetails: {'me': employeeDetailJson('9', 'E-9', 'A B')},
    );
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

    expect(find.byKey(HomeScreen.nothingWaitingKey), findsOneWidget);
    // The tiles stay: the counts and the links are still why the page exists.
    expect(find.byKey(HomeScreen.myActionsCardKey), findsOneWidget);
    expect(find.byKey(HomeScreen.openWorkOrdersCardKey), findsOneWidget);
    // And the line sits under the header, above the first group's heading.
    expect(
      tester.getTopLeft(find.byKey(HomeScreen.nothingWaitingKey)).dy,
      lessThan(tester.getTopLeft(find.byKey(HomeScreen.groupKey('Actions'))).dy),
    );
  });

  testWidgets('one count above zero withdraws the nothing-waiting line', (tester) async {
    await pumpOneAndZero(tester);

    expect(find.byKey(HomeScreen.nothingWaitingKey), findsNothing);
  });

  testWidgets('a section still in flight withdraws it too — the page cannot claim nothing awaits',
      (tester) async {
    final wire = wireWith(queue: [])..workOrdersGate = Completer<void>();
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client,
        settle: false);

    // The sections that have answered are all zero, but one has not answered
    // yet — so the page says nothing rather than claiming nothing is waiting.
    expect(find.byKey(HomeScreen.nothingWaitingKey), findsNothing);

    wire.workOrdersGate!.complete();
    await tester.pumpAndSettle();
    // This Account has no Employee record to own an Action, and nothing else is
    // pending: the line appears once the last read answers, because it is true.
    expect(find.byKey(HomeScreen.nothingWaitingKey), findsOneWidget);
  });

  group('Assessments assigned to me', () {
    final attempts = [
      assessmentAttemptJson(31,
          assessmentId: '5',
          assessmentNumber: 'AS-2',
          assessmentTitle: 'Cutting basics',
          processName: 'Cutting',
          dueOn: '2026-12-05'),
      assessmentAttemptJson(32,
          assessmentId: '6',
          assessmentNumber: 'AS-1',
          assessmentTitle: 'Press safety',
          status: 'in_progress',
          startedAt: '2026-11-26T08:00:00Z',
          deadlineAt: '2026-11-26T09:00:00Z'),
      assessmentAttemptJson(33,
          assessmentId: '7', assessmentNumber: 'AS-3', assessmentTitle: 'Old one', status: 'submitted'),
    ];

    testWidgets('two open Attempts show as two cards, the running one first, and a tap sits it',
        (tester) async {
      final wire = wireWith(
        role: Roles.operator,
        mePermissions: [assessmentSitPermission],
        myAssessmentAttempts: attempts,
      );
      await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

      expect(find.byKey(HomeScreen.groupKey('Assessments')), findsOneWidget);
      expect(find.byKey(HomeScreen.assessmentCardKey('31')), findsOneWidget);
      expect(find.byKey(HomeScreen.assessmentCardKey('32')), findsOneWidget);
      expect(find.byKey(HomeScreen.assessmentCardKey('33')), findsNothing);
      // The default window is one column, so "first" is "higher up".
      expect(
        tester.getTopLeft(find.byKey(HomeScreen.assessmentCardKey('32'))).dy,
        lessThan(tester.getTopLeft(find.byKey(HomeScreen.assessmentCardKey('31'))).dy),
      );
      expect(find.textContaining('In progress — finish by'), findsOneWidget);
      expect(find.text('AS-2 · Cutting · due 2026-12-05'), findsOneWidget);
      // Placed right after the Actions group.
      expect(
        tester.getTopLeft(find.byKey(HomeScreen.groupKey('Assessments'))).dy,
        greaterThan(tester.getTopLeft(find.byKey(HomeScreen.groupKey('Actions'))).dy),
      );

      await tapIn(tester, find.byKey(HomeScreen.assessmentCardKey('31')));

      expect(find.byType(AssessmentSittingScreen), findsOneWidget);
    });

    testWidgets('no open Attempt draws no group and no card', (tester) async {
      final wire = wireWith(
        role: Roles.operator,
        mePermissions: [assessmentSitPermission],
        myAssessmentAttempts: [attempts[2]],
      );
      await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

      expect(find.byKey(HomeScreen.groupKey('Assessments')), findsNothing);
      expect(find.byKey(HomeScreen.assessmentCardKey('33')), findsNothing);
      expect(find.byKey(HomeScreen.assessmentsRetryKey), findsNothing);
    });

    testWidgets('a 403 (no Employee) is an empty list, not a failure', (tester) async {
      final wire = wireWith(
        role: Roles.operator,
        mePermissions: [assessmentSitPermission],
        myAssessmentAttemptsStatus: 403,
      );
      await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

      expect(find.byKey(HomeScreen.groupKey('Assessments')), findsNothing);
      expect(find.byKey(HomeScreen.assessmentsRetryKey), findsNothing);
      expect(wire.requests, contains('GET /api/people/assessment-attempts/mine'));
    });

    testWidgets('an Account whose permissions lack the sit code never asks', (tester) async {
      final wire = wireWith(
        role: Roles.operator,
        mePermissions: ['PPL_DIRECTORY_VIEW'],
        myAssessmentAttempts: attempts,
      );
      await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

      expect(find.byKey(HomeScreen.groupKey('Assessments')), findsNothing);
      expect(wire.requests, isNot(contains('GET /api/people/assessment-attempts/mine')));
    });

    testWidgets('a failed read is its own failure, and its retry re-reads', (tester) async {
      final wire = wireWith(
        role: Roles.operator,
        mePermissions: [assessmentSitPermission],
        myAssessmentAttemptsStatus: 500,
      );
      await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

      expect(find.byKey(HomeScreen.assessmentsRetryKey), findsOneWidget);
      expect(find.byKey(HomeScreen.myActionsCardKey), findsOneWidget);
      final before =
          wire.requests.where((r) => r == 'GET /api/people/assessment-attempts/mine').length;

      wire.myAssessmentAttemptsStatus = 200;
      wire.myAssessmentAttempts = attempts;
      await tapIn(tester, find.byKey(HomeScreen.assessmentsRetryKey));

      expect(
        wire.requests.where((r) => r == 'GET /api/people/assessment-attempts/mine').length,
        before + 1,
      );
      expect(find.byKey(HomeScreen.assessmentCardKey('31')), findsOneWidget);
    });
  });

  group('Papers to mark', () {
    const queueRead = 'GET /api/people/assessment-marking';

    Map<String, dynamic> paper(int id, {int other = 0}) => {
          ...assessmentAttemptJson(
            id,
            assessmentId: '5',
            status: 'submitted',
            submittedAt: '2026-11-24T10:15:00.000Z',
            assessmentNumber: 'AS-5',
            assessmentTitle: 'Cutting basics $id',
            otherAnswerCount: other,
          ),
          'employeeName': 'Sitter Person',
        };

    testWidgets('two queued papers show as two cards, and a tap opens the marking', (tester) async {
      final wire = wireWith(
        role: Roles.operator,
        mePermissions: [assessmentMarkPermission],
        assessmentMarkingQueue: [paper(41, other: 2), paper(42)],
      );
      await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

      expect(find.byKey(HomeScreen.groupKey('ToMark')), findsOneWidget);
      expect(find.byKey(HomeScreen.toMarkCardKey('41')), findsOneWidget);
      expect(find.byKey(HomeScreen.toMarkCardKey('42')), findsOneWidget);
      expect(find.byKey(HomeScreen.toMarkAllKey), findsNothing);
      expect(find.textContaining('2 written answers'), findsOneWidget);

      await tapIn(tester, find.byKey(HomeScreen.toMarkCardKey('41')));

      expect(find.byType(AssessmentMarkingScreen), findsOneWidget);
    });

    testWidgets('a long queue shows six papers and a card to the whole queue', (tester) async {
      final wire = wireWith(
        role: Roles.operator,
        mePermissions: [assessmentMarkPermission],
        assessmentMarkingQueue: [for (var i = 41; i < 49; i++) paper(i)],
      );
      await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

      for (var i = 41; i < 47; i++) {
        expect(find.byKey(HomeScreen.toMarkCardKey('$i')), findsOneWidget);
      }
      expect(find.byKey(HomeScreen.toMarkCardKey('47')), findsNothing);
      expect(find.byKey(HomeScreen.toMarkAllKey), findsOneWidget);

      await tapIn(tester, find.byKey(HomeScreen.toMarkAllKey));

      expect(find.byType(AssessmentMarkingQueueScreen), findsOneWidget);
    });

    testWidgets('an empty queue draws no group', (tester) async {
      final wire = wireWith(role: Roles.operator, mePermissions: [assessmentMarkPermission]);
      await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

      expect(find.byKey(HomeScreen.groupKey('ToMark')), findsNothing);
      expect(find.byKey(HomeScreen.toMarkRetryKey), findsNothing);
      expect(wire.requests, contains(queueRead));
    });

    testWidgets('an Account whose permissions lack the mark code never asks', (tester) async {
      final wire = wireWith(
        role: Roles.operator,
        mePermissions: ['PPL_DIRECTORY_VIEW'],
        assessmentMarkingQueue: [paper(41)],
      );
      await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

      expect(find.byKey(HomeScreen.groupKey('ToMark')), findsNothing);
      expect(wire.requests, isNot(contains(queueRead)));
    });

    testWidgets('a 403 is an empty queue, not a failure', (tester) async {
      final wire = wireWith(
        role: Roles.operator,
        mePermissions: [assessmentMarkPermission],
        assessmentMarkingQueueStatus: 403,
      );
      await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

      expect(find.byKey(HomeScreen.groupKey('ToMark')), findsNothing);
      expect(find.byKey(HomeScreen.toMarkRetryKey), findsNothing);
      expect(wire.requests, contains(queueRead));
    });

    testWidgets('a failed read is its own failure, and its retry re-reads', (tester) async {
      final wire = wireWith(
        role: Roles.operator,
        mePermissions: [assessmentMarkPermission],
        assessmentMarkingQueueStatus: 500,
      );
      await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

      expect(find.byKey(HomeScreen.toMarkRetryKey), findsOneWidget);
      expect(find.byKey(HomeScreen.myActionsCardKey), findsOneWidget);
      final before = wire.requests.where((r) => r == queueRead).length;

      wire.assessmentMarkingQueueStatus = 200;
      wire.assessmentMarkingQueue = [paper(41)];
      await tapIn(tester, find.byKey(HomeScreen.toMarkRetryKey));

      expect(wire.requests.where((r) => r == queueRead).length, before + 1);
      expect(find.byKey(HomeScreen.toMarkCardKey('41')), findsOneWidget);
    });
  });
}
