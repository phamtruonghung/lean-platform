/// The Platform's addresses (`Routes`), the shape a Module hands the router
/// (`ModuleRoutes`), and the two authority questions a Screen asks of the
/// signed-in Account. Split out of `router.dart` so a Module's Screens can name
/// an address without importing the file that mounts every Module.
library;

import 'package:flutter/widgets.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import 'account_bloc.dart';

/// One Module's contribution to the router: the addresses it serves inside the
/// Shell, and the few it serves outside it (a printable form, a shared floor
/// device) where the sidebar must not be drawn.
final class ModuleRoutes {
  const ModuleRoutes({this.outsideShell = const <RouteBase>[], this.insideShell = const <RouteBase>[]});

  final List<RouteBase> outsideShell;
  final List<RouteBase> insideShell;
}

abstract final class Routes {
  static const String home = '/';
  static const String signIn = '/sign-in';
  static const String awaitingApproval = '/awaiting-approval';
  static const String changePassword = '/change-password';
  static const String approvals = '/approvals';
  static const String accounts = '/accounts';
  static const String roles = '/roles';

  /// Settings (issue t_c68dfd6e): the personal choices that belong to no
  /// Module — today, the language the Platform speaks. An address of its own,
  /// like every Screen (ADR-0019/ADR-0021), so it can be linked to and
  /// bookmarked.
  static const String settings = '/settings';
  static const String assets = '/assets';
  static const String workOrders = '/work-orders';
  static const String requests = '/requests';
  static const String myRequests = '/my-requests';
  static const String downtime = '/downtime';
  static const String pmSchedules = '/pm-schedules';
  static const String meters = '/meters';
  static const String jobPlans = '/job-plans';
  static const String parts = '/parts';
  static const String stores = '/stores';
  static const String directory = '/directory';
  static const String jobRoles = '/job-roles';
  static const String orgUnits = '/org-units';
  static const String skills = '/skills';
  static const String skillCoverage = '/skill-coverage';
  static const String attendance = '/attendance';

  /// The Training record register (issue #287) and, beneath it, one record
  /// (`/training/:id`). Filed under the People group.
  static const String training = '/training';

  /// A Trainee's own outstanding answers (issue #289), nested under
  /// [training] rather than a second Destination — the `/attendance/to-confirm`
  /// shape.
  static const String trainingToConfirm = '/training/to-confirm';

  /// The personal data (privacy) notice (Law 91/2025): routed outside the Shell
  /// and reachable signed out as well as signed in.
  static const String privacyNotice = '/privacy-notice';

  /// Where an approved Account that has not acknowledged the current notice
  /// version is held (Law 91/2025). A literal path beside [privacyNotice].
  static const String privacyAcknowledgement = '/privacy-notice/acknowledge';

  /// The administrator's edit of the notice's facts (Law 91/2025): inside the
  /// Shell, a Destination under Administration, gated by
  /// [privacyNoticeChangePermission].
  static const String privacyNoticeSettings = '/privacy-notice-settings';

  /// The caller's own Signature (issue #317, ADR-0052) - a Destination under
  /// the People group, offered to every approved Account.
  static const String mySignature = '/me/signature';

  /// One Training record's printed form (issue #292) — the plant's bilingual
  /// sheet, printable from the browser. A child address of the record's own
  /// (`/training/:id/form`) and routed **outside the Shell**, for the reason the
  /// CAPA report is: see `buildRouter`.
  static String trainingForm(String id) => '$training/$id/form';

  /// Leave requests (issue #265): asking for leave, and deciding what others
  /// asked for. Its dialogs are addresses beneath it (`/new`,
  /// `/:id/approve|reject|cancel`, ADR-0021).
  static const String leaveRequests = '/leave-requests';

  /// Assessments (issue #588, ADR-0068). `/assessments` is the Destination and
  /// the register; the Question bank, a new Assessment's form and one Attempt's
  /// sitting are addressed beneath it.
  static const String assessments = '/assessments';
  static const String assessmentQuestions = '/assessments/questions';
  static const String assessmentNew = '/assessments/new';

  /// One Assessment's detail (slice 6): the facts, the counts and every Attempt.
  /// Declared after the literal paths beneath `/assessments`, as
  /// `/training/to-confirm` precedes `/training/:id`.
  static String assessment(String id) => '$assessments/$id';

  /// One Attempt's sitting (spec section 8). The Assessment is in the address
  /// even though the Attempt id alone would find it: a person reads the URL back
  /// and should see which check they were sitting.
  static String assessmentSitting(String assessmentId, String attemptId) =>
      '$assessments/$assessmentId/attempts/$attemptId/sit';

  /// The marking queue, one paper's marking and one Attempt's result (slice 4).
  /// The queue is a literal beneath `/assessments`, declared before the
  /// `:id`-shaped addresses.
  static const String assessmentMarkingQueue = '/assessments/marking';
  static String assessmentMarking(String assessmentId, String attemptId) =>
      '$assessments/$assessmentId/attempts/$attemptId/marking';
  static String assessmentResult(String assessmentId, String attemptId) =>
      '$assessments/$assessmentId/attempts/$attemptId/result';

  /// The two cost catalogues (issue #252): the rates the plant costs an hour
  /// at, and what one unit of a Product is costed at. Addressed at the
  /// Platform root like `/job-roles` and `/skills` beside them rather than
  /// under a prefix — the People Module owns them (cost-rates.js's own header)
  /// but People has never claimed a path prefix, and a Destination names what a
  /// person does, not the Module behind it.
  static const String costRates = '/cost-rates';
  static const String productCosts = '/product-costs';

  static const String tierBoard = '/tier-board';

  /// The Quality Module's own Destinations (issue #203): the Product catalogue
  /// and the Defect code tree, at their own addresses so each can be linked to
  /// or bookmarked. The Module's later slices — Non-conformances, CAPAs —
  /// arrive as siblings of these, the way `${actions}/:id` sits beside
  /// [actions].
  static const String products = '/products';
  static const String defectCodes = '/defect-codes';
  /// The Non-conformance register, its record form (`/non-conformances/new`),
  /// one record's detail (`/non-conformances/:id`) and the two controls that
  /// change it after it is recorded (`/:id/quantity`, `/:id/update`) — all
  /// addressed, per ADR-0021. `new` cannot collide with the detail route
  /// because it is not an id.
  static const String nonConformances = '/non-conformances';

  /// The Safety Module's own Destinations (issue #226): the incident register,
  /// its record form (`/safety/incidents/record`, the binding design comment
  /// on #223) and one incident's detail (`/safety/incidents/:id`) — all
  /// addressed, per ADR-0019/ADR-0021. `record` cannot collide with the
  /// detail route because it is not an id.
  static const String safetyIncidents = '/safety/incidents';

  /// The Safety Module's two shared catalogues (issue #224): what an injury
  /// was, and where on the body. Filed under `/safety/` beside the incident
  /// register rather than at the Platform root the way `/products` and
  /// `/defect-codes` are — the binding design comment on #223 names both
  /// addresses, and a Module that already owns a path prefix should not
  /// scatter its catalogues outside it.
  static const String injuryTypes = '/safety/injury-types';
  static const String bodyParts = '/safety/body-parts';

  /// The Safety observation register (issue #230): the leading indicator,
  /// worst-first by severity potential. Its record form
  /// (`/safety/observations/record`) and one observation's detail
  /// (`/safety/observations/:id`) — all addressed, per ADR-0019/ADR-0021,
  /// mirroring [safetyIncidents] exactly.
  static const String safetyObservations = '/safety/observations';

  /// The Customer list (issue #214), at its own address so it can be linked to
  /// or bookmarked. Defining and correcting a Customer are dialogs over it
  /// (`CustomerFormDialog.open`), the same shape the Product catalogue's own
  /// write surface takes — a Customer carries three fields, and the list behind
  /// the dialog is the context the correction is made in.
  static const String customers = '/customers';

  /// The customer complaint register (issue #214), with the record form
  /// (`/complaints/new`), one complaint's detail (`/complaints/:id`) and the
  /// three writes a reader makes from it (`/:id/respond`,
  /// `/:id/nonconformance`, `/:id/link`) — all addressed, per ADR-0021.
  static const String complaints = '/complaints';

  /// The Quality slide show (issue #419): one Site's chosen Non-conformances
  /// and customer complaints, one picture at a time. Its own address because
  /// it is a Screen a supervisor leaves open on a wall — bookmarked, linked,
  /// and reached without going through a register.
  static const String slideShow = '/slide-show';

  /// The Supplier list (issue #215), at its own address so it can be linked to
  /// or bookmarked. Defining and correcting a Supplier are dialogs over it
  /// (`SupplierFormDialog.open`), the same shape the Customer list's write
  /// surface takes — a Supplier carries the same three fields.
  static const String suppliers = '/suppliers';

  /// The supplier NCR register (issue #215), with the record form
  /// (`/supplier-ncrs/new`), one NCR's detail (`/supplier-ncrs/:id`) and the
  /// writes a reader opens from it (`/:id/disposition`, `/:id/nonconformance`,
  /// `/:id/link`) — all addressed, per ADR-0021. Closing an NCR has no address
  /// of its own: there is nothing to fill in, so the detail Screen's own button
  /// dispatches it.
  static const String supplierNcrs = '/supplier-ncrs';

  /// The Actions Module's own Destinations (issue #176): the action log, and
  /// one Action's detail read behind `${actions}/:id`. The raise form is
  /// addressed at `${actions}/new` (ADR-0021), which cannot collide with the
  /// detail route because `new` is not an id.
  static const String actions = '/actions';

  /// The CAPA list (issue #211) — every investigation on the Platform, and the
  /// effectiveness check each one is waiting on. A sibling of the Action log
  /// rather than a child of it: a CAPA has its own id space (`capas`, the
  /// baseline's own table) and its own collection. `/actions/capas` is *two*
  /// segments, which is the same shape as the Action detail route
  /// `/actions/:id` — so in `buildRouter` this list is declared **before** the
  /// Action log, or go_router would take it for an Action whose id is `capas`.
  /// (The CAPA's own detail route needs no such care: `${actions}/capas/:id` is
  /// three segments.) One CAPA's address is unchanged by this ticket.
  static const String capas = '/actions/capas';

  /// One CAPA's report (issue #212) — the whole investigation laid out as an
  /// 8D, printable from the browser. A child address of the CAPA's own
  /// (`/actions/capas/:id/report`) rather than a second collection, and routed
  /// **outside the Shell** so that printing it prints the report rather than
  /// the navigation around it — see `buildRouter`.
  static String capaReport(String capaId) => '$capas/$capaId/report';

  /// The Production Module's Destination (issue #339): the Section chooser,
  /// and beneath it each Section's board and one shift's handover. The board
  /// and the handover carry the production day they were reached for as
  /// `?date=`, so a day other than the Site's today reads the same day back.
  static const String production = '/production/sections';

  /// Output (issue #644): what the signed-in person produced, on the main menu
  /// beside [production]. Opens on today, the person's own Section and the shift
  /// running now; `?orgUnitId=`, `?shiftInstanceId=` and `?date=` pin them.
  static const String outputs = '/production/outputs';

  /// The carton QC check (issue #673): the matrix of cartons, filed under
  /// Quality. One carton's detail is a child address, `/production/carton-qc/
  /// cartons/:cartonId`, reached from a tile or from a scanned code.
  static const String cartonQc = '/production/carton-qc';
  static String cartonQcCarton(String cartonId) => '$cartonQc/cartons/$cartonId';

  /// The bag measurement list, a child address of the carton QC matrix.
  static const String cartonQcMeasurements = '$cartonQc/measurements';

  /// The KPI Module's Destinations (ADR-0055): the catalogue, and the daily
  /// KPI Review. One KPI's Targets are reached from a catalogue row and are not
  /// a Destination of their own — they need a `kpiId`. `selectedDestinationPath`
  /// lights the most specific match, so `/kpi/review` lights itself and
  /// `/kpi/:id/targets` lights [kpi].
  static const String kpi = '/kpi';
  static const String kpiReview = '/kpi/review';

  /// One KPI's Targets. The catalogue passes the Site it was showing as
  /// `?site_id=`, so a Site other than the first is still the one the Targets
  /// open on.
  static String kpiTargets(int kpiId, {String? siteId}) =>
      '$kpi/$kpiId/targets${siteId == null ? '' : '?site_id=$siteId'}';

  static String _withDate(String path, String? date) => date == null ? path : '$path?date=$date';

  /// A Section's production day.
  static String sectionBoard(String orgUnitId, {String? date}) =>
      _withDate('$production/$orgUnitId/board', date);

  /// The incoming Team Leader's acknowledgement, a dialog over the board.
  static String handoverAcknowledge(String orgUnitId, String handoverId, {String? date}) =>
      _withDate('$production/$orgUnitId/board/acknowledge/$handoverId', date);

  /// One shift instance's handover at a Section: opened, or resumed.
  static String shiftHandover(String orgUnitId, String shiftInstanceId, {String? date}) =>
      _withDate('$production/$orgUnitId/handover/$shiftInstanceId', date);

  /// Output with a Section and one of its shift instances pinned, the way the
  /// board's shift row opens it (issue #638, #644).
  static String outputDeclaration(String orgUnitId, String shiftInstanceId, {String? date}) =>
      Uri(path: outputs, queryParameters: {
        'orgUnitId': orgUnitId,
        'shiftInstanceId': shiftInstanceId,
        'date': ?date,
      }).toString();

  /// The address #638 shipped, `/production/sections/:orgUnitId/outputs/:id`. It
  /// still works — it redirects to [outputDeclaration] — so a bookmark or a link
  /// already sent survives.
  static String legacyOutputDeclaration(String orgUnitId, String shiftInstanceId, {String? date}) =>
      _withDate('$production/$orgUnitId/outputs/$shiftInstanceId', date);

  /// The shared floor device's own Screen (issue #77, ADR-0016). Its own
  /// address, deliberately outside the Shell and never offered as a
  /// Destination: a device is not an Account, and this surface must be
  /// reachable without signing in.
  static const String floor = '/floor';

  /// The query parameter on [signIn] carrying the address the caller
  /// originally asked for.
  static const String fromParameter = 'from';
}

/// Whether the signed-in Account holds Quality authority at an Org Unit
/// (ADR-0035) — the client's half of the server's own
/// `canAct({ quality: true })`, read off the same `/me` scope every other
/// per-record permission is (ADR-0027).
///
/// A top-level function rather than a local, because the Screen and each of
/// the four dialogs a holder of the authority may open all ask it, and they
/// are separate widgets. It is read **inside a build** and never hoisted into
/// a route's builder: a value computed once when a route first builds captures
/// the Account state as it was before `/me` answered, which is a Screen that
/// never offers the decision it should. Reading where it is used means the
/// element that shows the control is the element that rebuilds when the answer
/// changes.
bool holdsQualityAuthority(BuildContext context, String orgUnitId) {
  final account = context.watch<AccountBloc>().state;
  return account is AccountApproved &&
      account.account.orgUnitScope.canHoldQualityAt(orgUnitId);
}

/// Whether the signed-in Account holds Safety authority at an Org Unit
/// (issue #225, ADR-0039) — [holdsQualityAuthority]'s exact shape, asked of
/// the independent flag, the client's half of the server's own
/// `canAct({ safety: true })`. Issue #228's severity-change, days and close
/// dialogs each ask this before offering themselves, the same way the four
/// Quality-authority dialogs ask [holdsQualityAuthority] — read **inside a
/// build**, never hoisted into a route's builder, for the same reason.
bool holdsSafetyAuthority(BuildContext context, String orgUnitId) {
  final account = context.watch<AccountBloc>().state;
  return account is AccountApproved &&
      account.account.orgUnitScope.canHoldSafetyAt(orgUnitId);
}
