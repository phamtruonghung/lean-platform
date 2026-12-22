import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../people/people.dart';
import '../platform/account_bloc.dart';
import '../platform/auth_gateway.dart';
import '../platform/not_found_screen.dart';
import '../platform/routes.dart';
import 'kpi_api.dart';
import 'kpi_catalogue_bloc.dart';
import 'kpi_catalogue_screen.dart';
import 'kpi_review_bloc.dart';
import 'kpi_review_screen.dart';
import 'kpi_targets_bloc.dart';
import 'kpi_targets_screen.dart';

/// The KPI Module's addresses: every Screen and dialog route it owns.
///
/// Mounted by `platform/router.dart`, which composes every Module's routes and
/// knows none of their Screens (ADR-0012). Order inside each list is the
/// order go_router matches in, so a literal path precedes a `:param` sibling.
ModuleRoutes kpiRoutes() => ModuleRoutes(
  insideShell: <RouteBase>[
    // The KPI Module (ADR-0055): the catalogue, its Targets and the daily
    // KPI Review, over the MTU line's second database. Offered through
    // `ModuleRoles.kpi`, but no role check here: the router's `redirect`
    // already admits only an approved Account, and the server's Grant
    // check on the Site's root Org Unit is the real gate. `/kpi/review`
    // is declared before `/kpi/:kpiId/targets` (they differ in segment
    // count today; the order costs nothing). Each Screen's Bloc is keyed
    // on the address so moving to another KPI or Site builds a fresh one.
    GoRoute(
      path: Routes.kpi,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return BlocProvider<KpiCatalogueBloc>(
          key: ValueKey<String>(state.uri.toString()),
          create: (context) => KpiCatalogueBloc(
            peopleApi: context.read<PeopleApi>(),
            kpiApi: context.read<KpiApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const KpiCatalogueStarted()),
          child: KpiCatalogueScreen(canWrite: account.account.orgUnitScope.canWriteSomewhere),
        );
      },
    ),
    GoRoute(
      path: Routes.kpiReview,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return BlocProvider<KpiReviewBloc>(
          key: ValueKey<String>(state.uri.toString()),
          create: (context) => KpiReviewBloc(
            peopleApi: context.read<PeopleApi>(),
            kpiApi: context.read<KpiApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const KpiReviewStarted()),
          child: KpiReviewScreen(canWrite: account.account.orgUnitScope.canWriteSomewhere),
        );
      },
    ),
    GoRoute(
      path: '${Routes.kpi}/:kpiId/targets',
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        final kpiId = int.tryParse(state.pathParameters['kpiId']!);
        if (kpiId == null) return NotFoundScreen(location: state.uri.toString());
        return BlocProvider<KpiTargetsBloc>(
          key: ValueKey<String>(state.uri.toString()),
          create: (context) => KpiTargetsBloc(
            peopleApi: context.read<PeopleApi>(),
            kpiApi: context.read<KpiApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(KpiTargetsStarted(kpiId: kpiId, siteId: state.uri.queryParameters['site_id'])),
          child: KpiTargetsScreen(kpiId: kpiId, canWrite: account.account.orgUnitScope.canWriteSomewhere),
        );
      },
    ),
  ],
);
