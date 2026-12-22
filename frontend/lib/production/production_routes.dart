import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../people/people.dart';
import '../platform/access_denied_screen.dart';
import '../platform/account_bloc.dart';
import '../platform/auth_gateway.dart';
import '../platform/destinations.dart';
import '../platform/dialog_page.dart';
import '../platform/routes.dart';
import 'handover_acknowledge_dialog.dart';
import 'output_declaration_bloc.dart';
import 'output_declaration_screen.dart';
import 'production.dart' show
    CartonQcDetailBloc,
    CartonQcDetailScreen,
    CartonQcDetailStarted,
    CartonQcMatrixBloc,
    CartonQcMatrixScreen,
    CartonQcMatrixStarted,
    CartonQcMeasurementsBloc,
    CartonQcMeasurementsScreen,
    CartonQcMeasurementsStarted;
import 'production_api.dart';
import 'sap_claims_bloc.dart';
import 'sap_claims_screen.dart';
import 'sap_pools_screen.dart';
import 'section_board_bloc.dart';
import 'section_board_screen.dart';
import 'shift_handover_bloc.dart';
import 'shift_handover_screen.dart';

/// The Production Module's addresses: every Screen and dialog route it owns.
///
/// Mounted by `platform/router.dart`, which composes every Module's routes and
/// knows none of their Screens (ADR-0012). Order inside each list is the
/// order go_router matches in, so a literal path precedes a `:param` sibling.
ModuleRoutes productionRoutes() => ModuleRoutes(
  insideShell: <RouteBase>[
    // The Production Module (issue #339, spec #332). The Destination's
    // own address is the Section chooser; a Section's board and one
    // shift's handover are reached through it. Offered to every admitted
    // Account: the server's Grant check on the Section is the gate.
    GoRoute(
      path: Routes.production,
      builder: (context, state) => const SectionBoardScreen(),
    ),
    // A Section's day and the acknowledgement dialog over it — a
    // `ShellRoute` of its own so `SectionBoardBloc` is shared by the
    // board and the dialog, and keyed on the Section and the day in the
    // address so moving to another day builds a fresh one (issue #183).
    ShellRoute(
      builder: (context, state, child) {
        final orgUnitId = state.pathParameters['orgUnitId']!;
        final date = state.uri.queryParameters['date'];
        return BlocProvider<SectionBoardBloc>(
          key: ValueKey<String>('$orgUnitId|${date ?? ''}'),
          create: (context) => SectionBoardBloc(
            productionApi: context.read<ProductionApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(SectionBoardStarted(orgUnitId: orgUnitId, date: date)),
          child: child,
        );
      },
      routes: [
        GoRoute(
          path: '${Routes.production}/:orgUnitId/board',
          builder: (context, state) => SectionBoardScreen(
            orgUnitId: state.pathParameters['orgUnitId']!,
            date: state.uri.queryParameters['date'],
          ),
          routes: [
            GoRoute(
              path: 'acknowledge/:handoverId',
              pageBuilder: (context, state) => DialogPage<void>(
                key: state.pageKey,
                builder: (dialogContext) =>
                    HandoverAcknowledgeDialog(handoverId: state.pathParameters['handoverId']!),
              ),
            ),
          ],
        ),
      ],
    ),
    GoRoute(
      path: '${Routes.production}/:orgUnitId/handover/:shiftInstanceId',
      builder: (context, state) {
        final orgUnitId = state.pathParameters['orgUnitId']!;
        final shiftInstanceId = state.pathParameters['shiftInstanceId']!;
        final date = state.uri.queryParameters['date'];
        return BlocProvider<ShiftHandoverBloc>(
          key: ValueKey<String>('$orgUnitId|$shiftInstanceId'),
          create: (context) => ShiftHandoverBloc(
            productionApi: context.read<ProductionApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(ShiftHandoverStarted(orgUnitId: orgUnitId, shiftInstanceId: shiftInstanceId, date: date)),
          child: ShiftHandoverScreen(orgUnitId: orgUnitId, shiftInstanceId: shiftInstanceId, date: date),
        );
      },
    ),
    // Output (issue #644): the person's own day, and the Section's per
    // person. Reached from the menu with nothing pinned; the board's shift
    // row pins a Section and a shift in the query. Offered to every
    // admitted Account, like the rest of the Module: the sidebar's door is
    // `PRD_OUTPUT_DISPLAY` and the server's Grant check is the gate.
    GoRoute(
      path: Routes.outputs,
      builder: (context, state) {
        final account = context.read<AccountBloc>().state;
        final linked = account is AccountApproved && account.account.employeeId != null;
        final orgUnitId = state.uri.queryParameters['orgUnitId'];
        final shiftInstanceId = state.uri.queryParameters['shiftInstanceId'];
        final date = state.uri.queryParameters['date'];
        return BlocProvider<OutputDeclarationBloc>(
          key: ValueKey<String>('outputs|${orgUnitId ?? ''}|${shiftInstanceId ?? ''}|${date ?? ''}'),
          create: (context) => OutputDeclarationBloc(
            productionApi: context.read<ProductionApi>(),
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(OutputDeclarationStarted(
              accountLinked: linked,
              orgUnitId: orgUnitId,
              shiftInstanceId: shiftInstanceId,
              date: date,
            )),
          child: const OutputDeclarationScreen(),
        );
      },
    ),
    // The carton QC check (issue #673): the matrix of cartons and, one
    // level down, one carton's detail. Opened by `PRD_CARTON_QC_DISPLAY`;
    // an Account whose `/me` carried no codes at all is an older server,
    // and the sidebar's role fallback decides then, so the address stays
    // open and the server's own gate answers. The detail is told whether
    // the Account may record (`PRD_CARTON_QC_RECORD`).
    GoRoute(
      path: Routes.cartonQc,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const AccessDeniedScreen();
        final held = account.account.permissions;
        if (held.isNotEmpty && !held.contains(destinationPermissions[Routes.cartonQc])) {
          return const AccessDeniedScreen();
        }
        return BlocProvider<CartonQcMatrixBloc>(
          create: (context) => CartonQcMatrixBloc(
            productionApi: context.read<ProductionApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const CartonQcMatrixStarted()),
          child: const CartonQcMatrixScreen(),
        );
      },
    ),
    GoRoute(
      path: '${Routes.cartonQc}/cartons/:cartonId',
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const AccessDeniedScreen();
        final held = account.account.permissions;
        if (held.isNotEmpty && !held.contains(destinationPermissions[Routes.cartonQc])) {
          return const AccessDeniedScreen();
        }
        final cartonId = state.pathParameters['cartonId']!;
        return BlocProvider<CartonQcDetailBloc>(
          key: ValueKey<String>('carton-qc|$cartonId'),
          create: (context) => CartonQcDetailBloc(
            productionApi: context.read<ProductionApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(CartonQcDetailStarted(cartonId: cartonId)),
          child: CartonQcDetailScreen(
            cartonId: cartonId,
            mayRecord: held.isEmpty || held.contains(cartonQcRecordPermission),
          ),
        );
      },
    ),
    // The bag measurement list (issue #674): a static sibling of the carton
    // detail's `cartons/:cartonId`, so the param route cannot swallow it.
    // Gated by the same display permission as the matrix.
    GoRoute(
      path: Routes.cartonQcMeasurements,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const AccessDeniedScreen();
        final held = account.account.permissions;
        if (held.isNotEmpty && !held.contains(destinationPermissions[Routes.cartonQc])) {
          return const AccessDeniedScreen();
        }
        return BlocProvider<CartonQcMeasurementsBloc>(
          create: (context) => CartonQcMeasurementsBloc(
            productionApi: context.read<ProductionApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const CartonQcMeasurementsStarted()),
          child: const CartonQcMeasurementsScreen(),
        );
      },
    ),
    // SAP output claims (issue #715, ADR-0077): gated by `PRD_OUTPUT_CLAIM`;
    // the Team Leader's tools by `PRD_OUTPUT_CLAIM_MANAGE`. The server's own
    // checks are the real gate.
    GoRoute(
      path: Routes.sapClaims,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const AccessDeniedScreen();
        final held = account.account.permissions;
        if (held.isNotEmpty && !held.contains(destinationPermissions[Routes.sapClaims])) {
          return const AccessDeniedScreen();
        }
        final manage = held.contains(sapClaimManagePermission);
        return BlocProvider<SapClaimsBloc>(
          create: (context) => SapClaimsBloc(
            productionApi: context.read<ProductionApi>(),
            authGateway: context.read<AuthGateway>(),
            mayManage: manage,
          )..add(const SapClaimsStarted()),
          child: SapClaimsScreen(mayManage: manage),
        );
      },
    ),
    GoRoute(
      path: Routes.sapPools,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const AccessDeniedScreen();
        final held = account.account.permissions;
        if (held.isNotEmpty && !held.contains(sapClaimManagePermission)) return const AccessDeniedScreen();
        return BlocProvider<SapPoolsBloc>(
          create: (context) => SapPoolsBloc(
            productionApi: context.read<ProductionApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const SapPoolsStarted()),
          child: const SapPoolsScreen(),
        );
      },
    ),
    // #638's address, kept: the same Screen with the Section and the shift
    // pinned, not a second copy of it.
    GoRoute(
      path: '${Routes.production}/:orgUnitId/outputs/:shiftInstanceId',
      redirect: (context, state) => Routes.outputDeclaration(
        state.pathParameters['orgUnitId']!,
        state.pathParameters['shiftInstanceId']!,
        date: state.uri.queryParameters['date'],
      ),
    ),
  ],
);
