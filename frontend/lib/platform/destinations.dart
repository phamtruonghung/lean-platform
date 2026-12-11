/// The places an admitted Account can go, and which Accounts earn them.
///
/// Destinations name what a person does — the Directory, the Approval queue —
/// never the Module they belong to: nobody navigates to "People" (issue #39).
///
/// The sidebar files Destinations under group headings that *do* name the
/// Module behind them — People, Maintenance, Insights, Administration — which
/// issue #100 and ADR-0020 record as a deliberate, loud reversal of the
/// paragraph above's original rule. A group is a label and nothing more: it
/// has no address, cannot be selected, and opens nothing, so #39's real
/// concern (a Destination that opens a Module landing page) is still avoided.
/// See [DestinationGroup] and [groupDestinations].
library;

import 'package:flutter/material.dart';

import 'routes.dart';

/// The role strings the API answers with, mirroring the backend's own `ROLES`
/// (`backend/src/modules/people/authorization.js`).
abstract final class Roles {
  static const String operator = 'operator';
  static const String supervisor = 'supervisor';
  static const String engineer = 'engineer';
  static const String manager = 'manager';
  static const String admin = 'admin';
}

/// The roles that earn a whole Module, named once so the sidebar and the
/// route guard cannot disagree about who is let in. Maintenance's tool-and-
/// equipment Destinations (Assets, Work orders, Triage queue) are offered to
/// supervisor, engineer, manager and administrator, and not to operator: an
/// operator's own work is raising a Request and following it, which the
/// un-gated `My requests` Destination beside them covers (#55, #72).
abstract final class ModuleRoles {
  static const Set<String> maintenance = {
    Roles.supervisor,
    Roles.engineer,
    Roles.manager,
    Roles.admin,
  };

  /// The KPI Module (ADR-0055): the MTU line's catalogue, Targets and daily KPI
  /// Review. Deliberately not offered to `operator`, and deliberately not
  /// admin-only: the server asks `canAct` about the **Site's root Org Unit**,
  /// and a Grant reaches downward only, so an operator's line- or
  /// section-scoped Grants would be refused, while a supervisor, engineer or
  /// manager may hold the Site root. The server's own 403 stays the real gate;
  /// this set only keeps a door the routes would refuse out of the sidebar —
  /// the reasoning [maintenance] records.
  static const Set<String> kpi = {
    Roles.supervisor,
    Roles.engineer,
    Roles.manager,
    Roles.admin,
  };
}

/// One entry in the Shell's sidebar.
@immutable
class Destination {
  const Destination({
    required this.label,
    required this.icon,
    required this.path,
    this.roles,
    this.group,
  });

  final String label;
  final IconData icon;
  final String path;

  /// The roles that earn this destination, or null for one every admitted
  /// Account may reach.
  ///
  /// Superseded by [destinationPermissions] whenever the caller's permission
  /// codes are known (issue #492, ADR-0061): a permission is what decides a
  /// door now, and this set is the fallback for a response that carried none —
  /// exactly the shape the client had before roles were editable. Both are
  /// kept, not one replaced, because a cached client outliving a deploy must
  /// still show a usable sidebar.
  final Set<String>? roles;

  /// The heading this destination is filed under — one of
  /// [DestinationGroupNames]'s constants — or null to sit ungrouped above
  /// every heading, which only Home does (#100, ADR-0020). A literal string
  /// works here too, but a constant means a typo cannot silently create a
  /// heading [groupDestinations] never renders because it is not in
  /// [DestinationGroupNames.order].
  final String? group;

  /// Whether this Account may open this destination.
  ///
  /// [permissions] is the caller's effective permission codes from `/me`. When
  /// it is non-null the permission table is the one answer, whatever [roles]
  /// says; when it is null (an older server, a fixture that predates the
  /// field) the role set decides, as it always did.
  bool isVisibleTo(String role, {Set<String>? permissions}) {
    if (permissions != null) {
      final code = destinationPermissions[path];
      return code == null || permissions.contains(code);
    }
    return roles == null || roles!.contains(role);
  }

  /// Whether [location] is this destination or something beneath it.
  bool matches(String location) =>
      location == path || (path != '/' && location.startsWith('$path/'));
}

/// The Destination the Shell marks as current for [location] — the one whose own
/// path is the **most specific** match, or null when nothing matches (sign-in,
/// awaiting-Approval, the not-found Screen).
///
/// Most specific rather than every one that matches, because a Destination may
/// legitimately sit under another's address: the CAPA list is at
/// `/actions/capas` (issue #211), beneath the action log's own `/actions`, and a
/// Screen that marked every prefix would light two entries at once. The longest
/// matching path is the one the reader is actually in — the same rule the
/// address itself already follows, since a router matches the deepest route that
/// fits.
String? selectedDestinationPath(List<Destination> destinations, String location) {
  String? best;
  for (final destination in destinations) {
    if (!destination.matches(location)) continue;
    if (best == null || destination.path.length > best.length) best = destination.path;
  }
  return best;
}

/// The fixed order the sidebar's group headings render in (#100, ADR-0020).
/// Named once so the Shell and [platformDestinations] cannot disagree about
/// where a new Module's heading belongs.
abstract final class DestinationGroupNames {
  static const String people = 'People';
  static const String maintenance = 'Maintenance';
  static const String quality = 'Quality';
  static const String actions = 'Actions';
  static const String safety = 'Safety';
  static const String production = 'Production';
  static const String insights = 'Insights';
  static const String administration = 'Administration';

  static const List<String> order = [
    people,
    maintenance,
    actions,
    quality,
    safety,
    production,
    insights,
    administration,
  ];
}

/// One heading the Shell's sidebar files [Destination]s under, plus the
/// Destinations filed there — CONTEXT.md's **Destination group** entry.
///
/// A group is a label and nothing more: it has no address, cannot be
/// selected, and opens nothing (#100, ADR-0020). [name] is null only for the
/// ungrouped bucket at the top of the sidebar, which holds Home and Settings
/// and renders no heading of its own.
@immutable
class DestinationGroup {
  const DestinationGroup({required this.name, required this.destinations});

  final String? name;
  final List<Destination> destinations;
}

/// Files an already role-filtered [destinations] list (the output of
/// [destinationsFor]) under its headings, in [DestinationGroupNames.order].
///
/// Grouping is done by [DestinationGroupNames.order] rather than by list
/// order, so a group survives role filtering removing some — or all — of its
/// members without needing its remaining Destinations to stay adjacent. A
/// heading with no Destination left under it (either because
/// [platformDestinations] never gave it one, or because an Account's role
/// filtered every member away) is skipped entirely: an operator must never
/// see an empty **Administration** label (#100, ADR-0020). The Shell still
/// gates nothing itself — this only re-files what [destinationsFor] already
/// decided was visible.
List<DestinationGroup> groupDestinations(List<Destination> destinations) {
  final ungrouped = [
    for (final destination in destinations)
      if (destination.group == null) destination,
  ];
  return [
    if (ungrouped.isNotEmpty) DestinationGroup(name: null, destinations: ungrouped),
    for (final name in DestinationGroupNames.order)
      if (destinations.any((destination) => destination.group == name))
        DestinationGroup(
          name: name,
          destinations: [
            for (final destination in destinations)
              if (destination.group == name) destination,
          ],
        ),
  ];
}

// Ordered to match ADR-0020's table: Home ungrouped, then each group's
// members together, in the order the groups themselves render
// (DestinationGroupNames.order). `groupDestinations` re-files by [Destination.group]
// rather than by list position, so this ordering is not load-bearing for the
// Shell — but keeping it lines up with the table makes this list itself
// readable as the spec it implements.
const List<Destination> platformDestinations = [
  Destination(label: 'Home', icon: Icons.home_outlined, path: Routes.home),
  // Settings (issue t_c68dfd6e): the personal choices no Module owns — today,
  // the language the Platform speaks. Ungrouped beside Home rather than filed
  // under Administration, and offered to every admitted Account, because which
  // language a person reads is not an administrative privilege. Its `label`
  // stays the English identity the key `nav-item-Settings` and the tab title
  // are built from; the sidebar renders `l10n/destination_labels.dart`'s word
  // for it instead.
  Destination(label: 'Settings', icon: Icons.settings_outlined, path: Routes.settings),
  // Offered to every approved Account — no `roles` set, the same "everyone
  // admitted may reach this" shape Home already uses. ADR-0009 is exactly
  // the decision that a plant directory is not a secret gated by role.
  Destination(
    label: 'Directory',
    icon: Icons.people_outline,
    path: Routes.directory,
    group: DestinationGroupNames.people,
  ),
  // Also offered to every approved Account, for the same reason (issue #88):
  // `GET /job-roles` carries no admin or scope check of its own
  // (job-role-routes.js's own header), and it is what the Directory's own
  // job role filter and every Assignment's job role choice already read —
  // hiding the destination behind a role would gate a Screen the route
  // itself never refuses. Only the write affordances inside the Screen are
  // gated to an administrator.
  Destination(
    label: 'Job roles',
    icon: Icons.badge_outlined,
    path: Routes.jobRoles,
    group: DestinationGroupNames.people,
  ),
  // Also offered to every approved Account, for the same reason (issue #89):
  // `GET /skills` carries no admin or scope check of its own
  // (skill-routes.js's own header). Only the write affordances inside the
  // Screen are gated to an administrator.
  Destination(
    label: 'Skills',
    icon: Icons.verified_outlined,
    path: Routes.skills,
    group: DestinationGroupNames.people,
  ),
  // Also offered to every approved Account, for the same reason (issue #90):
  // neither `GET /sites` nor `GET .../org-units` carries an admin or scope
  // check of its own (ADR-0009's "a plant directory is not a secret" applies
  // here too). Only the write affordances inside the Screen are gated —
  // creating a root Org Unit to an administrator (ADR-0008), everything else
  // to the server's own scope check.
  Destination(
    label: 'Org Units',
    icon: Icons.account_tree_outlined,
    path: Routes.orgUnits,
    group: DestinationGroupNames.people,
  ),
  // Also offered to every approved Account (issue #249): reading the sheet
  // needs only visibility of the Site (attendance-routes.js's own
  // `canSeeSite` gate on the read), the same openness `Directory`/`Job
  // roles`/`Skills` above already have. Only the write affordances inside
  // the sheet Screen — marking a row, a stand-in, Confirm — are gated, by
  // the server's own edit-Grant check, exactly as the picker's and the
  // sheet's own headers describe.
  Destination(
    label: 'Attendance',
    icon: Icons.event_available_outlined,
    path: Routes.attendance,
    group: DestinationGroupNames.people,
  ),
  // Training records (issue #287, ADR-0043), offered to every approved
  // Account: the register is an open read, and only the "Raise training
  // record" control inside the Screen is gated, by an edit Grant somewhere.
  Destination(
    label: 'Training',
    icon: Icons.school_outlined,
    path: Routes.training,
    group: DestinationGroupNames.people,
  ),
  // My signature (issue #317, ADR-0052), offered to every approved Account:
  // the Signature is the person's own mark, so no `roles` are set. An Account
  // linked to no Employee is told it has none rather than refused.
  Destination(
    label: 'My signature',
    icon: Icons.draw_outlined,
    path: Routes.mySignature,
    group: DestinationGroupNames.people,
  ),
  // Leave requests (issue #265), offered to every active Account: anyone may
  // ask for leave. The "To decide" view inside the Screen is the part gated, by
  // an edit Grant somewhere or the administrator role.
  Destination(
    label: 'Leave requests',
    icon: Icons.beach_access_outlined,
    path: Routes.leaveRequests,
    group: DestinationGroupNames.people,
  ),
  // Assessments (issue #588, ADR-0068): the Question bank now, the register of
  // Assessments from a later slice. Offered to every approved Account, as
  // `PPL_ASSESSMENT_DISPLAY` is seeded on every role; the write affordances
  // inside the Screen follow `PPL_ASSESSMENT_CHANGE`.
  Destination(
    label: 'Assessments',
    icon: Icons.quiz_outlined,
    path: Routes.assessments,
    group: DestinationGroupNames.people,
  ),
  // The two cost catalogues (issue #252) — the rates an hour is costed at, and
  // what one unit of a Product is costed at. Filed under **People**, the group
  // that names the Module behind them (ADR-0020): both live in the People
  // Module because People already owns the Org Unit and cost-centre vocabulary
  // a rate is scoped by (cost-rates.js's own header), and neither earns a
  // Module — or a group — of its own for a CRUD surface.
  //
  // **Administrator only**, unlike Directory/Job roles/Skills/Org Units/
  // Attendance above them, which are offered to everyone. A plant's labour
  // rates are commercially sensitive in a way a job role list is not, and an
  // operator has nothing to do here: the one thing the numbers are for is the
  // Cost pillar of the tier board, which they already reach. This is the same
  // shape the Safety Module's two catalogues take (Injury types, Body parts) —
  // the Destination filters away, the Screen behind it does not, because the
  // read itself carries no admin check.
  Destination(
    label: 'Cost rates',
    icon: Icons.payments_outlined,
    path: Routes.costRates,
    roles: {Roles.admin},
    group: DestinationGroupNames.people,
  ),
  Destination(
    label: 'Product standard costs',
    icon: Icons.sell_outlined,
    path: Routes.productCosts,
    roles: {Roles.admin},
    group: DestinationGroupNames.people,
  ),
  Destination(
    label: 'Assets',
    icon: Icons.precision_manufacturing_outlined,
    path: Routes.assets,
    roles: ModuleRoles.maintenance,
    group: DestinationGroupNames.maintenance,
  ),
  // Parts and Stores (issue #80) are maintenance's own work too — the shared
  // catalogue and the shelves a job draws from — so they follow the same
  // Module role set as Assets and Work orders. Filed under Maintenance rather
  // than a group of their own: inventory is part of this Module, not a
  // separate one (ADR-0028).
  Destination(
    label: 'Parts',
    icon: Icons.inventory_2_outlined,
    path: Routes.parts,
    roles: ModuleRoles.maintenance,
    group: DestinationGroupNames.maintenance,
  ),
  Destination(
    label: 'Stores',
    icon: Icons.warehouse_outlined,
    path: Routes.stores,
    roles: ModuleRoles.maintenance,
    group: DestinationGroupNames.maintenance,
  ),
  Destination(
    label: 'Work orders',
    icon: Icons.build_outlined,
    path: Routes.workOrders,
    roles: ModuleRoles.maintenance,
    group: DestinationGroupNames.maintenance,
  ),
  // My requests (issue #72) is offered to every approved Account — no `roles`
  // set, the same "everyone admitted may reach this" shape Home and the
  // Directory already use. Anyone on the floor may raise a Request (raising
  // needs only a read Grant reaching the Asset's Org Unit), and this is where
  // they follow what they raised through to whatever became of it. This is the
  // Destination an operator earns the Module with, and deliberately the only
  // Maintenance one they are offered.
  Destination(
    label: 'My requests',
    icon: Icons.assignment_outlined,
    path: Routes.myRequests,
    group: DestinationGroupNames.maintenance,
  ),
  // The triage queue (issue #72) is maintenance's own work — accepting,
  // declining and de-duplicating what the floor asked for — so it follows the
  // Module's role set exactly as Assets and Work orders do.
  Destination(
    label: 'Triage queue',
    icon: Icons.rule_folder_outlined,
    path: Routes.requests,
    roles: ModuleRoles.maintenance,
    group: DestinationGroupNames.maintenance,
  ),
  // Downtime (issue #73) is maintenance's own work too — closing and
  // classifying the stops reported on the floor, and recording a Breakdown —
  // so it follows the same Module role set as Assets, Work orders and the
  // Triage queue, and is deliberately not offered to an operator.
  Destination(
    label: 'Downtime',
    icon: Icons.warning_amber_outlined,
    path: Routes.downtime,
    roles: ModuleRoles.maintenance,
    group: DestinationGroupNames.maintenance,
  ),
  // PM schedules (issue #74) follow the same Module role set as the rest of
  // maintenance: a supervisor, engineer, manager or administrator attaches a
  // Job plan to an Asset and reads what comes round next. An operator does
  // not, the same as every other Maintenance Destination but My requests.
  Destination(
    label: 'PM schedules',
    icon: Icons.event_repeat_outlined,
    path: Routes.pmSchedules,
    roles: ModuleRoles.maintenance,
    group: DestinationGroupNames.maintenance,
  ),
  // Meters (issue #79) are the instrument a PM schedule comes due on when it
  // runs on accumulated use rather than elapsed time, so they follow the same
  // Module role set as the schedules they feed.
  Destination(
    label: 'Meters',
    icon: Icons.speed_outlined,
    path: Routes.meters,
    roles: ModuleRoles.maintenance,
    group: DestinationGroupNames.maintenance,
  ),
  // Job plans (issue #74) is the administrator-managed catalogue a PM
  // schedule is built from, so its Destination is administrator-only — unlike
  // Skills and Job roles, whose reads the server leaves open, job-plan-routes.js
  // gates the whole catalogue's write surface on the administrator role and the
  // ticket treats it as an admin catalogue. The route itself admits maintenance
  // roles to read; this hides the door from everyone else's sidebar.
  Destination(
    label: 'Job plans',
    icon: Icons.description_outlined,
    path: Routes.jobPlans,
    roles: {Roles.admin},
    group: DestinationGroupNames.maintenance,
  ),
  // The tier board (issue #76) is offered to every approved Account — no
  // `roles` set, the same "everyone admitted may reach this" shape Home, the
  // Directory and My requests already use. The board is plant-wide and its read
  // is Site-wide with no Grant filter (ADR-0009): a tier board a supervisor can
  // only half-see is not a tier board. Filed under Insights rather than
  // Maintenance because it is a read about how the plant is being run, fed by
  // whichever Module's work, not a tool Maintenance does its own work in
  // (#100, ADR-0020).
  Destination(
    label: 'Tier board',
    icon: Icons.dashboard_outlined,
    path: Routes.tierBoard,
    group: DestinationGroupNames.insights,
  ),
  // Administrator only (issue #89) — `GET .../skill-coverage` is deliberately
  // narrower than every other Site-shaped read in the People Module
  // (skill-routes.js's own header: "how the plant is being run", not "who
  // works here"), the same reasoning that keeps `Accounts` administrator-only
  // below. Filed under Insights rather than People, for the same reason: it
  // is a read about how the plant is run, not about its people (#100,
  // ADR-0020).
  Destination(
    label: 'Skill coverage',
    icon: Icons.query_stats_outlined,
    path: Routes.skillCoverage,
    roles: {Roles.admin},
    group: DestinationGroupNames.insights,
  ),
  // The KPI Module (ADR-0055): the MTU line's KPI catalogue and its daily KPI
  // Review, both filed under Insights — reads about how the plant is being run.
  // One KPI's Targets are reached from a catalogue row at
  // `/kpi/:kpiId/targets` and are not a Destination (they need a `kpiId`);
  // `selectedDestinationPath` lights `/kpi` for them.
  Destination(
    label: 'KPI catalogue',
    icon: Icons.insights_outlined,
    path: Routes.kpi,
    roles: ModuleRoles.kpi,
    group: DestinationGroupNames.insights,
  ),
  Destination(
    label: 'KPI review',
    icon: Icons.fact_check_outlined,
    path: Routes.kpiReview,
    roles: ModuleRoles.kpi,
    group: DestinationGroupNames.insights,
  ),
  // Actions (issue #176) — the action log, and the first Destination behind a
  // Module of its own rather than one of the three that already existed
  // (ADR-0032). Offered to every approved Account, no `roles` set, the same
  // shape Home, the Directory and My requests use: anyone on the floor may
  // raise a Concern where they found it, and raising needs only a read Grant
  // reaching that Org Unit. Filed under its own heading, between the groups
  // where work is done and the groups where the plant is read about.
  Destination(
    label: 'Action log',
    icon: Icons.assignment_turned_in_outlined,
    path: Routes.actions,
    group: DestinationGroupNames.actions,
  ),
  // The Quality Module's two catalogues (issue #203) — the first Destinations
  // behind a fourth Module of its own after People, Maintenance and Actions
  // (ADR-0032's precedent for a Module earning its own heading). Offered to
  // every approved Account, no `roles` set, the same shape Directory, Job
  // roles, Skills and My requests use: both reads carry no admin and no Org
  // Unit scope of their own (product-routes.js's and defect-code-routes.js's
  // own headers — reference data everyone needs as a set of choices, ADR-0023),
  // so hiding the doors behind a role would gate addresses the routes never
  // refuse. Only the write affordances inside each Screen are gated to
  // `isAdmin`.
  //
  // Filed under Quality's own heading between Actions and Insights. ADR-0032
  // put Actions at the boundary between the groups where work is done and the
  // groups where the plant is read about, and that position is pinned by
  // actions_test.dart; Quality is filed beside it rather than in front of it,
  // so a new Module does not displace a decision another ADR already recorded.
  // The two catalogues are what this Module owns today; its Non-conformances
  // and CAPAs arrive as their own slices and file here.
  Destination(
    label: 'Products',
    icon: Icons.category_outlined,
    path: Routes.products,
    group: DestinationGroupNames.quality,
  ),
  Destination(
    label: 'Defect codes',
    icon: Icons.rule_outlined,
    path: Routes.defectCodes,
    group: DestinationGroupNames.quality,
  ),
  // The Module's first record of real work (issue #205): what has been found
  // not to conform. Offered to every approved Account like the two catalogues
  // above it, because the register is a Site-wide read (`canSeeSite`) and
  // recording needs only a write Grant reaching the Org Unit it is recorded
  // at — both of which the server decides, so a role on this Destination would
  // gate a door the route itself opens for an operator who works on the line.
  Destination(
    label: 'Non-conformances',
    icon: Icons.fact_check_outlined,
    path: Routes.nonConformances,
    group: DestinationGroupNames.quality,
  ),
  // The CAPA list (issue #211) — the investigations a Concern has been turned
  // into, and the effectiveness check each one is waiting on. Filed here, under
  // Quality, rather than with the Action log whose Module owns the record
  // (ADR-0034 keeps a CAPA beside its Concern rather than in a screen of its
  // own): a person scanning the sidebar is looking for quality's work, and the
  // address is this Module's only because the Concern it hangs off is.
  //
  // Offered to every approved Account, the same shape the four Quality
  // Destinations above it use: the list is a platform-wide read (ADR-0009), and
  // the one gate in the slice — who may record an effectiveness check — is
  // per-record and lives on the check's own address.
  Destination(
    label: 'CAPAs',
    icon: Icons.verified_outlined,
    path: Routes.capas,
    group: DestinationGroupNames.quality,
  ),
  // The Customer list and the customer complaints (issue #214). Filed here,
  // under Quality: a complaint is a quality record — the baseline's own table
  // is in the Quality pillar and its own comment says a Customer exists "so a
  // complaint has someone to belong to" — and the addresses are this Module's.
  //
  // Offered to every approved Account, the same shape the five Quality
  // Destinations above them use. The Customer list is shared reference data
  // (ADR-0005) and the complaint register is a Site-wide read, both of which
  // the server decides, so a role here would gate doors the routes themselves
  // open for an operator. The write affordances inside each Screen are what is
  // gated, and the server is the real gate on both: the administrator role for
  // a Customer, an edit Grant reaching the Org Unit for a complaint.
  Destination(
    label: 'Customers',
    icon: Icons.handshake_outlined,
    path: Routes.customers,
    group: DestinationGroupNames.quality,
  ),
  Destination(
    label: 'Customer complaints',
    icon: Icons.support_agent_outlined,
    path: Routes.complaints,
    group: DestinationGroupNames.quality,
  ),
  // The slide show (issue #419): the Quality issues chosen for the Site, one
  // picture at a time. Filed here, beside the two registers it draws from,
  // because it is the same records read differently — a wall rather than a
  // list. Offered to every approved Account for the same reason the registers
  // are: what it shows is what the Site's registers show, and the server
  // decides both (ADR-0009).
  Destination(
    label: 'Slide show',
    icon: Icons.slideshow_outlined,
    path: Routes.slideShow,
    group: DestinationGroupNames.quality,
  ),
  // The Supplier list and the supplier NCRs (issue #215) — the same surface
  // turned outward, filed beside the Customer pair for the same reasons: a
  // supplier NCR is a quality record (the baseline's own table is in the
  // Quality pillar and its comment says a Supplier exists "so an incoming
  // non-conformance has someone to charge"), and its addresses are this
  // Module's.
  //
  // Offered to every approved Account, the same shape the seven Quality
  // Destinations above them use: the Supplier list is shared reference data
  // (ADR-0005) and the register is a Site-wide read, both of which the server
  // decides, so a role here would gate doors the routes themselves open for an
  // operator. The write affordances inside each Screen are what is gated, and
  // the server is the real gate on both: the administrator role for a Supplier,
  // an edit Grant reaching the Org Unit for a supplier NCR.
  Destination(
    label: 'Suppliers',
    icon: Icons.local_shipping_outlined,
    path: Routes.suppliers,
    group: DestinationGroupNames.quality,
  ),
  Destination(
    label: 'Supplier NCRs',
    icon: Icons.report_gmailerrorred_outlined,
    path: Routes.supplierNcrs,
    group: DestinationGroupNames.quality,
  ),
  // The Safety Module's Destinations. The binding design on #223 names a
  // four-entry group — Incidents, Observations, Injury types, Body parts —
  // and all four exist as of issue #230. A group whose Destinations all
  // filter away renders no heading at all (#100, ADR-0020's own rule), which
  // is what lets the two administrator-only entries below sit here without
  // changing what a line supervisor sees.
  //
  // Offered to every approved Account, the same shape the Quality
  // Destinations above it use: the register is a Site-wide read
  // (`canSeeSite`) and recording needs only a write Grant reaching the Org
  // Unit it occurred at, or the administrator role — both of which the
  // server decides, so a role here would gate a door the route itself opens
  // for an operator who works on the line.
  Destination(
    label: 'Incidents',
    icon: Icons.health_and_safety_outlined,
    path: Routes.safetyIncidents,
    group: DestinationGroupNames.safety,
  ),
  // The leading indicator (issue #230): what was seen before anything went
  // wrong. Offered to every approved Account, the same reasoning as
  // Incidents above — the register is Site-wide and recording needs only a
  // write Grant or the administrator role, both server-decided.
  Destination(
    label: 'Observations',
    icon: Icons.visibility_outlined,
    path: Routes.safetyObservations,
    group: DestinationGroupNames.safety,
  ),
  // The Module's two shared catalogues (issue #224): what an injury was, and
  // where on the body. **Administrator only**, and deliberately unlike the
  // Quality Module's own two catalogues above, which are offered to everyone.
  // The binding design comment on #223 settles it: "the last two filter away
  // for a non-administrator, and a group whose Destinations all filter away
  // renders no heading — so a line supervisor sees a two-entry Safety group
  // and an administrator sees four". A line supervisor never maintains these;
  // the one thing they do with an Injury type is pick it in the classify
  // dialog, which reads the catalogue for itself.
  //
  // The Screens behind these addresses are NOT gated, because the reads are
  // not (injury-type-routes.js/body-part-routes.js open them to any active
  // Account): a non-administrator who follows a link sees the catalogue with
  // no write affordances on it, exactly as they would on `/products`. Only the
  // sidebar entry is filtered.
  Destination(
    label: 'Injury types',
    icon: Icons.healing_outlined,
    path: Routes.injuryTypes,
    roles: {Roles.admin},
    group: DestinationGroupNames.safety,
  ),
  Destination(
    label: 'Body parts',
    icon: Icons.accessibility_new_outlined,
    path: Routes.bodyParts,
    roles: {Roles.admin},
    group: DestinationGroupNames.safety,
  ),
  // The Production Module's Destination (issue #339, spec #332): the Shift
  // handover a Section's Team Leaders sign at each shift boundary. One entry,
  // at the Section chooser, because both of the Module's Screens are reached
  // through a Section — its board (`/production/sections/:id/board`) and one
  // shift's handover beneath it — and every address under
  // `/production/sections` lights this entry (`selectedDestinationPath`).
  //
  // Offered to every approved Account, no `roles` set: Team Leader is a Job
  // role, not an account role (ADR-0054), so the server's Grant check on the
  // Section is the only gate, and a role here would hide a door the routes
  // open to whoever holds the Section. Filed after Safety, beside the other
  // Modules that file behind Actions, so ADR-0032's placement of Actions
  // straight after Maintenance stays as it was.
  Destination(
    label: 'Shift handovers',
    icon: Icons.swap_horiz_outlined,
    path: Routes.production,
    group: DestinationGroupNames.production,
  ),
  // Output (issue #644): what a person produced, credited to them. Its own
  // entry beside the handover because it is a different record — labour, not a
  // shift boundary — and an operator should find it without knowing what a
  // shift instance is. `/production/outputs` does not sit under
  // `/production/sections`, so each entry lights only its own addresses.
  Destination(
    label: 'Output',
    icon: Icons.inventory_2_outlined,
    path: Routes.outputs,
    group: DestinationGroupNames.production,
  ),
  // The carton QC check (issue #673, spec D1): one tile per carton, so a QC
  // inspector sees the unfinished ones at a glance and confirms a carton's count
  // from its tem. The data is Production's (cartons and bags); the Destination is
  // Quality's, because the person who uses it is the Quality Inspector. Its door
  // is `PRD_CARTON_QC_DISPLAY`, held by the inspector, team leader, manager and
  // administrator roles and not by the standard or operator role, so no `roles`
  // set is given: the permission table below decides.
  Destination(
    label: 'Carton QC check',
    icon: Icons.inventory_outlined,
    path: Routes.cartonQc,
    group: DestinationGroupNames.quality,
  ),
  // Approvals and Accounts administer the Platform itself — who may sign in,
  // and what they may reach — rather than the plant's workforce, so they sit
  // under Administration rather than People (#100, ADR-0020).
  Destination(
    label: 'Approvals',
    icon: Icons.how_to_reg_outlined,
    path: Routes.approvals,
    roles: {Roles.admin},
    group: DestinationGroupNames.administration,
  ),
  Destination(
    label: 'Accounts',
    icon: Icons.manage_accounts_outlined,
    path: Routes.accounts,
    roles: {Roles.admin},
    group: DestinationGroupNames.administration,
  ),
  // What an Account may do (issue #492, ADR-0061): the catalogue of
  // permissions and the editable groups that carry them. Administrator-only
  // through its permission code, like the two above it — the door is the
  // code, the role set is only the fallback.
  Destination(
    label: 'Roles',
    icon: Icons.admin_panel_settings_outlined,
    path: Routes.roles,
    roles: {Roles.admin},
    group: DestinationGroupNames.administration,
  ),
  // The company identity, data-protection contact and retention periods the
  // personal data notice shows (Law 91/2025), and the version bump that makes
  // everyone acknowledge it again. Gated by the code that changes Accounts.
  Destination(
    label: 'Personal data notice',
    icon: Icons.privacy_tip_outlined,
    path: Routes.privacyNoticeSettings,
    roles: {Roles.admin},
    group: DestinationGroupNames.administration,
  ),
];

/// The permission code each Destination's door is guarded by (issue #492,
/// ADR-0061).
///
/// **One table, not a field on each `Destination`**, so the sidebar's doors and
/// `backend/src/modules/people/permissions.js` can be compared line by line —
/// and so a new Screen added to [platformDestinations] without a code here is
/// visible as a one-line omission rather than hidden in forty edits. Home is
/// absent on purpose: it is a landing page, not a function, so it stays
/// ungated for every admitted Account exactly as it was.
///
/// The codes are the backend catalogue's own strings. A path missing from this
/// map is offered to everyone (`isVisibleTo` treats a missing code as no gate),
/// which is the truthful reading of a Destination nobody has classified yet —
/// and the reason a new Screen must be added here in the same change that
/// gives it a permission.
const Map<String, String> destinationPermissions = {
  Routes.directory: 'PPL_DIRECTORY_DISPLAY',
  Routes.jobRoles: 'PPL_JOB_ROLES_DISPLAY',
  Routes.skills: 'PPL_SKILLS_DISPLAY',
  Routes.orgUnits: 'PPL_ORG_UNITS_DISPLAY',
  Routes.attendance: 'PPL_ATTENDANCE_DISPLAY',
  Routes.training: 'PPL_TRAINING_DISPLAY',
  Routes.mySignature: 'PPL_SIGNATURE_OWN',
  Routes.leaveRequests: 'PPL_LEAVE_REQUESTS_DISPLAY',
  Routes.assessments: 'PPL_ASSESSMENT_DISPLAY',
  Routes.costRates: 'PPL_COST_RATES_MAINTAIN',
  Routes.productCosts: 'PPL_PRODUCT_COSTS_MAINTAIN',
  Routes.assets: 'MTN_ASSETS_DISPLAY',
  Routes.parts: 'MTN_PARTS_DISPLAY',
  Routes.stores: 'MTN_STORES_DISPLAY',
  Routes.workOrders: 'MTN_WORK_ORDERS_DISPLAY',
  Routes.myRequests: 'MTN_REQUESTS_RAISE',
  Routes.requests: 'MTN_REQUESTS_TRIAGE',
  Routes.downtime: 'MTN_DOWNTIME_DISPLAY',
  Routes.pmSchedules: 'MTN_PM_SCHEDULES_DISPLAY',
  Routes.meters: 'MTN_METERS_DISPLAY',
  Routes.jobPlans: 'MTN_JOB_PLANS_MAINTAIN',
  Routes.tierBoard: 'INS_TIER_BOARD_DISPLAY',
  Routes.skillCoverage: 'INS_SKILL_COVERAGE_DISPLAY',
  Routes.kpi: 'INS_KPI_CATALOGUE_DISPLAY',
  Routes.kpiReview: 'INS_KPI_REVIEW_DISPLAY',
  Routes.actions: 'ACT_LOG_DISPLAY',
  Routes.capas: 'ACT_CAPA_DISPLAY',
  Routes.products: 'QLT_PRODUCTS_DISPLAY',
  Routes.defectCodes: 'QLT_DEFECT_CODES_DISPLAY',
  Routes.nonConformances: 'QLT_NONCONFORMANCES_DISPLAY',
  Routes.customers: 'QLT_CUSTOMERS_DISPLAY',
  Routes.complaints: 'QLT_COMPLAINTS_DISPLAY',
  Routes.slideShow: 'QLT_SLIDESHOW_DISPLAY',
  Routes.suppliers: 'QLT_SUPPLIERS_DISPLAY',
  Routes.supplierNcrs: 'QLT_SUPPLIER_NCRS_DISPLAY',
  Routes.safetyIncidents: 'SAF_INCIDENTS_DISPLAY',
  Routes.safetyObservations: 'SAF_OBSERVATIONS_DISPLAY',
  Routes.injuryTypes: 'SAF_INJURY_TYPES_MAINTAIN',
  Routes.bodyParts: 'SAF_BODY_PARTS_MAINTAIN',
  Routes.production: 'PRD_HANDOVER_DISPLAY',
  Routes.outputs: 'PRD_OUTPUT_DISPLAY',
  Routes.cartonQc: 'PRD_CARTON_QC_DISPLAY',
  Routes.approvals: 'ADM_APPROVALS_DISPLAY',
  Routes.accounts: 'ADM_ACCOUNTS_DISPLAY',
  Routes.roles: rolesPermission,
  Routes.privacyNoticeSettings: privacyNoticeChangePermission,
};

/// The code that lets a person confirm a carton Đạt or Không đạt and cancel a
/// confirmation (issue #673, spec D2). The detail Screen reads it to disable the
/// buttons with a named reason; the backend's `PRD_CARTON_QC_RECORD` is the
/// string it must match.
const String cartonQcRecordPermission = 'PRD_CARTON_QC_RECORD';

/// The code that opens the Roles Screen (issue #492).
///
/// Named rather than repeated as a string literal, because it is asked in two
/// places that must agree: the table above (which hides the sidebar entry) and
/// `router.dart`'s per-Screen check (which locks the address). A literal in
/// each is one typo away from a door that is shut in the sidebar and open by
/// URL.
const String rolesPermission = 'ADM_ROLES_DISPLAY';

/// The code that lets a person edit the personal data notice's facts (Law
/// 91/2025); the backend's `PUT /api/people/privacy-notice` asks for the same
/// string. Asked by the Destination table and by the router's Screen check.
const String privacyNoticeChangePermission = 'ADM_ACCOUNTS_CHANGE';

/// The code that lets a person anonymise a former Employee (ADR-0075); the
/// backend's `POST /api/people/employees/:id/anonymise` asks for the same string.
const String anonymiseEmployeePermission = 'ADM_ACCOUNTS_CHANGE';

/// The code that lets a person change the assessment Question bank (issue
/// #588): the Add and Paste buttons exist only for a holder. Named for the same
/// reason as [rolesPermission] - the router asks it where it builds the Screen,
/// and the backend's `PPL_ASSESSMENT_CHANGE` is the string it must match.
const String assessmentChangePermission = 'PPL_ASSESSMENT_CHANGE';

/// The code that lets a person add, correct or retire a Question (issue #628):
/// a Quality Inspector maintains Assessments without writing the bank.
const String assessmentBankPermission = 'PPL_ASSESSMENT_QUESTION_CHANGE';

/// The code that lets a person sit an Assessment of their own (issue #588,
/// ADR-0068), seeded on every role like the read code. It opens the candidate's
/// own door only: whose Attempt it is, is the server's answer, not a client's.
const String assessmentSitPermission = 'PPL_ASSESSMENT_SIT';

/// The code that opens the marking queue and a paper's marking Screen (issue
/// #588, slice 4). Whose papers it reaches is the server's answer, by the
/// caller's write Grants.
const String assessmentMarkPermission = 'PPL_ASSESSMENT_MARK';

/// The destinations an Account holding [role] may use — and, since issue #492,
/// an Account holding [permissions].
///
/// [permissions] is the caller's effective set from `/me`. Passed, it decides
/// every door through [destinationPermissions] and [role] is not consulted at
/// all. Left null, this is exactly the function it was before: the role sets
/// decide, which is what an older server's answer or a test fixture's own
/// construction falls back to.
List<Destination> destinationsFor({
  required String role,
  Set<String>? permissions,
  List<Destination> destinations = platformDestinations,
}) {
  return [
    for (final destination in destinations)
      if (destination.isVisibleTo(role, permissions: permissions)) destination,
  ];
}
