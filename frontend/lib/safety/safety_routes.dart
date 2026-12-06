import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../actions/actions.dart' show ActionsApi;
import '../people/people.dart' show OrgUnitPickerBloc, OrgUnitPickerStarted;
import '../people_api.dart';
import '../platform/access_denied_screen.dart';
import '../platform/account_bloc.dart';
import '../platform/auth_gateway.dart';
import '../platform/destinations.dart';
import '../platform/dialog_page.dart';
import '../platform/routes.dart';
import 'body_parts_bloc.dart';
import 'body_parts_screen.dart';
import 'incident_classify_dialog.dart';
import 'incident_close_dialog.dart';
import 'incident_days_dialog.dart';
import 'incident_detail_bloc.dart';
import 'incident_detail_screen.dart';
import 'incident_due_date_dialog.dart';
import 'incident_form_dialog.dart';
import 'incident_raise_concern_dialog.dart';
import 'incident_severity_dialog.dart';
import 'incident_status_dialog.dart';
import 'incidents_screen.dart';
import 'injury_types_bloc.dart';
import 'injury_types_screen.dart';
import 'observation_detail_bloc.dart';
import 'observation_detail_screen.dart';
import 'observation_form_dialog.dart';
import 'observation_raise_action_dialog.dart';
import 'observations_screen.dart';
import 'safety_api.dart';
import 'safety_incidents_bloc.dart';
import 'safety_observations_bloc.dart';

/// The Safety Module's addresses: every Screen and dialog route it owns.
///
/// Mounted by `platform/router.dart`, which composes every Module's routes and
/// knows none of their Screens (ADR-0012). Order inside each list is the
/// order go_router matches in, so a literal path precedes a `:param` sibling.
ModuleRoutes safetyRoutes() => ModuleRoutes(
  insideShell: <RouteBase>[
    // Safety incidents (issue #226) — a `ShellRoute` of its own, for the
    // same reason Non-conformances has one: `SafetyIncidentsBloc` is
    // created exactly once and shared by the register and the record
    // form's own address below (a child `GoRoute`'s page is a *sibling*
    // of its parent's, so a Bloc provided inside the register's builder
    // would not be visible to the form).
    //
    // The guard is the whole Module rather than a role set: the register
    // is a Site-wide read for every admitted Account, and recording
    // needs only a write Grant reaching the Org Unit it occurred at, or
    // the administrator role — both of which the server decides. An
    // operator is offered this Destination exactly as a manager is.
    ShellRoute(
      builder: (context, state, child) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const AccessDeniedScreen();
        return BlocProvider<SafetyIncidentsBloc>(
          create: (context) => SafetyIncidentsBloc(
            safetyApi: context.read<SafetyApi>(),
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const SafetyIncidentsStarted()),
          child: child,
        );
      },
      routes: [
        GoRoute(
          path: Routes.safetyIncidents,
          builder: (context, state) {
            final account = context.watch<AccountBloc>().state;
            if (account is! AccountApproved) return const SizedBox.shrink();
            return const SafetyIncidentsScreen();
          },
          routes: [
            // `/safety/incidents/record` — the record form, addressed
            // rather than popped (ADR-0021, the binding design comment
            // on #223): a refresh lands on the register with the form
            // open, and `record` cannot collide with the detail route
            // below because it is not an id.
            GoRoute(
              path: 'record',
              pageBuilder: (context, state) {
                final account = context.watch<AccountBloc>().state;
                return DialogPage<void>(
                  key: state.pageKey,
                  builder: (dialogContext) {
                    if (account is! AccountApproved) return const SizedBox.shrink();
                    final register = context.watch<SafetyIncidentsBloc>().state;
                    final siteId =
                        register is SafetyIncidentsLoaded ? register.siteId : null;
                    if (siteId == null) {
                      return const AlertDialog(
                        key: SafetyIncidentsScreen.formLoadingKey,
                        content: SizedBox(
                          height: 80,
                          child: Center(child: CircularProgressIndicator()),
                        ),
                      );
                    }
                    // The chooser inside the form browses People's tree
                    // through the same Bloc the Non-conformance form
                    // uses, scoped to this dialog and opened on the
                    // Site on screen.
                    return BlocProvider<OrgUnitPickerBloc>(
                      create: (context) => OrgUnitPickerBloc(
                        peopleApi: context.read<PeopleApi>(),
                        authGateway: context.read<AuthGateway>(),
                        initialSiteId: siteId,
                      )..add(const OrgUnitPickerStarted()),
                      child: SafetyIncidentFormDialog(siteId: siteId),
                    );
                  },
                );
              },
            ),
          ],
        ),
        // `/safety/incidents/:id` — a `ShellRoute` of its own so
        // `SafetyIncidentDetailBloc` is created exactly once, and
        // **keyed on the id in the address**: go_router reuses a
        // route's page when the *pattern* matches, so moving from one
        // incident to another would otherwise leave this Bloc — and the
        // Screen reading it — holding the record before (issue #183's
        // own bug, fixed the same way for Non-conformances).
        ShellRoute(
          builder: (context, state, child) {
            final incidentId = state.pathParameters['id']!;
            return BlocProvider<SafetyIncidentDetailBloc>(
              key: ValueKey<String>(incidentId),
              create: (context) => SafetyIncidentDetailBloc(
                safetyApi: context.read<SafetyApi>(),
                // Raising a Concern from this incident is a write to
                // the action log (issue #229), so this Bloc holds the
                // Actions Module's client too — reached through its
                // own entry point.
                actionsApi: context.read<ActionsApi>(),
                authGateway: context.read<AuthGateway>(),
              )..add(SafetyIncidentDetailStarted(incidentId)),
              child: child,
            );
          },
          routes: [
            GoRoute(
              // Absolute, because this route is a *sibling* of the
              // register's rather than a child of it: a relative `:id`
              // here resolves against the Module shell and matches
              // `/:id`, not `/safety/incidents/:id`.
              path: '${Routes.safetyIncidents}/:id',
              builder: (context, state) => SafetyIncidentDetailScreen(
                incidentId: state.pathParameters['id']!,
              ),
              routes: [
                // `/safety/incidents/:id/due-date` — setting or
                // changing the investigation due date (issue #228).
                // Needs only an edit Grant, so it is always offered.
                GoRoute(
                  path: 'due-date',
                  pageBuilder: (context, state) {
                    final detail = context.watch<SafetyIncidentDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! SafetyIncidentDetailLoaded) {
                          return const AlertDialog(
                            key: SafetyIncidentDueDateDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return SafetyIncidentDueDateDialog(incident: detail.incident);
                      },
                    );
                  },
                ),
                // `/safety/incidents/:id/status` — the ordinary ladder
                // move: open -> investigating -> actions_pending (issue
                // #228). Closing is its own address below.
                GoRoute(
                  path: 'status',
                  pageBuilder: (context, state) {
                    final detail = context.watch<SafetyIncidentDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! SafetyIncidentDetailLoaded) {
                          return const AlertDialog(
                            key: SafetyIncidentStatusDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return SafetyIncidentStatusDialog(incident: detail.incident);
                      },
                    );
                  },
                ),
                // `/safety/incidents/:id/classify` — the injury
                // classification (issue #224, ADR-0037): who was hurt,
                // what the injury was, where on the body. Needs Safety
                // authority, asked inside the dialog where it is read in
                // a build rather than frozen here.
                GoRoute(
                  path: 'classify',
                  pageBuilder: (context, state) {
                    final detail = context.watch<SafetyIncidentDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! SafetyIncidentDetailLoaded) {
                          return const AlertDialog(
                            key: SafetyIncidentClassifyDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return SafetyIncidentClassifyDialog(incident: detail.incident);
                      },
                    );
                  },
                ),
                // `/safety/incidents/:id/severity` — correcting the
                // severity level (issue #228, #223 decision 5). Needs
                // Safety authority, asked inside the dialog where it is
                // also read in a build rather than frozen here.
                GoRoute(
                  path: 'severity',
                  pageBuilder: (context, state) {
                    final detail = context.watch<SafetyIncidentDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! SafetyIncidentDetailLoaded) {
                          return const AlertDialog(
                            key: SafetyIncidentSeverityDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return SafetyIncidentSeverityDialog(incident: detail.incident);
                      },
                    );
                  },
                ),
                // `/safety/incidents/:id/days` — recording the days the
                // injury cost (issue #228). Needs Safety authority.
                GoRoute(
                  path: 'days',
                  pageBuilder: (context, state) {
                    final detail = context.watch<SafetyIncidentDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! SafetyIncidentDetailLoaded) {
                          return const AlertDialog(
                            key: SafetyIncidentDaysDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return SafetyIncidentDaysDialog(incident: detail.incident);
                      },
                    );
                  },
                ),
                // `/safety/incidents/:id/close` — closing (issue #228,
                // #223 decision 4). Needs Safety authority, a note, and
                // the days settled above the no-injury rung; never
                // refused for an open Concern.
                GoRoute(
                  path: 'close',
                  pageBuilder: (context, state) {
                    final detail = context.watch<SafetyIncidentDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! SafetyIncidentDetailLoaded) {
                          return const AlertDialog(
                            key: SafetyIncidentCloseDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return SafetyIncidentCloseDialog(incident: detail.incident);
                      },
                    );
                  },
                ),
                // `/safety/incidents/:id/raise-concern` — raising a
                // Concern from this incident in the action log (issue
                // #229). Addressed for the same reason every other
                // transition is (ADR-0021): a refresh lands on the
                // record with the form open, and the write itself is
                // the Actions Module's route reached through its own
                // client entry point. Anyone who can see the Site may
                // raise one — a Grant is not asked here or by the
                // server (#198's Concern rule).
                GoRoute(
                  path: 'raise-concern',
                  pageBuilder: (context, state) {
                    final detail = context.watch<SafetyIncidentDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! SafetyIncidentDetailLoaded) {
                          return const AlertDialog(
                            key: SafetyIncidentRaiseConcernDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return SafetyIncidentRaiseConcernDialog(incident: detail.incident);
                      },
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      ],
    ),
    // Safety observations (issue #230) — a `ShellRoute` of its own, the
    // same reason the incident register above has one:
    // `SafetyObservationsBloc` is created exactly once and shared by
    // the register and the record form's own address below.
    //
    // The guard is the whole Module rather than a role set, the same
    // reasoning the incident register's own comment gives: the register
    // is a Site-wide read for every admitted Account, and recording
    // needs only a write Grant reaching the Org Unit it was observed
    // at, or the administrator role — both of which the server
    // decides.
    ShellRoute(
      builder: (context, state, child) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const AccessDeniedScreen();
        return BlocProvider<SafetyObservationsBloc>(
          create: (context) => SafetyObservationsBloc(
            safetyApi: context.read<SafetyApi>(),
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const SafetyObservationsStarted()),
          child: child,
        );
      },
      routes: [
        GoRoute(
          path: Routes.safetyObservations,
          builder: (context, state) {
            final account = context.watch<AccountBloc>().state;
            if (account is! AccountApproved) return const SizedBox.shrink();
            return const SafetyObservationsScreen();
          },
          routes: [
            // `/safety/observations/record` — the record form,
            // addressed rather than popped (ADR-0021), mirroring
            // `/safety/incidents/record` exactly.
            GoRoute(
              path: 'record',
              pageBuilder: (context, state) {
                final account = context.watch<AccountBloc>().state;
                return DialogPage<void>(
                  key: state.pageKey,
                  builder: (dialogContext) {
                    if (account is! AccountApproved) return const SizedBox.shrink();
                    final register = context.watch<SafetyObservationsBloc>().state;
                    final siteId =
                        register is SafetyObservationsLoaded ? register.siteId : null;
                    if (siteId == null) {
                      return const AlertDialog(
                        key: SafetyObservationsScreen.formLoadingKey,
                        content: SizedBox(
                          height: 80,
                          child: Center(child: CircularProgressIndicator()),
                        ),
                      );
                    }
                    return BlocProvider<OrgUnitPickerBloc>(
                      create: (context) => OrgUnitPickerBloc(
                        peopleApi: context.read<PeopleApi>(),
                        authGateway: context.read<AuthGateway>(),
                        initialSiteId: siteId,
                      )..add(const OrgUnitPickerStarted()),
                      child: SafetyObservationFormDialog(siteId: siteId),
                    );
                  },
                );
              },
            ),
          ],
        ),
        // `/safety/observations/:id` — a `ShellRoute` of its own so
        // `SafetyObservationDetailBloc` is created exactly once and
        // **keyed on the id in the address**, the same fix issue #183
        // gave the incident detail route above.
        ShellRoute(
          builder: (context, state, child) {
            final observationId = state.pathParameters['id']!;
            return BlocProvider<SafetyObservationDetailBloc>(
              key: ValueKey<String>(observationId),
              create: (context) => SafetyObservationDetailBloc(
                safetyApi: context.read<SafetyApi>(),
                // Raising an Action from this observation is a write to
                // the action log (issue #231), so this Bloc holds the
                // Actions Module's client too — reached through its own
                // entry point.
                actionsApi: context.read<ActionsApi>(),
                authGateway: context.read<AuthGateway>(),
              )..add(SafetyObservationDetailStarted(observationId)),
              child: child,
            );
          },
          routes: [
            GoRoute(
              // Absolute, because this route is a *sibling* of the
              // register's rather than a child of it — the same
              // reasoning the incident detail route above gives.
              path: '${Routes.safetyObservations}/:id',
              builder: (context, state) => SafetyObservationDetailScreen(
                observationId: state.pathParameters['id']!,
              ),
              routes: [
                // `/safety/observations/:id/raise-action` — raising an
                // Action from this observation in the action log (issue
                // #231). Addressed for the same reason every other
                // transition is (ADR-0021): a refresh lands on the
                // record with the form open, and the write itself is
                // the Actions Module's route reached through its own
                // client entry point. Anyone who can see the Site may
                // raise one — a Grant is not asked here or by the
                // server (#231's own acceptance criterion).
                GoRoute(
                  path: 'raise-action',
                  pageBuilder: (context, state) {
                    final detail = context.watch<SafetyObservationDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! SafetyObservationDetailLoaded) {
                          return const AlertDialog(
                            key: SafetyObservationRaiseActionDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return SafetyObservationRaiseActionDialog(
                          observation: detail.observation,
                        );
                      },
                    );
                  },
                ),
              ],
            ),
          ],
        ),
      ],
    ),
    // The Safety Module's two catalogues (issue #224): the Injury types
    // and Body parts an injury classification draws on, both shared by
    // every Site (ADR-0005). Not role-gated here, the same shape
    // `Routes.products` and `Routes.defectCodes` take: neither read
    // carries an admin or scope check of its own
    // (injury-type-routes.js/body-part-routes.js), so a Screen-level
    // refusal would close a door the route itself opens. What IS
    // administrator-only is the **Destination** (the binding design
    // comment on #223 — "the last two filter away for a
    // non-administrator"), and the write affordances inside each Screen.
    GoRoute(
      path: Routes.injuryTypes,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return BlocProvider<InjuryTypesBloc>(
          create: (context) => InjuryTypesBloc(
            safetyApi: context.read<SafetyApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const InjuryTypesStarted()),
          child: InjuryTypesScreen(isAdmin: account.account.role == Roles.admin),
        );
      },
    ),
    GoRoute(
      path: Routes.bodyParts,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return BlocProvider<BodyPartsBloc>(
          create: (context) => BodyPartsBloc(
            safetyApi: context.read<SafetyApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const BodyPartsStarted()),
          child: BodyPartsScreen(isAdmin: account.account.role == Roles.admin),
        );
      },
    ),
  ],
);
