import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../l10n/app_localizations.dart';
import '../people/people.dart' show OrgUnitPickerBloc, OrgUnitPickerStarted;
import '../people_api.dart';
import '../platform/access_denied_screen.dart';
import '../platform/account_bloc.dart';
import '../platform/auth_gateway.dart';
import '../platform/dialog_page.dart';
import '../platform/routes.dart';
import 'action.dart';
import 'action_cancel_dialog.dart';
import 'action_detail_bloc.dart';
import 'action_detail_screen.dart';
import 'action_escalate_dialog.dart';
import 'action_form_dialog.dart';
import 'action_measure_dialog.dart';
import 'action_phase_complete_dialog.dart';
import 'action_unlink_nonconformance_dialog.dart';
import 'actions_api.dart';
import 'actions_bloc.dart';
import 'actions_screen.dart';
import 'capa_cause_dialog.dart';
import 'capa_detail_bloc.dart';
import 'capa_detail_screen.dart';
import 'capa_effectiveness_dialog.dart';
import 'capa_report_screen.dart';
import 'capa_why_dialog.dart';
import 'capas_bloc.dart';
import 'capas_screen.dart';
import 'open_capa_dialog.dart';

/// The Actions Module's addresses: every Screen and dialog route it owns.
///
/// Mounted by `platform/router.dart`, which composes every Module's routes and
/// knows none of their Screens (ADR-0012). Order inside each list is the
/// order go_router matches in, so a literal path precedes a `:param` sibling.
ModuleRoutes actionsRoutes() => ModuleRoutes(
  outsideShell: <RouteBase>[
    // The CAPA report (issue #212) — the whole investigation laid out as an
    // 8D at its own address, printable from the browser.
    //
    // **Outside the Shell, deliberately, and it is the ticket's own point.**
    // A `ShellRoute` wraps every child in `PlatformShell`, so a report
    // declared inside the CAPA's own `ShellRoute` below would carry the
    // sidebar, the brand header and the account footer onto every printed
    // page. Sign-in and awaiting-Approval are siblings of the Shell for the
    // same reason, and so is the floor surface; `accountRedirect` is what
    // decides who reaches the address, not the Shell's chrome.
    //
    // A sibling `GoRoute` rather than a child of the CAPA's own detail route,
    // and it could not have been matched by one: `/actions/capas/:id/report`
    // is four segments, and the routes inside the Shell declare no `:id`
    // child that could take it (unlike `/actions/capas`, which the Action
    // detail route *would* take for an Action whose id is `capas` — see the
    // CAPA list's own note below). It is declared here, before the Shell,
    // because that is where the addresses reached without chrome live.
    //
    // No gate of its own either: reading a CAPA is a platform-wide read for
    // every active Account (ADR-0009, and `/api/actions/capas/:id` asks
    // nothing more), so a report that refused a reader would be a second,
    // stricter rule for one record's own Screen.
    GoRoute(
      path: '${Routes.actions}/capas/:id/report',
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        // Sealed-state type narrowing, not a per-Screen access check — the
        // same line the Shell's own builder takes: `accountRedirect` has
        // already decided that nobody but an admitted Account reaches an
        // address like this, and a caller on their way to sign-in must not
        // see a refusal flash first.
        if (account is! AccountApproved) return const SizedBox.shrink();
        final capaId = state.pathParameters['id']!;
        return BlocProvider<CapaDetailBloc>(
          // Keyed on the CAPA this report is of, for the reason the CAPA's
          // own Screen keys its Bloc: go_router reuses a route's page when
          // the route *pattern* matches, so moving from one report to another
          // without a new key would repaint the first investigation's report
          // under the second one's address.
          key: ValueKey<String>('capa-report-$capaId'),
          create: (context) => CapaDetailBloc(
            actionsApi: context.read<ActionsApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(CapaDetailStarted(capaId)),
          child: CapaReportScreen(capaId: capaId),
        );
      },
    ),
  ],
  insideShell: <RouteBase>[
    // The CAPA list (issue #211) — every investigation on the Platform,
    // with the effectiveness check each one is waiting on. A `ShellRoute`
    // of its own so `CapasBloc` is created once and shared by the list and
    // by the Org Unit filter dialog over it.
    //
    // **Declared before the Actions `ShellRoute` below, and that ordering
    // is load-bearing.** go_router matches in declaration order, and
    // `/actions/capas` is the same two segments as `/actions/:id` — so a
    // list declared after the log would be taken for an Action whose id is
    // `capas` and read `/api/actions/capas` as one Action's detail. The
    // CAPA's own detail route needs no such care: `/actions/capas/:id` is
    // three segments, and the Action detail route has no `:id` child that
    // could match it.
    //
    // Offered to every approved Account, like the log it sits beside: a
    // CAPA list is a platform-wide read (ADR-0009), and the one gate in
    // this slice that is per-record — who may record an effectiveness
    // check — is asked on the check's own address, inside the dialog.
    ShellRoute(
      builder: (context, state, child) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const AccessDeniedScreen();
        return BlocProvider<CapasBloc>(
          create: (context) => CapasBloc(
            actionsApi: context.read<ActionsApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const CapasStarted()),
          child: child,
        );
      },
      routes: [
        GoRoute(
          path: Routes.capas,
          builder: (context, state) {
            final account = context.watch<AccountBloc>().state;
            if (account is! AccountApproved) return const SizedBox.shrink();
            return const CapasScreen();
          },
        ),
      ],
    ),
    // Actions (issue #176) — a `ShellRoute` of its own, for the same
    // reason Work orders has one: `ActionsBloc` is created exactly once
    // and shared by the register and the raise form's own address below
    // (a child `GoRoute`'s page is a *sibling* of its parent's, so a Bloc
    // provided inside the register's builder would not be visible to it).
    //
    // The guard is the whole Module rather than a role set: the log is a
    // Site-wide read for every admitted Account, and raising needs only a
    // read Grant reaching the Org Unit a concern is about (ADR-0032). An
    // operator is offered this Destination exactly as a manager is.
    ShellRoute(
      builder: (context, state, child) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const AccessDeniedScreen();
        return BlocProvider<ActionsBloc>(
          create: (context) => ActionsBloc(
            actionsApi: context.read<ActionsApi>(),
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const ActionsStarted()),
          child: child,
        );
      },
      routes: [
        GoRoute(
          path: Routes.actions,
          builder: (context, state) {
            final account = context.watch<AccountBloc>().state;
            if (account is! AccountApproved) return const SizedBox.shrink();
            return const ActionsScreen();
          },
          routes: [
            // `/actions/new` — the raise form, addressed rather than
            // popped (ADR-0021): a refresh lands on the register with the
            // form open, and `new` cannot collide with the detail route
            // below because it is not an id.
            GoRoute(
              path: 'new',
              pageBuilder: (context, state) {
                final account = context.watch<AccountBloc>().state;
                return DialogPage<void>(
                  key: state.pageKey,
                  builder: (dialogContext) {
                    if (account is! AccountApproved) return const SizedBox.shrink();
                    final actionsState = context.watch<ActionsBloc>().state;
                    final siteId =
                        actionsState is ActionsLoaded ? actionsState.siteId : null;
                    if (siteId == null) {
                      return const AlertDialog(
                        key: ActionsScreen.formLoadingKey,
                        content: SizedBox(
                          height: 80,
                          child: Center(child: CircularProgressIndicator()),
                        ),
                      );
                    }
                    // The chooser inside the form browses People's tree
                    // through the same Bloc the Asset form uses, scoped to
                    // this dialog and opened on the Site on screen.
                    return BlocProvider<OrgUnitPickerBloc>(
                      create: (context) => OrgUnitPickerBloc(
                        peopleApi: context.read<PeopleApi>(),
                        authGateway: context.read<AuthGateway>(),
                        initialSiteId: siteId,
                      )..add(const OrgUnitPickerStarted()),
                      child: ActionFormDialog(siteId: siteId),
                    );
                  },
                );
              },
            ),
          ],
        ),
        // `/actions/:id` and its own transition address — a
        // `ShellRoute` of its own so `ActionDetailBloc` is created
        // exactly once and shared by the Screen and the phase dialog
        // beside it (a child `GoRoute`'s page is a *sibling* of its
        // parent's, so a Bloc provided inside the detail route's
        // builder would not be visible to the dialog).
        ShellRoute(
          builder: (context, state, child) {
            final actionId = state.pathParameters['id']!;
            return BlocProvider<ActionDetailBloc>(
              // Keyed by the Action in the address, and that is the whole
              // point: go_router reuses a route's page when the *pattern*
              // matches, so moving from one Action to another — a Concern
              // to a measure of it, most of all — updated the page in
              // place and left this Bloc (and the Screen reading it)
              // holding the Action before. Tapping a measure therefore
              // looked like nothing happened, which is exactly what the
              // deployed stack's reader found (issue #183). A new key is
              // a new bloc, a new Screen State, and a read of the Action
              // the address actually names.
              key: ValueKey<String>(actionId),
              create: (context) => ActionDetailBloc(
                actionsApi: context.read<ActionsApi>(),
                authGateway: context.read<AuthGateway>(),
              )..add(ActionDetailStarted(actionId)),
              child: child,
            );
          },
          routes: [
            GoRoute(
              // Absolute, because this route is a *sibling* of the
              // register's rather than a child of it (see the note
              // above): a relative `:id` here resolves against the Module
              // shell and matches `/:id`, not `/actions/:id`.
              path: '${Routes.actions}/:id',
              builder: (context, state) => ActionDetailScreen(
                actionId: state.pathParameters['id']!,
              ),
              routes: [
                // `/actions/:id/phases/:phase/complete` — completing
                // the open phase, addressed rather than popped
                // (ADR-0021), and **nested under the Action's own
                // route** rather than sitting beside it as the Work
                // orders' transition dialogs do. That is a deliberate
                // difference: those dialogs belong to the *list*,
                // which stays on screen beneath them, while this one
                // belongs to one Action's detail read — a sibling
                // address would pop the caller back to the register
                // with the Action they were reading gone. The host
                // refuses the address when the Action is no longer
                // waiting on the phase it names, which is the
                // client's half of the server's own 409.
                GoRoute(
                  path: 'phases/:phase/complete',
                  pageBuilder: (context, state) => DialogPage<void>(
                    key: state.pageKey,
                    builder: (dialogContext) => ActionPhaseCompleteDialogHost(
                      phase: state.pathParameters['phase']!,
                    ),
                  ),
                ),
                // `/actions/:id/measures/:measureType/new` — raising
                // a measure against this Concern (issue #178). Its
                // kind comes off the address and is checked against
                // the three the server accepts, so a mistyped one is
                // refused by name rather than sent to be refused.
                // `/actions/:id/escalate` — handing it up (issue
                // #180), addressed for the same reasons the other
                // two dialogs are.
                GoRoute(
                  path: 'escalate',
                  pageBuilder: (context, state) => DialogPage<void>(
                    key: state.pageKey,
                    builder: (dialogContext) => const ActionEscalateDialogHost(),
                  ),
                ),
                // `/actions/:id/capa` — opening a CAPA on this Concern
                // (issue #209, ADR-0034). Nested under the Action's own
                // route for the same reason its cancel and phase dialogs
                // are: this belongs to one Concern's detail read, and a
                // sibling address would pop the caller back to the
                // register with the Concern they were reading gone. The
                // dialog reads the Concern off the Bloc and collects the
                // team and the problem description; the authority the act
                // needs is read inside it, in a build.
                GoRoute(
                  path: 'capa',
                  pageBuilder: (context, state) => DialogPage<void>(
                    key: state.pageKey,
                    builder: (dialogContext) {
                      final current = context.watch<ActionDetailBloc>().state;
                      if (current is! ActionDetailLoaded) {
                        return const AlertDialog(
                          key: OpenCapaDialog.loadingKey,
                          content: SizedBox(
                            height: 80,
                            child: Center(child: CircularProgressIndicator()),
                          ),
                        );
                      }
                      return OpenCapaDialog(concern: current.action);
                    },
                  ),
                ),
                // `/actions/:id/cancel` — calling it off (issue
                // #179), addressed rather than popped and nested
                // under the Action for the same reason the phase
                // dialog is.
                GoRoute(
                  path: 'cancel',
                  pageBuilder: (context, state) => DialogPage<void>(
                    key: state.pageKey,
                    builder: (dialogContext) => const ActionCancelDialogHost(),
                  ),
                ),
                // `/actions/:id/nonconformances/:nonconformanceId/unlink`
                // — taking an occurrence back out of this Concern (issue
                // #208). Addressed for the same reason the other three
                // dialogs are, and it names *both* ends of the link it
                // is about, so the address is the whole request.
                GoRoute(
                  path: 'nonconformances/:nonconformanceId/unlink',
                  pageBuilder: (context, state) => DialogPage<void>(
                    key: state.pageKey,
                    builder: (dialogContext) => ActionUnlinkNonconformanceDialogHost(
                      nonconformanceId: state.pathParameters['nonconformanceId']!,
                    ),
                  ),
                ),
                GoRoute(
                  path: 'measures/:measureType/new',
                  pageBuilder: (context, state) {
                    final detail = context.watch<ActionDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        final current = context.watch<ActionDetailBloc>().state;
                        if (current is! ActionDetailLoaded || detail is! ActionDetailLoaded) {
                          return const AlertDialog(
                            key: ActionMeasureDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        final measureType = state.pathParameters['measureType']!;
                        if (!actionMeasureTypeOrder.contains(measureType)) {
                          return AlertDialog(
                            key: ActionMeasureDialog.unknownKindKey,
                            title: Text(
                              AppLocalizations.of(dialogContext).routerNotAMeasure,
                            ),
                            content: Text(
                              AppLocalizations.of(dialogContext).routerNotAMeasureBody,
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => context.pop(),
                                child: Text(
                                  AppLocalizations.of(dialogContext).routerBackToAction,
                                ),
                              ),
                            ],
                          );
                        }
                        // The chooser inside the form browses People's
                        // tree, scoped to this dialog, on the Site the
                        // Concern already sits in.
                        return BlocProvider<OrgUnitPickerBloc>(
                          create: (context) => OrgUnitPickerBloc(
                            peopleApi: context.read<PeopleApi>(),
                            authGateway: context.read<AuthGateway>(),
                            initialSiteId: current.action.siteId,
                          )..add(const OrgUnitPickerStarted()),
                          child: ActionMeasureDialog(
                            concern: current.action,
                            measureType: measureType,
                          ),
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
    // `/actions/capas/:id` — one CAPA's own Screen (issue #209). A
    // *sibling* of the Action detail route rather than a child of
    // it: a CAPA has its own id space (`capas`, the baseline's own
    // table) and its own Screen, and nesting it under the Concern
    // would leave the Concern's page mounted underneath it. The
    // address cannot be swallowed by `/actions/:id`: Express and
    // go_router both match a path a segment at a time, so a
    // three-segment path is never a two-segment one, and `capas` is
    // not an id.
    //
    // Keyed on the CAPA in the address, for the reason every other
    // detail route here is (issue #183): go_router reuses a route's
    // page when the *pattern* matches, so moving from one CAPA to
    // another would otherwise leave this Bloc — and the Screen
    // reading it — holding the investigation before.
    //
    // It is a `ShellRoute` of its own for the reason the Action detail
    // route is one (issue #210): a child `GoRoute`'s page is a
    // *sibling* of its parent's, so the three chain dialogs — add a
    // Why, revise one, remove one — would not see a `BlocProvider`
    // created inside the detail route's own builder. Providing it here
    // creates one `CapaDetailBloc` for the Screen and every dialog
    // over it, which is what makes a write from a dialog repaint the
    // chains behind it.
    ShellRoute(
      builder: (context, state, child) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        final capaId = state.pathParameters['id']!;
        return BlocProvider<CapaDetailBloc>(
          key: ValueKey<String>('capa-$capaId'),
          create: (context) => CapaDetailBloc(
            actionsApi: context.read<ActionsApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(CapaDetailStarted(capaId)),
          child: child,
        );
      },
      routes: [
        GoRoute(
          path: '${Routes.actions}/capas/:id',
          builder: (context, state) =>
              CapaDetailScreen(capaId: state.pathParameters['id']!),
          routes: [
            // `${Routes.actions}/capas/:id/whys/:chain/new` — adding a
            // Why to one of the two chains (issue #210). Nested under
            // the CAPA's own route so it shares the Bloc above and a
            // write repaints the chains behind it, exactly as the
            // Action's own measure dialog is nested under its Action.
            GoRoute(
              path: 'whys/:chain/new',
              pageBuilder: (context, state) => DialogPage<void>(
                key: state.pageKey,
                builder: (dialogContext) =>
                    CapaWhyDialog(chain: state.pathParameters['chain']!),
              ),
            ),
            // `.../whys/:chain/:whyId/edit` — revising one. It names
            // both the chain and the Why, so the address is the whole
            // request: a Why that is not in that chain is refused
            // rather than quietly edited.
            GoRoute(
              path: 'whys/:chain/:whyId/edit',
              pageBuilder: (context, state) => DialogPage<void>(
                key: state.pageKey,
                builder: (dialogContext) => CapaWhyEditDialog(
                  chain: state.pathParameters['chain']!,
                  whyId: state.pathParameters['whyId']!,
                ),
              ),
            ),
            // `.../whys/:chain/:whyId/remove` — taking one out of the
            // chain, with the confirmation that says so.
            GoRoute(
              path: 'whys/:chain/:whyId/remove',
              pageBuilder: (context, state) => DialogPage<void>(
                key: state.pageKey,
                builder: (dialogContext) => CapaWhyRemoveDialog(
                  chain: state.pathParameters['chain']!,
                  whyId: state.pathParameters['whyId']!,
                ),
              ),
            ),
            // The fishbone (issue #213): five addresses, one per thing a
            // team does to the candidate causes — record one under a 6M
            // category, revise it, decide it with the evidence, remove
            // it, and start a chain from one the evidence confirmed.
            // Nested under the CAPA's own route for the reason the three
            // chain dialogs above are: they share the `CapaDetailBloc`,
            // so a write repaints the fishbone behind the form.
            //
            // The category is in the address, because which of the six a
            // cause hangs from is the decision the caller made by opening
            // it — the same argument `/whys/:chain/new` makes for the
            // chain. `causes` is a literal segment where the three chain
            // addresses have `whys`, so no route here can be swallowed by
            // another.
            GoRoute(
              path: 'causes/:category/new',
              pageBuilder: (context, state) => DialogPage<void>(
                key: state.pageKey,
                builder: (dialogContext) =>
                    CapaCauseDialog(category: state.pathParameters['category']!),
              ),
            ),
            GoRoute(
              path: 'causes/:category/:causeId/edit',
              pageBuilder: (context, state) => DialogPage<void>(
                key: state.pageKey,
                builder: (dialogContext) => CapaCauseEditDialog(
                  category: state.pathParameters['category']!,
                  causeId: state.pathParameters['causeId']!,
                ),
              ),
            ),
            GoRoute(
              path: 'causes/:category/:causeId/verdict',
              pageBuilder: (context, state) => DialogPage<void>(
                key: state.pageKey,
                builder: (dialogContext) => CapaCauseVerdictDialog(
                  category: state.pathParameters['category']!,
                  causeId: state.pathParameters['causeId']!,
                ),
              ),
            ),
            GoRoute(
              path: 'causes/:category/:causeId/remove',
              pageBuilder: (context, state) => DialogPage<void>(
                key: state.pageKey,
                builder: (dialogContext) => CapaCauseRemoveDialog(
                  category: state.pathParameters['category']!,
                  causeId: state.pathParameters['causeId']!,
                ),
              ),
            ),
            GoRoute(
              path: 'causes/:category/:causeId/why',
              pageBuilder: (context, state) => DialogPage<void>(
                key: state.pageKey,
                builder: (dialogContext) => CapaWhyFromCauseDialog(
                  category: state.pathParameters['category']!,
                  causeId: state.pathParameters['causeId']!,
                ),
              ),
            ),
            // `.../capas/:id/effectiveness` — recording the check that
            // closes the investigation or sends its Concern round again
            // (issue #211). Nested under the CAPA's own route so it shares
            // the `CapaDetailBloc` above, and its answer repaints the
            // Screen behind it, exactly as the three chain dialogs do.
            //
            // No gate in this builder, deliberately: unlike a chain write,
            // this act is not a question the *router* can answer from a
            // value it already has — the rule is "Quality authority at
            // this CAPA's Org Unit, held by somebody who is not its team
            // lead", and the answer belongs with the record. The dialog
            // asks it against the CAPA it has read, and says which half
            // refused.
            GoRoute(
              path: 'effectiveness',
              pageBuilder: (context, state) => DialogPage<void>(
                key: state.pageKey,
                builder: (dialogContext) => const CapaEffectivenessDialog(),
              ),
            ),
          ],
        ),
      ],
    ),
  ],
);
