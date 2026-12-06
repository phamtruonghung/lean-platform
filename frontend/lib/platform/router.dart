export 'routes.dart';

import 'dart:async';

import 'package:flutter/material.dart';

import '../l10n/app_localizations.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../auth/awaiting_approval_screen.dart';
import '../auth/sign_in_screen.dart';
import '../actions/actions_api.dart';
import '../home_bloc.dart';
import '../home_screen.dart';
import '../maintenance/maintenance_api.dart';
import '../people_api.dart';
import 'account_bloc.dart';
import 'auth_gateway.dart';
import 'change_password_screen.dart';
import 'destinations.dart';
import 'modal_layer.dart';
import 'routes.dart';
import '../people/people_routes.dart';
import '../quality/quality_routes.dart';
import '../production/production_routes.dart';
import '../safety/safety_routes.dart';
import '../kpi/kpi_routes.dart';
import '../maintenance/maintenance_routes.dart';
import '../actions/actions_routes.dart';
import 'not_found_screen.dart';
import 'settings_screen.dart';
import 'shell.dart';
import 'theme_mode_cubit.dart';

/// What the browser tab says above every Screen (issue #399).
///
/// **One table, one place, keyed by the address's own declared path** — the
/// `RouteMatchList.fullPath` the router reports for the route on top of the
/// stack, which is the *pattern* (`/work-orders/:id`) rather than the address
/// (`/work-orders/42`), so a row would still hold if an id changed every time.
/// Adding a Screen means adding its row here, beside the `Routes` constant the
/// `GoRoute` below spends; nothing per-Screen, and no Screen sets its own
/// title.
///
/// **A dialog's address has no row, deliberately.** A transition dialog is an
/// address of its own (ADR-0021) — `/leave-requests/new` is a page in the
/// browser's history — and blanking the tab the moment one opens would be a
/// worse title than the Screen's. [documentTitle] therefore falls back to the
/// nearest enclosing Screen: it drops the last path segment and asks again, so
/// `/leave-requests/:id/approve` reads `Leave requests` because
/// `/leave-requests` does. Every dialog route below declares its address as a
/// child of the Screen it belongs to for exactly this reason, and the two
/// printing addresses that are siblings of the Shell (`/actions/capas/:id/report`,
/// `/training/:id/form`) carry rows of their own because they are Screens.
///
/// **The label is the Screen's own heading**, wherever the Screen has one
/// (`AppPageHeader(title: …)` — `Work orders`, `Approval queue`, `KPI
/// catalogue`), so the tab and the page agree and neither drifts. Where the
/// heading names a *record* rather than the Screen (`state.store.name`, a
/// CAPA's title), the row names the Screen instead (`Store stock`, `CAPA`).
const Map<String, String> _screenTitles = <String, String>{
  // Reached without ever being a Destination.
  '/sign-in': 'Sign in',
  '/awaiting-approval': 'Awaiting approval',
  '/change-password': 'Choose a new password',
  '/floor': 'Floor',
  '/actions/capas/:id/report': 'CAPA report',
  '/training/:id/form': 'Training record form',
  // The Shell's own Destinations and the Screens beneath them.
  '/': 'Welcome',
  '/directory': 'Directory',
  '/directory/:id': 'Employee',
  '/directory/:employeeId/work-hours': 'Worked hours',
  '/attendance': 'Attendance',
  '/attendance/to-confirm': 'Attendance to confirm',
  '/attendance/:shiftInstanceId': 'Attendance sheet',
  '/training': 'Training records',
  '/training/to-confirm': 'Training to confirm',
  '/training/:id': 'Training record',
  '/me/signature': 'My signature',
  '/job-roles': 'Job roles',
  '/org-units': 'Org Units',
  '/skills': 'Skills',
  '/leave-requests': 'Leave requests',
  '/cost-rates': 'Cost rates',
  '/product-costs': 'Product standard costs',
  '/products': 'Products',
  '/defect-codes': 'Defect codes',
  '/customers': 'Customers',
  '/slide-show': 'Quality slide show',
  '/complaints': 'Customer complaints',
  '/complaints/:id': 'Customer complaint',
  '/suppliers': 'Suppliers',
  '/supplier-ncrs': 'Supplier NCRs',
  '/supplier-ncrs/:id': 'Supplier NCR',
  '/non-conformances': 'Non-conformances',
  '/non-conformances/:id': 'Non-conformance',
  '/production/sections': 'Shift handovers',
  '/production/sections/:orgUnitId/board': 'Shift handovers',
  '/production/sections/:orgUnitId/handover/:shiftInstanceId': 'Shift handover',
  '/production/outputs': 'Output',
  '/production/carton-qc': 'Carton QC check',
  '/production/carton-qc/cartons/:cartonId': 'Carton QC detail',
  '/production/carton-qc/measurements': 'Bag measurements',
  '/production/sections/:orgUnitId/outputs/:shiftInstanceId': 'Output declaration',
  '/safety/incidents': 'Safety incidents',
  '/safety/incidents/:id': 'Safety incident',
  '/safety/observations': 'Safety observations',
  '/safety/observations/:id': 'Safety observation',
  '/safety/injury-types': 'Injury types',
  '/safety/body-parts': 'Body parts',
  '/skill-coverage': 'Skill coverage',
  '/kpi': 'KPI catalogue',
  '/kpi/review': 'KPI review',
  '/kpi/:kpiId/targets': 'KPI targets',
  '/tier-board': 'Tier board',
  '/actions/capas': 'CAPAs',
  '/actions': 'Actions',
  '/actions/:id': 'Action',
  '/actions/capas/:id': 'CAPA',
  '/approvals': 'Approval queue',
  '/assets': 'Assets',
  '/parts': 'Parts',
  '/stores': 'Stores',
  '/stores/:id': 'Store stock',
  '/work-orders': 'Work orders',
  '/work-orders/:id': 'Work order',
  '/my-requests': 'My requests',
  '/requests': 'Triage queue',
  '/downtime': 'Downtime',
  '/pm-schedules': 'PM schedules',
  '/meters': 'Meters',
  '/job-plans': 'Job plans',
  '/accounts': 'Accounts',
  '/settings': 'Settings',
};

/// The app's own name, and the tail every title carries — the same word
/// `index.html`'s `<title>` and `manifest.json`'s `name` hold, so a bookmark
/// made before the app booted and one made after it read alike.
const String _titleSuffix = 'Platform';

/// What separates a Screen's own label from [_titleSuffix]. The middle dot is
/// the one `Shift handover · ${…}` already uses between two names on a page.
const String _titleSeparator = ' · ';

/// [_screenTitles]'s labels in [l10n]'s language, for the caller that has a
/// catalogue to ask (issue t_0ac0eb9e).
///
/// A Destination's row asks for the very same word the sidebar shows
/// (`l10n.navWorkOrders`), so the tab and the rail cannot drift apart; the rows
/// that name a **record** rather than a Screen get words of their own. `null`
/// means this switch has no row for that path, and [documentTitle] falls back to
/// [_screenTitles]'s English — the same way `destinationLabel` falls back to the
/// Destination's own label, because an English tab is better than a blank one.
String? _translatedScreenTitle(AppLocalizations l10n, String path) => switch (path) {
      '/sign-in' => l10n.titleSignIn,
      '/awaiting-approval' => l10n.titleAwaitingApproval,
      '/change-password' => l10n.titleChooseNewPassword,
      '/floor' => l10n.titleFloor,
      '/actions/capas/:id/report' => l10n.titleCapaReport,
      '/training/:id/form' => l10n.titleTrainingRecordForm,
      '/' => l10n.titleWelcome,
      '/directory' => l10n.navDirectory,
      '/directory/:id' => l10n.titleEmployee,
      '/directory/:employeeId/work-hours' => l10n.titleWorkedHours,
      '/attendance' => l10n.navAttendance,
      '/attendance/to-confirm' => l10n.titleAttendanceToConfirm,
      '/attendance/:shiftInstanceId' => l10n.titleAttendanceSheet,
      '/training' => l10n.titleTrainingRecords,
      '/training/to-confirm' => l10n.trainingToConfirm,
      '/training/:id' => l10n.titleTrainingRecord,
      '/me/signature' => l10n.navMySignature,
      '/job-roles' => l10n.navJobRoles,
      '/org-units' => l10n.navOrgUnits,
      '/skills' => l10n.navSkills,
      '/leave-requests' => l10n.navLeaveRequests,
      '/cost-rates' => l10n.navCostRates,
      '/product-costs' => l10n.navProductStandardCosts,
      '/products' => l10n.navProducts,
      '/defect-codes' => l10n.navDefectCodes,
      '/customers' => l10n.navCustomers,
      '/slide-show' => l10n.titleQualitySlideShow,
      '/complaints' => l10n.navCustomerComplaints,
      '/complaints/:id' => l10n.titleCustomerComplaint,
      '/suppliers' => l10n.navSuppliers,
      '/supplier-ncrs' => l10n.navSupplierNcrs,
      '/supplier-ncrs/:id' => l10n.titleSupplierNcr,
      '/non-conformances' => l10n.navNonConformances,
      '/non-conformances/:id' => l10n.titleNonConformance,
      '/production/sections' => l10n.navShiftHandovers,
      '/production/sections/:orgUnitId/board' => l10n.navShiftHandovers,
      '/production/sections/:orgUnitId/handover/:shiftInstanceId' => l10n.titleShiftHandover,
      '/production/outputs' => l10n.navOutput,
      '/production/carton-qc' => l10n.navCartonQc,
      '/production/carton-qc/cartons/:cartonId' => l10n.titleCartonQcDetail,
      '/production/carton-qc/measurements' => l10n.titleCartonQcMeasurementList,
      '/production/sections/:orgUnitId/outputs/:shiftInstanceId' => l10n.titleOutputDeclaration,
      '/safety/incidents' => l10n.titleSafetyIncidents,
      '/safety/incidents/:id' => l10n.titleSafetyIncident,
      '/safety/observations' => l10n.titleSafetyObservations,
      '/safety/observations/:id' => l10n.titleSafetyObservation,
      '/safety/injury-types' => l10n.navInjuryTypes,
      '/safety/body-parts' => l10n.navBodyParts,
      '/skill-coverage' => l10n.navSkillCoverage,
      '/kpi' => l10n.navKpiCatalogue,
      '/kpi/review' => l10n.navKpiReview,
      '/kpi/:kpiId/targets' => l10n.titleKpiTargets,
      '/tier-board' => l10n.navTierBoard,
      '/actions/capas' => l10n.navCapas,
      '/actions' => l10n.titleActions,
      '/actions/:id' => l10n.titleAction,
      '/actions/capas/:id' => l10n.titleCapa,
      '/approvals' => l10n.titleApprovalQueue,
      '/assets' => l10n.navAssets,
      '/parts' => l10n.navParts,
      '/stores' => l10n.navStores,
      '/stores/:id' => l10n.titleStoreStock,
      '/work-orders' => l10n.navWorkOrders,
      '/work-orders/:id' => l10n.workOrderTitle,
      '/my-requests' => l10n.navMyRequests,
      '/requests' => l10n.navTriageQueue,
      '/downtime' => l10n.navDowntime,
      '/pm-schedules' => l10n.navPmSchedules,
      '/meters' => l10n.navMeters,
      '/job-plans' => l10n.navJobPlans,
      '/accounts' => l10n.navAccounts,
      '/settings' => l10n.settingsTitle,
      _ => null,
    };

/// The browser tab's title for the address whose **declared** path is
/// [fullPath] — `RouteMatchList.fullPath`, e.g. `/work-orders/:id` for
/// `/work-orders/42`.
///
/// A path with no row of its own is a dialog: the last segment is dropped and
/// the enclosing Screen answers (see [_screenTitles]). An address the router
/// could not match at all — an empty path, which `errorBuilder` renders as the
/// not-found Screen — is the bare app name rather than a wrong Screen's.
///
/// **[l10n] is the language the tab is written in.** Passed rather than read
/// from a `BuildContext` because the caller owns the address, not the widget
/// tree: `PlatformApp` rebuilds the title from the locale cubit, and a test asks
/// for one language without pumping an app. Omitted, the title is the shipped
/// English, which is what a caller with no catalogue to hand should get.
String documentTitle(String fullPath, {AppLocalizations? l10n}) {
  var path = fullPath;
  while (path.isNotEmpty) {
    final label =
        (l10n == null ? null : _translatedScreenTitle(l10n, path)) ?? _screenTitles[path];
    if (label != null) return '$label$_titleSeparator$_titleSuffix';
    final parent = path.lastIndexOf('/');
    // `<= 0` rather than `< 0`: `/` and `` have no parent left to ask.
    if (parent <= 0) break;
    path = path.substring(0, parent);
  }
  return _titleSuffix;
}

/// Every Module the client mounts. A Module's routes live in its own folder
/// (`lib/<module>/<module>_routes.dart`); this list is the one place they meet.
final List<ModuleRoutes> _moduleRoutes = <ModuleRoutes>[
  peopleRoutes(),
  qualityRoutes(),
  productionRoutes(),
  safetyRoutes(),
  kpiRoutes(),
  maintenanceRoutes(),
  actionsRoutes(),
];

GoRouter buildRouter({required AccountBloc accountBloc, String? initialLocation}) {
  // One observer for the whole app, on every navigator go_router builds: the
  // popups live on the ShellRoutes' inner navigators, not on the root one, and
  // the Shell shades its own column from what this hears (`modal_layer.dart`).
  final ModalLayer modalLayer = ModalLayer();
  return GoRouter(
    initialLocation: initialLocation,
    refreshListenable: GoRouterRefreshStream(accountBloc.stream),
    redirect: (context, state) => accountRedirect(accountBloc.state, state),
    errorBuilder: (context, state) => NotFoundScreen(location: state.uri.toString()),
    observers: <NavigatorObserver>[modalLayer],
    routes: [
      GoRoute(
        path: Routes.signIn,
        // The front door carries the palette switch (issue #415): the same
        // value-and-callback pair the Shell gets below, from the one cubit
        // that owns the mode.
        builder: (context, state) => SignInScreen(
          darkPalette:
              context.watch<ThemeModeCubit>().state.isDarkPalette(MediaQuery.platformBrightnessOf(context)),
          onToggleDarkPalette: () => context
              .read<ThemeModeCubit>()
              .toggle(MediaQuery.platformBrightnessOf(context)),
        ),
      ),
      GoRoute(
        path: Routes.awaitingApproval,
        builder: (context, state) {
          final account = context.watch<AccountBloc>().state;
          // Sealed-state type narrowing, not a per-Screen access check: the
          // redirect below has already decided nobody else reaches here.
          return account is AccountAwaitingApproval
              ? AwaitingApprovalScreen(email: account.email)
              : const SizedBox.shrink();
        },
      ),
      // Where an Account whose password an administrator reset is held until
      // it has chosen its own; `accountRedirect` is what sends it here.
      GoRoute(
        path: Routes.changePassword,
        builder: (context, state) => const ChangePasswordScreen(),
      ),
      // Each Module's addresses that render without the Shell's chrome.
      for (final module in _moduleRoutes) ...module.outsideShell,
      // Everything an admitted Account can reach sits inside the Shell.
      // Sign-in and awaiting-Approval are siblings of it, not children, so
      // they render outside the sidebar; the not-found Screen comes from
      // `errorBuilder`, which is outside it too.
      ShellRoute(
        builder: (context, state, child) {
          final account = context.watch<AccountBloc>().state;
          // Sealed-state type narrowing, not a per-Screen access check: the
          // redirect below has already decided nobody else reaches here.
          if (account is! AccountApproved) return const SizedBox.shrink();
          final themeMode = context.watch<ThemeModeCubit>().state;
          final platformBrightness = MediaQuery.platformBrightnessOf(context);
          return PlatformShell(
            // The caller's own permission codes decide each door (issue #492);
            // an empty list means the server sent none, and `destinationsFor`
            // then falls back to the role sets exactly as before.
            destinations: destinationsFor(
              role: account.account.role,
              permissions: account.account.permissions.isEmpty
                  ? null
                  : account.account.permissions.toSet(),
            ),
            currentLocation: state.uri.path,
            // By address, not by swapping a widget: the browser's history and
            // back button work because navigation is a real route change.
            onDestinationSelected: (destination) => context.go(destination.path),
            account: account.account,
            // Ends the session the API issued — the session row is revoked
            // server-side and the locally persisted token is
            // cleared, which is what "signing out ends the session" means:
            // a reload after this shows the sign-in screen again, not a
            // restored session. Dispatched through AccountBloc, not called on
            // the gateway directly (issue #38): the Bloc is the only place the
            // session is resolved, so it must also be the only place it ends.
            onSignOut: () => context.read<AccountBloc>().add(const AccountSignOutRequested()),
            // The palette toggle (issue #366), now also drawn in the footer
            // beside sign-out (issue #415). The Shell is handed a value and a
            // callback so it needs no provider of its own. The check mark and
            // the button's icon follow the palette actually on screen, which
            // for `ThemeMode.system` is the browser's own preference.
            darkPalette: themeMode.isDarkPalette(platformBrightness),
            onToggleDarkPalette: () =>
                context.read<ThemeModeCubit>().toggle(platformBrightness),
            modalLayer: modalLayer,
            child: child,
          );
        },
        routes: [
          GoRoute(
            path: Routes.home,
            builder: (context, state) {
              final account = context.watch<AccountBloc>().state;
              if (account is! AccountApproved) return const SizedBox.shrink();
              return BlocProvider<HomeBloc>(
                // Scoped to this route, not to the app the way AccountBloc is
                // — the same reasoning every other route-scoped Bloc here
                // already carries (`ApprovalQueueBloc`, `WorkOrdersBloc`):
                // Home is one Screen's own reading of the server, re-read on
                // arrival rather than restored stale.
                create: (context) => HomeBloc(
                  peopleApi: context.read<PeopleApi>(),
                  maintenanceApi: context.read<MaintenanceApi>(),
                  // What is assigned to the caller is read from the action log
                  // (ActionsApi), the same reads its own register makes.
                  actionsApi: context.read<ActionsApi>(),
                  authGateway: context.read<AuthGateway>(),
                  accountRole: account.account.role,
                  accountOrgUnitScope: account.account.orgUnitScope,
                  accountPermissions: account.account.permissions,
                )..add(const HomeStarted()),
                child: HomeScreen(account: account.account),
              );
            },
          ),
          // Settings (issue t_c68dfd6e): the personal choices that belong to no
          // Module — today, the language the Platform speaks. Offered to every
          // approved Account, like Home above and the Directory below, so there
          // is no per-Screen permission check here and none on its Destination:
          // which language a person reads is not an administrative privilege.
          GoRoute(
            path: Routes.settings,
            builder: (context, state) => const SettingsScreen(),
          ),
          // Every Module's own Screens, in the order `_moduleRoutes` lists them.
          for (final module in _moduleRoutes) ...module.insideShell,
        ],
      ),
    ],
  );
}

@visibleForTesting
String? accountRedirect(AccountState account, GoRouterState state) {
  final location = state.matchedLocation;
  // The floor surface is a device's own address, not an Account's: it must be
  // reachable whether or not anybody is signed in, and an approved Account
  // landing on it must not be redirected back to the Shell either. This is the
  // one place the router says so (issue #77).
  if (location == Routes.floor) return null;
  // The privacy notice is read before signing in as well as after, and a
  // signed-in Account landing on it stays on it (Law 91/2025).
  if (location == Routes.privacyNotice) return null;
  final atSignIn = location == Routes.signIn;
  final atAwaiting = location == Routes.awaitingApproval;

  switch (account) {
    case AccountResolving():
    case AccountUnavailable():
      // Rendered by the MaterialApp.router `builder` overlay instead — the
      // caller's real address stays intact underneath while it shows.
      return null;

    case AccountSignedOut():
      if (atSignIn) return null;
      return Uri(
        path: Routes.signIn,
        queryParameters: {Routes.fromParameter: state.uri.toString()},
      ).toString();

    case AccountAwaitingApproval():
      return atAwaiting ? null : Routes.awaitingApproval;

    case AccountApproved(account: final approved, privacyNoticeAcknowledged: final acknowledged):
      // A temporary password (an administrator's reset) allows nothing but
      // choosing a new one. Once the flag is clear, the Screen has nothing
      // left to do and the caller is moved on.
      if (approved.mustChangePassword) {
        return location == Routes.changePassword ? null : Routes.changePassword;
      }
      // Only once the password is clear does the privacy notice gate apply:
      // an Account that has not acknowledged the current version is held on
      // the acknowledgement Screen, and moved on once it has.
      if (!acknowledged) {
        if (location == Routes.privacyAcknowledgement) return null;
        return Routes.privacyAcknowledgement;
      }
      if (location == Routes.changePassword || location == Routes.privacyAcknowledgement) {
        return Routes.home;
      }
      if (!atSignIn && !atAwaiting) return null;
      // Considered addition beyond the issue's literal ACs: after signing
      // in, the current location genuinely is `/sign-in?from=...`, so
      // something has to move an approved caller off it to deliver them to
      // the address they originally asked for.
      final from = state.uri.queryParameters[Routes.fromParameter];
      // Open-redirect guard: `from` comes off a caller-controlled URL, so
      // only accept a same-origin path (single leading slash, not `//...`).
      if (from == null || !from.startsWith('/') || from.startsWith('//')) return Routes.home;
      final target = Uri.parse(from).path;
      // Redirect-loop guard: don't send an approved caller back to
      // sign-in/awaiting-approval even if that's what `from` points at.
      if (target == Routes.signIn ||
          target == Routes.awaitingApproval ||
          target == Routes.changePassword ||
          target == Routes.privacyAcknowledgement) {
        return Routes.home;
      }
      return from;
  }
}

/// Turns the Bloc's state stream into the [Listenable] go_router refreshes on.
class GoRouterRefreshStream extends ChangeNotifier {
  GoRouterRefreshStream(Stream<dynamic> stream) {
    notifyListeners();
    _subscription = stream.asBroadcastStream().listen((_) => notifyListeners());
  }

  late final StreamSubscription<dynamic> _subscription;

  @override
  void dispose() {
    _subscription.cancel();
    super.dispose();
  }
}
