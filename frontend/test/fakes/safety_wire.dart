/// The Safety Module's slice of the fake wire (issue #692): its scripted endpoints, state and
/// recorders, mirroring `lib/safety/safety_routes.dart`. `FakeWire` mounts it and asks it for its prefixes.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../harness.dart';

/// The Safety Module's scripted endpoints, state and recorders, moved out of `FakeWire`.
class SafetyWire implements ModuleWire {
  SafetyWire({
    List<Map<String, dynamic>>? injuryTypes,
    this.injuryTypesStatus = 200,
    this.createInjuryTypeStatus = 201,
    this.createInjuryTypeMessage = 'an Injury type with this code already exists',
    this.updateInjuryTypeStatus = 200,
    this.updateInjuryTypeMessage = 'That Injury type could not be changed.',
    List<Map<String, dynamic>>? bodyParts,
    this.bodyPartsStatus = 200,
    this.createBodyPartStatus = 201,
    this.createBodyPartMessage = 'a Body part with this code already exists',
    this.updateBodyPartStatus = 200,
    this.updateBodyPartMessage = 'That Body part could not be changed.',
    Map<String, List<Map<String, dynamic>>>? safetyIncidents,
    this.safetyIncidentsStatus = 200,
    this.safetyIncidentsTruncated = false,
    this.createSafetyIncidentStatus = 201,
    this.createSafetyIncidentMessage = 'orgUnitId must be a valid Org Unit id',
    this.floorSafetyIncidentStatus = 201,
    this.floorSafetyIncidentMessage = "Outside the caller's granted Org Units",
    Map<String, List<Map<String, dynamic>>>? safetyObservations,
    this.safetyObservationsStatus = 200,
    this.safetyObservationsTruncated = false,
    this.createSafetyObservationStatus = 201,
    this.createSafetyObservationMessage = 'orgUnitId must be a valid Org Unit id',
    this.floorSafetyObservationStatus = 201,
    this.floorSafetyObservationMessage = "Outside the caller's granted Org Units",
  })  : injuryTypes = injuryTypes ?? [],
        bodyParts = bodyParts ?? [],
        safetyIncidents = safetyIncidents ?? {},
        safetyObservations = safetyObservations ?? {};

  /// The `FakeWire` that mounted this fake; shared state and other Modules' fakes are read through it.
  late final FakeWire wire;

  /// `GET /api/safety/sites/:siteId/incidents` (issue #226) — the register,
  /// keyed by Site id. The wire applies the same class of filters
  /// [nonconformances]'s own register does: `orgUnitId` (the row's own Org
  /// Unit or any descendant of it), `status`, `incidentType`,
  /// `severityLevel`, `isRecordable` and the production-day range.
  Map<String, List<Map<String, dynamic>>> safetyIncidents;
  int safetyIncidentsStatus;
  bool safetyIncidentsTruncated;

  /// `POST /api/safety/sites/:siteId/incidents` — recording one.
  int createSafetyIncidentStatus;
  String createSafetyIncidentMessage;

  /// `GET /api/safety/injury-types` (issue #224) — the Injury type catalogue,
  /// shared by every Site (ADR-0005). Writes are an administrator's, and the
  /// Screen decides whether to offer them; this wire answers either way, the
  /// same shape [products] keeps.
  List<Map<String, dynamic>> injuryTypes;
  int injuryTypesStatus;
  int createInjuryTypeStatus;
  String createInjuryTypeMessage;
  int updateInjuryTypeStatus;
  String updateInjuryTypeMessage;

  /// Every `GET /api/safety/injury-types` request's query parameters, so a
  /// test can prove the classify dialog reads **active rows only** while the
  /// catalogue Screen asks for the retired ones too.
  final List<Map<String, String>> injuryTypeReads = [];
  final List<Map<String, dynamic>> injuryTypePosts = [];
  final List<(String, Map<String, dynamic>)> injuryTypePatches = [];

  /// `GET /api/safety/body-parts` (issue #224) — the Body part catalogue.
  List<Map<String, dynamic>> bodyParts;
  int bodyPartsStatus;
  int createBodyPartStatus;
  String createBodyPartMessage;
  int updateBodyPartStatus;
  String updateBodyPartMessage;

  final List<Map<String, String>> bodyPartReads = [];
  final List<Map<String, dynamic>> bodyPartPosts = [];
  final List<(String, Map<String, dynamic>)> bodyPartPatches = [];

  /// Every Safety incident list request's query parameters, in the order
  /// they reached the wire.
  final List<Map<String, String>> safetyIncidentListRequests = [];

  /// Every Safety incident detail read's path, in order — `GET
  /// /api/safety/incidents/:id`.
  final List<String> safetyIncidentReads = [];

  /// Every recording body that actually reached the wire, decoded.
  final List<Map<String, dynamic>> safetyIncidentPosts = [];

  /// `POST /api/safety/floor/incidents` (issue #227) — reporting a Safety
  /// incident from the shared floor device. A refusal is scripted with
  /// [floorSafetyIncidentStatus], the shape every other write's `status`
  /// field keeps, mirroring [floorNonconformanceStatus].
  int floorSafetyIncidentStatus;
  String floorSafetyIncidentMessage;

  /// Every floor safety incident report that reached the wire, as `{device,
  /// identification, body}` — mirrors [floorNonconformancePosts] exactly.
  final List<Map<String, dynamic>> floorSafetyIncidentPosts = [];

  // Issue #228's five writes, each its own address — mirrors the shape
  // [nonconformanceLowerSeverityPosts] and its siblings keep for the four
  // decisions Quality authority gates.
  final List<(String, Map<String, dynamic>)> safetyIncidentDueDatePatches = [];
  final List<(String, Map<String, dynamic>)> safetyIncidentStatusPosts = [];
  final List<(String, Map<String, dynamic>)> safetyIncidentSeverityPosts = [];
  final List<(String, Map<String, dynamic>)> safetyIncidentDaysPosts = [];
  final List<(String, Map<String, dynamic>)> safetyIncidentClosePosts = [];

  /// Issue #224's own write: `POST /api/safety/incidents/:id/classify`. Its
  /// recorded bodies are what a test asserts the three-state contract with —
  /// an absent key leaves a field alone, an explicit null clears it.
  final List<(String, Map<String, dynamic>)> safetyIncidentClassifyPosts = [];

  /// Scripts a refusal for any of the five issue #228 writes — one status and
  /// message shared across them, the same shape
  /// [recordNonconformanceActStatus]/[recordNonconformanceActMessage] give the
  /// Non-conformance Module's own five.
  int recordSafetyIncidentActStatus = 200;
  String recordSafetyIncidentActMessage = "that decision needs Safety authority at this Safety incident's Org Unit";

  /// `GET /api/safety/sites/:siteId/observations` (issue #230) — the register,
  /// keyed by Site id, worst-first by severity potential. The wire applies the
  /// same class of filters [safetyIncidents]' own register does: `orgUnitId`
  /// (the row's own Org Unit or any descendant of it), `observationType`,
  /// `category`, `severityPotential`, `isStopWork` and the production-day
  /// range.
  Map<String, List<Map<String, dynamic>>> safetyObservations;
  int safetyObservationsStatus;
  bool safetyObservationsTruncated;

  /// `POST /api/safety/sites/:siteId/observations` — recording one.
  int createSafetyObservationStatus;
  String createSafetyObservationMessage;

  /// Every Safety observation list request's query parameters, in the order
  /// they reached the wire.
  final List<Map<String, String>> safetyObservationListRequests = [];

  /// Every Safety observation detail read's path, in order — `GET
  /// /api/safety/observations/:id`.
  final List<String> safetyObservationReads = [];

  /// Every recording body that actually reached the wire, decoded.
  final List<Map<String, dynamic>> safetyObservationPosts = [];

  /// `POST /api/safety/floor/observations` (issue #230) — recording a Safety
  /// observation from the shared floor device. A refusal is scripted with
  /// [floorSafetyObservationStatus], the same shape
  /// [floorSafetyIncidentStatus] keeps.
  int floorSafetyObservationStatus;
  String floorSafetyObservationMessage;

  /// Every floor safety observation report that reached the wire, as
  /// `{device, identification, body}` — mirrors [floorSafetyIncidentPosts]
  /// exactly.
  final List<Map<String, dynamic>> floorSafetyObservationPosts = [];

  int _nextSafetyObservationId = 2000;

  /// Worst-first by severity potential, mirroring the server's own
  /// `array_position` ordering in `listSafetyObservations`.
  static const List<String> _severityPotentialOrder = ['low', 'medium', 'high', 'fatal'];

  int _nextSafetyIncidentId = 1000;

  /// Looks a Safety observation up by id across every Site's list, mirroring
  /// [safetyIncidentById].
  Map<String, dynamic>? safetyObservationById(String id) {
    for (final rows in safetyObservations.values) {
      for (final row in rows) {
        if (row['id'] == id) return row;
      }
    }
    return null;
  }

  /// The production day a Safety observation row is filed against — mirrors
  /// [_safetyIncidentDayOf] exactly.
  String _safetyObservationDayOf(Map<String, dynamic> row) {
    final productionDate = row['productionDate'] as String?;
    if (productionDate != null && productionDate.isNotEmpty) return productionDate;
    final observedAt = row['observedAt'] as String?;
    if (observedAt == null || observedAt.length < 10) return '';
    return observedAt.substring(0, 10);
  }

  int _severityPotentialRank(Map<String, dynamic> row) =>
      _severityPotentialOrder.indexOf(row['severityPotential'] as String? ?? 'low');

  /// Looks a Safety incident up by id across every Site's list, mirroring
  /// [nonconformanceById].
  Map<String, dynamic>? safetyIncidentById(String id) {
    for (final rows in safetyIncidents.values) {
      for (final row in rows) {
        if (row['id'] == id) return row;
      }
    }
    return null;
  }

  /// [orgUnitId] and every Org Unit beneath it — mirrors
  /// [nonconformanceOrgUnitScope] exactly, for the same reason: `?orgUnitId=`
  /// narrows by area, walking the `orgUnits` fixture (keyed by parent id).
  Set<String> safetyIncidentOrgUnitScope(String orgUnitId) {
    final found = <String>{orgUnitId};
    var grew = true;
    while (grew) {
      grew = false;
      for (final entry in wire.orgUnits.entries) {
        final parent = entry.key;
        if (parent == null || !found.contains(parent)) continue;
        for (final child in entry.value) {
          if (found.add(child['id'] as String)) grew = true;
        }
      }
    }
    return found;
  }

  /// The production day a Safety incident row is filed against — mirrors
  /// [_nonconformanceDayOf] exactly.
  String _safetyIncidentDayOf(Map<String, dynamic> row) {
    final productionDate = row['productionDate'] as String?;
    if (productionDate != null && productionDate.isNotEmpty) return productionDate;
    final occurredAt = row['occurredAt'] as String?;
    if (occurredAt == null || occurredAt.length < 10) return '';
    return occurredAt.substring(0, 10);
  }

  /// Replaces one Safety incident row wherever it sits, mirroring
  /// [_replaceNonconformance] exactly (issue #228).
  void replaceSafetyIncident(String id, Map<String, dynamic> updated) {
    safetyIncidents = {
      for (final entry in safetyIncidents.entries)
        entry.key: [
          for (final row in entry.value)
            if (row['id'] == id) updated else row,
        ],
    };
  }

  @override
  Future<http.Response?> handle(http.Request request) async {
    final path = request.url.path;
    // The Safety Module's floor door (issue #227): reporting an incident
    // from a shared device. Mirrors safety/floor-safety-incident-routes.js
    // and the Quality floor write above — the identified Employee is the
    // reporter (`reportedBy`), and there is no recording Account at all
    // (the opposite of the Account-door fixture just below).
    if (request.method == 'POST' && path == '/api/safety/floor/incidents') {
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      floorSafetyIncidentPosts.add({
        'device': request.headers['x-floor-device'],
        'identification': request.headers['x-technician-identification'],
        'body': sent,
      });
      if (floorSafetyIncidentStatus != 201) {
        return http.Response(
          jsonEncode({'message': floorSafetyIncidentMessage}),
          floorSafetyIncidentStatus,
        );
      }
      final orgUnitId = sent['orgUnitId'] as String;
      final id = (_nextSafetyIncidentId++).toString();
      final created = safetyIncidentJson(
        id,
        'SI-HCM-2026-${id.padLeft(5, '0')}',
        status: 'open',
        incidentType: sent['incidentType'] as String,
        severityLevel: sent['severityLevel'] as String,
        occurredAt: sent['occurredAt'] as String?,
        description: sent['description'] as String?,
        immediateAction: sent['immediateAction'] as String?,
        // The floor door names an Employee as reporter and no Account —
        // the two are never both filled (safety-incidents.js's own note).
        recordedByAccountId: null,
        recordedByAccountName: null,
        reportedBy: wire.maintenance.floorEmployee['id'] as String?,
        reportedByName: wire.maintenance.floorEmployee['displayName'] as String?,
        orgUnitId: orgUnitId,
        orgUnitName: wire.people.orgUnitNameFor(orgUnitId),
      );
      safetyIncidents = {
        ...safetyIncidents,
        '1': [created, ...(safetyIncidents['1'] ?? const [])],
      };
      return http.Response(jsonEncode({'incident': created}), 201);
    }
    // The Safety Module's floor door for an observation (issue #230):
    // mirrors the incident floor door immediately above — the identified
    // Employee is the observer (`observerEmployeeId`), and there is no
    // recording Account at all (the opposite of the Account-door fixture
    // below).
    if (request.method == 'POST' && path == '/api/safety/floor/observations') {
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      floorSafetyObservationPosts.add({
        'device': request.headers['x-floor-device'],
        'identification': request.headers['x-technician-identification'],
        'body': sent,
      });
      if (floorSafetyObservationStatus != 201) {
        return http.Response(
          jsonEncode({'message': floorSafetyObservationMessage}),
          floorSafetyObservationStatus,
        );
      }
      final orgUnitId = sent['orgUnitId'] as String;
      final id = (_nextSafetyObservationId++).toString();
      final created = safetyObservationJson(
        id,
        observationType: sent['observationType'] as String,
        category: sent['category'] as String,
        severityPotential: sent['severityPotential'] as String,
        description: sent['description'] as String?,
        actionTaken: sent['actionTaken'] as String?,
        isStopWork: sent['isStopWork'] == true,
        observedAt: sent['observedAt'] as String?,
        // The floor door names an Employee as observer and no Account —
        // the two are never both filled (safety-observations.js's own
        // note).
        recordedByAccountId: null,
        recordedByAccountName: null,
        observerEmployeeId: wire.maintenance.floorEmployee['id'] as String?,
        observerEmployeeName: wire.maintenance.floorEmployee['displayName'] as String?,
        orgUnitId: orgUnitId,
        orgUnitName: wire.people.orgUnitNameFor(orgUnitId),
      );
      safetyObservations = {
        ...safetyObservations,
        '1': [created, ...(safetyObservations['1'] ?? const [])],
      };
      return http.Response(jsonEncode({'observation': created}), 201);
    }
    // The Safety Module's two shared catalogues (issue #224). Both are
    // readable by any active Account and writable only by an
    // administrator — the API decides that, and this wire answers either
    // way so a test can prove the Screen offers the write affordances to
    // one role and not the other.
    if (request.method == 'POST' && path == '/api/safety/injury-types') {
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      injuryTypePosts.add(sent);
      if (createInjuryTypeStatus != 201) {
        return http.Response(
          jsonEncode({'message': createInjuryTypeMessage}),
          createInjuryTypeStatus,
        );
      }
      final created = injuryTypeJson(
        (injuryTypes.length + 900).toString(),
        sent['code'] as String,
        sent['name'] as String,
      );
      injuryTypes = [...injuryTypes, created];
      return http.Response(jsonEncode({'injuryType': created}), 201);
    }
    if (request.method == 'PATCH' && path.startsWith('/api/safety/injury-types/')) {
      final id = path.substring('/api/safety/injury-types/'.length);
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      injuryTypePatches.add((id, sent));
      if (updateInjuryTypeStatus != 200) {
        return http.Response(
          jsonEncode({'message': updateInjuryTypeMessage}),
          updateInjuryTypeStatus,
        );
      }
      injuryTypes = [
        for (final row in injuryTypes)
          if (row['id'] == id) {...row, ...sent} else row,
      ];
      final updated = injuryTypes.firstWhere((row) => row['id'] == id);
      return http.Response(jsonEncode({'injuryType': updated}), 200);
    }
    if (path == '/api/safety/injury-types') {
      injuryTypeReads.add(request.url.queryParameters);
      if (injuryTypesStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The Injury type catalogue is unavailable.'}),
          injuryTypesStatus,
        );
      }
      final includeInactive = request.url.queryParameters['includeInactive'] == 'true';
      final sent = includeInactive
          ? injuryTypes
          : [for (final row in injuryTypes) if (row['isActive'] != false) row];
      return http.Response(jsonEncode({'injuryTypes': sent}), 200);
    }
    if (request.method == 'POST' && path == '/api/safety/body-parts') {
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      bodyPartPosts.add(sent);
      if (createBodyPartStatus != 201) {
        return http.Response(
          jsonEncode({'message': createBodyPartMessage}),
          createBodyPartStatus,
        );
      }
      final created = bodyPartJson(
        (bodyParts.length + 950).toString(),
        sent['code'] as String,
        sent['name'] as String,
        region: sent['region'] as String? ?? 'other',
      );
      bodyParts = [...bodyParts, created];
      return http.Response(jsonEncode({'bodyPart': created}), 201);
    }
    if (request.method == 'PATCH' && path.startsWith('/api/safety/body-parts/')) {
      final id = path.substring('/api/safety/body-parts/'.length);
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      bodyPartPatches.add((id, sent));
      if (updateBodyPartStatus != 200) {
        return http.Response(
          jsonEncode({'message': updateBodyPartMessage}),
          updateBodyPartStatus,
        );
      }
      bodyParts = [
        for (final row in bodyParts)
          if (row['id'] == id) {...row, ...sent} else row,
      ];
      final updated = bodyParts.firstWhere((row) => row['id'] == id);
      return http.Response(jsonEncode({'bodyPart': updated}), 200);
    }
    if (path == '/api/safety/body-parts') {
      bodyPartReads.add(request.url.queryParameters);
      if (bodyPartsStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The Body part catalogue is unavailable.'}),
          bodyPartsStatus,
        );
      }
      final includeInactive = request.url.queryParameters['includeInactive'] == 'true';
      final sent = includeInactive
          ? bodyParts
          : [for (final row in bodyParts) if (row['isActive'] != false) row];
      return http.Response(
        jsonEncode({
          'bodyParts': sent,
          'regions': const ['head', 'trunk', 'upper_limb', 'lower_limb', 'multiple', 'other'],
        }),
        200,
      );
    }
    if (path.startsWith('/api/safety/sites/') && path.endsWith('/incidents')) {
      final siteId = path.split('/')[4];
      if (request.method == 'POST') {
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        safetyIncidentPosts.add(sent);
        if (createSafetyIncidentStatus != 201) {
          return http.Response(
            jsonEncode({'message': createSafetyIncidentMessage}),
            createSafetyIncidentStatus,
          );
        }
        final orgUnitId = sent['orgUnitId'] as String;
        final assetId = sent['assetId'] as String?;
        Map<String, dynamic>? asset;
        if (assetId != null) {
          for (final rows in wire.maintenance.assets.values) {
            for (final row in rows) {
              if (row['id'] == assetId) asset = row;
            }
          }
        }
        final employeeId = sent['employeeId'] as String?;
        Map<String, dynamic>? employee;
        if (employeeId != null) {
          for (final row in wire.people.employees) {
            if (row['id'] == employeeId) employee = row;
          }
        }
        final id = (_nextSafetyIncidentId++).toString();
        final created = safetyIncidentJson(
          id,
          'SI-HCM-2026-${id.padLeft(5, '0')}',
          status: 'open',
          incidentType: sent['incidentType'] as String,
          severityLevel: sent['severityLevel'] as String,
          occurredAt: sent['occurredAt'] as String?,
          reportedAt: sent['reportedAt'] as String?,
          description: sent['description'] as String?,
          immediateAction: sent['immediateAction'] as String?,
          lostTimeDays: (sent['lostTimeDays'] as num?)?.toInt() ?? 0,
          restrictedDays: (sent['restrictedDays'] as num?)?.toInt() ?? 0,
          recordedByAccountId: '1',
          recordedByAccountName: 'Ann Operator',
          orgUnitId: orgUnitId,
          orgUnitName: wire.people.orgUnitNameFor(orgUnitId),
          siteId: siteId,
          assetId: assetId,
          assetCode: asset?['code'] as String?,
          assetName: asset?['name'] as String?,
          employeeId: employeeId,
          employeeName: employee?['displayName'] as String?,
        );
        safetyIncidents = {
          ...safetyIncidents,
          siteId: [created, ...(safetyIncidents[siteId] ?? const [])],
        };
        return http.Response(jsonEncode({'incident': created}), 201);
      }
      safetyIncidentListRequests.add(request.url.queryParameters);
      if (safetyIncidentsStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The register is unavailable.'}),
          safetyIncidentsStatus,
        );
      }
      final query = request.url.queryParameters;
      final orgUnitId = query['orgUnitId'];
      final scope = orgUnitId == null ? null : safetyIncidentOrgUnitScope(orgUnitId);
      final status = query['status'];
      final incidentType = query['incidentType'];
      final severityLevel = query['severityLevel'];
      final isRecordable = query['isRecordable'];
      final from = query['from'];
      final to = query['to'];
      final sent = [
        for (final row in safetyIncidents[siteId] ?? const <Map<String, dynamic>>[])
          if (scope == null || scope.contains(row['orgUnitId']))
            if (status == null || row['status'] == status)
              if (incidentType == null || row['incidentType'] == incidentType)
                if (severityLevel == null || row['severityLevel'] == severityLevel)
                  if (isRecordable == null ||
                      row['isRecordable'].toString() == isRecordable)
                    if (from == null || _safetyIncidentDayOf(row).compareTo(from) >= 0)
                      if (to == null || _safetyIncidentDayOf(row).compareTo(to) <= 0) row,
      ];
      return http.Response(
        jsonEncode({'incidents': sent, 'truncated': safetyIncidentsTruncated}),
        200,
      );
    }
    // The Account door for a Safety observation's register and its
    // recording (issue #230) — mirrors the incident register immediately
    // above, minus the injury-restriction shape an observation has none
    // of.
    if (path.startsWith('/api/safety/sites/') && path.endsWith('/observations')) {
      final siteId = path.split('/')[4];
      if (request.method == 'POST') {
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        safetyObservationPosts.add(sent);
        if (createSafetyObservationStatus != 201) {
          return http.Response(
            jsonEncode({'message': createSafetyObservationMessage}),
            createSafetyObservationStatus,
          );
        }
        final orgUnitId = sent['orgUnitId'] as String;
        final id = (_nextSafetyObservationId++).toString();
        final created = safetyObservationJson(
          id,
          observationType: sent['observationType'] as String,
          category: sent['category'] as String,
          severityPotential: sent['severityPotential'] as String,
          description: sent['description'] as String?,
          actionTaken: sent['actionTaken'] as String?,
          isStopWork: sent['isStopWork'] == true,
          observedAt: sent['observedAt'] as String?,
          recordedByAccountId: '1',
          recordedByAccountName: 'Ann Operator',
          orgUnitId: orgUnitId,
          orgUnitName: wire.people.orgUnitNameFor(orgUnitId),
          siteId: siteId,
        );
        safetyObservations = {
          ...safetyObservations,
          siteId: [created, ...(safetyObservations[siteId] ?? const [])],
        };
        return http.Response(jsonEncode({'observation': created}), 201);
      }
      safetyObservationListRequests.add(request.url.queryParameters);
      if (safetyObservationsStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The register is unavailable.'}),
          safetyObservationsStatus,
        );
      }
      final query = request.url.queryParameters;
      final orgUnitId = query['orgUnitId'];
      final scope = orgUnitId == null ? null : safetyIncidentOrgUnitScope(orgUnitId);
      final observationType = query['observationType'];
      final category = query['category'];
      final severityPotential = query['severityPotential'];
      final isStopWork = query['isStopWork'];
      final hasAction = query['hasAction'];
      final from = query['from'];
      final to = query['to'];
      final sent = [
        for (final row in safetyObservations[siteId] ?? const <Map<String, dynamic>>[])
          if (scope == null || scope.contains(row['orgUnitId']))
            if (observationType == null || row['observationType'] == observationType)
              if (category == null || row['category'] == category)
                if (severityPotential == null ||
                    row['severityPotential'] == severityPotential)
                  if (isStopWork == null || row['isStopWork'].toString() == isStopWork)
                    if (hasAction == null ||
                        ((row['actions'] as List<dynamic>? ?? const []).isNotEmpty).toString() ==
                            hasAction)
                      if (from == null || _safetyObservationDayOf(row).compareTo(from) >= 0)
                        if (to == null || _safetyObservationDayOf(row).compareTo(to) <= 0) row,
      ]..sort((a, b) => _severityPotentialRank(b).compareTo(_severityPotentialRank(a)));
      return http.Response(
        jsonEncode({'observations': sent, 'truncated': safetyObservationsTruncated}),
        200,
      );
    }
    if (path.startsWith('/api/safety/observations/')) {
      final id = path.substring('/api/safety/observations/'.length);
      safetyObservationReads.add(path);
      if (safetyObservationsStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The register is unavailable.'}),
          safetyObservationsStatus,
        );
      }
      final row = safetyObservationById(id);
      if (row == null) {
        return http.Response(jsonEncode({'message': 'Safety observation not found'}), 404);
      }
      return http.Response(jsonEncode({'observation': row}), 200);
    }
    if (path.startsWith('/api/safety/incidents/') &&
        path.endsWith('/investigation-due-date') &&
        request.method == 'PATCH') {
      final id = path.substring(
        '/api/safety/incidents/'.length,
        path.length - '/investigation-due-date'.length,
      );
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      safetyIncidentDueDatePatches.add((id, sent));
      final row = safetyIncidentById(id);
      if (row == null) {
        return http.Response(jsonEncode({'message': 'Safety incident not found'}), 404);
      }
      if (recordSafetyIncidentActStatus != 200) {
        return http.Response(
          jsonEncode({'message': recordSafetyIncidentActMessage}),
          recordSafetyIncidentActStatus,
        );
      }
      final updated = {...row, 'investigationDueAt': sent['investigationDueAt']};
      replaceSafetyIncident(id, updated);
      return http.Response(jsonEncode({'incident': updated}), 200);
    }
    // The three writes gated on Safety authority, plus the ordinary
    // status move — issue #228's four remaining addresses, each its own,
    // mirroring the Non-conformance Module's own `actAddresses` shape.
    if (path.startsWith('/api/safety/incidents/') && request.method == 'POST') {
      const actAddresses = <String>[
        '/status',
        '/severity',
        '/days',
        '/close',
        '/classify',
      ];
      String? act;
      for (final suffix in actAddresses) {
        if (path.endsWith(suffix)) act = suffix;
      }
      if (act != null) {
        final id = path.substring(
          '/api/safety/incidents/'.length,
          path.length - act.length,
        );
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        final row = safetyIncidentById(id);
        if (row == null) {
          return http.Response(jsonEncode({'message': 'Safety incident not found'}), 404);
        }
        switch (act) {
          case '/status':
            safetyIncidentStatusPosts.add((id, sent));
          case '/severity':
            safetyIncidentSeverityPosts.add((id, sent));
          case '/days':
            safetyIncidentDaysPosts.add((id, sent));
          case '/close':
            safetyIncidentClosePosts.add((id, sent));
          case '/classify':
            safetyIncidentClassifyPosts.add((id, sent));
        }
        if (recordSafetyIncidentActStatus != 200) {
          return http.Response(
            jsonEncode({'message': recordSafetyIncidentActMessage}),
            recordSafetyIncidentActStatus,
          );
        }
        final events = [...(row['events'] as List<dynamic>? ?? const [])];
        Map<String, dynamic> updated = {...row};
        switch (act) {
          case '/status':
            events.add(
              safetyIncidentEventJson(
                '$id-e${events.length + 1}',
                kind: 'status',
                previousValue: row['status'] as String,
                newValue: sent['status'] as String,
                changedByAccountName: 'Ann Operator',
              ),
            );
            updated = {...row, 'status': sent['status'], 'events': events};
          case '/severity':
            events.add(
              safetyIncidentEventJson(
                '$id-e${events.length + 1}',
                kind: 'severity',
                previousValue: row['severityLevel'] as String,
                newValue: sent['severityLevel'] as String,
                note: sent['note'] as String?,
                changedByAccountName: 'Ann Operator',
              ),
            );
            updated = {...row, 'severityLevel': sent['severityLevel'], 'events': events};
          case '/days':
            events.add(
              safetyIncidentEventJson(
                '$id-e${events.length + 1}',
                kind: 'days',
                previousValue:
                    'lostTimeDays=${row['lostTimeDays']},restrictedDays=${row['restrictedDays']}',
                newValue:
                    'lostTimeDays=${sent['lostTimeDays']},restrictedDays=${sent['restrictedDays']}',
                changedByAccountName: 'Ann Operator',
              ),
            );
            updated = {
              ...row,
              'lostTimeDays': sent['lostTimeDays'],
              'restrictedDays': sent['restrictedDays'],
              'events': events,
            };
          case '/close':
            events.add(
              safetyIncidentEventJson(
                '$id-e${events.length + 1}',
                kind: 'closure',
                previousValue: row['status'] as String,
                newValue: 'closed',
                note: sent['note'] as String?,
                changedByAccountName: 'Ann Operator',
              ),
            );
            updated = {
              ...row,
              'status': 'closed',
              'closedAt': DateTime.now().toUtc().toIso8601String(),
              'events': events,
            };
          case '/classify':
            // Issue #224's three-state contract, modelled exactly as
            // `classifySafetyIncident` (safety-incidents.js) keeps it: an
            // absent key never touches its field, an explicit null clears
            // it. `containsKey` is what tells the two apart, here as on
            // the server.
            updated = {...row};
            if (sent.containsKey('employeeId')) {
              final employeeId = sent['employeeId'] as String?;
              Map<String, dynamic>? employee;
              for (final candidate in wire.people.employees) {
                if (candidate['id'] == employeeId) employee = candidate;
              }
              updated['employeeId'] = employeeId;
              updated['employeeName'] = employee?['displayName'] as String?;
            }
            if (sent.containsKey('injuryTypeId')) {
              final injuryTypeId = sent['injuryTypeId'] as String?;
              Map<String, dynamic>? type;
              for (final candidate in injuryTypes) {
                if (candidate['id'] == injuryTypeId) type = candidate;
              }
              updated['injuryTypeId'] = injuryTypeId;
              updated['injuryTypeCode'] = type?['code'] as String?;
              updated['injuryTypeName'] = type?['name'] as String?;
            }
            if (sent.containsKey('bodyPartId')) {
              final bodyPartId = sent['bodyPartId'] as String?;
              Map<String, dynamic>? part;
              for (final candidate in bodyParts) {
                if (candidate['id'] == bodyPartId) part = candidate;
              }
              updated['bodyPartId'] = bodyPartId;
              updated['bodyPartCode'] = part?['code'] as String?;
              updated['bodyPartName'] = part?['name'] as String?;
              updated['bodyPartRegion'] = part?['region'] as String?;
            }
        }
        replaceSafetyIncident(id, updated);
        return http.Response(jsonEncode({'incident': updated}), 200);
      }
    }
    if (path.startsWith('/api/safety/incidents/')) {
      final id = path.substring('/api/safety/incidents/'.length);
      safetyIncidentReads.add(path);
      if (safetyIncidentsStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The register is unavailable.'}),
          safetyIncidentsStatus,
        );
      }
      final row = safetyIncidentById(id);
      if (row == null) {
        return http.Response(jsonEncode({'message': 'Safety incident not found'}), 404);
      }
      return http.Response(jsonEncode({'incident': row}), 200);
    }
    return null;
  }
}

/// Forwarders so tests keep reading and writing `wire.x` for the members that now live on
/// [SafetyWire] (only the ones a test or helper actually touches).
extension SafetyWireMembers on FakeWire {
  Map<String, List<Map<String, dynamic>>> get safetyIncidents => safety.safetyIncidents;
  set safetyIncidents(Map<String, List<Map<String, dynamic>>> value) => safety.safetyIncidents = value;
  int get createSafetyIncidentStatus => safety.createSafetyIncidentStatus;
  set createSafetyIncidentStatus(int value) => safety.createSafetyIncidentStatus = value;
  String get createSafetyIncidentMessage => safety.createSafetyIncidentMessage;
  set createSafetyIncidentMessage(String value) => safety.createSafetyIncidentMessage = value;
  List<Map<String, dynamic>> get injuryTypes => safety.injuryTypes;
  set injuryTypes(List<Map<String, dynamic>> value) => safety.injuryTypes = value;
  int get injuryTypesStatus => safety.injuryTypesStatus;
  set injuryTypesStatus(int value) => safety.injuryTypesStatus = value;
  List<Map<String, String>> get injuryTypeReads => safety.injuryTypeReads;
  List<Map<String, dynamic>> get injuryTypePosts => safety.injuryTypePosts;
  List<(String, Map<String, dynamic>)> get injuryTypePatches => safety.injuryTypePatches;
  List<Map<String, String>> get bodyPartReads => safety.bodyPartReads;
  List<Map<String, dynamic>> get bodyPartPosts => safety.bodyPartPosts;
  List<(String, Map<String, dynamic>)> get bodyPartPatches => safety.bodyPartPatches;
  List<Map<String, String>> get safetyIncidentListRequests => safety.safetyIncidentListRequests;
  List<Map<String, dynamic>> get safetyIncidentPosts => safety.safetyIncidentPosts;
  int get floorSafetyIncidentStatus => safety.floorSafetyIncidentStatus;
  set floorSafetyIncidentStatus(int value) => safety.floorSafetyIncidentStatus = value;
  List<Map<String, dynamic>> get floorSafetyIncidentPosts => safety.floorSafetyIncidentPosts;
  List<(String, Map<String, dynamic>)> get safetyIncidentStatusPosts => safety.safetyIncidentStatusPosts;
  List<(String, Map<String, dynamic>)> get safetyIncidentSeverityPosts => safety.safetyIncidentSeverityPosts;
  List<(String, Map<String, dynamic>)> get safetyIncidentDaysPosts => safety.safetyIncidentDaysPosts;
  List<(String, Map<String, dynamic>)> get safetyIncidentClosePosts => safety.safetyIncidentClosePosts;
  List<(String, Map<String, dynamic>)> get safetyIncidentClassifyPosts => safety.safetyIncidentClassifyPosts;
  int get recordSafetyIncidentActStatus => safety.recordSafetyIncidentActStatus;
  set recordSafetyIncidentActStatus(int value) => safety.recordSafetyIncidentActStatus = value;
  String get recordSafetyIncidentActMessage => safety.recordSafetyIncidentActMessage;
  set recordSafetyIncidentActMessage(String value) => safety.recordSafetyIncidentActMessage = value;
  int get createSafetyObservationStatus => safety.createSafetyObservationStatus;
  set createSafetyObservationStatus(int value) => safety.createSafetyObservationStatus = value;
  String get createSafetyObservationMessage => safety.createSafetyObservationMessage;
  set createSafetyObservationMessage(String value) => safety.createSafetyObservationMessage = value;
  List<Map<String, String>> get safetyObservationListRequests => safety.safetyObservationListRequests;
  List<Map<String, dynamic>> get safetyObservationPosts => safety.safetyObservationPosts;
  int get floorSafetyObservationStatus => safety.floorSafetyObservationStatus;
  set floorSafetyObservationStatus(int value) => safety.floorSafetyObservationStatus = value;
  List<Map<String, dynamic>> get floorSafetyObservationPosts => safety.floorSafetyObservationPosts;
}

/// One Injury type as `GET /api/safety/injury-types` sends it (issue #224) —
/// mirrors `toInjuryType` (injury-types.js) key for key. Shared by every Site
/// (ADR-0005), so it carries no Site and no Org Unit.
Map<String, dynamic> injuryTypeJson(
  String id,
  String code,
  String name, {
  bool isActive = true,
}) =>
    {
      'id': id,
      'code': code,
      'name': name,
      'isActive': isActive,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };

/// One Body part as `GET /api/safety/body-parts` sends it (issue #224) —
/// mirrors `toBodyPart` (body-parts.js) key for key, `region` included: it is
/// what the catalogue groups by and what a row shows.
Map<String, dynamic> bodyPartJson(
  String id,
  String code,
  String name, {
  String region = 'upper_limb',
  bool isActive = true,
}) =>
    {
      'id': id,
      'code': code,
      'name': name,
      'region': region,
      'isActive': isActive,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };

/// One Safety incident as `GET /api/safety/incidents/:id` and the register
/// send it (issue #226) — mirrors `toSafetyIncident` (safety-incidents.js)
/// key for key.
Map<String, dynamic> safetyIncidentJson(
  String id,
  String incidentNo, {
  String status = 'open',
  String incidentType = 'injury',
  String severityLevel = 'first_aid',
  bool? isRecordable,
  String? occurredAt,
  String? reportedAt,
  String? description,
  String? immediateAction,
  int lostTimeDays = 0,
  int restrictedDays = 0,
  String? recordedByAccountId = '1',
  String? recordedByAccountName = 'Ann Operator',
  String? reportedBy,
  String? reportedByName,
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String siteId = '1',
  String siteCode = 'HCM',
  String siteName = 'Ho Chi Minh',
  String? assetId,
  String? assetCode,
  String? assetName,
  String? employeeId,
  String? employeeName,
  String? injuryTypeId,
  String? injuryTypeCode,
  String? injuryTypeName,
  String? bodyPartId,
  String? bodyPartCode,
  String? bodyPartName,
  String? bodyPartRegion,
  // Issue #224, ADR-0037: the nine keys the API **deletes** for a caller who
  // may not read the injury classification — a holder of no Safety authority
  // at the Org Unit who is also not the injured person, an administrator
  // included. Deleted, not nulled, so a fixture that models the restriction
  // has to remove them rather than set them to null; a null would be the
  // "hint" the ADR refuses, and a test written against one would pass on a
  // server that leaked exactly that hint.
  bool injuryDetailsRestricted = false,
  String? shiftInstanceId,
  String? productionDate,
  String? shiftCode,
  String? shiftName,
  String? investigationDueAt,
  String? closedAt,
  List<Map<String, dynamic>>? events,
  // The Concern raised from this incident, if one has been (issue #229) —
  // empty for an incident nothing is being done about, which is a real state
  // rather than a missing field, the same rule `nonconformanceJson`'s own
  // `concerns` follows.
  List<Map<String, dynamic>>? concerns,
}) =>
    {
      'id': id,
      'incidentNo': incidentNo,
      'status': status,
      'incidentType': incidentType,
      'severityLevel': severityLevel,
      'isRecordable': isRecordable ??
          const ['medical_treatment', 'restricted_work', 'lost_time', 'fatality']
              .contains(severityLevel),
      'occurredAt': occurredAt ?? DateTime.now().toUtc().toIso8601String(),
      'reportedAt': reportedAt ?? DateTime.now().toUtc().toIso8601String(),
      'description': description,
      'immediateAction': immediateAction,
      'lostTimeDays': lostTimeDays,
      'restrictedDays': restrictedDays,
      'recordedByAccountId': recordedByAccountId,
      'recordedByAccountName': recordedByAccountName,
      'reportedBy': reportedBy,
      'reportedByName': reportedByName,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'siteId': siteId,
      'siteCode': siteCode,
      'siteName': siteName,
      'assetId': assetId,
      'assetCode': assetCode,
      'assetName': assetName,
      if (!injuryDetailsRestricted) ...{
        'employeeId': employeeId,
        'employeeName': employeeName,
        'injuryTypeId': injuryTypeId,
        'injuryTypeCode': injuryTypeCode,
        'injuryTypeName': injuryTypeName,
        'bodyPartId': bodyPartId,
        'bodyPartCode': bodyPartCode,
        'bodyPartName': bodyPartName,
        'bodyPartRegion': bodyPartRegion,
      },
      'shiftInstanceId': shiftInstanceId,
      'productionDate': productionDate,
      'shiftCode': shiftCode,
      'shiftName': shiftName,
      // Issue #228's own five fields: the deadline, the event history, and
      // when it closed.
      'investigationDueAt': investigationDueAt,
      'closedAt': closedAt,
      'events': events ?? const <Map<String, dynamic>>[],
      'concerns': concerns ?? const <Map<String, dynamic>>[],
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };

/// One Safety observation as `GET /api/safety/observations/:id` and the
/// register send it (issue #230) — mirrors `toSafetyObservation`
/// (safety-observations.js) key for key. Unlike a Safety incident this record
/// carries no status, no event history and no restricted fields: an
/// observation is a fact (#223 decision 9), so this fixture has none of
/// `safetyIncidentJson`'s `injuryDetailsRestricted`/`events`/`concerns` shape.
Map<String, dynamic> safetyObservationJson(
  String id, {
  String observationType = 'unsafe_act',
  String category = 'ppe',
  String severityPotential = 'medium',
  String? description,
  String? actionTaken,
  bool isStopWork = false,
  String? recordedByAccountId = '1',
  String? recordedByAccountName = 'Ann Operator',
  String? observerEmployeeId,
  String? observerEmployeeName,
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String siteId = '1',
  String siteCode = 'HCM',
  String siteName = 'Ho Chi Minh',
  String? observedAt,
  String? shiftInstanceId,
  String? productionDate,
  String? shiftCode,
  String? shiftName,
  List<Map<String, dynamic>> actions = const [],
}) =>
    {
      'id': id,
      'observedAt': observedAt ?? DateTime.now().toUtc().toIso8601String(),
      'observationType': observationType,
      'category': category,
      'severityPotential': severityPotential,
      'description': description,
      'actionTaken': actionTaken,
      'isStopWork': isStopWork,
      'recordedByAccountId': recordedByAccountId,
      'recordedByAccountName': recordedByAccountName,
      'observerEmployeeId': observerEmployeeId,
      'observerEmployeeName': observerEmployeeName,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'siteId': siteId,
      'siteCode': siteCode,
      'siteName': siteName,
      'shiftInstanceId': shiftInstanceId,
      'productionDate': productionDate,
      'shiftCode': shiftCode,
      'shiftName': shiftName,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
      // The Actions raised from this observation, with their own status
      // (issue #231) — empty on a fixture that names none, the real state
      // for a walk's unanswered items.
      'actions': actions,
    };

/// One row of a Safety incident's event history (issue #228) as `GET
/// /api/safety/incidents/:id` sends it — mirrors `toSafetyIncidentEvent`
/// (safety-incidents.js) key for key.
Map<String, dynamic> safetyIncidentEventJson(
  String id, {
  required String kind,
  required String previousValue,
  required String newValue,
  String? note,
  String? changedByAccountId = '1',
  String? changedByAccountName = 'Ann Operator',
  String? changedByEmployeeId,
  String? changedByEmployeeName,
  String? changedAt,
}) =>
    {
      'id': id,
      'kind': kind,
      'previousValue': previousValue,
      'newValue': newValue,
      'note': note,
      'changedByAccountId': changedByAccountId,
      'changedByAccountName': changedByAccountName,
      'changedByEmployeeId': changedByEmployeeId,
      'changedByEmployeeName': changedByEmployeeName,
      'changedAt': changedAt ?? DateTime.now().toUtc().toIso8601String(),
    };

/// One Concern among a Safety incident's own `concerns` array (issue #229) —
/// mirrors `toConcern` (safety-incidents.js) key for key, the same way
/// [concernJson] mirrors Quality's. No `isSource`/`linkedAt`: a Safety
/// incident's Concern is a single source column, not a gathered link, so
/// there is nothing for either field to distinguish.
Map<String, dynamic> safetyIncidentConcernJson(Map<String, dynamic> action) => {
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
    };

/// One Action among a Safety observation's own `actions` array (issue #231)
/// — mirrors `toObservationAction` (safety-observations.js) key for key, the
/// same way [safetyIncidentConcernJson] mirrors the incident's own. No
/// `isSource`/`linkedAt`: an observation's Action is a single source column,
/// not a gathered link, the same shape a Safety incident's Concern has.
Map<String, dynamic> safetyObservationActionJson(Map<String, dynamic> action) => {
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
    };

/// The Safety incident behind a Concern (issue #229), as an Action's own
/// nested `safetyIncident` field names it — mirrors the backend's own
/// `safetyIncident` object key for key: the number and the severity only,
/// never the injury details.
Map<String, dynamic> linkedSafetyIncidentJson(
  String id,
  String incidentNo, {
  String severityLevel = 'first_aid',
}) =>
    {
      'id': id,
      'incidentNo': incidentNo,
      'severityLevel': severityLevel,
    };

/// The Safety observation behind an Action (issue #231), as an Action's own
/// nested `safetyObservation` field names it — mirrors the backend's own
/// `safetyObservation` object key for key: the type, category and severity
/// potential only, the same shape [linkedSafetyIncidentJson] gives its own
/// incident.
Map<String, dynamic> linkedSafetyObservationJson(
  String id, {
  String observationType = 'unsafe_condition',
  String category = 'housekeeping',
  String severityPotential = 'high',
}) =>
    {
      'id': id,
      'observationType': observationType,
      'category': category,
      'severityPotential': severityPotential,
    };
