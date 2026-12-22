import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../l10n/app_localizations.dart';
import '../people/people.dart';
import '../platform/access_denied_screen.dart';
import '../platform/account_bloc.dart';
import '../platform/auth_gateway.dart';
import '../platform/destinations.dart';
import '../platform/dialog_page.dart';
import '../platform/floor_device_gateway.dart';
import '../platform/routes.dart';
import 'assets_bloc.dart';
import 'assets_screen.dart';
import 'downtime_bloc.dart';
import 'downtime_screen.dart';
import 'floor_bloc.dart';
import 'floor_screen.dart';
import 'job_plans_bloc.dart';
import 'job_plans_screen.dart';
import 'maintenance_api.dart';
import 'meters_bloc.dart';
import 'meters_screen.dart';
import 'my_requests_bloc.dart';
import 'my_requests_screen.dart';
import 'parts_bloc.dart';
import 'parts_screen.dart';
import 'pm_schedules_bloc.dart';
import 'pm_schedules_screen.dart';
import 'requests_bloc.dart';
import 'requests_screen.dart';
import 'store_stock_bloc.dart';
import 'store_stock_screen.dart';
import 'stores_bloc.dart';
import 'stores_screen.dart';
import 'tier_board_bloc.dart';
import 'tier_board_screen.dart';
import 'work_order.dart';
import 'work_order_assign_dialog.dart';
import 'work_order_cancel_dialog.dart';
import 'work_order_complete_dialog.dart';
import 'work_order_detail_bloc.dart';
import 'work_order_detail_screen.dart';
import 'work_order_dialog_host.dart';
import 'work_order_form_dialog.dart';
import 'work_orders_bloc.dart';
import 'work_orders_screen.dart';

/// The Maintenance Module's addresses: every Screen and dialog route it owns.
///
/// Mounted by `platform/router.dart`, which composes every Module's routes and
/// knows none of their Screens (ADR-0012). Order inside each list is the
/// order go_router matches in, so a literal path precedes a `:param` sibling.
ModuleRoutes maintenanceRoutes() => ModuleRoutes(
  outsideShell: <RouteBase>[
    // The floor surface (issue #77, ADR-0016). A sibling of the Shell, not a
    // child of it and not an entry in its sidebar: a shared device is not an
    // Account, so this Screen is reached at its own address without signing
    // in. `accountRedirect` returns null for it unconditionally, for the same
    // reason. It builds its own Bloc from the device credential rather than
    // from `AccountBloc`, and its body is the whole Screen — no sidebar, no
    // account footer.
    GoRoute(
      path: Routes.floor,
      builder: (context, state) => BlocProvider<FloorBloc>(
        create: (context) => FloorBloc(
          maintenanceApi: context.read<MaintenanceApi>(),
          floorDeviceGateway: context.read<FloorDeviceGateway>(),
        )..add(const FloorStarted()),
        child: const FloorScreen(),
      ),
    ),
  ],
  insideShell: <RouteBase>[
    // The tier board (issue #76). Offered to every approved Account —
    // unlike the Maintenance and administrator routes around it, there is
    // no per-Screen role check here at all: the board's read is Site-wide
    // and carries no Grant filter (ADR-0009), and `destinationsFor`
    // already offers it to every role by leaving `roles` unset.
    GoRoute(
      path: Routes.tierBoard,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return BlocProvider<TierBoardBloc>(
          create: (context) => TierBoardBloc(
            maintenanceApi: context.read<MaintenanceApi>(),
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const TierBoardStarted()),
          child: const TierBoardScreen(),
        );
      },
    ),
    GoRoute(
      path: Routes.assets,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        // The same per-Screen access check the two administrator Screens
        // make, against a Module's role set rather than a single role:
        // leaving the destination out of the sidebar hides the door,
        // this locks it for a caller who types the address.
        if (account is! AccountApproved ||
            !ModuleRoles.maintenance.contains(account.account.role)) {
          return const AccessDeniedScreen();
        }
        return BlocProvider<AssetsBloc>(
          create: (context) => AssetsBloc(
            maintenanceApi: context.read<MaintenanceApi>(),
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const AssetsStarted()),
          child: AssetsScreen(
            // A caller with no write Grant anywhere is offered no way to
            // add: the server would refuse it, so the interface does not
            // invite it (#55, story 39). An administrator reaches
            // everywhere by role and holds no Grant rows at all, which is
            // exactly what `everywhere` means (issue #43).
            canPlaceAnAsset: account.account.orgUnitScope.everywhere ||
                account.account.orgUnitScope.grants.any((grant) => grant.canWrite),
            // Per-row, unlike `canPlaceAnAsset` above (issue #173): a
            // write Grant on one Org Unit says nothing about an Asset
            // sitting at another. The same `canWriteAt` mechanism
            // `canAssignWorkOrder` already uses below.
            canCorrectAsset: account.account.orgUnitScope.canWriteAt,
          ),
        );
      },
    ),
    // The parts catalogue and the stores that hold parts (issue #80).
    // Both offered to the same Maintenance role set as Assets and Work
    // orders — reading them is open server-side, but the destination is
    // a product decision about who does maintenance's own work. Adding a
    // Part is administrator-only inside the Screen; receiving is offered
    // to a caller holding a write Grant somewhere, and the server is the
    // real gate.
    GoRoute(
      path: Routes.parts,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved ||
            !ModuleRoles.maintenance.contains(account.account.role)) {
          return const AccessDeniedScreen();
        }
        return BlocProvider<PartsBloc>(
          create: (context) => PartsBloc(
            maintenanceApi: context.read<MaintenanceApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const PartsStarted()),
          child: PartsScreen(isAdmin: account.account.role == Roles.admin),
        );
      },
    ),
    GoRoute(
      path: Routes.stores,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved ||
            !ModuleRoles.maintenance.contains(account.account.role)) {
          return const AccessDeniedScreen();
        }
        return BlocProvider<StoresBloc>(
          create: (context) => StoresBloc(
            maintenanceApi: context.read<MaintenanceApi>(),
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const StoresStarted()),
          child: const StoresScreen(),
        );
      },
    ),
    // One store's stock, reached from the stores list above. The same
    // role guard; receiving is gated on the coarse write-Grant signal,
    // the same rule Assets applies to its own add button.
    GoRoute(
      path: '${Routes.stores}/:id',
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved ||
            !ModuleRoles.maintenance.contains(account.account.role)) {
          return const AccessDeniedScreen();
        }
        final storeId = state.pathParameters['id']!;
        return BlocProvider<StoreStockBloc>(
          create: (context) => StoreStockBloc(
            maintenanceApi: context.read<MaintenanceApi>(),
            authGateway: context.read<AuthGateway>(),
            storeId: storeId,
          )..add(const StoreStockStarted()),
          child: StoreStockScreen(canReceive: account.account.orgUnitScope.canWriteSomewhere),
        );
      },
    ),
    // Work orders (issue #104) — a `ShellRoute` of its own, nested
    // inside the outer one above, so `WorkOrdersBloc` is created
    // exactly once and shared by the list (`Routes.workOrders`) and
    // its four dialog addresses below. A child `GoRoute`'s own page is
    // a *sibling* of its parent's page in the Navigator, not a
    // descendant — a `BlocProvider` created only inside the list
    // route's own `builder` would not be visible to a dialog route
    // sitting beside it, which is why the Bloc is hoisted to this
    // `ShellRoute` instead (see `WorkOrdersScreen`'s own header for the
    // dialog-versus-Screen rule this addressability answers).
    ShellRoute(
      builder: (context, state, child) {
        final account = context.watch<AccountBloc>().state;
        // The same per-Screen access check `Routes.assets` makes,
        // against the same Module role set: leaving the destination out
        // of the sidebar hides the door, this locks it for a caller who
        // types the address — for the list or for any of its four
        // dialog addresses below.
        if (account is! AccountApproved ||
            !ModuleRoles.maintenance.contains(account.account.role)) {
          return const AccessDeniedScreen();
        }
        return BlocProvider<WorkOrdersBloc>(
          create: (context) => WorkOrdersBloc(
            maintenanceApi: context.read<MaintenanceApi>(),
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const WorkOrdersStarted()),
          child: child,
        );
      },
      routes: [
        GoRoute(
          path: Routes.workOrders,
          builder: (context, state) {
            final account = context.watch<AccountBloc>().state;
            if (account is! AccountApproved) return const SizedBox.shrink();
            return WorkOrdersScreen(
              // Same rule `Routes.assets` applies to its own "Add an
              // Asset" button: a caller with no write Grant anywhere is
              // offered no way to raise, since the server would refuse
              // it anyway (#55, story 39).
              canRaiseWorkOrder: account.account.orgUnitScope.canWriteSomewhere,
              // The per-Org-Unit write check (issue #62): may this
              // caller write at the Org Unit a given Work order sits at?
              // `canWriteAt` reads the same `/me` scope — each Grant's
              // whole reach, issue #110/ADR-0027 — that HomeBloc's
              // awaiting-assignment count reads, so the affordance and
              // the count can never disagree about what is in scope. The
              // server is the real gate (403).
              canAssignWorkOrder: account.account.orgUnitScope.canWriteAt,
              // Same coarse signal again, same reason (issue #63): a
              // separate flag from canAssignWorkOrder rather than
              // reusing it, since each affordance carries its own
              // justification in this codebase and #77 will want to
              // move these two apart.
              canWorkWorkOrder: account.account.orgUnitScope.canWriteSomewhere,
            );
          },
          routes: [
            // `/work-orders/new` — the raise form (#104, Decision B:
            // a creation against one Work order gets its own address).
            // `'new'` cannot collide with the transition routes below,
            // the same trick `${Routes.directory}/me` already plays
            // against `${Routes.directory}/:id`.
            GoRoute(
              path: 'new',
              pageBuilder: (context, state) {
                final account = context.watch<AccountBloc>().state;
                return DialogPage<void>(
                  key: state.pageKey,
                  builder: (dialogContext) {
                    if (account is! AccountApproved) return const SizedBox.shrink();
                    if (!account.account.orgUnitScope.canWriteSomewhere) {
                      return AlertDialog(
                        key: WorkOrderDialogHost.notAvailableKey,
                        title: Text(
                          AppLocalizations.of(dialogContext).routerCannotDoThatHere,
                        ),
                        content: Text(
                          AppLocalizations.of(dialogContext).routerNoWriteGrant,
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => dialogContext.pop(),
                            child: Text(
                              AppLocalizations.of(dialogContext).routerBackToList,
                            ),
                          ),
                        ],
                      );
                    }
                    final workOrdersState = context.watch<WorkOrdersBloc>().state;
                    final siteId = workOrdersState is WorkOrdersLoaded
                        ? workOrdersState.siteId
                        : null;
                    if (siteId == null) {
                      return const AlertDialog(
                        key: WorkOrderDialogHost.loadingKey,
                        content: SizedBox(
                          height: 80,
                          child: Center(child: CircularProgressIndicator()),
                        ),
                      );
                    }
                    return WorkOrderFormDialog(siteId: siteId);
                  },
                );
              },
            ),
            // `/work-orders/:id/assign` — Assign/Reassign is offered
            // regardless of status (`_RowActions`'s own reasoning), so
            // no status guard here, only the coarse permission one.
            GoRoute(
              path: ':id/assign',
              pageBuilder: (context, state) {
                final account = context.watch<AccountBloc>().state;
                final workOrderId = state.pathParameters['id']!;
                return DialogPage<void>(
                  key: state.pageKey,
                  builder: (dialogContext) => WorkOrderDialogHost(
                    workOrderId: workOrderId,
                    permitted:
                        account is AccountApproved && account.account.orgUnitScope.canWriteSomewhere,
                    builder: (workOrder) => WorkOrderAssignDialog(workOrder: workOrder),
                  ),
                );
              },
            ),
            // `/work-orders/:id/complete` — offered only while the row
            // is `in_progress` (ADR-0019's own state machine).
            GoRoute(
              path: ':id/complete',
              pageBuilder: (context, state) {
                final account = context.watch<AccountBloc>().state;
                final workOrderId = state.pathParameters['id']!;
                return DialogPage<void>(
                  key: state.pageKey,
                  builder: (dialogContext) => WorkOrderDialogHost(
                    workOrderId: workOrderId,
                    permitted:
                        account is AccountApproved && account.account.orgUnitScope.canWriteSomewhere,
                    permittedForStatus: offersComplete,
                    builder: (workOrder) => WorkOrderCompleteDialog(workOrder: workOrder),
                  ),
                );
              },
            ),
            // `/work-orders/:id/cancel` — offered while the row is
            // `approved` or `in_progress` (ADR-0019's own state
            // machine).
            GoRoute(
              path: ':id/cancel',
              pageBuilder: (context, state) {
                final account = context.watch<AccountBloc>().state;
                final workOrderId = state.pathParameters['id']!;
                return DialogPage<void>(
                  key: state.pageKey,
                  builder: (dialogContext) => WorkOrderDialogHost(
                    workOrderId: workOrderId,
                    permitted:
                        account is AccountApproved && account.account.orgUnitScope.canWriteSomewhere,
                    permittedForStatus: offersCancel,
                    builder: (workOrder) => WorkOrderCancelDialog(workOrder: workOrder),
                  ),
                );
              },
            ),
            // `/work-orders/:id` — the Work order detail read (issue
            // #74), a Screen of its own rather than a dialog because it
            // fetches the Work order and its copied tasks from
            // `GET /work-orders/:id`, which the Site-wide list
            // deliberately does not carry. Declared after the literal
            // `new` and the `:id/action` routes so none of them is
            // shadowed; a malformed or unknown id resolves to a failure
            // state with a retry on the Screen itself.
            GoRoute(
              path: ':id',
              builder: (context, state) {
                final account = context.watch<AccountBloc>().state;
                if (account is! AccountApproved) return const SizedBox.shrink();
                final workOrderId = state.pathParameters['id']!;
                return BlocProvider<WorkOrderDetailBloc>(
                  create: (context) => WorkOrderDetailBloc(
                    maintenanceApi: context.read<MaintenanceApi>(),
                    authGateway: context.read<AuthGateway>(),
                    workOrderId: workOrderId,
                  )..add(const WorkOrderDetailStarted()),
                  child: WorkOrderDetailScreen(
                    workOrderId: workOrderId,
                    // Same coarse signal the list's own writable
                    // affordances use: a caller with no write Grant
                    // anywhere is offered no booking button, since the
                    // server would refuse it anyway; likewise (issue #79)
                    // a task that names a meter offers a reading action
                    // to a caller who could write one, and the server is
                    // the real gate.
                    canBook: account.account.orgUnitScope.canWriteSomewhere,
                    canRecord: account.account.orgUnitScope.canWriteSomewhere,
                  ),
                );
              },
            ),
          ],
        ),
      ],
    ),
    // The Requests this caller raised (issue #72), plus the raise form
    // it opens. Offered to every approved Account — raising needs only a
    // read Grant reaching the Asset's Org Unit, so this is the
    // operator-facing Destination that earns them the Module. There is
    // no per-Screen role check here at all; the raise affordance inside
    // is gated on the caller holding a Grant somewhere, and the server
    // is the real gate.
    GoRoute(
      path: Routes.myRequests,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return BlocProvider<MyRequestsBloc>(
          create: (context) => MyRequestsBloc(
            maintenanceApi: context.read<MaintenanceApi>(),
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const MyRequestsStarted()),
          child: MyRequestsScreen(
            // The same rule the server applies: raising asks a question
            // and needs only a read Grant reaching the Asset's Org Unit
            // (`write: false`), so this reads the everywhere-first
            // `canReadSomewhere` rather than `canWriteSomewhere`.
            canRaiseRequest: account.account.orgUnitScope.canReadSomewhere,
          ),
        );
      },
    ),
    // The triage queue (issue #72) is maintenance's own work, gated to
    // the same Module role set Assets and Work orders use. The same
    // per-Screen access check they make: leaving the destination out of
    // the sidebar hides the door, this locks it for a caller who types
    // the address.
    GoRoute(
      path: Routes.requests,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved ||
            !ModuleRoles.maintenance.contains(account.account.role)) {
          return const AccessDeniedScreen();
        }
        return BlocProvider<RequestsBloc>(
          create: (context) => RequestsBloc(
            maintenanceApi: context.read<MaintenanceApi>(),
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const RequestsStarted()),
          child: RequestsScreen(canTriage: account.account.orgUnitScope.canWriteSomewhere),
        );
      },
    ),
    // Downtime (issue #73) is maintenance's own work, gated to the same
    // Module role set Assets, Work orders and the Triage queue use. The
    // same per-Screen access check they make: leaving the destination out
    // of the sidebar hides the door, this locks it for a caller who types
    // the address. Reporting a Breakdown, closing a stop and classifying
    // one all need a write Grant, so the report button and the row
    // actions read the same coarse `canWriteSomewhere` signal.
    GoRoute(
      path: Routes.downtime,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved ||
            !ModuleRoles.maintenance.contains(account.account.role)) {
          return const AccessDeniedScreen();
        }
        return BlocProvider<DowntimeBloc>(
          create: (context) => DowntimeBloc(
            maintenanceApi: context.read<MaintenanceApi>(),
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const DowntimeStarted()),
          child: DowntimeScreen(canAct: account.account.orgUnitScope.canWriteSomewhere),
        );
      },
    ),
    // PM schedules (issue #74) are maintenance's own work, gated to the
    // same Module role set Assets, Work orders and the Triage queue use.
    // The same per-Screen access check they make: leaving the destination
    // out of the sidebar hides the door, this locks it for a caller who
    // types the address. Creating a schedule and toggling one both need a
    // write Grant, so the create button and the row toggle read the same
    // coarse `canWriteSomewhere` signal.
    GoRoute(
      path: Routes.pmSchedules,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved ||
            !ModuleRoles.maintenance.contains(account.account.role)) {
          return const AccessDeniedScreen();
        }
        return BlocProvider<PmSchedulesBloc>(
          create: (context) => PmSchedulesBloc(
            maintenanceApi: context.read<MaintenanceApi>(),
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const PmSchedulesStarted()),
          child: PmSchedulesScreen(canAct: account.account.orgUnitScope.canWriteSomewhere),
        );
      },
    ),
    // Meters (issue #79) follow the same Module role set as the rest of
    // maintenance: a supervisor, engineer, manager or administrator
    // defines a meter and records readings. Only a cumulative meter can
    // drive a PM schedule, and the server is the real gate; the create
    // and record affordances read the coarse `canWriteSomewhere` signal.
    GoRoute(
      path: Routes.meters,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved ||
            !ModuleRoles.maintenance.contains(account.account.role)) {
          return const AccessDeniedScreen();
        }
        return BlocProvider<MetersBloc>(
          create: (context) => MetersBloc(
            maintenanceApi: context.read<MaintenanceApi>(),
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const MetersStarted()),
          child: MetersScreen(canAct: account.account.orgUnitScope.canWriteSomewhere),
        );
      },
    ),
    // Job plans (issue #74) is the administrator-managed catalogue. Its
    // Destination is administrator-only, but the route admits the same
    // maintenance role set as the other Maintenance reads: the server's
    // GET /job-plans is open to any approved Account, and only the write
    // affordances inside the Screen are gated (to `isAdmin`). A caller
    // outside the Module still gets AccessDeniedScreen for typing the
    // address.
    GoRoute(
      path: Routes.jobPlans,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved ||
            !ModuleRoles.maintenance.contains(account.account.role)) {
          return const AccessDeniedScreen();
        }
        return BlocProvider<JobPlansBloc>(
          create: (context) => JobPlansBloc(
            maintenanceApi: context.read<MaintenanceApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const JobPlansStarted()),
          child: JobPlansScreen(isAdmin: account.account.role == Roles.admin),
        );
      },
    ),
  ],
);
