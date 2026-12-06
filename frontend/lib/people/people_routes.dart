import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../l10n/app_localizations.dart';
import '../people_api.dart';
import '../platform/access_denied_screen.dart';
import '../platform/account_bloc.dart';
import '../platform/auth_gateway.dart';
import '../platform/destinations.dart';
import '../platform/dialog_page.dart';
import '../platform/routes.dart';
import 'accounts_bloc.dart';
import 'accounts_screen.dart';
import 'approval_queue_bloc.dart';
import 'approval_queue_screen.dart';
import 'assessment_create_bloc.dart';
import 'assessment_create_screen.dart';
import 'assessment_detail_bloc.dart';
import 'assessment_detail_screen.dart';
import 'assessment_marking_bloc.dart';
import 'assessment_marking_queue_bloc.dart';
import 'assessment_marking_queue_screen.dart';
import 'assessment_marking_screen.dart';
import 'assessment_questions_bloc.dart';
import 'assessment_questions_screen.dart';
import 'assessment_result_bloc.dart';
import 'assessment_result_screen.dart';
import 'assessment_sitting_bloc.dart';
import 'assessment_sitting_screen.dart';
import 'assessments_bloc.dart';
import 'assessments_screen.dart';
import 'attendance_picker_screen.dart';
import 'attendance_sheet_bloc.dart';
import 'attendance_sheet_screen.dart';
import 'attendance_to_confirm_screen.dart';
import 'cost_rates_bloc.dart';
import 'cost_rates_screen.dart';
import 'directory_bloc.dart';
import 'directory_screen.dart';
import 'employee_detail_bloc.dart';
import 'employee_detail_screen.dart';
import 'job_roles_bloc.dart';
import 'job_roles_screen.dart';
import 'leave_request.dart';
import 'leave_request_cancel_dialog.dart';
import 'leave_request_decision_dialog.dart';
import 'leave_request_form_dialog.dart';
import 'leave_requests_bloc.dart';
import 'leave_requests_screen.dart';
import 'my_signature_screen.dart';
import 'org_unit_admin_bloc.dart';
import 'org_unit_picker_bloc.dart';
import 'org_units_screen.dart';
import 'privacy_acknowledgement_screen.dart';
import 'privacy_notice_screen.dart';
import 'privacy_notice_settings_bloc.dart';
import 'privacy_notice_settings_screen.dart';
import 'product_costs_bloc.dart';
import 'product_costs_screen.dart';
import 'roles_bloc.dart';
import 'roles_screen.dart';
import 'skill_coverage_bloc.dart';
import 'skill_coverage_screen.dart';
import 'skills_bloc.dart';
import 'skills_screen.dart';
import 'training_detail_bloc.dart';
import 'training_detail_screen.dart';
import 'training_form_screen.dart';
import 'training_screen.dart';
import 'training_to_confirm_screen.dart';
import 'worked_hours_bloc.dart';
import 'worked_hours_screen.dart';

/// The People Module's addresses: every Screen and dialog route it owns.
///
/// Mounted by `platform/router.dart`, which composes every Module's routes and
/// knows none of their Screens (ADR-0012). Order inside each list is the
/// order go_router matches in, so a literal path precedes a `:param` sibling.
ModuleRoutes peopleRoutes() => ModuleRoutes(
  outsideShell: <RouteBase>[
    // The personal data notice (Law 91/2025): outside the Shell so a signed-out
    // visitor can read it from the sign-in Screen, and `accountRedirect` lets
    // it through in every account state. No gate: the notice is public.
    GoRoute(
      path: Routes.privacyNotice,
      builder: (context, state) => const PrivacyNoticeScreen(),
    ),
    // Where an approved Account is held until it has acknowledged the current
    // notice version; `accountRedirect` sends it here and moves it on.
    GoRoute(
      path: Routes.privacyAcknowledgement,
      builder: (context, state) => const PrivacyAcknowledgementScreen(),
    ),
    // The Training record's printed form (issue #292) — the plant's bilingual
    // sheet at its own address, printable from the browser.
    //
    // **Outside the Shell, deliberately**, for the CAPA report's reason: a
    // form declared inside the Shell would carry the sidebar, the brand header
    // and the account footer onto the printed page. A sibling `GoRoute` rather
    // than a child of the record's own route, because the routes inside the
    // Shell would not match it and because a child would be wrapped in the
    // Shell; it is declared here, before the Shell, with the other addresses
    // reached without chrome.
    //
    // No gate of its own either: reading a Training record is a platform-wide
    // read for every active Account (ADR-0009), and the server alone decides
    // whether a draft is visible (404 for a caller who could not send it, which
    // the form renders as its missing state, "No such Training record"). A
    // form that refused a reader would be a second, stricter rule for the
    // record's own Screen.
    GoRoute(
      path: '${Routes.training}/:id/form',
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        // Sealed-state type narrowing, not a per-Screen access check — the
        // same line the CAPA report takes.
        if (account is! AccountApproved) return const SizedBox.shrink();
        final id = state.pathParameters['id']!;
        return BlocProvider<TrainingDetailBloc>(
          // Keyed on the record this form is of: go_router reuses a route's
          // page when the pattern matches, so without a key moving from one
          // form to another would repaint the first record's form.
          key: ValueKey<String>('training-form-$id'),
          create: (context) => TrainingDetailBloc(
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(TrainingDetailRequested(id)),
          child: TrainingFormScreen(trainingRecordId: id),
        );
      },
    ),
  ],
  insideShell: <RouteBase>[
    // Offered to every approved Account (AC1) — unlike every other
    // route below, there is no per-Screen role check here at all:
    // ADR-0009 is exactly the decision that the Directory is not a
    // secret, and `destinationsFor` (destinations.dart) already offers
    // it to every role by leaving `roles` unset.
    GoRoute(
      path: Routes.directory,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return BlocProvider<DirectoryBloc>(
          create: (context) => DirectoryBloc(
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const DirectoryStarted()),
          // The four write routes are `requireAdmin`, not Org-Unit-scoped
          // (ADR-0009) — issue #87 — so this is a role check, the same
          // shape `account.account.role != Roles.admin` already gates
          // the Approvals/Accounts routes below with, just offered
          // in-Screen here rather than as a whole-Screen refusal, since
          // the Directory itself stays open to every role.
          child: DirectoryScreen(isAdmin: account.account.role == Roles.admin),
        );
      },
    ),
    // One Employee's record, reached from a Directory row
    // (`/directory/:id`) or from "My record" (`/directory/me`) — the
    // literal segment `me` is not a real Employee id, but Employee ids
    // are opaque strings to this router either way, so `EmployeeDetail
    // Screen`/`EmployeeDetailBloc` are what tell the two apart (null
    // employeeId means "my own record"), the same trick directory-
    // routes.js's own GET /employees/me plays against GET
    // /employees/:id on the server.
    GoRoute(
      path: '${Routes.directory}/:id',
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        final rawId = state.pathParameters['id'];
        final employeeId = rawId == null || rawId == 'me' ? null : rawId;
        return BlocProvider<EmployeeDetailBloc>(
          create: (context) => EmployeeDetailBloc(
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(EmployeeDetailRequested(employeeId: employeeId)),
          child: EmployeeDetailScreen(
            employeeId: employeeId,
            isAdmin: account.account.role == Roles.admin,
            // Not a role check (issue #88, ADR-0010): the assign route
            // sits behind write scope on the destination Org Unit, so
            // this offers the action to any caller who can write
            // *somewhere* — the same coarse signal
            // `Routes.workOrders`'s own `canAssignWorkOrder` already
            // reads off `orgUnitScope` below.
            canAssign: account.account.orgUnitScope.canWriteSomewhere,
            canAnonymise: account.account.permissions.contains(anonymiseEmployeePermission),
          ),
        );
      },
    ),
    // One Employee's worked hours (issue #263) — the per-Employee
    // summary reached from a button on the Employee's own detail Screen
    // (`/directory/:employeeId/work-hours`), nested under the directory
    // detail route the way `/attendance/to-confirm` nests under the
    // Attendance Destination (see `worked_hours_screen.dart`'s own
    // header). A distinct, more specific path, so register order does
    // not matter against `:id` above (different segment counts never
    // collide). Offered to every approved Account, the same openness
    // the directory detail route itself has: the route is an open read
    // (ADR-0009 — an Employee's work record is not a secret), so a
    // role check here would gate a door the server never closes.
    GoRoute(
      path: '${Routes.directory}/:employeeId/work-hours',
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        final employeeId = state.pathParameters['employeeId']!;
        return BlocProvider<WorkedHoursBloc>(
          create: (context) => WorkedHoursBloc(
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
            employeeId: employeeId,
          )..add(const WorkedHoursStarted()),
          child: WorkedHoursScreen(employeeId: employeeId),
        );
      },
    ),
    // The Attendance picker (issue #249) — chooses an Org Unit and a
    // production day, then opens one of that day's shift instances'
    // sheets. Offered to every approved Account, the same openness
    // `Routes.directory`/`Routes.jobRoles` above already have: reading
    // a sheet needs only visibility of the Site (issue #249's own
    // criterion), which the server decides per shift instance, so a
    // role check here would gate a door the route itself opens wider.
    GoRoute(
      path: Routes.attendance,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return const AttendancePickerScreen();
      },
    ),
    // The attendance-to-confirm worklist (issue #250) — its own
    // address nested under the Attendance Destination rather than a
    // second sidebar entry (see `attendance_to_confirm_screen.dart`'s
    // own header for why). Registered ahead of the
    // `:shiftInstanceId` route immediately below so the literal
    // segment `to-confirm` is never captured as a shift instance id.
    // Offered to every approved Account, the same openness
    // `Routes.attendance` above already has: the list is
    // self-scoped to the caller's own edit Grants server-side
    // (`attendance-routes.js`'s own header on `GET
    // /attendance-to-confirm`), so a role check here would gate a
    // door the route itself never refuses — an Account with no
    // write Grant anywhere simply reads an empty list back.
    GoRoute(
      path: '${Routes.attendance}/to-confirm',
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return const AttendanceToConfirmScreen();
      },
    ),
    // The shift's attendance sheet itself (issue #249), reached from
    // the picker above or linked to directly. [canRecord] is the same
    // coarse "can write somewhere" signal `Routes.directory`'s own
    // `canAssign` reads off `orgUnitScope` just above — the server is
    // the real per-Org-Unit gate either way (403
    // `OUTSIDE_GRANTED_ORG_UNITS`).
    GoRoute(
      path: '${Routes.attendance}/:shiftInstanceId',
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        final shiftInstanceId = state.pathParameters['shiftInstanceId']!;
        return BlocProvider<AttendanceSheetBloc>(
          create: (context) => AttendanceSheetBloc(
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(AttendanceSheetRequested(shiftInstanceId)),
          child: AttendanceSheetScreen(
            shiftInstanceId: shiftInstanceId,
            canRecord: account.account.orgUnitScope.canWriteSomewhere,
          ),
        );
      },
    ),
    // The Training record register (issue #287, ADR-0043). Offered to
    // every approved Account: the register is an open read (ADR-0009)
    // and the server alone decides which drafts a caller may see.
    // [canRaise] is the same coarse "can write somewhere" signal the
    // attendance sheet's `canRecord` reads — the server is the real
    // per-Org-Unit gate (403 `OUTSIDE_GRANTED_ORG_UNITS`).
    GoRoute(
      path: Routes.training,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return TrainingScreen(canRaise: account.account.orgUnitScope.canWriteSomewhere);
      },
    ),
    // A Trainee's own outstanding answers (issue #289) — a nested
    // address under the Training Destination, not a second sidebar
    // entry. Declared BEFORE `/training/:id` on purpose: go_router
    // matches in declaration order, so the other order reads the literal
    // segment `to-confirm` as a record id and renders the record's
    // "not found" in place of the queue (the same order
    // `/attendance/to-confirm` keeps above `/attendance/:shiftInstanceId`).
    // Offered to every approved Account: the server answers an Account
    // linked to no Employee with an empty list, not a refusal.
    GoRoute(
      path: Routes.trainingToConfirm,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return const TrainingToConfirmScreen();
      },
    ),
    // The caller's own Signature (issue #317). Offered to every approved
    // Account: the mark is the person's own, so there is no role to gate
    // on, and the server answers an Account linked to no Employee as
    // having none.
    GoRoute(
      path: Routes.mySignature,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return const MySignatureScreen();
      },
    ),
    // One Training record. It MUST stay below `/training/to-confirm`
    // above (see the comment there).
    // The Bloc is keyed on the id in the address: go_router reuses a
    // route's page when the pattern matches, so without the key,
    // moving from one record to another would keep showing the first.
    GoRoute(
      path: '${Routes.training}/:id',
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        final id = state.pathParameters['id']!;
        return BlocProvider<TrainingDetailBloc>(
          key: ValueKey<String>(id),
          create: (context) => TrainingDetailBloc(
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(TrainingDetailRequested(id)),
          child: TrainingDetailScreen(
            trainingRecordId: id,
            orgUnitScope: account.account.orgUnitScope,
            employeeId: account.account.employeeId,
          ),
        );
      },
    ),
    // The job role catalogue (issue #88, ADR-0005's shared catalogue).
    // Offered to every approved Account, unlike Approvals/Assets/Work
    // orders/Accounts below: `GET /job-roles` carries no admin or scope
    // check at all (job-role-routes.js's own header), the same
    // openness `Routes.directory` above already has and for the same
    // reason (ADR-0009's "a plant directory is not a secret" applies
    // just as well to reference data everyone needs to read). Only the
    // write affordances inside `JobRolesScreen` are gated to `isAdmin`.
    GoRoute(
      path: Routes.jobRoles,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return BlocProvider<JobRolesBloc>(
          create: (context) => JobRolesBloc(
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const JobRolesStarted()),
          child: JobRolesScreen(isAdmin: account.account.role == Roles.admin),
        );
      },
    ),
    // Sites and the Org Unit tree (issue #90). Offered to every approved
    // Account, the same openness `Routes.jobRoles`/`Routes.skills` above
    // already have: neither `GET /sites` nor `GET .../org-units` carries
    // a role check of its own (ADR-0009). Only the write affordances
    // inside `OrgUnitsScreen` are gated — creating a root Org Unit to
    // `isAdmin` (ADR-0008), everything else to the server's own scope
    // check. Two Blocs, deliberately: `OrgUnitPickerBloc` for the tree
    // itself, unchanged from what the Approval flow's own picker already
    // uses; `OrgUnitAdminBloc` for every write and the search/import
    // queries that Bloc was never built to hold (`org_units_screen.dart`'s
    // own header has the fuller reasoning).
    GoRoute(
      path: Routes.orgUnits,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return MultiBlocProvider(
          providers: [
            BlocProvider<OrgUnitPickerBloc>(
              create: (context) => OrgUnitPickerBloc(
                peopleApi: context.read<PeopleApi>(),
                authGateway: context.read<AuthGateway>(),
              )..add(const OrgUnitPickerStarted()),
            ),
            BlocProvider<OrgUnitAdminBloc>(
              create: (context) => OrgUnitAdminBloc(
                peopleApi: context.read<PeopleApi>(),
                authGateway: context.read<AuthGateway>(),
              ),
            ),
          ],
          child: OrgUnitsScreen(isAdmin: account.account.role == Roles.admin),
        );
      },
    ),
    // The skill catalogue (issue #89). Offered to every approved
    // Account, the same openness `Routes.jobRoles` above already has
    // and for the same reason: `GET /skills` carries no admin or scope
    // check of its own (skill-routes.js's own header). Only the write
    // affordances inside `SkillsScreen` are gated to `isAdmin`.
    GoRoute(
      path: Routes.skills,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return BlocProvider<SkillsBloc>(
          create: (context) => SkillsBloc(
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const SkillsStarted()),
          child: SkillsScreen(isAdmin: account.account.role == Roles.admin),
        );
      },
    ),
    // Leave requests (issue #265). Offered to every approved Account —
    // anyone may ask for leave. The "To decide" view is offered only to
    // an administrator or a holder of an edit Grant somewhere
    // (`canWriteSomewhere`, which is true for `everywhere`); whether a
    // given row may be decided or cancelled is the server's answer on
    // the row. A `ShellRoute` so `LeaveRequestsBloc` is created once and
    // shared by the Screen and its four dialogs (ADR-0021). A decision
    // address starts the Bloc in "To decide", so a refresh on
    // `/leave-requests/:id/approve` still finds its request.
    ShellRoute(
      builder: (context, state, child) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const AccessDeniedScreen();
        final path = state.uri.path;
        final deciding = account.account.orgUnitScope.canWriteSomewhere &&
            (path.endsWith('/approve') || path.endsWith('/reject'));
        return BlocProvider<LeaveRequestsBloc>(
          create: (context) => LeaveRequestsBloc(
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(
              LeaveRequestsStarted(
                view: deciding ? LeaveRequestView.toDecide : LeaveRequestView.mine,
              ),
            ),
          child: child,
        );
      },
      routes: [
        GoRoute(
          path: Routes.leaveRequests,
          builder: (context, state) {
            final account = context.watch<AccountBloc>().state;
            if (account is! AccountApproved) return const SizedBox.shrink();
            return LeaveRequestsScreen(canDecide: account.account.orgUnitScope.canWriteSomewhere);
          },
          routes: [
            // Each dialog reads the Bloc through a `BlocBuilder` inside its
            // own builder: a `DialogRoute` keeps the builder it was
            // created with, so a state captured in `pageBuilder` would
            // leave a dialog opened by address stuck on its loading
            // placeholder. They resolve once, when the list first loads
            // (`buildWhen`): a decision or cancellation changes the row
            // under the dialog, which must stay put to close itself.
            GoRoute(
              path: 'new',
              pageBuilder: (context, state) => DialogPage<void>(
                key: state.pageKey,
                builder: (dialogContext) => BlocBuilder<LeaveRequestsBloc, LeaveRequestsState>(
                  buildWhen: (before, _) => before is! LeaveRequestsLoaded,
                  builder: (context, list) {
                    if (list is! LeaveRequestsLoaded) {
                      return const AlertDialog(
                        key: LeaveRequestFormDialog.loadingKey,
                        content: SizedBox(
                          height: 80,
                          child: Center(child: CircularProgressIndicator()),
                        ),
                      );
                    }
                    return const LeaveRequestFormDialog();
                  },
                ),
              ),
            ),
            for (final action in const ['approve', 'reject'])
              GoRoute(
                path: ':id/$action',
                pageBuilder: (context, state) {
                  final id = state.pathParameters['id']!;
                  return DialogPage<void>(
                    key: state.pageKey,
                    builder: (dialogContext) => BlocBuilder<LeaveRequestsBloc, LeaveRequestsState>(
                      buildWhen: (before, _) => before is! LeaveRequestsLoaded,
                      builder: (context, list) {
                        if (list is! LeaveRequestsLoaded) {
                          return const AlertDialog(
                            key: LeaveRequestDecisionDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        final request = list.requestById(id);
                        if (request == null || !request.canDecide) {
                          return AlertDialog(
                            key: LeaveRequestDecisionDialog.notFoundKey,
                            content: Text(
                              AppLocalizations.of(context).routerLeaveNotDecidable,
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.of(dialogContext).pop(),
                                child: Text(AppLocalizations.of(context).commonBack),
                              ),
                            ],
                          );
                        }
                        return LeaveRequestDecisionDialog(
                          request: request,
                          approve: action == 'approve',
                        );
                      },
                    ),
                  );
                },
              ),
            GoRoute(
              path: ':id/cancel',
              pageBuilder: (context, state) {
                final id = state.pathParameters['id']!;
                return DialogPage<void>(
                  key: state.pageKey,
                  builder: (dialogContext) => BlocBuilder<LeaveRequestsBloc, LeaveRequestsState>(
                    buildWhen: (before, _) => before is! LeaveRequestsLoaded,
                    builder: (context, list) {
                      if (list is! LeaveRequestsLoaded) {
                        return const AlertDialog(
                          key: LeaveRequestCancelDialog.loadingKey,
                          content: SizedBox(
                            height: 80,
                            child: Center(child: CircularProgressIndicator()),
                          ),
                        );
                      }
                      final request = list.requestById(id);
                      if (request == null || !request.canCancel) {
                        return AlertDialog(
                          key: LeaveRequestCancelDialog.notFoundKey,
                          content: Text(
                            AppLocalizations.of(context).routerLeaveNotCancellable,
                          ),
                          actions: [
                            TextButton(
                              onPressed: () => Navigator.of(dialogContext).pop(),
                              child: Text(AppLocalizations.of(context).commonBack),
                            ),
                          ],
                        );
                      }
                      return LeaveRequestCancelDialog(request: request);
                    },
                  ),
                );
              },
            ),
          ],
        ),
      ],
    ),
    // Assessments (issue #588). `/assessments` is the register, and the
    // Question bank, a new Assessment's form and one Attempt's sitting sit
    // beneath it. `/assessments/questions` and `/assessments/new` are
    // literal children declared before `:id`-shaped ones, so Express-style
    // ambiguity cannot arise — go_router matches the literal first when
    // both are declared, and `new` has no id-shaped sibling anyway.
    GoRoute(
      path: Routes.assessments,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const AccessDeniedScreen();
        final held = account.account.permissions;
        // The same fallback `Routes.roles` makes: a response that carried
        // no codes is a client older than this Screen, and the roles the
        // seed gives the codes to are the door then.
        final mayOpen = held.isEmpty ||
            held.contains(destinationPermissions[Routes.assessments]);
        if (!mayOpen) return const AccessDeniedScreen();
        final mayChange = held.isEmpty
            ? ModuleRoles.maintenance.contains(account.account.role)
            : held.contains(assessmentChangePermission);
        return BlocProvider<AssessmentsBloc>(
          create: (context) => AssessmentsBloc(
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
            mayChange: mayChange,
            mayMark: held.isEmpty
                ? ModuleRoles.maintenance.contains(account.account.role)
                : held.contains(assessmentMarkPermission),
          )..add(const AssessmentsStarted()),
          child: const AssessmentsScreen(),
        );
      },
      routes: [
        GoRoute(
          path: 'questions',
          builder: (context, state) {
            final account = context.watch<AccountBloc>().state;
            if (account is! AccountApproved) return const AccessDeniedScreen();
            final held = account.account.permissions;
            // The same fallback `Routes.roles` makes: a response that
            // carried no codes is a client older than this Screen, and
            // the roles the seed gives the codes to are the door then.
            final mayOpen = held.isEmpty ||
                held.contains(destinationPermissions[Routes.assessments]);
            if (!mayOpen) return const AccessDeniedScreen();
            final mayChange = held.isEmpty
                ? ModuleRoles.maintenance.contains(account.account.role)
                : held.contains(assessmentBankPermission);
            return BlocProvider<AssessmentQuestionsBloc>(
              create: (context) => AssessmentQuestionsBloc(
                peopleApi: context.read<PeopleApi>(),
                authGateway: context.read<AuthGateway>(),
                mayChange: mayChange,
              )..add(const AssessmentQuestionsStarted()),
              child: const AssessmentQuestionsScreen(),
            );
          },
        ),
        GoRoute(
          path: 'new',
          builder: (context, state) {
            final account = context.watch<AccountBloc>().state;
            if (account is! AccountApproved) return const AccessDeniedScreen();
            final held = account.account.permissions;
            final mayCreate = held.isEmpty
                ? ModuleRoles.maintenance.contains(account.account.role)
                : held.contains(assessmentChangePermission);
            if (!mayCreate) return const AccessDeniedScreen();
            return BlocProvider<AssessmentCreateBloc>(
              create: (context) => AssessmentCreateBloc(
                peopleApi: context.read<PeopleApi>(),
                authGateway: context.read<AuthGateway>(),
              )..add(const AssessmentCreateStarted()),
              child: const AssessmentCreateScreen(),
            );
          },
        ),
        GoRoute(
          path: 'marking',
          builder: (context, state) {
            final account = context.watch<AccountBloc>().state;
            if (account is! AccountApproved) return const AccessDeniedScreen();
            final held = account.account.permissions;
            final mayMark = held.isEmpty
                ? ModuleRoles.maintenance.contains(account.account.role)
                : held.contains(assessmentMarkPermission);
            if (!mayMark) return const AccessDeniedScreen();
            return BlocProvider<AssessmentMarkingQueueBloc>(
              create: (context) => AssessmentMarkingQueueBloc(
                peopleApi: context.read<PeopleApi>(),
                authGateway: context.read<AuthGateway>(),
              )..add(const AssessmentMarkingQueueStarted()),
              child: const AssessmentMarkingQueueScreen(),
            );
          },
        ),
        // One Assessment's detail (slice 6). A literal-free, one-segment
        // path, declared after every literal sibling above it as
        // `/training/:id` follows `/training/to-confirm`. The Bloc is
        // keyed on the id so moving between Assessments re-reads.
        GoRoute(
          path: ':id',
          builder: (context, state) {
            final account = context.watch<AccountBloc>().state;
            if (account is! AccountApproved) return const AccessDeniedScreen();
            final held = account.account.permissions;
            final mayOpen = held.isEmpty ||
                held.contains(destinationPermissions[Routes.assessments]);
            if (!mayOpen) return const AccessDeniedScreen();
            final mayChange = held.isEmpty
                ? ModuleRoles.maintenance.contains(account.account.role)
                : held.contains(assessmentChangePermission);
            final id = state.pathParameters['id']!;
            return BlocProvider<AssessmentDetailBloc>(
              key: ValueKey<String>('assessment-detail-$id'),
              create: (context) => AssessmentDetailBloc(
                peopleApi: context.read<PeopleApi>(),
                authGateway: context.read<AuthGateway>(),
                assessmentId: id,
                mayChange: mayChange,
              )..add(const AssessmentDetailStarted()),
              child: const AssessmentDetailScreen(),
            );
          },
        ),
        GoRoute(
          path: ':id/attempts/:attemptId/marking',
          builder: (context, state) {
            final account = context.watch<AccountBloc>().state;
            if (account is! AccountApproved) return const AccessDeniedScreen();
            final held = account.account.permissions;
            final mayMark = held.isEmpty
                ? ModuleRoles.maintenance.contains(account.account.role)
                : held.contains(assessmentMarkPermission);
            if (!mayMark) return const AccessDeniedScreen();
            return BlocProvider<AssessmentMarkingBloc>(
              create: (context) => AssessmentMarkingBloc(
                peopleApi: context.read<PeopleApi>(),
                authGateway: context.read<AuthGateway>(),
                attemptId: state.pathParameters['attemptId']!,
              )..add(AssessmentMarkingStarted(state.pathParameters['attemptId']!)),
              child: AssessmentMarkingScreen(
                assessmentId: state.pathParameters['id']!,
                attemptId: state.pathParameters['attemptId']!,
              ),
            );
          },
        ),
        GoRoute(
          path: ':id/attempts/:attemptId/result',
          builder: (context, state) {
            final account = context.watch<AccountBloc>().state;
            if (account is! AccountApproved) return const AccessDeniedScreen();
            final held = account.account.permissions;
            final mayOpen = held.isEmpty ||
                held.contains(destinationPermissions[Routes.assessments]);
            if (!mayOpen) return const AccessDeniedScreen();
            return BlocProvider<AssessmentResultBloc>(
              create: (context) => AssessmentResultBloc(
                peopleApi: context.read<PeopleApi>(),
                authGateway: context.read<AuthGateway>(),
                attemptId: state.pathParameters['attemptId']!,
              )..add(AssessmentResultStarted(state.pathParameters['attemptId']!)),
              child: AssessmentResultScreen(
                assessmentId: state.pathParameters['id']!,
                attemptId: state.pathParameters['attemptId']!,
              ),
            );
          },
        ),
        GoRoute(
          path: ':id/attempts/:attemptId/sit',
          builder: (context, state) {
            final account = context.watch<AccountBloc>().state;
            if (account is! AccountApproved) return const AccessDeniedScreen();
            final held = account.account.permissions;
            final maySit = held.isEmpty ||
                held.contains(assessmentSitPermission);
            if (!maySit) return const AccessDeniedScreen();
            return BlocProvider<AssessmentSittingBloc>(
              create: (context) => AssessmentSittingBloc(
                peopleApi: context.read<PeopleApi>(),
                authGateway: context.read<AuthGateway>(),
              )..add(AssessmentSittingStarted(state.pathParameters['attemptId']!)),
              child: AssessmentSittingScreen(
                assessmentId: state.pathParameters['id']!,
                attemptId: state.pathParameters['attemptId']!,
              ),
            );
          },
        ),
      ],
    ),
    // The two cost catalogues (issue #252): the rates an hour is costed
    // at, and what one unit of a Product is costed at. Not role-gated
    // here, the same shape `Routes.injuryTypes`/`Routes.bodyParts` take:
    // neither read carries an admin or scope check of its own
    // (cost-rate-routes.js/product-cost-routes.js), so a Screen-level
    // refusal would close a door the route itself opens. What IS
    // administrator-only is the **Destination** — a plant's labour rates
    // are commercially sensitive in a way a job role list is not — and
    // the write affordances inside each Screen.
    GoRoute(
      path: Routes.costRates,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return BlocProvider<CostRatesBloc>(
          create: (context) => CostRatesBloc(
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const CostRatesStarted()),
          child: CostRatesScreen(isAdmin: account.account.role == Roles.admin),
        );
      },
    ),
    GoRoute(
      path: Routes.productCosts,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return BlocProvider<ProductCostsBloc>(
          create: (context) => ProductCostsBloc(
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const ProductCostsStarted()),
          child: ProductCostsScreen(isAdmin: account.account.role == Roles.admin),
        );
      },
    ),
    // A Site's skill coverage (issue #89, AC6) — administrator only,
    // and deliberately a per-Screen access check here rather than only
    // an omission from the sidebar: `GET .../skill-coverage` is
    // narrower than every other Site-shaped read in this Module
    // (skill-routes.js's own header), the same reasoning
    // `Routes.approvals`/`Routes.accounts` below already carry into
    // this router.
    GoRoute(
      path: Routes.skillCoverage,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved || account.account.role != Roles.admin) {
          return const AccessDeniedScreen();
        }
        return BlocProvider<SkillCoverageBloc>(
          create: (context) => SkillCoverageBloc(
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const SkillCoverageStarted()),
          child: const SkillCoverageScreen(),
        );
      },
    ),
    GoRoute(
      path: Routes.approvals,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        // Unlike the sealed-state narrowing above, this *is* a per-Screen
        // access check: the redirect table decides who is admitted, not
        // what each role earns once admitted. Leaving the destination out
        // of the sidebar hides the door; this is what locks it, for a
        // caller who types the address.
        if (account is! AccountApproved || account.account.role != Roles.admin) {
          return const AccessDeniedScreen();
        }
        return BlocProvider<ApprovalQueueBloc>(
          // Scoped to this route, not to the app the way AccountBloc is:
          // the queue is one Screen's reading of the server, and it
          // should be re-read on arrival rather than restored stale.
          create: (context) => ApprovalQueueBloc(
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const ApprovalQueueRequested()),
          child: const ApprovalQueueScreen(),
        );
      },
    ),
    GoRoute(
      path: Routes.accounts,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        // The same per-Screen access check the Approval queue makes, for
        // the same reason: leaving the destination out of the sidebar
        // hides the door, this locks it for a caller who types the
        // address.
        if (account is! AccountApproved || account.account.role != Roles.admin) {
          return const AccessDeniedScreen();
        }
        return BlocProvider<AccountsBloc>(
          create: (context) => AccountsBloc(
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const AccountsRequested()),
          child: AccountsScreen(selfAccountId: account.account.id),
        );
      },
    ),
    // What an Account may do (issue #492, ADR-0061): the permission
    // catalogue and the editable groups that carry it. The same
    // per-Screen check the two above make — the sidebar omits the door,
    // this locks it for a caller who types the address — and it is asked
    // of the permission code rather than the role string, which is what
    // makes delegated role administration a server-side decision later
    // rather than a second release of this router.
    //
    // The fallback is the Shell's own (`destinationsFor`): a response
    // that carried no codes is a client older than this Screen, and the
    // administrator role is then the door, exactly as it was before the
    // codes existed. Without it, an empty list would lock out the very
    // Account the server admits.
    GoRoute(
      path: Routes.roles,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const AccessDeniedScreen();
        final mayOpen = account.account.permissions.isEmpty
            ? account.account.role == Roles.admin
            : account.account.permissions.contains(rolesPermission);
        if (!mayOpen) return const AccessDeniedScreen();
        return BlocProvider<RolesBloc>(
          create: (context) => RolesBloc(
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const RolesStarted()),
          child: const RolesScreen(),
        );
      },
    ),
    // The personal data notice's facts (Law 91/2025). The Roles check's shape:
    // the sidebar omits the door, this locks the address. The fallback is the
    // Shell's own: a response without codes means the administrator role.
    GoRoute(
      path: Routes.privacyNoticeSettings,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const AccessDeniedScreen();
        final mayOpen = account.account.permissions.isEmpty
            ? account.account.role == Roles.admin
            : account.account.permissions.contains(privacyNoticeChangePermission);
        if (!mayOpen) return const AccessDeniedScreen();
        return BlocProvider<PrivacyNoticeSettingsBloc>(
          create: (context) => PrivacyNoticeSettingsBloc(
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const PrivacyNoticeSettingsStarted()),
          child: const PrivacyNoticeSettingsScreen(),
        );
      },
    ),
  ],
);
