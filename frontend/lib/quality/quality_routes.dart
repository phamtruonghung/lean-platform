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
import 'complaint_detail_bloc.dart';
import 'complaint_detail_screen.dart';
import 'complaint_form_dialog.dart';
import 'complaint_link_dialog.dart';
import 'complaint_nonconformance_dialog.dart';
import 'complaint_respond_dialog.dart';
import 'complaints_bloc.dart';
import 'complaints_screen.dart';
import 'customers_bloc.dart';
import 'customers_screen.dart';
import 'defect_codes_bloc.dart';
import 'defect_codes_screen.dart';
import 'nonconformance_cancel_dialog.dart';
import 'nonconformance_concession_dialog.dart';
import 'nonconformance_detail_bloc.dart';
import 'nonconformance_detail_screen.dart';
import 'nonconformance_disposition_dialog.dart';
import 'nonconformance_form_dialog.dart';
import 'nonconformance_link_concern_dialog.dart';
import 'nonconformance_lower_severity_dialog.dart';
import 'nonconformance_quantity_dialog.dart';
import 'nonconformance_raise_concern_dialog.dart';
import 'nonconformance_reopen_dialog.dart';
import 'nonconformance_update_dialog.dart';
import 'nonconformances_bloc.dart';
import 'nonconformances_screen.dart';
import 'products_bloc.dart';
import 'products_screen.dart';
import 'quality_api.dart';
import 'slide_show_bloc.dart';
import 'slide_show_screen.dart';
import 'supplier_ncr_detail_bloc.dart';
import 'supplier_ncr_detail_screen.dart';
import 'supplier_ncr_disposition_dialog.dart';
import 'supplier_ncr_form_dialog.dart';
import 'supplier_ncr_link_dialog.dart';
import 'supplier_ncr_nonconformance_dialog.dart';
import 'supplier_ncrs_bloc.dart';
import 'supplier_ncrs_screen.dart';
import 'suppliers_bloc.dart';
import 'suppliers_screen.dart';

/// The Quality Module's addresses: every Screen and dialog route it owns.
///
/// Mounted by `platform/router.dart`, which composes every Module's routes and
/// knows none of their Screens (ADR-0012). Order inside each list is the
/// order go_router matches in, so a literal path precedes a `:param` sibling.
ModuleRoutes qualityRoutes() => ModuleRoutes(
  insideShell: <RouteBase>[
    // The Quality Module's two catalogues (issue #203): the Products the
    // plant makes and the Defect codes a Non-conformance is recorded
    // against, both shared by every Site (ADR-0005). Offered to every
    // approved Account, the same openness `Routes.jobRoles` and
    // `Routes.skills` above already have and for the same reason: neither
    // read carries an admin or scope check of its own
    // (product-routes.js/defect-code-routes.js). Only the write
    // affordances inside each Screen are gated to `isAdmin`.
    GoRoute(
      path: Routes.products,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return BlocProvider<ProductsBloc>(
          create: (context) => ProductsBloc(
            qualityApi: context.read<QualityApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const ProductsStarted()),
          child: ProductsScreen(isAdmin: account.account.role == Roles.admin),
        );
      },
    ),
    GoRoute(
      path: Routes.defectCodes,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return BlocProvider<DefectCodesBloc>(
          create: (context) => DefectCodesBloc(
            qualityApi: context.read<QualityApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const DefectCodesStarted()),
          child: DefectCodesScreen(isAdmin: account.account.role == Roles.admin),
        );
      },
    ),
    // The Customer list and the customer complaint register (issue #214),
    // the Module's two remaining Destinations. The list is a catalogue
    // read like the two above it (any approved Account, only its writes
    // the administrator's), so it takes the same shape; the complaint
    // register needs a `ShellRoute` of its own for the reason the
    // Non-conformance register does — `ComplaintsBloc` is created exactly
    // once and shared by the register, the record form's own address and
    // the detail Screen.
    //
    // Both guards are the whole Module rather than a role set: the
    // Customer list is a shared catalogue (ADR-0005) and the register is
    // a Site-wide read for every admitted Account, while both write
    // surfaces are gated by the server on the Grant that reaches the
    // record's own Org Unit (and, for a Customer, on the administrator
    // role). An operator is offered both Destinations exactly as a
    // manager is.
    GoRoute(
      path: Routes.customers,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return BlocProvider<CustomersBloc>(
          create: (context) => CustomersBloc(
            qualityApi: context.read<QualityApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const CustomersStarted()),
          child: CustomersScreen(isAdmin: account.account.role == Roles.admin),
        );
      },
    ),
    // The slide show (issue #419). Its own Bloc beside the route, created
    // once: the Site, the running order and the play state are the
    // Screen's whole memory, and leaving the Screen should forget them.
    // The Screen's keys are wrapped here rather than inside it so the
    // Bloc is the one the route created.
    GoRoute(
      path: Routes.slideShow,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return BlocProvider<SlideShowBloc>(
          create: (context) => SlideShowBloc(
            qualityApi: context.read<QualityApi>(),
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const SlideShowStarted()),
          child: const SlideShowShortcuts(child: SlideShowScreen()),
        );
      },
    ),
    ShellRoute(
      builder: (context, state, child) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const AccessDeniedScreen();
        return BlocProvider<ComplaintsBloc>(
          create: (context) => ComplaintsBloc(
            qualityApi: context.read<QualityApi>(),
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const ComplaintsStarted()),
          child: child,
        );
      },
      routes: [
        GoRoute(
          path: Routes.complaints,
          builder: (context, state) {
            final account = context.watch<AccountBloc>().state;
            if (account is! AccountApproved) return const SizedBox.shrink();
            return const ComplaintsScreen();
          },
          routes: [
            // `/complaints/new` — the record form, addressed rather than
            // popped (ADR-0021), and `new` cannot collide with the detail
            // route below because it is not an id.
            GoRoute(
              path: 'new',
              pageBuilder: (context, state) {
                final account = context.watch<AccountBloc>().state;
                return DialogPage<void>(
                  key: state.pageKey,
                  builder: (dialogContext) {
                    if (account is! AccountApproved) return const SizedBox.shrink();
                    final register = context.watch<ComplaintsBloc>().state;
                    final siteId =
                        register is ComplaintsLoaded ? register.siteId : null;
                    if (siteId == null) {
                      return const AlertDialog(
                        key: ComplaintsScreen.formLoadingKey,
                        content: SizedBox(
                          height: 80,
                          child: Center(child: CircularProgressIndicator()),
                        ),
                      );
                    }
                    // The chooser inside the form browses People's tree
                    // through the same Bloc the Non-conformance form uses,
                    // scoped to this dialog and opened on the Site on
                    // screen.
                    return BlocProvider<OrgUnitPickerBloc>(
                      create: (context) => OrgUnitPickerBloc(
                        peopleApi: context.read<PeopleApi>(),
                        authGateway: context.read<AuthGateway>(),
                        initialSiteId: siteId,
                      )..add(const OrgUnitPickerStarted()),
                      child: ComplaintFormDialog(siteId: siteId),
                    );
                  },
                );
              },
            ),
          ],
        ),
        // `/complaints/:id` and its three addresses — a `ShellRoute` of
        // its own so `ComplaintDetailBloc` is created exactly once and
        // shared by the Screen and the three dialogs beside it, and
        // **keyed on the id in the address**: go_router reuses a route's
        // page when the *pattern* matches, so moving from one complaint
        // to another would otherwise leave this Bloc — and the Screen
        // reading it — holding the record before (issue #183's own bug).
        ShellRoute(
          builder: (context, state, child) {
            final complaintId = state.pathParameters['id']!;
            return BlocProvider<ComplaintDetailBloc>(
              key: ValueKey<String>(complaintId),
              create: (context) => ComplaintDetailBloc(
                qualityApi: context.read<QualityApi>(),
                authGateway: context.read<AuthGateway>(),
              )..add(ComplaintDetailStarted(complaintId)),
              child: child,
            );
          },
          routes: [
            GoRoute(
              // Absolute, because this route is a *sibling* of the
              // register's rather than a child of it: a relative `:id`
              // here resolves against the Module shell and matches
              // `/:id`, not `/complaints/:id`.
              path: '${Routes.complaints}/:id',
              builder: (context, state) => ComplaintDetailScreen(
                complaintId: state.pathParameters['id']!,
              ),
              routes: [
                // `/complaints/:id/respond` — closing it with the
                // response the customer was given.
                GoRoute(
                  path: 'respond',
                  pageBuilder: (context, state) {
                    final detail = context.watch<ComplaintDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! ComplaintDetailLoaded) {
                          return const AlertDialog(
                            key: ComplaintRespondDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return ComplaintRespondDialog(complaint: detail.complaint);
                      },
                    );
                  },
                ),
                // `/complaints/:id/nonconformance` — recording the
                // Non-conformance that controls the complained-of product.
                GoRoute(
                  path: 'nonconformance',
                  pageBuilder: (context, state) {
                    final detail = context.watch<ComplaintDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! ComplaintDetailLoaded) {
                          return const AlertDialog(
                            key: ComplaintNonconformanceDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return ComplaintNonconformanceDialog(complaint: detail.complaint);
                      },
                    );
                  },
                ),
                // `/complaints/:id/link` — linking one that exists.
                GoRoute(
                  path: 'link',
                  pageBuilder: (context, state) {
                    final detail = context.watch<ComplaintDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! ComplaintDetailLoaded) {
                          return const AlertDialog(
                            key: ComplaintLinkDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return ComplaintLinkDialog(complaint: detail.complaint);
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
    // The Supplier list and the supplier NCR register (issue #215), the
    // Module's two remaining Destinations and the same pair the Customer
    // slice above files. The list is a catalogue read like the two above
    // it (any approved Account, only its writes the administrator's), so
    // it takes the same shape; the NCR register needs a `ShellRoute` of
    // its own for the reason the complaint register does —
    // `SupplierNcrsBloc` is created exactly once and shared by the
    // register, the record form's own address and the detail Screen.
    GoRoute(
      path: Routes.suppliers,
      builder: (context, state) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const SizedBox.shrink();
        return BlocProvider<SuppliersBloc>(
          create: (context) => SuppliersBloc(
            qualityApi: context.read<QualityApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const SuppliersStarted()),
          child: SuppliersScreen(isAdmin: account.account.role == Roles.admin),
        );
      },
    ),
    ShellRoute(
      builder: (context, state, child) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const AccessDeniedScreen();
        return BlocProvider<SupplierNcrsBloc>(
          create: (context) => SupplierNcrsBloc(
            qualityApi: context.read<QualityApi>(),
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const SupplierNcrsStarted()),
          child: child,
        );
      },
      routes: [
        GoRoute(
          path: Routes.supplierNcrs,
          builder: (context, state) {
            final account = context.watch<AccountBloc>().state;
            if (account is! AccountApproved) return const SizedBox.shrink();
            return const SupplierNcrsScreen();
          },
          routes: [
            // `/supplier-ncrs/new` — the record form, addressed rather
            // than popped (ADR-0021), and `new` cannot collide with the
            // detail route below because it is not an id.
            GoRoute(
              path: 'new',
              pageBuilder: (context, state) {
                final account = context.watch<AccountBloc>().state;
                return DialogPage<void>(
                  key: state.pageKey,
                  builder: (dialogContext) {
                    if (account is! AccountApproved) return const SizedBox.shrink();
                    final register = context.watch<SupplierNcrsBloc>().state;
                    final siteId =
                        register is SupplierNcrsLoaded ? register.siteId : null;
                    if (siteId == null) {
                      return const AlertDialog(
                        key: SupplierNcrsScreen.formLoadingKey,
                        content: SizedBox(
                          height: 80,
                          child: Center(child: CircularProgressIndicator()),
                        ),
                      );
                    }
                    // The chooser inside the form browses People's tree
                    // through the same Bloc the complaint form uses,
                    // scoped to this dialog and opened on the Site on
                    // screen.
                    return BlocProvider<OrgUnitPickerBloc>(
                      create: (context) => OrgUnitPickerBloc(
                        peopleApi: context.read<PeopleApi>(),
                        authGateway: context.read<AuthGateway>(),
                        initialSiteId: siteId,
                      )..add(const OrgUnitPickerStarted()),
                      child: SupplierNcrFormDialog(siteId: siteId),
                    );
                  },
                );
              },
            ),
          ],
        ),
        // `/supplier-ncrs/:id` and its four addresses — a `ShellRoute` of
        // its own so `SupplierNcrDetailBloc` is created exactly once and
        // shared by the Screen and the four dialogs beside it, and
        // **keyed on the id in the address**: go_router reuses a route's
        // page when the *pattern* matches, so moving from one NCR to
        // another would otherwise leave this Bloc — and the Screen
        // reading it — holding the record before (issue #183's own bug).
        ShellRoute(
          builder: (context, state, child) {
            final supplierNcrId = state.pathParameters['id']!;
            return BlocProvider<SupplierNcrDetailBloc>(
              key: ValueKey<String>(supplierNcrId),
              create: (context) => SupplierNcrDetailBloc(
                qualityApi: context.read<QualityApi>(),
                authGateway: context.read<AuthGateway>(),
              )..add(SupplierNcrDetailStarted(supplierNcrId)),
              child: child,
            );
          },
          routes: [
            GoRoute(
              // Absolute, because this route is a *sibling* of the
              // register's rather than a child of it: a relative `:id`
              // here resolves against the Module shell and matches
              // `/:id`, not `/supplier-ncrs/:id`.
              path: '${Routes.supplierNcrs}/:id',
              builder: (context, state) => SupplierNcrDetailScreen(
                supplierNcrId: state.pathParameters['id']!,
              ),
              routes: [
                // `/supplier-ncrs/:id/disposition` — the Supplier's
                // disposition and what was recovered.
                GoRoute(
                  path: 'disposition',
                  pageBuilder: (context, state) {
                    final detail = context.watch<SupplierNcrDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! SupplierNcrDetailLoaded) {
                          return const AlertDialog(
                            key: SupplierNcrDispositionDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return SupplierNcrDispositionDialog(
                          supplierNcr: detail.supplierNcr,
                        );
                      },
                    );
                  },
                ),
                // `/supplier-ncrs/:id/nonconformance` — recording the
                // Non-conformance that controls the received lot.
                GoRoute(
                  path: 'nonconformance',
                  pageBuilder: (context, state) {
                    final detail = context.watch<SupplierNcrDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! SupplierNcrDetailLoaded) {
                          return const AlertDialog(
                            key: SupplierNcrNonconformanceDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return SupplierNcrNonconformanceDialog(
                          supplierNcr: detail.supplierNcr,
                        );
                      },
                    );
                  },
                ),
                // `/supplier-ncrs/:id/link` — linking one that exists.
                GoRoute(
                  path: 'link',
                  pageBuilder: (context, state) {
                    final detail = context.watch<SupplierNcrDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! SupplierNcrDetailLoaded) {
                          return const AlertDialog(
                            key: SupplierNcrLinkDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return SupplierNcrLinkDialog(
                          supplierNcr: detail.supplierNcr,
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
    // Non-conformances (issue #205) — a `ShellRoute` of its own, for the
    // same reason Work orders and Actions have one: `NonconformancesBloc`
    // is created exactly once and shared by the register and the record
    // form's own address below (a child `GoRoute`'s page is a *sibling*
    // of its parent's, so a Bloc provided inside the register's builder
    // would not be visible to the form).
    //
    // The guard is the whole Module rather than a role set: the register
    // is a Site-wide read for every admitted Account — "anyone who can
    // see the Site can find and read it" is the ticket's own sentence —
    // and recording needs only a write Grant reaching the Org Unit the
    // product was found at. The server is the real gate on both. An
    // operator is offered this Destination exactly as a manager is.
    ShellRoute(
      builder: (context, state, child) {
        final account = context.watch<AccountBloc>().state;
        if (account is! AccountApproved) return const AccessDeniedScreen();
        return BlocProvider<NonconformancesBloc>(
          create: (context) => NonconformancesBloc(
            qualityApi: context.read<QualityApi>(),
            peopleApi: context.read<PeopleApi>(),
            authGateway: context.read<AuthGateway>(),
          )..add(const NonconformancesStarted()),
          child: child,
        );
      },
      routes: [
        GoRoute(
          path: Routes.nonConformances,
          builder: (context, state) {
            final account = context.watch<AccountBloc>().state;
            if (account is! AccountApproved) return const SizedBox.shrink();
            return const NonconformancesScreen();
          },
          routes: [
            // `/non-conformances/new` — the record form, addressed
            // rather than popped (ADR-0021): a refresh lands on the
            // register with the form open, and `new` cannot collide with
            // the detail route below because it is not an id.
            GoRoute(
              path: 'new',
              pageBuilder: (context, state) {
                final account = context.watch<AccountBloc>().state;
                return DialogPage<void>(
                  key: state.pageKey,
                  builder: (dialogContext) {
                    if (account is! AccountApproved) return const SizedBox.shrink();
                    final register = context.watch<NonconformancesBloc>().state;
                    final siteId =
                        register is NonconformancesLoaded ? register.siteId : null;
                    if (siteId == null) {
                      return const AlertDialog(
                        key: NonconformancesScreen.formLoadingKey,
                        content: SizedBox(
                          height: 80,
                          child: Center(child: CircularProgressIndicator()),
                        ),
                      );
                    }
                    // The chooser inside the form browses People's tree
                    // through the same Bloc the Asset form uses, scoped
                    // to this dialog and opened on the Site on screen.
                    return BlocProvider<OrgUnitPickerBloc>(
                      create: (context) => OrgUnitPickerBloc(
                        peopleApi: context.read<PeopleApi>(),
                        authGateway: context.read<AuthGateway>(),
                        initialSiteId: siteId,
                      )..add(const OrgUnitPickerStarted()),
                      child: NonconformanceFormDialog(siteId: siteId),
                    );
                  },
                );
              },
            ),
          ],
        ),
        // `/non-conformances/:id` and its own two addresses — a
        // `ShellRoute` of its own so `NonconformanceDetailBloc` is created
        // exactly once and shared by the Screen and the two dialogs
        // beside it, and **keyed on the id in the address**: go_router
        // reuses a route's page when the *pattern* matches, so moving
        // from one Non-conformance to another would otherwise leave this
        // Bloc — and the Screen reading it — holding the record before
        // (issue #183's own bug, fixed the same way for Actions).
        ShellRoute(
          builder: (context, state, child) {
            final nonconformanceId = state.pathParameters['id']!;
            return BlocProvider<NonconformanceDetailBloc>(
              key: ValueKey<String>(nonconformanceId),
              create: (context) => NonconformanceDetailBloc(
                qualityApi: context.read<QualityApi>(),
                // Raising a Concern from this record and linking it to
                // one are writes to the action log (issue #208), so this
                // Bloc holds the Actions Module's client too — reached
                // through its own entry point.
                actionsApi: context.read<ActionsApi>(),
                authGateway: context.read<AuthGateway>(),
              )..add(NonconformanceDetailStarted(nonconformanceId)),
              child: child,
            );
          },
          routes: [
            GoRoute(
              // Absolute, because this route is a *sibling* of the
              // register's rather than a child of it: a relative `:id`
              // here resolves against the Module shell and matches
              // `/:id`, not `/non-conformances/:id`.
              path: '${Routes.nonConformances}/:id',
              builder: (context, state) => NonconformanceDetailScreen(
                nonconformanceId: state.pathParameters['id']!,
              ),
              routes: [
                // `/non-conformances/:id/quantity` — increasing the
                // affected quantity. Nested under the record's own route
                // rather than sitting beside it, the same choice the
                // Action phase dialog makes: a sibling address would pop
                // the caller back to the register with the record they
                // were reading gone.
                GoRoute(
                  path: 'quantity',
                  pageBuilder: (context, state) {
                    final detail = context.watch<NonconformanceDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! NonconformanceDetailLoaded) {
                          return const AlertDialog(
                            key: NonconformanceQuantityDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return NonconformanceQuantityDialog(
                          nonconformance: detail.nonconformance,
                        );
                      },
                    );
                  },
                ),
                // `/non-conformances/:id/update` — raising the severity
                // and recording the immediate containment that makes the
                // record contained.
                GoRoute(
                  path: 'update',
                  pageBuilder: (context, state) {
                    final detail = context.watch<NonconformanceDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! NonconformanceDetailLoaded) {
                          return const AlertDialog(
                            key: NonconformanceUpdateDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return NonconformanceUpdateDialog(
                          nonconformance: detail.nonconformance,
                        );
                      },
                    );
                  },
                ),
                // `/non-conformances/:id/disposition` — dealing with
                // some of the product (issue #206): scrap, rework with
                // its minutes, or back to the supplier.
                GoRoute(
                  path: 'disposition',
                  pageBuilder: (context, state) {
                    final detail = context.watch<NonconformanceDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! NonconformanceDetailLoaded) {
                          return const AlertDialog(
                            key: NonconformanceDispositionDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return NonconformanceDispositionDialog(
                          nonconformance: detail.nonconformance,
                        );
                      },
                    );
                  },
                ),
                // `/non-conformances/:id/concession` — accepting the
                // product as it is, which needs Quality authority.
                GoRoute(
                  path: 'concession',
                  pageBuilder: (context, state) {
                    final detail = context.watch<NonconformanceDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! NonconformanceDetailLoaded) {
                          return const AlertDialog(
                            key: NonconformanceConcessionDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        // The dialog is reachable by address, so it says
                        // why rather than rendering a control the caller
                        // may not use — the server refuses it either way
                        // (ADR-0021's three outcomes). The authority
                        // itself is read inside the dialog, where it is
                        // also read in a build rather than frozen here.
                        return NonconformanceConcessionDialog(
                          nonconformance: detail.nonconformance,
                        );
                      },
                    );
                  },
                ),
                // `/non-conformances/:id/lower-severity` — the
                // correction issue #205 refused a recorder.
                GoRoute(
                  path: 'lower-severity',
                  pageBuilder: (context, state) {
                    final detail = context.watch<NonconformanceDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! NonconformanceDetailLoaded) {
                          return const AlertDialog(
                            key: NonconformanceLowerSeverityDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return NonconformanceLowerSeverityDialog(
                          nonconformance: detail.nonconformance,
                        );
                      },
                    );
                  },
                ),
                // `/non-conformances/:id/reopen` — putting a closed
                // record back on the log, with a note.
                GoRoute(
                  path: 'reopen',
                  pageBuilder: (context, state) {
                    final detail = context.watch<NonconformanceDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! NonconformanceDetailLoaded) {
                          return const AlertDialog(
                            key: NonconformanceReopenDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return NonconformanceReopenDialog(
                          nonconformance: detail.nonconformance,
                        );
                      },
                    );
                  },
                ),
                // `/non-conformances/:id/cancel` — cancelling a record
                // made in error, with a note.
                GoRoute(
                  path: 'cancel',
                  pageBuilder: (context, state) {
                    final detail = context.watch<NonconformanceDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! NonconformanceDetailLoaded) {
                          return const AlertDialog(
                            key: NonconformanceCancelDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return NonconformanceCancelDialog(
                          nonconformance: detail.nonconformance,
                        );
                      },
                    );
                  },
                ),
                // `/non-conformances/:id/raise-concern` — raising a
                // Concern from this record in the action log (issue
                // #208). Addressed for the same reason every other
                // transition is (ADR-0021): a refresh lands on the
                // record with the form open, and the write itself is the
                // Actions Module's route reached through its own client
                // entry point.
                GoRoute(
                  path: 'raise-concern',
                  pageBuilder: (context, state) {
                    final detail = context.watch<NonconformanceDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! NonconformanceDetailLoaded) {
                          return const AlertDialog(
                            key: NonconformanceRaiseConcernDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return NonconformanceRaiseConcernDialog(
                          nonconformance: detail.nonconformance,
                        );
                      },
                    );
                  },
                ),
                // `/non-conformances/:id/link-concern` — linking this
                // record to a Concern that already exists, so one
                // problem answering several occurrences stays one
                // Concern (issue #208).
                GoRoute(
                  path: 'link-concern',
                  pageBuilder: (context, state) {
                    final detail = context.watch<NonconformanceDetailBloc>().state;
                    return DialogPage<void>(
                      key: state.pageKey,
                      builder: (dialogContext) {
                        if (detail is! NonconformanceDetailLoaded) {
                          return const AlertDialog(
                            key: NonconformanceLinkConcernDialog.loadingKey,
                            content: SizedBox(
                              height: 80,
                              child: Center(child: CircularProgressIndicator()),
                            ),
                          );
                        }
                        return NonconformanceLinkConcernDialog(
                          nonconformance: detail.nonconformance,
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
  ],
);
