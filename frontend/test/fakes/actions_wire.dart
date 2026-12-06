/// The Actions Module's slice of the fake wire (issue #692): its scripted endpoints, state and
/// recorders, mirroring `lib/actions/actions_routes.dart`. `FakeWire` mounts it and asks it for its prefixes.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'dart:async';

import '../harness.dart';

/// The Actions Module's scripted endpoints, state and recorders, moved out of `FakeWire`.
class ActionsWire implements ModuleWire {
  ActionsWire({
    Map<String, List<Map<String, dynamic>>>? actions,
    this.actionsStatus = 200,
    Map<String, Map<String, dynamic>>? actionDetails,
    List<Map<String, dynamic>>? pillars,
    this.pillarsStatus = 200,
    this.createActionStatus = 201,
    this.createActionMessage = 'That concern could not be raised.',
    this.completePhaseStatus = 200,
    this.completePhaseMessage = 'this Action is waiting on its plan phase, not its do',
    this.raiseConcernStatus = 201,
    this.raiseConcernMessage = 'this Non-conformance was cancelled, so no Concern can be raised from it',
    this.raiseSafetyConcernStatus = 201,
    this.raiseSafetyConcernMessage = 'Safety incident not found',
    this.raiseSafetyObservationActionStatus = 201,
    this.raiseSafetyObservationActionMessage = 'Safety observation not found',
    this.linkNonconformanceStatus = 201,
    this.linkNonconformanceMessage = 'this Non-conformance is already linked to this Concern',
    this.unlinkNonconformanceStatus = 200,
    this.unlinkNonconformanceMessage =
        'the Non-conformance this Concern was raised from cannot be unlinked: the Concern records where it came from',
    this.createMeasureStatus = 201,
    this.createMeasureMessage = 'a measure answers a Concern, and that Action is not one',
    this.cancelActionStatus = 200,
    this.cancelActionMessage = 'this Concern still has 1 open measure: AC-TEST-2026-00008',
    this.escalationTargets = const [],
    this.escalationTargetsStatus = 200,
    this.escalationTargetsMessage = 'Action not found',
    this.escalateActionStatus = 200,
    this.escalateActionMessage = 'this Action has ended, so there is nothing to hand up',
    Map<String, Map<String, dynamic>>? capas,
    this.capasStatus = 200,
    this.capaMessage = 'That CAPA could not be read.',
    this.createCapaStatus = 201,
    this.createCapaMessage = 'this Concern already has a CAPA',
    this.addWhyStatus = 201,
    this.addWhyMessage = "writing a CAPA's root causes needs edit access at its Org Unit, "
        'or a place on its team',
    this.changeWhyStatus = 200,
    this.changeWhyMessage =
        "writing a CAPA's root causes needs edit access at its Org Unit, or a place on its team",
    this.removeWhyStatus = 200,
    this.removeWhyMessage =
        "writing a CAPA's root causes needs edit access at its Org Unit, or a place on its team",
    this.addCauseStatus = 201,
    this.addCauseMessage =
        "writing a CAPA's root causes needs edit access at its Org Unit, or a place on its team",
    this.changeCauseStatus = 200,
    this.changeCauseMessage = 'That cause could not be changed.',
    this.removeCauseStatus = 200,
    this.removeCauseMessage = 'That cause could not be removed.',
    this.startWhyFromCauseStatus = 201,
    this.startWhyFromCauseMessage =
        'only a confirmed cause can start a chain, and this one is candidate',
    this.capaListStatus = 200,
    this.capaListMessage = 'The CAPA list could not be read.',
    this.effectivenessStatus = 200,
    this.effectivenessMessage =
        "recording a CAPA's effectiveness check needs Quality authority at its Org Unit",
  })  : actions = actions ?? {},
        actionDetails = actionDetails ?? {},
        pillars = pillars ??
            [
              pillarJson('S', 'Safety', 1),
              pillarJson('Q', 'Quality', 2),
              pillarJson('D', 'Delivery', 3),
              pillarJson('C', 'Cost', 4),
              pillarJson('P', 'People', 5),
            ],
        capas = capas ?? {};

  /// The `FakeWire` that mounted this fake; shared state and other Modules' fakes are read through it.
  late final FakeWire wire;

  /// `GET /api/actions/sites/:siteId/actions` (issue #176), keyed by Site id.
  ///
  /// The wire applies the filters it has enough on a row to honour honestly:
  /// `status`, `actionType`, `pillarCode` and `includeHistory` (a row whose
  /// `status` is `done`/`cancelled` is sent only when history is asked for,
  /// exactly as `actions.js`'s own `OPEN_STATUSES` clause does), plus
  /// `orgUnitId` as an **exact match** on the row's Org Unit — the real
  /// endpoint includes the whole branch beneath the one named, which a fake
  /// holding flat rows cannot model, so a test asserting the branch behaviour
  /// belongs in the backend suite rather than here.
  Map<String, List<Map<String, dynamic>>> actions;
  int actionsStatus;

  /// Every Actions read's full URI, in the order it reached the wire — the
  /// only way a widget test can prove which filters a Screen actually sent,
  /// since the recorded `requests` list carries the path and not the query.
  final List<Uri> actionReads = [];

  /// When set, an Actions read hangs until the test completes it — what "in
  /// flight" means to a widget test, the same shape `assetsGate` has.
  Completer<void>? actionsGate;

  /// `GET /api/actions/:id` — one Action by id, for the detail Screen.
  Map<String, Map<String, dynamic>> actionDetails;

  /// `GET /api/actions/pillars` — the raise form's Pillar catalogue.
  List<Map<String, dynamic>> pillars;
  int pillarsStatus;

  /// Every body sent to `POST /api/actions/sites/:siteId/actions`.
  final List<Map<String, dynamic>> actionPosts = [];
  int createActionStatus;
  String createActionMessage;

  /// The Org Units the fake says are above an Action, in the order the server
  /// would send them, and what `escalation-targets` answers with when it is not
  /// a plain 200.
  List<Map<String, dynamic>> escalationTargets;
  int escalationTargetsStatus;
  String escalationTargetsMessage;

  /// Every escalation that reached the wire, as `(actionId, body)`.
  final List<(String, Map<String, dynamic>)> escalations = [];
  int escalateActionStatus;
  String escalateActionMessage;

  /// Every cancellation that reached the wire, as `(actionId, body)`.
  final List<(String, Map<String, dynamic>)> cancellations = [];
  int cancelActionStatus;
  String cancelActionMessage;

  /// Every measure raise that reached the wire, as `(concernId, body)`.
  final List<(String, Map<String, dynamic>)> measurePosts = [];
  int createMeasureStatus;
  String createMeasureMessage;

  /// Every phase completion that reached the wire, as `(actionId, phase, body)`
  /// — the assertion a test makes about what the dialog collected.
  final List<(String, String, Map<String, dynamic>)> phaseCompletions = [];
  int completePhaseStatus;
  String completePhaseMessage;

  /// Every Concern raised from a Non-conformance that reached the wire
  /// (issue #208), as `(nonconformanceId, body)` — `POST
  /// /api/actions/nonconformances/:id/concern`.
  final List<(String, Map<String, dynamic>)> concernRaisePosts = [];
  int raiseConcernStatus;
  String raiseConcernMessage;

  /// Every Concern raised from a Safety incident that reached the wire
  /// (issue #229), as `(safetyIncidentId, body)` — `POST
  /// /api/actions/safety-incidents/:id/concern`.
  final List<(String, Map<String, dynamic>)> safetyConcernRaisePosts = [];
  int raiseSafetyConcernStatus;
  String raiseSafetyConcernMessage;

  /// The Concern a Safety-incident raise answers with, when a test wants the
  /// row the server would have written named differently — the mirror of
  /// [raisedConcern] for this path. Null means the fake builds one from the
  /// request.
  Map<String, dynamic>? raisedSafetyConcern;

  /// Every Action raised from a Safety observation that reached the wire
  /// (issue #231), as `(safetyObservationId, body)` — `POST
  /// /api/actions/safety-observations/:id/action`.
  final List<(String, Map<String, dynamic>)> safetyObservationActionRaisePosts = [];
  int raiseSafetyObservationActionStatus;
  String raiseSafetyObservationActionMessage;

  /// The Action a Safety-observation raise answers with, when a test wants
  /// the row the server would have written named differently — the mirror of
  /// [raisedSafetyConcern] for this path. Null means the fake builds one from
  /// the request.
  Map<String, dynamic>? raisedSafetyObservationAction;

  /// Every link that reached the wire, as `(concernId, body)` — `POST
  /// /api/actions/:id/nonconformances`.
  final List<(String, Map<String, dynamic>)> nonconformanceLinkPosts = [];
  int linkNonconformanceStatus;
  String linkNonconformanceMessage;

  /// Every unlink that reached the wire, as `(concernId, nonconformanceId)` —
  /// `POST /api/actions/:id/nonconformances/:nonconformanceId/unlink`.
  final List<(String, String)> nonconformanceUnlinkPosts = [];
  int unlinkNonconformanceStatus;
  String unlinkNonconformanceMessage;

  /// The Concern a raise answers with, when a test wants the row the server
  /// would have written named differently. Null means the fake builds one from
  /// the request.
  Map<String, dynamic>? raisedConcern;

  /// `GET /api/actions/capas/:id` (issue #209) — one CAPA by id, keyed by its
  /// own id (a CAPA's id space is `capas`', not the action log's).
  ///
  /// `POST /api/actions/:id/capa` writes into it, so a Screen that follows a
  /// raise to the CAPA's own address reads the row that write produced rather
  /// than a fixture a test had to keep in step with it.
  Map<String, Map<String, dynamic>> capas;
  int capasStatus;
  String capaMessage;

  /// Every CAPA read (issues #209, #212) — the id each `GET
  /// /api/actions/capas/:id` asked for, in the order the requests reached the
  /// wire. A report Screen makes exactly one of them, and that is a fact a test
  /// has to be able to read rather than assume.
  final List<String> capaReads = [];

  /// Every CAPA open that reached the wire, as `(concernId, body)` — so a test
  /// can assert that exactly one request was sent, what it carried, and that a
  /// caller without Quality authority sent nothing at all.
  final List<(String, Map<String, dynamic>)> capaPosts = [];

  /// `POST /api/actions/:id/capa` — the refusal a test scripts (409 for a
  /// second CAPA, 403 for a caller without Quality authority).
  int createCapaStatus;
  String createCapaMessage;

  /// The CAPA a raise answers with, when a test wants its own ids to be the
  /// ones on screen. Null means the fake builds one from the Concern.
  Map<String, dynamic>? openedCapa;

  /// Every Why added through the wire (issue #210), as `(capaId, body)` — so a
  /// test can assert exactly one request was sent, that it named the chain the
  /// dialog was opened at, and that a reader who may not write sent nothing.
  final List<(String, Map<String, dynamic>)> whyPosts = [];

  /// `POST /api/actions/capas/:id/whys` — the refusal a test scripts (403 for
  /// a caller with neither edit access nor a place on the team, 409 for a
  /// closed investigation, 400 for a chain that is not one of the two).
  int addWhyStatus;
  String addWhyMessage;

  /// Every change to one Why, as `(capaId, whyId, body)` — the body carrying
  /// only the fields the request named, which is the partial update the API
  /// takes.
  final List<(String, String, Map<String, dynamic>)> whyPatches = [];

  /// `PATCH /api/actions/capas/:id/whys/:whyId` — the refusal a test scripts.
  int changeWhyStatus;
  String changeWhyMessage;

  /// Every Why removed, as `(capaId, whyId)` — the delete this Platform's
  /// chain editing is the first to make.
  final List<(String, String)> whyDeletions = [];

  /// `DELETE /api/actions/capas/:id/whys/:whyId` — the refusal a test scripts.
  int removeWhyStatus;
  String removeWhyMessage;

  /// The next id the fake gives a Why it creates, so two adds in one test are
  /// two rows. Ids the fixture already carries are its own.
  int _nextWhyId = 900;

  /// Every candidate cause recorded through the wire (issue #213), as
  /// `(capaId, body)` — so a test can assert exactly one request was sent, that
  /// it named the 6M category the form was opened at, and that a reader who may
  /// not write sent nothing.
  final List<(String, Map<String, dynamic>)> causePosts = [];

  /// `POST /api/actions/capas/:id/causes` — the refusal a test scripts (403 for
  /// a caller with neither edit access nor a place on the team, 409 for a
  /// closed investigation, 400 for a category that is not one of the six).
  int addCauseStatus;
  String addCauseMessage;

  /// Every change to one candidate cause, as `(capaId, causeId, body)` — the
  /// body carrying only the fields the request named, which is the partial
  /// update the API takes.
  final List<(String, String, Map<String, dynamic>)> causePatches = [];

  /// `PATCH /api/actions/capas/:id/causes/:causeId` — the refusal a test
  /// scripts (400 for a verdict without its evidence).
  int changeCauseStatus;
  String changeCauseMessage;

  /// Every candidate cause removed, as `(capaId, causeId)`.
  final List<(String, String)> causeDeletions = [];

  /// `DELETE /api/actions/capas/:id/causes/:causeId` — the refusal a test
  /// scripts.
  int removeCauseStatus;
  String removeCauseMessage;

  /// Every chain started from a cause (issue #213), as
  /// `(capaId, causeId, body)` — so a test can assert the chain the form
  /// offered was the one sent, and that a candidate's row sent no offer at all.
  final List<(String, String, Map<String, dynamic>)> causeWhyPosts = [];

  /// `POST /api/actions/capas/:id/causes/:causeId/whys` — the refusal a test
  /// scripts (409 for a cause that is not confirmed, 409 for a chain that has
  /// already started).
  int startWhyFromCauseStatus;
  String startWhyFromCauseMessage;

  /// The next id the fake gives a candidate cause it creates.
  int _nextCauseId = 950;

  /// `GET /api/actions/capas` (issue #211) — the CAPA list, and the query
  /// parameters every request carried, so a test proves what the Screen asked
  /// for (`orgUnitId`, `status`, `overdue`) rather than what the fake happened
  /// to apply.
  final List<Map<String, String>> capaListRequests = [];
  int capaListStatus;
  String capaListMessage;

  /// Every effectiveness check recorded through the wire (issue #211), as
  /// `(capaId, body)` — so a test can assert exactly one request was sent, what
  /// verdict and note it carried, and that a caller the rule refuses sent
  /// nothing at all.
  final List<(String, Map<String, dynamic>)> effectivenessPosts = [];

  /// `POST /api/actions/capas/:id/effectiveness` — the refusal a test scripts
  /// (403 for a caller without Quality authority or for the team lead, 409 for
  /// a Concern that has not closed).
  int effectivenessStatus;
  String effectivenessMessage;

  /// One row of a CAPA's team, resolved off the `employees` fixture — the way
  /// the server's own read joins the directory for a display name.
  Map<String, dynamic>? _capaTeamRow(Object? employeeId) {
    if (employeeId == null) return null;
    final id = employeeId.toString();
    for (final employee in wire.people.employees) {
      if (employee['id'] == id) {
        return {'employeeId': id, 'name': employee['displayName']};
      }
    }
    return {'employeeId': id, 'name': ''};
  }

  /// The stored Why with this id, or null when the CAPA does not hold one.
  static Map<String, dynamic>? _storedWhy(Map<String, dynamic> capa, String whyId) {
    for (final why in (capa['whys'] as List<dynamic>? ?? const <dynamic>[])
        .whereType<Map<String, dynamic>>()) {
      if (why['id'].toString() == whyId) return why;
    }
    return null;
  }

  /// Applies a change to a stored CAPA's Why the way the server would
  /// (issue #210): the statement replaced when it was sent, the whole chain
  /// renumbered around a move, and a root-cause mark that replaces whatever the
  /// chain's root was. Returns whether the CAPA holds the Why at all — a
  /// request against one it does not is the server's 404.
  ///
  /// The rules, not the wording: the backend suite is where they are proved.
  /// What this buys is that a Screen's own rendering is tested against the
  /// answer the API really gives, rather than against a body a test wrote for
  /// it.
  static bool _changeStoredWhy(
    Map<String, dynamic> capa,
    String whyId,
    Map<String, dynamic> body,
  ) {
    final whys = (capa['whys'] as List<dynamic>? ?? <dynamic>[]);
    final why = _storedWhy(capa, whyId);
    if (why == null) return false;

    if (body.containsKey('statement')) {
      why['statement'] = body['statement'];
    }
    if (body['isRoot'] == true) {
      for (final other in whys.whereType<Map<String, dynamic>>()) {
        if (other['chain'] == why['chain']) {
          other['isRoot'] = other['id'].toString() == whyId;
        }
      }
    } else if (body['isRoot'] == false) {
      why['isRoot'] = false;
    }
    final sequence = body['sequence'];
    if (sequence is int) {
      final siblings = [
        for (final each in whys.whereType<Map<String, dynamic>>())
          if (each['chain'] == why['chain'] && each['id'].toString() != whyId) each,
      ];
      siblings.insert((sequence - 1).clamp(0, siblings.length), why);
      for (var index = 0; index < siblings.length; index++) {
        siblings[index]['sequence'] = index + 1;
      }
    }
    capa['whys'] = whys;
    return true;
  }

  /// Removes a stored CAPA's Why and closes the gap the way the server would
  /// (issue #210): the chain is renumbered from what is left, so it still reads
  /// 1..n. Returns whether the CAPA held it.
  static bool _removeStoredWhy(Map<String, dynamic> capa, String whyId) {
    final whys = (capa['whys'] as List<dynamic>? ?? <dynamic>[]);
    final why = _storedWhy(capa, whyId);
    if (why == null) return false;

    final chain = why['chain'];
    whys.remove(why);
    var position = 0;
    for (final each in whys.whereType<Map<String, dynamic>>()) {
      if (each['chain'] == chain) {
        position += 1;
        each['sequence'] = position;
      }
    }
    capa['whys'] = whys;
    return true;
  }

  /// The stored candidate cause with this id, or null when the CAPA's fishbone
  /// does not hold one.
  static Map<String, dynamic>? _storedCause(Map<String, dynamic> capa, String causeId) {
    for (final cause in (capa['causes'] as List<dynamic>? ?? const <dynamic>[])
        .whereType<Map<String, dynamic>>()) {
      if (cause['id'].toString() == causeId) return cause;
    }
    return null;
  }

  /// Applies a change to a stored CAPA's candidate cause the way the server
  /// would (issue #213): the sentence and the category when they were sent, and
  /// the verdict with its evidence together — `candidate` clearing the note it
  /// no longer has a decision to be the evidence of. Returns whether the CAPA's
  /// fishbone holds the cause at all; a request against one it does not is the
  /// server's 404.
  ///
  /// The rules, not the wording: the backend suite is where they are proved.
  /// What this buys is that a Screen's own rendering is tested against the
  /// answer the API really gives.
  static bool _changeStoredCause(
    Map<String, dynamic> capa,
    String causeId,
    Map<String, dynamic> body,
  ) {
    final cause = _storedCause(capa, causeId);
    if (cause == null) return false;

    if (body.containsKey('category')) {
      cause['category'] = body['category'];
    }
    if (body.containsKey('statement')) {
      cause['statement'] = body['statement'];
    }
    if (body.containsKey('verdict')) {
      cause['verdict'] = body['verdict'];
      cause['evidenceNote'] = body['verdict'] == 'candidate' ? null : body['evidenceNote'];
    } else if (body.containsKey('evidenceNote')) {
      cause['evidenceNote'] = body['evidenceNote'];
    }
    return true;
  }

  /// Removes a stored CAPA's candidate cause the way the server does — the row
  /// goes, and the category's remaining positions are left as they were
  /// (issue #213). Returns whether the CAPA's fishbone held it.
  static bool _removeStoredCause(Map<String, dynamic> capa, String causeId) {
    final causes = (capa['causes'] as List<dynamic>? ?? <dynamic>[]);
    final cause = _storedCause(capa, causeId);
    if (cause == null) return false;

    causes.remove(cause);
    capa['causes'] = causes;
    return true;
  }

  /// Replaces one Safety observation row wherever it sits, mirroring
  /// [_replaceSafetyIncident] exactly (issue #231).
  void _replaceSafetyObservation(String id, Map<String, dynamic> updated) {
    wire.safety.safetyObservations = {
      for (final entry in wire.safety.safetyObservations.entries)
        entry.key: [
          for (final row in entry.value)
            if (row['id'] == id) updated else row,
        ],
    };
  }

  /// Completes one stored Action's open phase and opens what follows, in place
  /// — so a later read of the same Action sees the state the screen does.
  Map<String, dynamic>? _completeStoredPhase(String id, String phase, Map<String, dynamic> body) {
    Map<String, dynamic>? stored = actionDetails[id];
    for (final rows in actions.values) {
      for (final row in rows) {
        if (row['id'] == id) stored = row;
      }
    }
    if (stored == null) return null;

    final phases = [
      for (final row in (stored['phases'] as List<dynamic>? ?? const []))
        Map<String, dynamic>.from(row as Map<String, dynamic>),
    ];
    final cycle = (stored['openPhase'] as Map<String, dynamic>?)?['cycle'] as int? ?? 1;
    for (final row in phases) {
      if (row['cycle'] == cycle && row['phase'] == phase) {
        row['completedAt'] = '2026-09-15T03:00:00.000Z';
        row['note'] = body['note'];
        row['outcome'] = body['outcome'];
      }
    }

    Map<String, dynamic>? next;
    switch (phase) {
      case 'plan':
        next = phaseJson(cycle, 'do');
      case 'do':
        next = phaseJson(cycle, 'check');
      case 'check':
        next = body['outcome'] == 'effective'
            ? phaseJson(cycle, 'act')
            : phaseJson(cycle + 1, 'plan');
      default:
        next = null;
    }
    if (next != null) {
      phases.add(next);
      stored['openPhase'] = next;
    } else {
      stored['openPhase'] = null;
    }
    stored['phases'] = phases;
    stored['status'] = phase == 'act' ? 'done' : 'in_progress';
    stored['actionType'] = stored['actionType'];
    return stored;
  }

  @override
  Future<http.Response?> handle(http.Request request) async {
    final path = request.url.path;
    if (path.startsWith('/api/actions/sites/') && path.endsWith('/actions')) {
      actionReads.add(request.url);
      if (actionsGate != null) await actionsGate!.future;
      if (actionsStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The action log is unavailable.'}),
          actionsStatus,
        );
      }
      if (request.method == 'POST') {
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        actionPosts.add(sent);
        if (createActionStatus != 201) {
          return http.Response(jsonEncode({'message': createActionMessage}), createActionStatus);
        }
        // The raised row comes back in the shape the server sends: the
        // Org Unit it was raised at, the type it carries (the default is
        // the concern itself), and the Site from the path.
        final siteId = path.split('/')[4];
        final created = actionJson(
          '900',
          'AC-TEST-2026-00009',
          sent['title'] as String,
          actionType: (sent['actionType'] as String?) ?? 'concern',
          orgUnitId: sent['orgUnitId'] as String,
          orgUnitName: 'Raised Line',
          siteId: siteId,
          description: sent['description'] as String?,
          pillarCode: sent['pillarCode'] as String?,
          ownerEmployeeId: sent['ownerEmployeeId'] as String?,
          ownerName: sent['ownerEmployeeId'] == null ? null : 'Ann Fitter',
          dueDate: sent['dueDate'] as String?,
          priority: (sent['priority'] as int?) ?? 3,
        );
        actions = {
          ...actions,
          siteId: [...(actions[siteId] ?? const []), created],
        };
        return http.Response(jsonEncode({'action': created}), 201);
      }
      final siteId = path.split('/')[4];
      final includeHistory = request.url.queryParameters['includeHistory'] == 'true';
      final status = request.url.queryParameters['status'];
      final actionType = request.url.queryParameters['actionType'];
      final pillarCode = request.url.queryParameters['pillarCode'];
      final orgUnitId = request.url.queryParameters['orgUnitId'];
      final sent = [
        for (final action in actions[siteId] ?? const <Map<String, dynamic>>[])
          if (includeHistory ||
              !const {'done', 'cancelled'}.contains(action['status']))
            if (status == null || action['status'] == status)
              if (actionType == null || action['actionType'] == actionType)
                if (pillarCode == null || action['pillarCode'] == pillarCode)
                  if (orgUnitId == null || action['orgUnitId'] == orgUnitId) action,
      ];
      return http.Response(jsonEncode({'actions': sent, 'truncated': false}), 200);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/actions/nonconformances/') &&
        path.endsWith('/concern')) {
      // `/api/actions/nonconformances/:id/concern` (issue #208): raising a
      // Concern from a Non-conformance. The row the server would write is
      // built from the Non-conformance the address names — the Org Unit is
      // the record's own, which is the whole point of the address — and
      // both sides are recorded: the concern in `actionDetails` so its own
      // Screen reads it, the concern on the Non-conformance's row so the
      // re-read after the raise shows it.
      final remainder = path.substring('/api/actions/nonconformances/'.length);
      final nonconformanceId = remainder.substring(0, remainder.length - '/concern'.length);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      concernRaisePosts.add((nonconformanceId, body));
      if (raiseConcernStatus != 201) {
        return http.Response(jsonEncode({'message': raiseConcernMessage}), raiseConcernStatus);
      }
      final row = wire.quality.nonconformanceById(nonconformanceId);
      if (row == null) {
        return http.Response(jsonEncode({'message': 'Non-conformance not found'}), 404);
      }
      final concernId = (raisedConcern?['id'] ?? '901').toString();
      final occurrence = linkedNonconformanceJson(row, isSource: true);
      final concern = actionJson(
        concernId,
        'AC-TEST-2026-00009',
        (body['title'] as String?) ?? 'A Concern',
        description: body['description'] as String?,
        orgUnitId: row['orgUnitId'] as String,
        orgUnitName: row['orgUnitName'] as String,
        siteId: row['siteId'] as String,
        priority: (body['priority'] as int?) ?? 3,
        sourceNonconformanceId: nonconformanceId,
        nonconformances: [occurrence],
      )..['openPhase'] = phaseJson(1, 'plan');
      actionDetails[concernId] = concern;
      wire.quality.replaceNonconformance(nonconformanceId, {
        ...row,
        'concerns': [
          ...(row['concerns'] as List<dynamic>? ?? const []),
          concernJson(concern, isSource: true),
        ],
      });
      return http.Response(jsonEncode({'action': concern}), 201);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/actions/safety-incidents/') &&
        path.endsWith('/concern')) {
      // `/api/actions/safety-incidents/:id/concern` (issue #229): raising
      // a Concern from a Safety incident — the mirror of the
      // Non-conformance handler immediately above, field for field. Both
      // sides are recorded: the concern in `actionDetails` so its own
      // Screen reads it, and the concern on the incident's own row so the
      // re-read after the raise shows it.
      final remainder = path.substring('/api/actions/safety-incidents/'.length);
      final safetyIncidentId = remainder.substring(0, remainder.length - '/concern'.length);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      safetyConcernRaisePosts.add((safetyIncidentId, body));
      if (raiseSafetyConcernStatus != 201) {
        return http.Response(
          jsonEncode({'message': raiseSafetyConcernMessage}),
          raiseSafetyConcernStatus,
        );
      }
      final row = wire.safety.safetyIncidentById(safetyIncidentId);
      if (row == null) {
        return http.Response(jsonEncode({'message': 'Safety incident not found'}), 404);
      }
      final concernId = (raisedSafetyConcern?['id'] ?? '901').toString();
      final concern = actionJson(
        concernId,
        'AC-TEST-2026-00009',
        (body['title'] as String?) ?? 'A Concern',
        description: body['description'] as String?,
        orgUnitId: row['orgUnitId'] as String,
        orgUnitName: row['orgUnitName'] as String,
        siteId: row['siteId'] as String,
        priority: (body['priority'] as int?) ?? 3,
        sourceSafetyIncidentId: safetyIncidentId,
        safetyIncident: linkedSafetyIncidentJson(
          safetyIncidentId,
          row['incidentNo'] as String,
          severityLevel: row['severityLevel'] as String,
        ),
      )..['openPhase'] = phaseJson(1, 'plan');
      actionDetails[concernId] = concern;
      wire.safety.replaceSafetyIncident(safetyIncidentId, {
        ...row,
        'concerns': [
          ...(row['concerns'] as List<dynamic>? ?? const []),
          safetyIncidentConcernJson(concern),
        ],
      });
      return http.Response(jsonEncode({'action': concern}), 201);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/actions/safety-observations/') &&
        path.endsWith('/action')) {
      // `/api/actions/safety-observations/:id/action` (issue #231):
      // raising an Action from a Safety observation — the mirror of the
      // Safety incident handler immediately above, with the one
      // difference the ticket calls for: the caller's own `actionType`
      // is used rather than a fixed `'concern'`. Both sides are
      // recorded: the Action in `actionDetails` so its own Screen reads
      // it, and the Action on the observation's own row so the re-read
      // after the raise shows it.
      final remainder = path.substring('/api/actions/safety-observations/'.length);
      final safetyObservationId = remainder.substring(0, remainder.length - '/action'.length);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      safetyObservationActionRaisePosts.add((safetyObservationId, body));
      if (raiseSafetyObservationActionStatus != 201) {
        return http.Response(
          jsonEncode({'message': raiseSafetyObservationActionMessage}),
          raiseSafetyObservationActionStatus,
        );
      }
      final row = wire.safety.safetyObservationById(safetyObservationId);
      if (row == null) {
        return http.Response(jsonEncode({'message': 'Safety observation not found'}), 404);
      }
      final actionId = (raisedSafetyObservationAction?['id'] ?? '901').toString();
      final action = actionJson(
        actionId,
        'AC-TEST-2026-00009',
        (body['title'] as String?) ?? 'An Action',
        actionType: (body['actionType'] as String?) ?? 'containment',
        description: body['description'] as String?,
        orgUnitId: row['orgUnitId'] as String,
        orgUnitName: row['orgUnitName'] as String,
        siteId: row['siteId'] as String,
        priority: (body['priority'] as int?) ?? 3,
        sourceSafetyObservationId: safetyObservationId,
        safetyObservation: linkedSafetyObservationJson(
          safetyObservationId,
          observationType: row['observationType'] as String,
          category: row['category'] as String,
          severityPotential: row['severityPotential'] as String,
        ),
      )..['openPhase'] = phaseJson(1, 'plan');
      actionDetails[actionId] = action;
      _replaceSafetyObservation(safetyObservationId, {
        ...row,
        'actions': [
          ...(row['actions'] as List<dynamic>? ?? const []),
          safetyObservationActionJson(action),
        ],
      });
      return http.Response(jsonEncode({'action': action}), 201);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/actions/') &&
        path.endsWith('/unlink')) {
      // `/api/actions/:id/nonconformances/:nonconformanceId/unlink` (issue
      // #208). The link is removed from both sides, as the real route
      // leaves them, and the Concern comes back as it now stands.
      final parts = path.split('/');
      final concernId = parts[3];
      final nonconformanceId = parts[5];
      nonconformanceUnlinkPosts.add((concernId, nonconformanceId));
      if (unlinkNonconformanceStatus != 200) {
        return http.Response(
          jsonEncode({'message': unlinkNonconformanceMessage}),
          unlinkNonconformanceStatus,
        );
      }
      final concern = actionDetails[concernId];
      if (concern == null) {
        return http.Response(jsonEncode({'message': 'Action not found'}), 404);
      }
      final updated = {
        ...concern,
        'nonconformances': [
          for (final occurrence in (concern['nonconformances'] as List<dynamic>? ?? const []))
            if ((occurrence as Map<String, dynamic>)['id'].toString() != nonconformanceId)
              occurrence,
        ],
      };
      actionDetails[concernId] = updated;
      final row = wire.quality.nonconformanceById(nonconformanceId);
      if (row != null) {
        wire.quality.replaceNonconformance(nonconformanceId, {
          ...row,
          'concerns': [
            for (final named in (row['concerns'] as List<dynamic>? ?? const []))
              if ((named as Map<String, dynamic>)['id'].toString() != concernId) named,
          ],
        });
      }
      return http.Response(jsonEncode({'action': updated}), 200);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/actions/') &&
        path.endsWith('/nonconformances')) {
      // `/api/actions/:id/nonconformances` (issue #208): linking a further
      // Non-conformance to a Concern. Both sides record it, exactly as the
      // real route's transaction does.
      final concernId = path.split('/')[3];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      nonconformanceLinkPosts.add((concernId, body));
      if (linkNonconformanceStatus != 201) {
        return http.Response(
          jsonEncode({'message': linkNonconformanceMessage}),
          linkNonconformanceStatus,
        );
      }
      final concern = actionDetails[concernId];
      if (concern == null) {
        return http.Response(jsonEncode({'message': 'Action not found'}), 404);
      }
      final nonconformanceId = body['nonconformanceId'].toString();
      final row = wire.quality.nonconformanceById(nonconformanceId);
      if (row == null) {
        return http.Response(jsonEncode({'message': 'Non-conformance not found'}), 404);
      }
      final occurrence = linkedNonconformanceJson(
        row,
        isSource: concern['sourceNonconformanceId']?.toString() == nonconformanceId,
      );
      final updated = {
        ...concern,
        'nonconformances': [
          ...(concern['nonconformances'] as List<dynamic>? ?? const []),
          occurrence,
        ],
      };
      actionDetails[concernId] = updated;
      wire.quality.replaceNonconformance(nonconformanceId, {
        ...row,
        'concerns': [
          ...(row['concerns'] as List<dynamic>? ?? const []),
          concernJson(updated, isSource: occurrence['isSource'] as bool),
        ],
      });
      return http.Response(jsonEncode({'action': updated}), 201);
    }
    if (request.method == 'GET' && path == '/api/actions/pillars') {
      if (pillarsStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The Pillar catalogue is unavailable.'}),
          pillarsStatus,
        );
      }
      return http.Response(jsonEncode({'pillars': pillars}), 200);
    }
    if (request.method == 'GET' && path.endsWith('/escalation-targets')) {
      // `/api/actions/:id/escalation-targets` (issue #180). The list is the
      // server's own tree walk; the fake is told it rather than working it
      // out, because a fake that climbed the tree would be a second
      // implementation of a rule the backend tests already pin.
      if (escalationTargetsStatus != 200) {
        return http.Response(
          jsonEncode({'message': escalationTargetsMessage}),
          escalationTargetsStatus,
        );
      }
      return http.Response(jsonEncode({'targets': escalationTargets}), 200);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/actions/') &&
        path.endsWith('/escalate')) {
      // `/api/actions/:id/escalate` (issue #180): the row keeps its status
      // and its cycle and only gains who has been told.
      final id = path.split('/')[3];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      escalations.add((id, body));
      if (escalateActionStatus != 200) {
        return http.Response(
          jsonEncode({'message': escalateActionMessage}),
          escalateActionStatus,
        );
      }
      final stored = actionDetails[id];
      if (stored == null) {
        return http.Response(jsonEncode({'message': 'Action not found'}), 404);
      }
      final targetId = body['orgUnitId'] as String;
      Map<String, dynamic>? target;
      for (final candidate in escalationTargets) {
        if (candidate['id'].toString() == targetId) target = candidate;
      }
      stored['escalatedToOrgUnitId'] = targetId;
      stored['escalatedToOrgUnitCode'] = target?['code'];
      stored['escalatedToOrgUnitName'] = target?['name'];
      stored['escalatedAt'] = '2026-09-15T04:00:00.000Z';
      return http.Response(jsonEncode({'action': stored}), 200);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/actions/') &&
        path.endsWith('/cancel')) {
      // `/api/actions/:id/cancel` (issue #179). The stored Action ends the
      // way the server ends it: the status, the timestamp and the note the
      // cancellation wrote.
      final id = path.split('/')[3];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      cancellations.add((id, body));
      if (cancelActionStatus != 200) {
        return http.Response(
          jsonEncode({'message': cancelActionMessage}),
          cancelActionStatus,
        );
      }
      final stored = actionDetails[id];
      if (stored == null) {
        return http.Response(jsonEncode({'message': 'Action not found'}), 404);
      }
      stored['status'] = 'cancelled';
      stored['completedAt'] = '2026-09-15T04:00:00.000Z';
      stored['closureNote'] = body['reason'];
      stored['openPhase'] = null;
      return http.Response(jsonEncode({'action': stored}), 200);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/actions/') &&
        path.endsWith('/measures')) {
      // `/api/actions/:id/measures` (issue #178). The created measure is
      // appended to the stored Concern so a re-read sees it, in the
      // shape the server sends: an Action with a parent named. The
      // ordering the real server applies (containment, then countermeasure,
      // then preventive) is asserted in the backend suite, not here.
      final concernId = path.split('/')[3];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      measurePosts.add((concernId, body));
      if (createMeasureStatus != 201) {
        return http.Response(
          jsonEncode({'message': createMeasureMessage}),
          createMeasureStatus,
        );
      }
      final concern = actionDetails[concernId];
      if (concern == null) {
        return http.Response(jsonEncode({'message': 'Action not found'}), 404);
      }
      final measure = actionJson(
        '800',
        'AC-TEST-2026-00008',
        body['title'] as String,
        actionType: body['actionType'] as String,
        orgUnitId: (body['orgUnitId'] as String?) ?? concern['orgUnitId'] as String,
        orgUnitName: (body['orgUnitId'] as String?) == null
            ? concern['orgUnitName'] as String
            : 'Another Unit',
        siteId: concern['siteId'] as String,
        ownerName: body['ownerEmployeeId'] == null ? null : 'Ann Fitter',
        dueDate: body['dueDate'] as String?,
        priority: (body['priority'] as int?) ?? 3,
        parentId: concernId,
        parent: {
          'id': concernId,
          'actionNo': concern['actionNo'],
          'title': concern['title'],
          'actionType': concern['actionType'],
          'status': concern['status'],
        },
      )..['openPhase'] = phaseJson(1, 'plan');
      concern['measures'] = [...(concern['measures'] as List<dynamic>? ?? const []), measure];
      concern['measureCount'] = (concern['measureCount'] as int? ?? 0) + 1;
      if (body['actionType'] == 'countermeasure') {
        concern['countermeasureCount'] = (concern['countermeasureCount'] as int? ?? 0) + 1;
      }
      return http.Response(jsonEncode({'action': measure}), 201);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/actions/') &&
        path.endsWith('/complete')) {
      // `/api/actions/:id/phases/:phase/complete`. The fake walks the cycle
      // the way actions.js's own `nextPhase` does — completing the open
      // phase, opening the next (or the next cycle's Plan after a Check
      // that did not hold, or nothing after an Act) — because the point of
      // these tests is what the Screen renders from the server's answer.
      // The authority on the rule is the backend suite, not this.
      final parts = path.split('/');
      final id = parts[3];
      final phase = parts[5];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      phaseCompletions.add((id, phase, body));
      if (completePhaseStatus != 200) {
        return http.Response(
          jsonEncode({'message': completePhaseMessage}),
          completePhaseStatus,
        );
      }
      final updated = _completeStoredPhase(id, phase, body);
      if (updated == null) {
        return http.Response(jsonEncode({'message': 'Action not found'}), 404);
      }
      return http.Response(jsonEncode({'action': updated}), 200);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/actions/capas/') &&
        path.endsWith('/causes')) {
      // `/api/actions/capas/:id/causes` (issue #213): recording a candidate
      // cause under one 6M category. The fake does what the server does —
      // the position is the category's own next one, computed here rather
      // than sent, and a new cause is a `candidate` — so a test asserting
      // the fishbone on screen is asserting rows the API would really have
      // returned.
      final capaId = path.split('/')[4];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      causePosts.add((capaId, body));
      if (addCauseStatus != 201) {
        return http.Response(jsonEncode({'message': addCauseMessage}), addCauseStatus);
      }
      final capa = capas[capaId];
      if (capa == null) {
        return http.Response(jsonEncode({'message': 'CAPA not found'}), 404);
      }
      final category = body['category'].toString();
      // Copied rather than added to in place: a fixture's own list may be a
      // `const []` where none was passed, and the fake must be able to grow
      // the CAPA it stores.
      final causes = [...(capa['causes'] as List<dynamic>? ?? <dynamic>[])];
      final sequence = causes
              .whereType<Map<String, dynamic>>()
              .where((cause) => cause['category'] == category)
              .length +
          1;
      causes.add(capaCauseJson(
        '${_nextCauseId++}',
        category,
        sequence,
        body['statement'].toString(),
      ));
      capa['causes'] = causes;
      return http.Response(jsonEncode({'capa': capa}), 201);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/actions/capas/') &&
        path.contains('/causes/') &&
        path.endsWith('/whys')) {
      // `/api/actions/capas/:id/causes/:causeId/whys` (issue #213):
      // starting one of the two chains from a confirmed cause. Declared
      // **before** #210's own `/whys` handler below, deliberately: that one
      // matches any POST under `/api/actions/capas/` ending in `/whys`, so
      // this address would be read as an add-Why against a CAPA whose id is
      // `causes`. The fake writes the chain's first Why, whose statement is
      // the caller's or the cause's own — the server's own rule.
      final parts = path.split('/');
      final capaId = parts[4];
      final causeId = parts[6];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      causeWhyPosts.add((capaId, causeId, body));
      if (startWhyFromCauseStatus != 201) {
        return http.Response(
          jsonEncode({'message': startWhyFromCauseMessage}),
          startWhyFromCauseStatus,
        );
      }
      final capa = capas[capaId];
      if (capa == null) {
        return http.Response(jsonEncode({'message': 'CAPA not found'}), 404);
      }
      final cause = _storedCause(capa, causeId);
      if (cause == null) {
        return http.Response(jsonEncode({'message': 'candidate cause not found'}), 404);
      }
      // Copied rather than added to in place, for the same reason the cause
      // handler above copies: a fixture that passed no whys holds a
      // `const []`.
      final whys = [...(capa['whys'] as List<dynamic>? ?? <dynamic>[])];
      whys.add(capaWhyJson(
        '${_nextWhyId++}',
        1,
        (body['statement'] ?? cause['statement']).toString(),
        chain: body['chain'].toString(),
      ));
      capa['whys'] = whys;
      return http.Response(jsonEncode({'capa': capa}), 201);
    }
    if ((request.method == 'PATCH' || request.method == 'DELETE') &&
        path.startsWith('/api/actions/capas/') &&
        path.contains('/causes/')) {
      // `/api/actions/capas/:id/causes/:causeId` (issue #213) — changing
      // one candidate cause, or removing it. A change applies what the
      // server would apply: the sentence and the category when they were
      // sent, and the verdict with its evidence together — `candidate`
      // clearing the note, for the same reason the server clears it. The
      // rules themselves are the backend suite's to prove.
      final parts = path.split('/');
      final capaId = parts[4];
      final causeId = parts[6];
      final capa = capas[capaId];
      if (request.method == 'PATCH') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        causePatches.add((capaId, causeId, body));
        if (changeCauseStatus != 200) {
          return http.Response(jsonEncode({'message': changeCauseMessage}), changeCauseStatus);
        }
        if (capa == null || !_changeStoredCause(capa, causeId, body)) {
          return http.Response(jsonEncode({'message': 'candidate cause not found'}), 404);
        }
        return http.Response(jsonEncode({'capa': capa}), 200);
      }
      causeDeletions.add((capaId, causeId));
      if (removeCauseStatus != 200) {
        return http.Response(jsonEncode({'message': removeCauseMessage}), removeCauseStatus);
      }
      if (capa == null || !_removeStoredCause(capa, causeId)) {
        return http.Response(jsonEncode({'message': 'candidate cause not found'}), 404);
      }
      return http.Response(jsonEncode({'capa': capa}), 200);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/actions/') &&
        path.endsWith('/capa')) {
      // `/api/actions/:id/capa` (issue #209): opening a CAPA on a Concern.
      // The row the server would write is built from the Concern the
      // address names — the CAPA's Org Unit and title are the Concern's —
      // and its own answer carries that Concern back with the `capa` link
      // set, which is what the Screen behind the dialog reads next.
      final concernId = path.split('/')[3];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      capaPosts.add((concernId, body));
      if (createCapaStatus != 201) {
        return http.Response(jsonEncode({'message': createCapaMessage}), createCapaStatus);
      }
      final concern = actionDetails[concernId];
      if (concern == null) {
        return http.Response(jsonEncode({'message': 'Concern not found'}), 404);
      }
      final capaId = (openedCapa?['id'] ?? '801').toString();
      final capaNo = (openedCapa?['capaNo'] ?? 'CA-TEST-2026-00001').toString();
      final linked = <String, dynamic>{
        ...concern,
        'capa': {'id': capaId, 'capaNo': capaNo, 'status': 'open'},
      };
      actionDetails[concernId] = linked;
      final capa = capaJson(
        capaId,
        capaNo,
        concern['title'] as String,
        orgUnitId: concern['orgUnitId'] as String,
        orgUnitName: concern['orgUnitName'] as String,
        siteId: concern['siteId'] as String,
        problemStatement: body['problemStatement'] as String?,
        teamLead: _capaTeamRow(body['teamLeadEmployeeId']),
        teamMembers: [
          for (final member in (body['teamMemberEmployeeIds'] as List<dynamic>? ?? const []))
            _capaTeamRow(member)!,
        ],
        concern: linked,
      );
      capas[capaId] = capa;
      return http.Response(jsonEncode({'capa': capa}), 201);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/actions/capas/') &&
        path.endsWith('/whys')) {
      // `/api/actions/capas/:id/whys` (issue #210): adding a Why to one of
      // the two chains. The fake does what the server does — the position
      // is the chain's own next one, computed here rather than sent — so a
      // test asserting the order on screen is asserting an order the API
      // would really have produced.
      final capaId = path.split('/')[4];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      whyPosts.add((capaId, body));
      if (addWhyStatus != 201) {
        return http.Response(jsonEncode({'message': addWhyMessage}), addWhyStatus);
      }
      final capa = capas[capaId];
      if (capa == null) {
        return http.Response(jsonEncode({'message': 'CAPA not found'}), 404);
      }
      final chain = body['chain'].toString();
      final whys = (capa['whys'] as List<dynamic>? ?? <dynamic>[]);
      final sequence = whys
              .whereType<Map<String, dynamic>>()
              .where((why) => why['chain'] == chain)
              .length +
          1;
      whys.add(capaWhyJson('${_nextWhyId++}', sequence, body['statement'].toString(),
          chain: chain));
      capa['whys'] = whys;
      return http.Response(jsonEncode({'capa': capa}), 201);
    }
    if ((request.method == 'PATCH' || request.method == 'DELETE') &&
        path.startsWith('/api/actions/capas/') &&
        path.contains('/whys/')) {
      // `/api/actions/capas/:id/whys/:whyId` (issue #210) — changing one
      // Why, or removing it. Both renumber the chain around the change,
      // which is the rule a Screen renders and the ticket states: a chain
      // reads 1..n with no gap, whatever was done to it. The authority on
      // all of it is the backend suite, not this.
      final parts = path.split('/');
      final capaId = parts[4];
      final whyId = parts[6];
      final capa = capas[capaId];
      if (request.method == 'PATCH') {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        whyPatches.add((capaId, whyId, body));
        if (changeWhyStatus != 200) {
          return http.Response(jsonEncode({'message': changeWhyMessage}), changeWhyStatus);
        }
        if (capa == null || !_changeStoredWhy(capa, whyId, body)) {
          return http.Response(jsonEncode({'message': 'Why not found'}), 404);
        }
        return http.Response(jsonEncode({'capa': capa}), 200);
      }
      whyDeletions.add((capaId, whyId));
      if (removeWhyStatus != 200) {
        return http.Response(jsonEncode({'message': removeWhyMessage}), removeWhyStatus);
      }
      if (capa == null || !_removeStoredWhy(capa, whyId)) {
        return http.Response(jsonEncode({'message': 'Why not found'}), 404);
      }
      return http.Response(jsonEncode({'capa': capa}), 200);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/actions/capas/') &&
        path.endsWith('/effectiveness')) {
      // `/api/actions/capas/:id/effectiveness` (issue #211) — recording the
      // effectiveness check. The fake does what the server does with the
      // verdict, so a test that asserts the Screen behind the dialog
      // repainted is asserting a state the API would really have produced:
      // an `effective` check closes the investigation, a `not_effective` one
      // clears the due date and leaves the CAPA open where its Concern is
      // being worked again.
      //
      // The verifier and the time are the caller's own Account and `now()`,
      // which is what the server writes — and the one thing a fake keyed on
      // a single signed-in Account can stand in for.
      final capaId = path.split('/')[4];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      effectivenessPosts.add((capaId, body));
      if (effectivenessStatus != 200) {
        return http.Response(
          jsonEncode({'message': effectivenessMessage}),
          effectivenessStatus,
        );
      }
      final capa = capas[capaId];
      if (capa == null) {
        return http.Response(jsonEncode({'message': 'CAPA not found'}), 404);
      }
      final effective = body['outcome'] == 'effective';
      final now = DateTime.now().toUtc().toIso8601String();
      capa['status'] = effective ? 'closed' : 'actions';
      capa['closedAt'] = effective ? now : null;
      capa['effectivenessVerifiedAt'] = now;
      capa['effectivenessVerifiedBy'] = {'accountId': wire.selfId, 'name': 'A B'};
      capa['effectivenessNote'] = body['note'];
      if (!effective) capa['effectivenessCheckDueAt'] = null;
      capa['effectivenessCheckOverdue'] = false;
      return http.Response(jsonEncode({'capa': capa}), 200);
    }
    if (request.method == 'GET' && path == '/api/actions/capas') {
      // The CAPA list (issue #211): every stored CAPA, narrowed the way the
      // server narrows — by status and by an overdue check exactly, and by
      // Org Unit exactly. The "and everything beneath it" half is the
      // backend's own ltree walk (proved in
      // `backend/test/integration/capa-effectiveness.test.js`); what this
      // fake is for is the *request* the Screen sends and the rows it
      // renders, and `capaListRequests` is where the first of those is
      // asserted.
      capaListRequests.add({...request.url.queryParameters});
      if (capaListStatus != 200) {
        return http.Response(jsonEncode({'message': capaListMessage}), capaListStatus);
      }
      final query = request.url.queryParameters;
      final rows = [
        for (final capa in capas.values)
          if ((query['status'] == null || capa['status'] == query['status']) &&
              (query['orgUnitId'] == null || capa['orgUnitId'] == query['orgUnitId']) &&
              (query['overdue'] != 'true' || capa['effectivenessCheckOverdue'] == true))
            capa,
      ];
      return http.Response(jsonEncode({'capas': rows, 'truncated': false}), 200);
    }
    if (request.method == 'GET' && path.startsWith('/api/actions/capas/')) {
      // `/api/actions/capas/:id` (issue #209). Declared before the
      // one-segment `/api/actions/:id` read below, which would otherwise
      // take `capas/801` for an Action whose id is `801`.
      final capaId = path.split('/').last;
      // Recorded before anything can refuse it, so a test can assert which
      // report asked for which record even when the read fails.
      capaReads.add(capaId);
      if (capasStatus != 200) {
        return http.Response(jsonEncode({'message': capaMessage}), capasStatus);
      }
      final capa = capas[capaId];
      if (capa == null) {
        return http.Response(jsonEncode({'message': 'CAPA not found'}), 404);
      }
      return http.Response(jsonEncode({'capa': capa}), 200);
    }
    if (request.method == 'GET' && path.startsWith('/api/actions/')) {
      final id = path.split('/').last;
      final action = actionDetails[id];
      if (action == null) {
        return http.Response(jsonEncode({'message': 'Action not found'}), 404);
      }
      return http.Response(jsonEncode({'action': action}), 200);
    }
    return null;
  }
}

/// Forwarders so tests keep reading and writing `wire.x` for the members that now live on
/// [ActionsWire] (only the ones a test or helper actually touches).
extension ActionsWireMembers on FakeWire {
  Map<String, List<Map<String, dynamic>>> get actions => actionsWire.actions;
  List<Uri> get actionReads => actionsWire.actionReads;
  Completer<void>? get actionsGate => actionsWire.actionsGate;
  set actionsGate(Completer<void>? value) => actionsWire.actionsGate = value;
  List<Map<String, dynamic>> get actionPosts => actionsWire.actionPosts;
  List<(String, Map<String, dynamic>)> get escalations => actionsWire.escalations;
  List<(String, Map<String, dynamic>)> get cancellations => actionsWire.cancellations;
  List<(String, Map<String, dynamic>)> get measurePosts => actionsWire.measurePosts;
  List<(String, String, Map<String, dynamic>)> get phaseCompletions => actionsWire.phaseCompletions;
  List<(String, Map<String, dynamic>)> get concernRaisePosts => actionsWire.concernRaisePosts;
  int get raiseConcernStatus => actionsWire.raiseConcernStatus;
  set raiseConcernStatus(int value) => actionsWire.raiseConcernStatus = value;
  String get raiseConcernMessage => actionsWire.raiseConcernMessage;
  set raiseConcernMessage(String value) => actionsWire.raiseConcernMessage = value;
  List<(String, Map<String, dynamic>)> get safetyConcernRaisePosts => actionsWire.safetyConcernRaisePosts;
  int get raiseSafetyConcernStatus => actionsWire.raiseSafetyConcernStatus;
  set raiseSafetyConcernStatus(int value) => actionsWire.raiseSafetyConcernStatus = value;
  String get raiseSafetyConcernMessage => actionsWire.raiseSafetyConcernMessage;
  set raiseSafetyConcernMessage(String value) => actionsWire.raiseSafetyConcernMessage = value;
  List<(String, Map<String, dynamic>)> get safetyObservationActionRaisePosts => actionsWire.safetyObservationActionRaisePosts;
  int get raiseSafetyObservationActionStatus => actionsWire.raiseSafetyObservationActionStatus;
  set raiseSafetyObservationActionStatus(int value) => actionsWire.raiseSafetyObservationActionStatus = value;
  String get raiseSafetyObservationActionMessage => actionsWire.raiseSafetyObservationActionMessage;
  set raiseSafetyObservationActionMessage(String value) => actionsWire.raiseSafetyObservationActionMessage = value;
  List<(String, Map<String, dynamic>)> get nonconformanceLinkPosts => actionsWire.nonconformanceLinkPosts;
  List<(String, String)> get nonconformanceUnlinkPosts => actionsWire.nonconformanceUnlinkPosts;
  int get unlinkNonconformanceStatus => actionsWire.unlinkNonconformanceStatus;
  set unlinkNonconformanceStatus(int value) => actionsWire.unlinkNonconformanceStatus = value;
  String get unlinkNonconformanceMessage => actionsWire.unlinkNonconformanceMessage;
  set unlinkNonconformanceMessage(String value) => actionsWire.unlinkNonconformanceMessage = value;
  List<String> get capaReads => actionsWire.capaReads;
  List<(String, Map<String, dynamic>)> get capaPosts => actionsWire.capaPosts;
  Map<String, dynamic>? get openedCapa => actionsWire.openedCapa;
  set openedCapa(Map<String, dynamic>? value) => actionsWire.openedCapa = value;
  List<(String, Map<String, dynamic>)> get whyPosts => actionsWire.whyPosts;
  List<(String, String, Map<String, dynamic>)> get whyPatches => actionsWire.whyPatches;
  List<(String, String)> get whyDeletions => actionsWire.whyDeletions;
  List<(String, Map<String, dynamic>)> get causePosts => actionsWire.causePosts;
  List<(String, String, Map<String, dynamic>)> get causePatches => actionsWire.causePatches;
  List<(String, String)> get causeDeletions => actionsWire.causeDeletions;
  List<(String, String, Map<String, dynamic>)> get causeWhyPosts => actionsWire.causeWhyPosts;
  List<Map<String, String>> get capaListRequests => actionsWire.capaListRequests;
  List<(String, Map<String, dynamic>)> get effectivenessPosts => actionsWire.effectivenessPosts;
}

/// One Concern as the record's own detail read names it: the Action's number,
/// title, kind and status, plus whether it is the Concern the record was raised
/// from — mirrors `toConcern` (nonconformances.js) key for key, so a fixture
/// cannot let a test assert a shape the API does not send.
Map<String, dynamic> concernJson(
  Map<String, dynamic> action, {
  bool isSource = false,
}) =>
    {
      'id': action['id'],
      'actionNo': action['actionNo'],
      'title': action['title'],
      'actionType': action['actionType'],
      'status': action['status'],
      'priority': action['priority'],
      'ownerName': action['ownerName'],
      'dueDate': action['dueDate'],
      'isOverdue': action['isOverdue'] ?? false,
      'raisedAt': action['raisedAt'],
      'orgUnitId': action['orgUnitId'],
      'orgUnitName': action['orgUnitName'],
      'isSource': isSource,
      'linkedAt': '2026-09-15T03:00:00.000Z',
    };

/// One Action as `/api/actions` sends it (issue #176) — the client-side
/// counterpart of the backend's own `toAction`.
Map<String, dynamic> actionJson(
  String id,
  String actionNo,
  String title, {
  String actionType = 'concern',
  String status = 'open',
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String siteId = '1',
  String? description,
  String? pillarCode,
  String? ownerEmployeeId,
  String? ownerName,
  String? dueDate,
  bool isOverdue = false,
  int? daysOverdue,
  int priority = 3,
  String? escalatedToOrgUnitId,
  String? escalatedToOrgUnitName,
  String raisedAt = '2026-09-15T02:00:00.000Z',
  Map<String, dynamic>? parent,
  String? parentId,
  int measureCount = 0,
  int countermeasureCount = 0,
  List<Map<String, dynamic>> measures = const [],
  List<Map<String, dynamic>> phases = const [],
  Map<String, dynamic>? openPhase,
  String? sourceNonconformanceId,
  List<Map<String, dynamic>> nonconformances = const [],
  String? sourceSafetyIncidentId,
  Map<String, dynamic>? safetyIncident,
  String? sourceSafetyObservationId,
  Map<String, dynamic>? safetyObservation,
  Map<String, dynamic>? capa,
}) =>
    {
      'id': id,
      'actionNo': actionNo,
      'title': title,
      'description': description,
      'actionType': actionType,
      'pillarCode': pillarCode,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'siteId': siteId,
      'ownerEmployeeId': ownerEmployeeId,
      'ownerName': ownerName,
      'raisedByEmployeeId': null,
      'raisedByName': null,
      'raisedAt': raisedAt,
      'dueDate': dueDate,
      'isOverdue': isOverdue,
      'daysOverdue': daysOverdue,
      'priority': priority,
      'status': status,
      'completedAt': null,
      'closureNote': null,
      'escalatedToOrgUnitId': escalatedToOrgUnitId,
      'escalatedToOrgUnitName': escalatedToOrgUnitName,
      'escalatedAt': null,
      'sourceType': 'standalone',
      'parentId': parentId,
      'measureCount': measureCount,
      'countermeasureCount': countermeasureCount,
      'parent': parent,
      'measures': measures,
      'phases': phases,
      'openPhase': openPhase,
      // Provenance and the link list (issue #208): the Non-conformance the
      // Concern was raised from, and every occurrence it answers.
      'sourceNonconformanceId': sourceNonconformanceId,
      'nonconformances': nonconformances,
      // Provenance the other way round (issue #229): the Safety incident the
      // Concern was raised from, and the number/severity a reader needs to
      // recognise it — `null` for every Action raised from anything else,
      // which is every Concern this fixture builds unless a test names one.
      'sourceSafetyIncidentId': sourceSafetyIncidentId,
      'safetyIncident': safetyIncident,
      // Provenance the third way round (issue #231): the Safety observation
      // the Action was raised from, and the type/category/severity potential
      // a reader needs to recognise what was seen — `null` for every Action
      // raised from anything else, which is every Action this fixture builds
      // unless a test names one.
      'sourceSafetyObservationId': sourceSafetyObservationId,
      'safetyObservation': safetyObservation,
      // The CAPA opened on this Action, if one has been (issue #209) —
      // `{id, capaNo, status}` or null, which is the state every Concern is in
      // until somebody opens one.
      'capa': capa,
    };

/// One CAPA as `GET /api/actions/capas/:id` sends it (issue #209) — the
/// client-side counterpart of the backend's own `toCapa`, key for key.
///
/// `concern` is the Concern's own detail read (an [actionJson] row, with its
/// `capa` link set): the server returns the Concern with its measures and every
/// phase they have been round, so a fixture that omitted them would let a test
/// assert a CAPA the API cannot answer.
Map<String, dynamic> capaJson(
  String id,
  String capaNo,
  String title, {
  String method = '8d',
  String status = 'open',
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String? orgUnitCode,
  String siteId = '1',
  String? problemStatement,
  Map<String, dynamic>? teamLead,
  List<Map<String, dynamic>> teamMembers = const [],
  List<Map<String, dynamic>> whys = const [],
  List<Map<String, dynamic>> causes = const [],
  String openedAt = '2026-09-16T02:00:00.000Z',
  String? dueDate,
  int effectivenessCheckDelayDays = 30,
  String? effectivenessCheckDueAt,
  bool effectivenessCheckOverdue = false,
  String? effectivenessVerifiedAt,
  Map<String, dynamic>? effectivenessVerifiedBy,
  String? effectivenessNote,
  Map<String, dynamic>? concern,
}) =>
    {
      'id': id,
      'capaNo': capaNo,
      'title': title,
      'method': method,
      'status': status,
      'orgUnitId': orgUnitId,
      'orgUnitCode': orgUnitCode ?? orgUnitName.toUpperCase().replaceAll(' ', '-'),
      'orgUnitName': orgUnitName,
      'siteId': siteId,
      'problemStatement': problemStatement,
      'teamLead': teamLead,
      'teamMembers': teamMembers,
      // The two 5 Why chains (issue #210), in the order the server sends them:
      // `occurrence` first, then `escape`, each chain in its own order.
      'whys': whys,
      // The fishbone (issue #213), in the order the server sends it: the 6M's
      // own order, each category in the order its causes were recorded.
      'causes': causes,
      'openedAt': openedAt,
      'dueDate': dueDate,
      'closedAt': null,
      // The effectiveness check (issue #211): the delay, the date the closure
      // produced, whether that date has passed, and what a check recorded —
      // `{accountId, name}`, which is what the server writes rather than a bare
      // id, because an administrator need not be an Employee.
      'effectivenessCheckDelayDays': effectivenessCheckDelayDays,
      'effectivenessCheckDueAt': effectivenessCheckDueAt,
      'effectivenessCheckOverdue': effectivenessCheckOverdue,
      'effectivenessVerifiedAt': effectivenessVerifiedAt,
      'effectivenessVerifiedBy': effectivenessVerifiedBy,
      'effectivenessNote': effectivenessNote,
      'concern': concern,
    };

/// One Why of one of a CAPA's chains, as `GET /api/actions/capas/:id` sends it
/// (issue #210) — the client-side counterpart of the backend's own `toWhy`,
/// key for key.
Map<String, dynamic> capaWhyJson(
  String id,
  int sequence,
  String statement, {
  String chain = 'occurrence',
  bool isRoot = false,
}) =>
    {
      'id': id,
      'chain': chain,
      'sequence': sequence,
      'statement': statement,
      'isRoot': isRoot,
      'createdAt': '2026-09-16T03:00:00.000Z',
      'updatedAt': '2026-09-16T03:00:00.000Z',
    };

/// One candidate cause on a CAPA's fishbone, as `GET /api/actions/capas/:id`
/// sends it (issue #213) — the client-side counterpart of the backend's own
/// `toCause`, key for key. `verdict` defaults to `candidate` and `evidenceNote`
/// to null, which is what recording a cause produces; a decided one carries
/// both.
Map<String, dynamic> capaCauseJson(
  String id,
  String category,
  int sequence,
  String statement, {
  String verdict = 'candidate',
  String? evidenceNote,
}) =>
    {
      'id': id,
      'category': category,
      'sequence': sequence,
      'statement': statement,
      'verdict': verdict,
      'evidenceNote': evidenceNote,
      'createdAt': '2026-09-16T03:00:00.000Z',
      'updatedAt': '2026-09-16T03:00:00.000Z',
    };

/// One phase as the Action's own `phases` array sends it (issue #177).
Map<String, dynamic> phaseJson(
  int cycle,
  String phase, {
  String? id,
  String? note,
  String? completedAt,
  String? outcome,
  String? ownerName,
  String? dueDate,
}) =>
    {
      'id': id,
      'cycle': cycle,
      'phase': phase,
      'ownerEmployeeId': null,
      'ownerName': ownerName,
      'dueDate': dueDate,
      'completedAt': completedAt,
      'outcome': outcome,
      'note': note,
    };

/// One Pillar as `GET /api/actions/pillars` sends it.
Map<String, dynamic> pillarJson(String code, String name, int sortOrder) => {
      'code': code,
      'name': name,
      'description': '$name measures',
      'sortOrder': sortOrder,
    };
