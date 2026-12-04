/// Shared test harness for the client's widget tests.
///
/// The fake wire and the `pumpApp`/`meClient` pump helpers are used by every
/// Screen's tests, so they live here — somewhere neutral — rather than inside
/// whichever Screen's test file happened to need them first (issue #60, done
/// ahead of the Maintenance Module's own tests in #55).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show FontLoader;
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:lean_platform/actions/actions_api.dart';
import 'package:lean_platform/maintenance/maintenance_api.dart';
import 'package:lean_platform/people_api.dart';
import 'package:lean_platform/platform/auth_gateway.dart';
import 'package:lean_platform/platform/destinations.dart';
import 'package:lean_platform/platform/document_chrome.dart';
import 'package:lean_platform/platform/floor_device_gateway.dart';
import 'package:lean_platform/platform/platform_app.dart';
import 'package:lean_platform/quality/quality_api.dart';
import 'package:lean_platform/quality/quality_photo.dart';
import 'package:lean_platform/quality/quality_photo_picker.dart';
import 'package:lean_platform/kpi/kpi_api.dart';
import 'package:lean_platform/production/production_api.dart';
import 'package:lean_platform/safety/safety_api.dart';
import 'package:lean_platform/widgets/signature_file_picker.dart';

/// Loads the Platform's own bundled Roboto (`assets/fonts/README.md`,
/// committed there for Flutter Web's CanvasKit renderer, not for this) into
/// the test binary, under the exact family name `theme.dart`'s own
/// `buildAppTheme` sets (`fontFamily: 'Roboto'`) — without this,
/// `flutter_test`'s default font substitution paints every glyph as a solid
/// box, which is fine for a text-content assertion (`find.text` reads the
/// widget tree, not pixels) but useless for a golden: a box cannot show a
/// font-weight, line-height or text-colour regression, and #99's own user
/// stories 18–20 are specifically about those (issue #105).
///
/// A golden test calls this once, from its own `setUpAll`, before the first
/// `pumpWidget` — see `shell_test.dart`'s `goldens (#105)` group and
/// `work_orders_golden_test.dart`. Every other test in this suite is
/// unaffected: nothing here asserts on a font, so the placeholder boxes
/// `flutter_test` paints by default are exactly as good for them.
///
/// Idempotent within one loaded isolate — `flutter test` runs each test
/// *file* as its own process, so this guard only matters if a single file
/// ever called it from more than one `setUpAll`.
bool _fontsLoaded = false;

Future<void> loadAppFonts() async {
  if (_fontsLoaded) return;
  final loader = FontLoader('Roboto');
  for (final path in [
    'assets/fonts/Roboto-Regular.ttf',
    'assets/fonts/Roboto-Medium.ttf',
    'assets/fonts/Roboto-Bold.ttf',
  ]) {
    final bytes = File(path).readAsBytesSync();
    loader.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await loader.load();
  _fontsLoaded = true;
}

bool _iconFontLoaded = false;

/// Loads Material's real icon font, so a golden draws an icon's shape rather
/// than `flutter_test`'s placeholder box. Opt-in, from a golden's own
/// `setUpAll` — deliberately not part of [loadAppFonts] (`GOLDENS.md`, "Icons
/// are a known, deliberate gap").
///
/// The font is read from the running Flutter SDK: `$FLUTTER_ROOT`, else the
/// nearest ancestor of the Dart executable that holds the file. Throws if it
/// is not found, rather than silently recording boxes.
Future<void> loadMaterialIconsFont() async {
  if (_iconFontLoaded) return;
  const relative = 'bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
  final tried = <String>[];
  File? found;
  final fromEnv = Platform.environment['FLUTTER_ROOT'];
  if (fromEnv != null && fromEnv.isNotEmpty) {
    final candidate = File('$fromEnv/$relative');
    tried.add(candidate.path);
    if (candidate.existsSync()) found = candidate;
  }
  if (found == null) {
    var dir = File(Platform.resolvedExecutable).parent;
    while (true) {
      final candidate = File('${dir.path}/$relative');
      tried.add(candidate.path);
      if (candidate.existsSync()) {
        found = candidate;
        break;
      }
      final parent = dir.parent;
      if (parent.path == dir.path) break;
      dir = parent;
    }
  }
  if (found == null) {
    throw StateError('MaterialIcons-Regular.otf not found; tried: ${tried.join(', ')}');
  }
  final loader = FontLoader('MaterialIcons');
  loader.addFont(Future.value(ByteData.sublistView(found.readAsBytesSync())));
  await loader.load();
  _iconFontLoaded = true;
}

/// A real, decodable 1×1 PNG — the bytes every picture address in [FakeWire]
/// answers with (issue #419).
///
/// A fixture rather than a placeholder string because `Image.memory` decodes
/// its argument: garbage bytes throw inside the widget, which a widget test
/// sees as a rendering exception rather than as the picture it asked for. 67
/// bytes is the whole of a transparent single pixel.
final Uint8List onePixelPng = Uint8List.fromList(const <int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, //
  0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4,
  0x89, 0x00, 0x00, 0x00, 0x0a, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9c, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0d, 0x0a, 0x2d, 0xb4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44, 0xae,
  0x42, 0x60, 0x82,
]);

// `selfId` is '1' by default, and the fixtures that have to avoid it live in
// the calling test files rather than here: they use ids '7'/'8'/'9'/'10'+, so
// '1' never accidentally collides with a row and turns it into a false "self"
// match (issue #53). A new test building an `accountJson('1', …)` fixture is
// therefore declaring that row to be the caller's own Account, which loses it
// both row actions — deliberately so in `accounts_test.dart`, and a surprise
// anywhere else.
// `orgUnitScope` is what a Screen reads to decide whether to offer a write at
// all (issue #43, first consumed by the Asset register in #56). Left unset it
// mirrors the server's own invariant: an administrator reaches everywhere and
// holds no Grant rows; anyone else holds whatever rows the test gives them.
Map<String, dynamic> _meBody(
  String role,
  String selfId,
  String? selfEmployeeId,
  Map<String, dynamic>? orgUnitScope, {
  List<String> permissions = const <String>[],
  List<String> roleCodes = const <String>[],
}) =>
    {
      'status': 'active',
      'account': {
        'id': selfId,
        'email': 'admin@b.c',
        'displayName': 'A B',
        'role': role,
        'employeeId': selfEmployeeId,
      },
      'orgUnitScope':
          orgUnitScope ?? {'everywhere': role == Roles.admin, 'grants': const <dynamic>[]},
      // The caller's effective permission codes (issue #492, ADR-0061). Empty
      // by default, which is what makes every test written before roles were
      // editable keep the role-set fallback `destinationsFor` still honours:
      // a test that asserts on the sidebar says what it means either way.
      'permissions': permissions,
      'roles': roleCodes,
    };

/// One Grant as `/me` reports it — `canWrite` is what decides whether a Screen
/// offers a write affordance. `orgUnitIds` is the Grant's whole reach, the
/// granted unit plus every descendant (issue #110); left unset, the wire keeps
/// the older "reaches only its own Org Unit" shape. `qualityAuthority` is the
/// flag independent of `canWrite` (issue #204, ADR-0035), and `safetyAuthority`
/// is the same shape again (issue #225) — both default false exactly as the
/// server's own columns do.
Map<String, dynamic> scopeGrantJson(
  String orgUnitId, {
  String siteId = '1',
  bool canWrite = false,
  bool qualityAuthority = false,
  bool safetyAuthority = false,
  List<String>? orgUnitIds,
}) =>
    {
      'orgUnitId': orgUnitId,
      'siteId': siteId,
      'canWrite': canWrite,
      'qualityAuthority': qualityAuthority,
      'safetyAuthority': safetyAuthority,
      'orgUnitIds': ?orgUnitIds,
    };

/// One Asset as `GET /api/maintenance/sites/:siteId/assets` sends it.
Map<String, dynamic> assetJson(
  String id,
  String code,
  String name, {
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String siteId = '1',
  String assetType = 'machine',
  String criticality = 'medium',
  bool isActive = true,
  String? parentId,
}) =>
    {
      'id': id,
      'code': code,
      'name': name,
      'assetType': assetType,
      'criticality': criticality,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'orgUnitCode': orgUnitName.toUpperCase().replaceAll(' ', '-'),
      'siteId': siteId,
      'isActive': isActive,
      'parentId': parentId,
      'assetLevel': 'machine',
    };

/// One Work order as `GET /api/maintenance/sites/:siteId/work-orders` sends
/// it (issue #57) — always an open one, since the server itself excludes
/// completed/closed/cancelled from that read.
///
/// Mirrors `toWorkOrder` (backend/src/modules/maintenance/work-orders.js) key
/// for key, in its own field order: a flat row, no nested `asset`/`orgUnit`
/// map and no `assignee` string. A change to one of these should prompt a
/// look at the other.
Map<String, dynamic> workOrderJson(
  String id,
  String workOrderNo,
  String summary, {
  String assetId = '7',
  String assetCode = 'PRESS-1',
  String assetName = 'Press 1',
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String siteId = '1',
  String? description,
  String workType = 'corrective',
  int priority = 3,
  // 'approved' is the first status this slice's own state machine offers
  // (issue #63) — 'open' was never a real status, a leftover the four-state
  // UI made untenable.
  String status = 'approved',
  String? assignedTo,
  String? assigneeName,
  DateTime? createdAt,
  DateTime? updatedAt,
}) =>
    {
      'id': id,
      'workOrderNo': workOrderNo,
      'assetId': assetId,
      'assetCode': assetCode,
      'assetName': assetName,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'siteId': siteId,
      'summary': summary,
      'description': description,
      'workType': workType,
      'priority': priority,
      'status': status,
      'assignedTo': assignedTo,
      'assigneeName': assigneeName,
      'createdAt': (createdAt ?? DateTime.now()).toUtc().toIso8601String(),
      'updatedAt': (updatedAt ?? DateTime.now()).toUtc().toIso8601String(),
    };

/// One activity's booked hours as `workOrderCost.labourByActivity` sends it —
/// mirrors `work-order-cost.js`'s own row shape.
Map<String, dynamic> labourActivityJson(String activity, num hours, {num overtimeHours = 0}) =>
    {'activity': activity, 'hours': hours, 'overtimeHours': overtimeHours};

/// One fitted part as `workOrderCost.parts` sends it — mirrors
/// `toBookedPart` (work-order-cost.js) key for key.
Map<String, dynamic> workOrderPartJson(
  String id, {
  String? partNo,
  String description = 'Bought for this job',
  num quantity = 1,
  String uomCode = 'EA',
  num? unitCost,
  String currency = 'USD',
  num? totalCost,
  String sourced = 'purchased',
}) =>
    {
      'id': id,
      'workOrderId': '101',
      'partNo': partNo,
      'description': description,
      'quantity': quantity,
      'uomCode': uomCode,
      'unitCost': unitCost,
      'currency': currency,
      'totalCost': totalCost,
      'sourced': sourced,
      'fittedAt': null,
    };

/// What a Work order has cost so far (issue #75), as the `cost` object on the
/// detail read sends it — mirrors `workOrderCost` (work-order-cost.js). Labour
/// hours and the parts cost are two separate facts; no combined total exists.
Map<String, dynamic> workOrderCostJson({
  num labourHours = 0,
  num overtimeHours = 0,
  List<Map<String, dynamic>>? labourByActivity,
  List<Map<String, dynamic>>? parts,
  num? partsCost,
}) =>
    {
      'labourHours': labourHours,
      'overtimeHours': overtimeHours,
      'labourByActivity': labourByActivity ?? const [],
      'parts': parts ?? const [],
      'partsCost': partsCost,
    };

/// The Work order an accepted Request produced, as the nested `workOrder` map
/// on a Request row sends it (issue #72, ADR-0014) — `{id, workOrderNo,
/// status}`, nothing more.
Map<String, dynamic> requestWorkOrderJson(
  String id,
  String workOrderNo, {
  String status = 'approved',
}) =>
    {'id': id, 'workOrderNo': workOrderNo, 'status': status};

/// One Request as `GET /api/maintenance/sites/:siteId/requests` (the triage
/// queue), `.../requests/mine`, and the raise/accept/decline/duplicate routes
/// send it (issue #72).
///
/// Mirrors `toRequest` (backend/src/modules/maintenance/requests.js) key for
/// key, in its own field order: a flat row plus a nested `workOrder` map or
/// null. `workOrder` is non-null only for an accepted Request.
Map<String, dynamic> requestJson(
  String id,
  String requestNo,
  String summary, {
  String assetId = '7',
  String assetCode = 'PRESS-1',
  String assetName = 'Press 1',
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String? description,
  String urgency = 'normal',
  bool productionStopped = false,
  String? reportedBy = '20',
  String? reporterName = 'Jane Doe',
  DateTime? reportedAt,
  String status = 'new',
  DateTime? triagedAt,
  String? rejectionReason,
  String? duplicateOfId,
  Map<String, dynamic>? workOrder,
}) =>
    {
      'id': id,
      'requestNo': requestNo,
      'assetId': assetId,
      'assetCode': assetCode,
      'assetName': assetName,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'summary': summary,
      'description': description,
      'urgency': urgency,
      'productionStopped': productionStopped,
      'reportedBy': reportedBy,
      'reporterName': reporterName,
      'reportedAt': (reportedAt ?? DateTime.now()).toUtc().toIso8601String(),
      'status': status,
      'triagedAt': triagedAt?.toUtc().toIso8601String(),
      'rejectionReason': rejectionReason,
      'duplicateOfId': duplicateOfId,
      'workOrder': workOrder,
    };

/// One Downtime event as `GET /api/maintenance/sites/:siteId/downtime`, the
/// Breakdown report and the two row actions send it (issue #73).
///
/// Mirrors `toDowntimeEvent` (backend/src/modules/maintenance/downtime.js) key
/// for key, in its own field order: a flat row, no nested `asset`/`orgUnit`
/// map. `status` is the generated column — `open` while `endedAt` is null,
/// `unclassified` once closed with no reason, `closed` otherwise.
Map<String, dynamic> downtimeJson(
  String id, {
  String assetId = '7',
  String assetCode = 'PRESS-1',
  String assetName = 'Press 1',
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  DateTime? startedAt,
  DateTime? endedAt,
  num? durationMinutes,
  String status = 'open',
  String? downtimeReasonId,
  String? downtimeReasonName,
  String? description,
  String? reportedBy = '20',
  String? reporterName = 'Jane Doe',
  DateTime? classifiedAt,
  String source = 'manual',
}) =>
    {
      'id': id,
      'assetId': assetId,
      'assetCode': assetCode,
      'assetName': assetName,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'startedAt': (startedAt ?? DateTime.now()).toUtc().toIso8601String(),
      'endedAt': endedAt?.toUtc().toIso8601String(),
      'durationMinutes': durationMinutes,
      'status': status,
      'downtimeReasonId': downtimeReasonId,
      'downtimeReasonName': downtimeReasonName,
      'description': description,
      'reportedBy': reportedBy,
      'reporterName': reporterName,
      'classifiedAt': classifiedAt?.toUtc().toIso8601String(),
      'source': source,
    };

/// One Downtime reason as `GET /api/maintenance/downtime-reasons` sends it
/// (issue #73) — the classify picker's own catalogue.
Map<String, dynamic> downtimeReasonJson(
  String id,
  String code,
  String name, {
  String lossCategory = 'unplanned',
  bool isPlanned = false,
  bool requiresComment = false,
}) =>
    {
      'id': id,
      'code': code,
      'name': name,
      'lossCategory': lossCategory,
      'isPlanned': isPlanned,
      'requiresComment': requiresComment,
    };

/// One Job plan task as `GET /api/maintenance/job-plans` sends it (issue #74)
/// — mirrors `toJobPlanTask` (job-plans.js) key for key, with the required
/// Skill's name already resolved by the server's own join.
Map<String, dynamic> jobPlanTaskJson(
  String id,
  int stepNo,
  String instruction, {
  String? skillId,
  String? skillName,
  num? estimatedHours,
}) =>
    {
      'id': id,
      'stepNo': stepNo,
      'instruction': instruction,
      'skillId': skillId,
      'skillName': skillName,
      'estimatedHours': estimatedHours,
    };

/// One Job plan as `GET /api/maintenance/job-plans` sends it (issue #74) —
/// mirrors `toJobPlan` (job-plans.js) key for key: a flat row plus an ordered
/// `tasks` list.
Map<String, dynamic> jobPlanJson(
  String id,
  String code,
  String name, {
  String? description,
  String workType = 'preventive',
  num? estimatedHours,
  bool requiresShutdown = false,
  String? safetyNote,
  bool isActive = true,
  List<Map<String, dynamic>> tasks = const [],
}) =>
    {
      'id': id,
      'code': code,
      'name': name,
      'description': description,
      'workType': workType,
      'estimatedHours': estimatedHours,
      'requiresShutdown': requiresShutdown,
      'safetyNote': safetyNote,
      'isActive': isActive,
      'tasks': tasks,
    };

/// One PM schedule as `GET /api/maintenance/sites/:siteId/pm-schedules` sends
/// it (issue #74) — mirrors `toPmSchedule` (pm-schedules.js) key for key: a
/// flat row, no nested `asset`/`orgUnit`/`jobPlan` maps.
Map<String, dynamic> pmScheduleJson(
  String id,
  String code,
  String name, {
  String assetId = '7',
  String assetCode = 'PRESS-1',
  String assetName = 'Press 1',
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String jobPlanId = '5',
  String jobPlanName = 'Annual service',
  int? intervalDays = 30,
  String? assetMeterId,
  String? meterCode,
  String? meterName,
  String? meterType,
  num? intervalMeter,
  num? lastCompletedMeter,
  num? nextDueMeter,
  num? currentMeter,
  bool meterDue = false,
  String anchor = 'completed',
  int leadTimeDays = 7,
  int priority = 3,
  String? lastCompletedOn,
  String? nextDueOn,
  bool isActive = true,
  int? daysUntilDue,
}) =>
    {
      'id': id,
      'code': code,
      'name': name,
      'assetId': assetId,
      'assetCode': assetCode,
      'assetName': assetName,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'jobPlanId': jobPlanId,
      'jobPlanName': jobPlanName,
      'intervalDays': intervalDays,
      'assetMeterId': assetMeterId,
      'meterCode': meterCode,
      'meterName': meterName,
      'meterType': meterType,
      'intervalMeter': intervalMeter,
      'lastCompletedMeter': lastCompletedMeter,
      'nextDueMeter': nextDueMeter,
      'currentMeter': currentMeter,
      'meterDue': meterDue,
      'anchor': anchor,
      'leadTimeDays': leadTimeDays,
      'priority': priority,
      'lastCompletedOn': lastCompletedOn,
      'nextDueOn': nextDueOn,
      'isActive': isActive,
      'daysUntilDue': daysUntilDue,
    };

/// One meter as `GET /api/maintenance/sites/:siteId/meters` sends it (issue
/// #79) — mirrors `toMeter` (meters.js) key for key.
Map<String, dynamic> meterJson(
  String id,
  String code,
  String name, {
  String assetId = '7',
  String assetCode = 'PRESS-1',
  String assetName = 'Press 1',
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String siteId = '1',
  String uomCode = 'H',
  String uomName = 'Hour',
  String meterType = 'cumulative',
  num rolloverOffset = 0,
  bool isActive = true,
  num? latestReading,
  String? latestReadAt,
  num accumulatedUse = 0,
}) =>
    {
      'id': id,
      'assetId': assetId,
      'assetCode': assetCode,
      'assetName': assetName,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'siteId': siteId,
      'code': code,
      'name': name,
      'uomCode': uomCode,
      'uomName': uomName,
      'meterType': meterType,
      'rolloverOffset': rolloverOffset,
      'isActive': isActive,
      'latestReading': latestReading,
      'latestReadAt': latestReadAt,
      'accumulatedUse': accumulatedUse,
    };

/// One unit of measure as `GET /api/maintenance/units-of-measure` sends it
/// (issue #79, reused by #80) — the baseline catalogue the meter form, the
/// Part form and the Quality Module's Product form (#203) all choose from.
Map<String, dynamic> unitOfMeasureJson(String code, String name, {String dimension = 'time'}) => {
      'code': code,
      'name': name,
      'dimension': dimension,
    };

/// One Product as `GET /api/quality/products` sends it (issue #203) — mirrors
/// `toProduct` (products.js) key for key, `uomName` included: the API joins the
/// unit's own name onto the row, so a fixture that omitted it would let a test
/// assert a catalogue the server cannot answer.
Map<String, dynamic> productJson(
  String id,
  String code,
  String name, {
  String uomCode = 'EA',
  String uomName = 'Each',
  bool isActive = true,
}) =>
    {
      'id': id,
      'code': code,
      'name': name,
      'uomCode': uomCode,
      'uomName': uomName,
      'isActive': isActive,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };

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

/// One Defect code as `GET /api/quality/defect-codes` sends it (issue #203) —
/// mirrors `toDefectCode` (defect-codes.js) key for key: the tree is flat, each
/// row naming its own parent rather than carrying children.
Map<String, dynamic> defectCodeJson(
  String id,
  String code,
  String name, {
  String? parentId,
  String category = 'product',
  String defaultSeverity = 'minor',
  bool isActive = true,
}) =>
    {
      'id': id,
      'parentId': parentId,
      'code': code,
      'name': name,
      'category': category,
      'defaultSeverity': defaultSeverity,
      'isActive': isActive,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };

/// One Customer as `GET /api/quality/customers` sends it (issue #214) — mirrors
/// `toCustomer` (customers.js) key for key.
Map<String, dynamic> customerJson(
  String id,
  String code,
  String name, {
  String? contactEmail,
  bool isActive = true,
}) =>
    {
      'id': id,
      'code': code,
      'name': name,
      'contactEmail': contactEmail,
      'isActive': isActive,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };

/// One Customer complaint as `GET /api/quality/complaints/:id` and the register
/// send it (issue #214) — mirrors `toComplaint` (customer-complaints.js) key for
/// key, the nested `nonconformance` summary included: the API answers every
/// complaint with the record that controls its product, so a fixture that
/// omitted it would let a test assert a shape the server cannot send.
Map<String, dynamic> customerComplaintJson(
  String id,
  String complaintNo, {
  String status = 'open',
  String customerId = '60',
  String customerCode = 'CUST-1',
  String customerName = 'Acme Bearings',
  String productId = '40',
  String productCode = 'PRD-1',
  String productName = 'Gearbox',
  String? defectCodeId = '41',
  String? defectCodeCode = 'DIM-OOT',
  String? defectCodeName = 'Out of tolerance',
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String siteId = '1',
  String siteCode = 'HCM',
  String siteName = 'Ho Chi Minh',
  String complaintType = 'quality',
  String severity = 'major',
  num? quantityAffected = 20,
  String? uomCode = 'EA',
  String? customerRef,
  String? lotRef,
  String description = 'Twenty of the last delivery will not seat on the shaft.',
  String? receivedAt,
  String? responseDueDate,
  String? responseDueAt,
  bool isOverdue = false,
  int? daysOverdue,
  String? firstResponseAt,
  bool isWarranty = false,
  String? closedAt,
  String? responseNote,
  Map<String, dynamic>? nonconformance,
}) =>
    {
      'id': id,
      'complaintNo': complaintNo,
      'status': status,
      'customerId': customerId,
      'customerCode': customerCode,
      'customerName': customerName,
      'productId': productId,
      'productCode': productCode,
      'productName': productName,
      'defectCodeId': defectCodeId,
      'defectCodeCode': defectCodeCode,
      'defectCodeName': defectCodeName,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'siteId': siteId,
      'siteCode': siteCode,
      'siteName': siteName,
      'complaintType': complaintType,
      'severity': severity,
      'quantityAffected': quantityAffected,
      'uomCode': uomCode,
      'customerRef': customerRef,
      'lotRef': lotRef,
      'description': description,
      'receivedAt': receivedAt ?? DateTime.now().toUtc().toIso8601String(),
      'responseDueDate': responseDueDate,
      'responseDueAt': responseDueAt,
      'isOverdue': isOverdue,
      'daysOverdue': daysOverdue,
      'firstResponseAt': firstResponseAt,
      'isWarranty': isWarranty,
      'claimCost': null,
      'currency': 'USD',
      'closedAt': closedAt,
      'responseNote': responseNote,
      'nonconformance': nonconformance,
    };

/// The Non-conformance a complaint names, as the nested summary on the
/// complaint's own read sends it (issue #214) — mirrors the projection
/// customer-complaints.js builds from the linked `quality_issues` row.
Map<String, dynamic> complaintNonconformanceJson(
  String id,
  String issueNo, {
  String status = 'open',
  String detectionPoint = 'customer',
  String severity = 'major',
  num? quantityAffected = 20,
  String? detectedOn,
}) =>
    {
      'id': id,
      'issueNo': issueNo,
      'status': status,
      'detectionPoint': detectionPoint,
      'severity': severity,
      'quantityAffected': quantityAffected,
      'detectedOn': detectedOn,
    };

/// One Supplier as `GET /api/quality/suppliers` sends it (issue #215) — mirrors
/// `toSupplier` (suppliers.js) key for key.
Map<String, dynamic> supplierJson(
  String id,
  String code,
  String name, {
  String? contactEmail,
  bool isActive = true,
}) =>
    {
      'id': id,
      'code': code,
      'name': name,
      'contactEmail': contactEmail,
      'isActive': isActive,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };

/// One supplier NCR as `GET /api/quality/supplier-ncrs/:id` and the register
/// send it (issue #215) — mirrors `toSupplierNcr` (supplier-ncrs.js) key for
/// key, the nested `nonconformance` summary included: the API answers every NCR
/// with the record that controls the received lot, so a fixture that omitted it
/// would let a test assert a shape the server cannot send.
Map<String, dynamic> supplierNcrJson(
  String id,
  String ncrNo, {
  String status = 'open',
  String supplierId = '50',
  String supplierCode = 'SUP-1',
  String supplierName = 'Northwind Fasteners',
  String? productId = '40',
  String? productCode = 'PRD-1',
  String? productName = 'Gearbox',
  String? defectCodeId = '41',
  String? defectCodeCode = 'DIM-OOT',
  String? defectCodeName = 'Out of tolerance',
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String siteId = '1',
  String siteCode = 'HCM',
  String siteName = 'Ho Chi Minh',
  String? incomingLotRef,
  String? purchaseRef,
  num quantityAffected = 250,
  String uomCode = 'EA',
  String disposition = 'return_to_supplier',
  String? detectedAt,
  String? responseDueDate,
  String? responseDueAt,
  bool isOverdue = false,
  int? daysOverdue,
  num? costRecovered,
  String currency = 'USD',
  String? description,
  String? closedAt,
  Map<String, dynamic>? nonconformance,
}) =>
    {
      'id': id,
      'ncrNo': ncrNo,
      'status': status,
      'supplierId': supplierId,
      'supplierCode': supplierCode,
      'supplierName': supplierName,
      'productId': productId,
      'productCode': productCode,
      'productName': productName,
      'defectCodeId': defectCodeId,
      'defectCodeCode': defectCodeCode,
      'defectCodeName': defectCodeName,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'siteId': siteId,
      'siteCode': siteCode,
      'siteName': siteName,
      'incomingLotRef': incomingLotRef,
      'purchaseRef': purchaseRef,
      'quantityAffected': quantityAffected,
      'uomCode': uomCode,
      'disposition': disposition,
      'detectedAt': detectedAt ?? DateTime.now().toUtc().toIso8601String(),
      'responseDueDate': responseDueDate,
      'responseDueAt': responseDueAt,
      'isOverdue': isOverdue,
      'daysOverdue': daysOverdue,
      'costRecovered': costRecovered,
      'currency': currency,
      'description': description,
      'closedAt': closedAt,
      'nonconformance': nonconformance,
    };

/// The Non-conformance a supplier NCR names, as the nested summary on the NCR's
/// own read sends it (issue #215) — mirrors the projection supplier-ncrs.js
/// builds from the linked `quality_issues` row.
Map<String, dynamic> supplierNcrNonconformanceJson(
  String id,
  String issueNo, {
  String status = 'open',
  String detectionPoint = 'incoming',
  String severity = 'major',
  num? quantityAffected = 250,
  String? detectedOn,
}) =>
    {
      'id': id,
      'issueNo': issueNo,
      'status': status,
      'detectionPoint': detectionPoint,
      'severity': severity,
      'quantityAffected': quantityAffected,
      'detectedOn': detectedOn,
    };

/// One Non-conformance as `GET /api/quality/nonconformances/:id` and the
/// register send it (issue #205) — mirrors `toNonconformance`
/// (nonconformances.js) key for key, `quantityChanges` included: the API
/// answers every non-conformance with its own history, so a fixture that
/// omitted it would let a test assert a shape the server cannot send.
Map<String, dynamic> nonconformanceJson(
  String id,
  String issueNo, {
  String status = 'open',
  String detectionPoint = 'in_process',
  String severity = 'minor',
  num quantityAffected = 1,
  num quantityDispositioned = 0,
  String uomCode = 'EA',
  String? lotRef,
  String? detectedAt,
  String? recordedByAccountId = '1',
  String? description,
  String? immediateContainment,
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String siteId = '1',
  String siteCode = 'HCM',
  String siteName = 'Ho Chi Minh',
  String productId = '40',
  String productCode = 'PRD-1',
  String productName = 'Gearbox',
  String defectCodeId = '41',
  String defectCodeCode = 'DIM-OOT',
  String defectCodeName = 'Out of tolerance',
  String defectCodeDefaultSeverity = 'minor',
  String? assetId,
  String? assetCode,
  String? assetName,
  String? shiftInstanceId,
  String? productionDate,
  String? shiftCode,
  String? shiftName,
  String? closedAt,
  List<Map<String, dynamic>>? quantityChanges,
  List<Map<String, dynamic>>? dispositions,
  List<Map<String, dynamic>>? corrections,
  List<Map<String, dynamic>>? concerns,
}) =>
    {
      'id': id,
      'issueNo': issueNo,
      'status': status,
      'detectionPoint': detectionPoint,
      'severity': severity,
      'quantityAffected': quantityAffected,
      'quantityDispositioned': quantityDispositioned,
      'uomCode': uomCode,
      'lotRef': lotRef,
      'detectedAt': detectedAt ?? DateTime.now().toUtc().toIso8601String(),
      'recordedByAccountId': recordedByAccountId,
      'description': description,
      'immediateContainment': immediateContainment,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'siteId': siteId,
      'siteCode': siteCode,
      'siteName': siteName,
      'productId': productId,
      'productCode': productCode,
      'productName': productName,
      'defectCodeId': defectCodeId,
      'defectCodeCode': defectCodeCode,
      'defectCodeName': defectCodeName,
      'defectCodeDefaultSeverity': defectCodeDefaultSeverity,
      'assetId': assetId,
      'assetCode': assetCode,
      'assetName': assetName,
      'shiftInstanceId': shiftInstanceId,
      'productionDate': productionDate,
      'shiftCode': shiftCode,
      'shiftName': shiftName,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
      'quantityChanges': quantityChanges ?? const <Map<String, dynamic>>[],
      'closedAt': closedAt,
      'dispositions': dispositions ?? const <Map<String, dynamic>>[],
      'corrections': corrections ?? const <Map<String, dynamic>>[],
      // The Concerns this record is evidence behind (issue #208), always
      // present — an empty list is "nothing is being done about the cause",
      // which is a state the Screen renders rather than a missing field.
      'concerns': concerns ?? const <Map<String, dynamic>>[],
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

/// One Non-conformance among a Concern's own `nonconformances` array (issue
/// #208) — mirrors `toLinkedNonconformance` (actions.js) key for key. Built
/// from a `nonconformanceJson` row so the two fixtures cannot drift apart about
/// what a Non-conformance is called.
///
/// The `dispositions` it carries (issue #212) are the row's own, passed through
/// unchanged: the server's read sends Quality's `toDisposition` shape there, so
/// a fixture built with `dispositionJson` rows is what the API would answer,
/// and the CAPA report's own section reads exactly those keys.
Map<String, dynamic> linkedNonconformanceJson(
  Map<String, dynamic> nonconformance, {
  bool isSource = false,
}) =>
    {
      'id': nonconformance['id'],
      'issueNo': nonconformance['issueNo'],
      'status': nonconformance['status'],
      'severity': nonconformance['severity'],
      'detectionPoint': nonconformance['detectionPoint'],
      'quantityAffected': nonconformance['quantityAffected'],
      'uomCode': nonconformance['uomCode'],
      'lotRef': nonconformance['lotRef'],
      'detectedAt': nonconformance['detectedAt'],
      'orgUnitId': nonconformance['orgUnitId'],
      'orgUnitName': nonconformance['orgUnitName'],
      'productId': nonconformance['productId'],
      'productCode': nonconformance['productCode'],
      'productName': nonconformance['productName'],
      'defectCodeId': nonconformance['defectCodeId'],
      'defectCodeCode': nonconformance['defectCodeCode'],
      'defectCodeName': nonconformance['defectCodeName'],
      'dispositions': nonconformance['dispositions'] ?? const <Map<String, dynamic>>[],
      'isSource': isSource,
      'linkedAt': '2026-09-15T03:00:00.000Z',
    };

/// One row of a Non-conformance's quantity history, as the API sends it —
/// mirrors `toQuantityChange` (nonconformances.js) key for key.
Map<String, dynamic> quantityChangeJson(
  String id,
  num previousQuantity,
  num newQuantity, {
  String? note,
  String? changedAt,
  String? changedByAccountId = '1',
  String? changedByAccountName = 'Ann Operator',
  String? changedByEmployeeId,
  String? changedByEmployeeName,
}) =>
    {
      'id': id,
      'previousQuantity': previousQuantity,
      'newQuantity': newQuantity,
      'changedAt': changedAt ?? DateTime.now().toUtc().toIso8601String(),
      'note': note,
      'changedByAccountId': changedByAccountId,
      'changedByAccountName': changedByAccountName,
      'changedByEmployeeId': changedByEmployeeId,
      'changedByEmployeeName': changedByEmployeeName,
    };

/// One Disposition as the API sends it (issue #206) — mirrors
/// `toDisposition` (nonconformances.js) key for key, so a fixture cannot let a
/// test assert a shape the server does not send.
Map<String, dynamic> dispositionJson(
  String id, {
  String dispositionType = 'scrap',
  bool? isConcession,
  num quantity = 1,
  String uomCode = 'EA',
  num reworkMinutes = 0,
  String? decidedAt,
  String? reference,
  String? note,
  String? decidedByAccountId = '1',
  String? decidedByAccountName = 'Ann Operator',
  String? decidedByEmployeeId,
  String? decidedByEmployeeName,
}) =>
    {
      'id': id,
      'dispositionType': dispositionType,
      'isConcession': isConcession ?? dispositionType == 'use_as_is',
      'quantity': quantity,
      'uomCode': uomCode,
      'reworkMinutes': reworkMinutes,
      'decidedAt': decidedAt ?? DateTime.now().toUtc().toIso8601String(),
      'reference': reference,
      'note': note,
      'decidedByAccountId': decidedByAccountId,
      'decidedByAccountName': decidedByAccountName,
      'decidedByEmployeeId': decidedByEmployeeId,
      'decidedByEmployeeName': decidedByEmployeeName,
    };

/// One correction as the API sends it (issue #206) — mirrors `toCorrection`
/// (nonconformances.js) key for key.
Map<String, dynamic> correctionJson(
  String id, {
  String kind = 'severity_lowered',
  String? previousSeverity = 'major',
  String? newSeverity = 'minor',
  String? previousStatus,
  String? newStatus,
  String note = 'Only the label was misprinted.',
  String? correctedAt,
  String? correctedByAccountId = '1',
  String? correctedByAccountName = 'Ann Operator',
}) =>
    {
      'id': id,
      'kind': kind,
      'previousSeverity': previousSeverity,
      'newSeverity': newSeverity,
      'previousStatus': previousStatus,
      'newStatus': newStatus,
      'note': note,
      'correctedAt': correctedAt ?? DateTime.now().toUtc().toIso8601String(),
      'correctedByAccountId': correctedByAccountId,
      'correctedByAccountName': correctedByAccountName,
    };

/// One Work order task as `GET /api/maintenance/work-orders/:id` sends it
/// (issue #74) — mirrors `toWorkOrderTask` (work-orders.js) key for key.
Map<String, dynamic> workOrderTaskJson(
  String id,
  int stepNo,
  String instruction, {
  String? skillId,
  String? skillName,
  String status = 'pending',
  String? note,
  num? reading,
  String? assetMeterId,
  String? meterCode,
  String? meterName,
}) =>
    {
      'id': id,
      'stepNo': stepNo,
      'instruction': instruction,
      'skillId': skillId,
      'skillName': skillName,
      'status': status,
      'note': note,
      'reading': reading,
      'assetMeterId': assetMeterId,
      'meterCode': meterCode,
      'meterName': meterName,
    };

/// One held skill as `GET /api/people/employees/assignee-candidates` sends
/// it, nested under a candidate — mirrors `directory.js`'s per-skill shape
/// plus `isLapsed` (issue #62).
Map<String, dynamic> heldSkillJson(
  String id,
  String skillId,
  String code,
  String name, {
  int proficiencyLevel = 3,
  String? expiresOn,
  bool isLapsed = false,
}) =>
    {
      'id': id,
      'proficiencyLevel': proficiencyLevel,
      'assessedOn': '2024-01-01',
      'expiresOn': expiresOn,
      'isLapsed': isLapsed,
      'skill': {'id': skillId, 'code': code, 'name': name},
    };

/// One candidate as `GET /api/people/employees/assignee-candidates` sends
/// it (issue #62) — every Active Employee, with the skills each currently
/// holds.
Map<String, dynamic> assigneeCandidateJson(
  String id,
  String displayName, {
  String employeeNo = 'E-1',
  List<Map<String, dynamic>> skills = const [],
}) =>
    {
      'id': id,
      'employeeNo': employeeNo,
      'displayName': displayName,
      'skills': skills,
    };

/// One row of `GET /api/people/employees` (issue #86) — mirrors
/// `toEmployeeListingRow` (directory.js) exactly: `toEmployee`'s own fields
/// plus the current Org Unit and current job role (issue #91), each `{id,
/// name}` or null when there is nothing to resolve. See `Employee`'s own
/// header (`lib/people/employee.dart`).
Map<String, dynamic> employeeJson(
  String id,
  String employeeNo,
  String displayName, {
  String employmentType = 'permanent',
  bool isActive = true,
  Map<String, dynamic>? orgUnit,
  Map<String, dynamic>? jobRole,
}) =>
    {
      'id': id,
      'employeeNo': employeeNo,
      'firstName': displayName.split(' ').first,
      'lastName': displayName.contains(' ') ? displayName.split(' ').last : '',
      'displayName': displayName,
      'hiredOn': '2020-01-01',
      'terminatedOn': isActive ? null : '2024-06-01',
      'employmentType': employmentType,
      'defaultOrgUnitId': null,
      'defaultCrewId': null,
      'costCenterId': null,
      'isActive': isActive,
      'workEmail': null,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
      'orgUnit': orgUnit,
      'jobRole': jobRole,
    };

/// One row of an Employee's Assignment history, as `getAssignmentHistory`
/// (directory.js) sends it, nested under `GET /api/people/employees/:id`'s
/// own `assignments`.
Map<String, dynamic> employeeAssignmentJson(
  String id, {
  required String orgUnitId,
  required String orgUnitName,
  String? jobRoleId,
  String? jobRoleName,
  required bool isCurrent,
  String effectiveFrom = '2024-01-01',
  String? effectiveTo,
}) =>
    {
      'id': id,
      'effectiveFrom': effectiveFrom,
      'effectiveTo': effectiveTo,
      'isCurrent': isCurrent,
      'crewId': null,
      'orgUnit': {
        'id': orgUnitId,
        'code': orgUnitName.toUpperCase().replaceAll(' ', '-'),
        'name': orgUnitName,
      },
      'jobRole': jobRoleId == null
          ? null
          : {'id': jobRoleId, 'code': jobRoleName!.toUpperCase().replaceAll(' ', '-'), 'name': jobRoleName},
    };

/// One skill on `GET /api/people/employees/:id`'s own `skills` — `isLapsed`
/// is sent explicitly now (issue #91): `getEmployeeDetail` (directory.js)
/// derives it server-side, the same way `listAssigneeCandidates` already
/// does, so a test scripts it directly rather than relying on the client to
/// infer it from `expiresOn` against the device clock.
Map<String, dynamic> employeeSkillJson(
  String id,
  String skillId,
  String code,
  String name, {
  int proficiencyLevel = 3,
  String? expiresOn,
  bool isLapsed = false,
}) =>
    {
      'id': id,
      'proficiencyLevel': proficiencyLevel,
      'assessedOn': '2024-01-01',
      'expiresOn': expiresOn,
      'isLapsed': isLapsed,
      'skill': {'id': skillId, 'code': code, 'name': name},
    };

/// The full body of `GET /api/people/employees/:id` and
/// `GET /api/people/employees/me` (issue #86) — the Employee's own fields
/// ([employeeJson]) plus `jobRole`, `assignments` and `skills`.
Map<String, dynamic> employeeDetailJson(
  String id,
  String employeeNo,
  String displayName, {
  String employmentType = 'permanent',
  bool isActive = true,
  Map<String, dynamic>? jobRole,
  List<Map<String, dynamic>> assignments = const [],
  List<Map<String, dynamic>> skills = const [],
}) =>
    {
      ...employeeJson(id, employeeNo, displayName, employmentType: employmentType, isActive: isActive),
      'jobRole': jobRole,
      'assignments': assignments,
      'skills': skills,
    };

/// One row of `GET /api/people/job-roles` (`job-roles.js`'s own `toJobRole`).
Map<String, dynamic> jobRoleJson(String id, String code, String name, {bool isActive = true}) => {
      'id': id,
      'code': code,
      'name': name,
      'isActive': isActive,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };

/// One row of `GET /api/people/permissions` (issue #492, ADR-0061) —
/// `permissions.js`'s own `{ code, module, label, description }`.
Map<String, dynamic> permissionJson(
  String code, {
  String module = 'Maintenance',
  String? label,
  String description = 'What this permission permits.',
}) =>
    {
      'code': code,
      'module': module,
      'label': label ?? code,
      'description': description,
    };

/// One row of `GET /api/people/roles` (`roles.js`'s own `toRole`, issue #492).
/// [isAutomatic] and [isAssigned] are the two facts only an Account's own view
/// carries; they are `false` here because a role list does not know an Account.
Map<String, dynamic> appRoleJson(
  String id,
  String code, {
  String? name,
  String description = '',
  bool isDefault = false,
  String? legacyRole,
  bool isActive = true,
  List<String> permissionCodes = const [],
  int holderCount = 0,
  bool isAutomatic = false,
  bool isAssigned = false,
  bool isAssignable = false,
}) =>
    {
      'id': id,
      'code': code,
      'name': name ?? code,
      'description': description,
      'isDefault': isDefault,
      'legacyRole': legacyRole,
      'isActive': isActive,
      'permissionCodes': permissionCodes,
      'holderCount': holderCount,
      'isAutomatic': isAutomatic,
      'isAssigned': isAssigned,
      'isAssignable': isAssignable,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };

/// One Account's roles as `GET /api/people/accounts/:id/roles` answers —
/// `roles.js`'s own `accountRoles` (issue #492).
Map<String, dynamic> accountRolesJson(
  String accountId, {
  String accountRole = 'operator',
  List<Map<String, dynamic>> roles = const [],
}) =>
    {
      'accountId': accountId,
      'accountRole': accountRole,
      'roles': roles,
    };

/// One row of `GET /api/people/cost-rates` (`cost-rates.js`'s own
/// `toCostRate`, issue #252). `effectiveTo` null is an open period — the rate
/// that is still current.
Map<String, dynamic> costRateJson(
  String id, {
  String scopeType = 'site',
  String scopeId = '1',
  String scopeName = 'Ho Chi Minh',
  String rateType = 'labor_per_hour',
  num amount = 22.5,
  String currency = 'USD',
  String effectiveFrom = '2026-01-01',
  String? effectiveTo,
  String? note,
}) =>
    {
      'id': id,
      'scopeType': scopeType,
      'scopeId': scopeId,
      'scopeName': scopeName,
      'rateType': rateType,
      'amount': amount,
      'currency': currency,
      'effectiveFrom': effectiveFrom,
      'effectiveTo': effectiveTo,
      'note': note,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };

/// One row of `GET /api/people/cost-rates/scopes` (issue #252) — something a
/// rate can be scoped to, carrying its own scope type.
Map<String, dynamic> costRateScopeJson(
  String scopeType,
  String id,
  String code,
  String name, {
  String? siteName = 'Ho Chi Minh',
}) =>
    {
      'scopeType': scopeType,
      'id': id,
      'code': code,
      'name': name,
      'siteName': siteName,
    };

/// One row of `GET /api/people/product-costs` (`product-costs.js`'s own
/// `toProductCost`, issue #252).
Map<String, dynamic> productCostJson(
  String id, {
  String productId = '40',
  String productCode = 'PRD-1',
  String productName = 'Gearbox',
  num standardCost = 4.25,
  String currency = 'USD',
  String effectiveFrom = '2026-01-01',
  String? effectiveTo,
  String? note,
}) =>
    {
      'id': id,
      'productId': productId,
      'productCode': productCode,
      'productName': productName,
      'standardCost': standardCost,
      'currency': currency,
      'effectiveFrom': effectiveFrom,
      'effectiveTo': effectiveTo,
      'note': note,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };

/// One row of `GET /api/people/product-costs/products` (issue #252) — a
/// Product a standard cost can be recorded against.
Map<String, dynamic> costableProductJson(String id, String code, String name) => {
      'id': id,
      'code': code,
      'name': name,
    };

/// One row of `GET /api/people/skills` (`skills.js`'s own `toSkill`, issue
/// #89). `orgUnitId` is sent by the real route but carried by no model on
/// this client (`Skill`'s own header) — omitted here for the same reason.
Map<String, dynamic> skillJson(
  String id,
  String code,
  String name, {
  String skillCategory = 'operation',
  bool requiresCertification = false,
  int? revalidationMonths,
  bool isActive = true,
}) =>
    {
      'id': id,
      'code': code,
      'name': name,
      'skillCategory': skillCategory,
      'orgUnitId': null,
      'requiresCertification': requiresCertification,
      'revalidationMonths': revalidationMonths,
      'isActive': isActive,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };

/// One row of `GET /api/people/skills/:id/qualified-employees`
/// (`listQualifiedEmployees`, skills.js, issue #89) — already excludes a
/// lapsed qualification server-side (`QUALIFICATION_IS_CURRENT_SQL`), so
/// there is no `isLapsed` flag on this shape at all, unlike `heldSkillJson`/
/// `employeeSkillJson` beside it.
Map<String, dynamic> qualifiedEmployeeJson(
  String id,
  String employeeNo,
  String displayName, {
  int proficiencyLevel = 3,
  String? expiresOn,
}) =>
    {
      'id': id,
      'employeeNo': employeeNo,
      'displayName': displayName,
      'proficiencyLevel': proficiencyLevel,
      'assessedOn': '2024-01-01',
      'expiresOn': expiresOn,
    };

/// One `attendance_records` row exactly as `GET .../attendance-sheet`,
/// `PATCH .../attendance-records/:id` and `POST .../attendance-records`
/// answer it (`toAttendanceRecord`, attendance.js, issue #249).
Map<String, dynamic> attendanceRecordJson(
  String id,
  String employeeId,
  String displayName, {
  String employeeNo = 'EMP-1',
  String attendanceStatus = 'present',
  String? absenceReasonId,
  int scheduledMinutes = 450,
  int workedMinutes = 450,
  int overtimeMinutes = 0,
  String? note,
}) =>
    {
      'id': id,
      'employeeId': employeeId,
      'employeeNo': employeeNo,
      'displayName': displayName,
      'attendanceStatus': attendanceStatus,
      'absenceReasonId': absenceReasonId,
      'absenceReason': null,
      'scheduledMinutes': scheduledMinutes,
      'workedMinutes': workedMinutes,
      'overtimeMinutes': overtimeMinutes,
      'note': note,
    };

/// One `attendance_sheets` row (`toAttendanceSheet`, attendance.js, issue
/// #249). `confirmedAt`/`confirmedByAccountId` null is an opened-but-not-yet-
/// confirmed sheet — the ordinary starting state a test builds from.
Map<String, dynamic> attendanceSheetJson(
  String id,
  String shiftInstanceId, {
  String? confirmedAt,
  String? confirmedByAccountId,
}) =>
    {
      'id': id,
      'shiftInstanceId': shiftInstanceId,
      'confirmedAt': confirmedAt,
      'confirmedByAccountId': confirmedByAccountId,
    };

/// One `shift_instances` row as `GET /api/people/org-units/:id/shift-instances`
/// sends it (`toShiftInstanceSummary`, attendance.js, issue #249) — the
/// Attendance picker's own fixture.
Map<String, dynamic> shiftInstanceSummaryJson(
  String id, {
  String shiftDefinitionCode = 'DAY',
  String shiftDefinitionName = 'Day shift',
  String productionDate = '2026-05-04',
  String startsAt = '2026-05-04T06:00:00.000Z',
  bool hasSheet = false,
  String? confirmedAt,
}) =>
    {
      'id': id,
      'shiftDefinitionCode': shiftDefinitionCode,
      'shiftDefinitionName': shiftDefinitionName,
      'productionDate': productionDate,
      'startsAt': startsAt,
      'hasSheet': hasSheet,
      'confirmedAt': confirmedAt,
    };

/// One `absence_reasons` row (`GET /api/people/absence-reasons`,
/// `toAbsenceReason`, attendance.js, issue #249) — shared reference data,
/// mirroring `skillJson`'s own shape for a catalogue row.
Map<String, dynamic> absenceReasonJson(
  String code,
  String name, {
  String? id,
  bool isPlanned = false,
  bool countsAsAbsenteeism = true,
  bool isActive = true,
  bool isRequestable = false,
}) =>
    {
      'id': id ?? code,
      'code': code,
      'name': name,
      'isPlanned': isPlanned,
      'countsAsAbsenteeism': countsAsAbsenteeism,
      'isActive': isActive,
      'isRequestable': isRequestable,
    };

/// One `LeaveRequest` as `GET /api/people/leave-requests` sends it (issue
/// #265). Ids are strings, as node-postgres sends BIGINTs.
Map<String, dynamic> leaveRequestJson(
  String id, {
  String employeeName = 'Ada Lovelace',
  String leaveTypeId = 'HOL',
  String leaveTypeName = 'Annual leave',
  String startsOn = '2026-06-01',
  String endsOn = '2026-06-03',
  int days = 3,
  String? note,
  String status = 'pending',
  String? decisionNote,
  bool canDecide = false,
  bool canCancel = false,
}) =>
    {
      'id': id,
      'employee': {'id': '7', 'employeeNo': 'E007', 'displayName': employeeName},
      'absenceReason': {'id': leaveTypeId, 'code': leaveTypeId, 'name': leaveTypeName},
      'orgUnit': {'id': '10', 'name': 'Line 1'},
      'startsOn': startsOn,
      'endsOn': endsOn,
      'days': days,
      'note': note,
      'status': status,
      'requestedBy': {'id': '3', 'displayName': employeeName},
      'requestedAt': '2026-05-01T08:00:00.000Z',
      'decidedBy': null,
      'decidedAt': null,
      'decisionNote': decisionNote,
      'cancelledBy': null,
      'cancelledAt': null,
      'canDecide': canDecide,
      'canCancel': canCancel,
    };

/// One Trainee on a Training record (issue #288; `listTrainees`,
/// backend/src/modules/people/training.js).
Map<String, dynamic> traineeJson(
  String id,
  String employeeId,
  String employeeNo,
  String employeeName, {
  String? answer,
  String? answeredAt,
  String? answeredVia,
  String? answeredOn,
  String? evaluation,
  String? signatureAppliedAs,
}) =>
    {
      'id': id,
      'employeeId': employeeId,
      'employeeNo': employeeNo,
      'employeeName': employeeName,
      'addedAt': '2026-05-04T08:00:00.000Z',
      'answer': answer,
      'answeredAt': answeredAt ?? (answer == null ? null : '2026-05-06T09:30:00.000Z'),
      'answeredOn': answeredOn ?? (answer == null ? null : '2026-05-06'),
      'answeredVia': answeredVia ?? (answer == null ? null : 'account'),
      'evaluation': evaluation,
      'signatureAppliedAs': signatureAppliedAs,
      'hasSignature': signatureAppliedAs != null,
    };

/// One row of `GET /api/people/training/to-confirm` (issue #289;
/// `listTrainingToConfirm`, backend/src/modules/people/training.js).
Map<String, dynamic> trainingToConfirmJson(
  String traineeId, {
  String id = '1',
  String number = 'TR-HCM-2026-00001',
  String title = 'Lockout and tagout refresher',
  String trainedOn = '2026-05-04',
  double durationHours = 2,
  String? trainerName = 'Tina Trainer',
  String? objective = 'Everyone can isolate the press',
  String orgUnitName = 'Assembly',
}) =>
    {
      'traineeId': traineeId,
      'id': id,
      'number': number,
      'title': title,
      'trainedOn': trainedOn,
      'durationHours': durationHours,
      'trainerName': trainerName,
      'objective': objective,
      'orgUnitName': orgUnitName,
      'sentAt': '2026-05-05T08:00:00.000Z',
    };

/// One Training record as `GET /api/people/training` sends it (issue #287;
/// `toTrainingRecord`, backend/src/modules/people/training.js). Ids are
/// strings, as node-postgres sends BIGINTs.
Map<String, dynamic> trainingRecordJson(
  String id, {
  String number = 'TR-HCM-2026-00001',
  String title = 'Lockout and tagout refresher',
  String orgUnitId = '10',
  String orgUnitName = 'Assembly',
  String trainedOn = '2026-05-04',
  double durationHours = 2,
  String? trainerEmployeeId,
  String? trainerName,
  String? objective,
  String status = 'draft',
  List<Map<String, dynamic>> trainees = const [],
}) =>
    {
      'id': id,
      'siteId': '1',
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'number': number,
      'title': title,
      'trainedOn': trainedOn,
      'durationHours': durationHours,
      'trainerEmployeeId': trainerEmployeeId,
      'trainerName': trainerName,
      'objective': objective,
      'status': status,
      'trainees': trainees,
      ..._trainingReading(trainees),
      'createdAt': '2026-05-04T08:00:00.000Z',
      'updatedAt': '2026-05-04T08:00:00.000Z',
    };

/// The record's computed reading of its Trainees' answers, as `toReading`
/// (training.js) sends it.
Map<String, dynamic> _trainingReading(List<Map<String, dynamic>> trainees) {
  final answered = trainees.where((t) => t['answer'] != null).length;
  final confirmed = trainees.where((t) => t['answer'] == 'confirmed').length;
  return {
    'traineeCount': trainees.length,
    'answeredCount': answered,
    'confirmedCount': confirmed,
    'declinedCount': answered - confirmed,
    'fullyConfirmed': trainees.isNotEmpty && confirmed == trainees.length,
  };
}

/// One row of `GET /api/people/attendance-to-confirm`
/// (`toAttendanceToConfirmEntry`, attendance.js, issue #250) — a past shift
/// instance whose sheet is missing or unconfirmed.
Map<String, dynamic> attendanceToConfirmEntryJson(
  String shiftInstanceId, {
  String siteId = '1',
  String siteName = 'Site A',
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String shiftDefinitionCode = 'DAY',
  String shiftDefinitionName = 'Day shift',
  String productionDate = '2026-05-04',
  String startsAt = '2026-05-04T06:00:00.000Z',
  String endsAt = '2026-05-04T14:00:00.000Z',
  String sheetState = 'missing',
}) =>
    {
      'shiftInstanceId': shiftInstanceId,
      'siteId': siteId,
      'siteName': siteName,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'shiftDefinitionCode': shiftDefinitionCode,
      'shiftDefinitionName': shiftDefinitionName,
      'productionDate': productionDate,
      'startsAt': startsAt,
      'endsAt': endsAt,
      'sheetState': sheetState,
    };

/// The body of `GET /api/people/employees/:employeeId/work-hours`
/// (`summariseEmployeeWorkedHours`, attendance.js, issue #263) — the days the
/// server returns with the totals it computed from the same rows. Each day's
/// minutes are integers; a day with no confirmed sheet is *absent* from
/// `days`, never a planted zero.
Map<String, dynamic> workedHoursSummaryJson({
  List<Map<String, dynamic>> days = const [],
  int scheduledMinutes = 0,
  int workedMinutes = 0,
  int overtimeMinutes = 0,
}) =>
    {
      'days': days,
      'totals': {
        'scheduledMinutes': scheduledMinutes,
        'workedMinutes': workedMinutes,
        'overtimeMinutes': overtimeMinutes,
      },
    };

/// One day of `.../work-hours`'s `days` array.
Map<String, dynamic> workedHoursDayJson(
  String date, {
  int scheduledMinutes = 450,
  int workedMinutes = 450,
  int overtimeMinutes = 0,
}) =>
    {
      'date': date,
      'scheduledMinutes': scheduledMinutes,
      'workedMinutes': workedMinutes,
      'overtimeMinutes': overtimeMinutes,
    };

/// One row of `GET /api/people/sites/:siteId/skill-coverage`
/// (`getSiteSkillCoverage`, skills.js, issue #89) — already filtered to
/// `shortfall > 0` server-side, so every row this fixture builds is thin by
/// construction, the same way the real view's own filter guarantees it.
Map<String, dynamic> skillCoverageEntryJson(
  String orgUnitId,
  String orgUnitName,
  String skillId,
  String skillCode,
  String skillName, {
  int minimumLevel = 1,
  int minimumQualifiedHeadcount = 2,
  int qualifiedHeadcount = 0,
  int expiredHeadcount = 0,
  int shortfall = 2,
}) =>
    {
      'orgUnitId': orgUnitId,
      'orgUnitCode': orgUnitName.toUpperCase().replaceAll(' ', '-'),
      'orgUnitName': orgUnitName,
      'skillId': skillId,
      'skillCode': skillCode,
      'skillName': skillName,
      'minimumLevel': minimumLevel,
      'minimumQualifiedHeadcount': minimumQualifiedHeadcount,
      'qualifiedHeadcount': qualifiedHeadcount,
      'expiredHeadcount': expiredHeadcount,
      'shortfall': shortfall,
    };

/// One Part as `GET /api/maintenance/parts` sends it (issue #80) — mirrors
/// `toPart` (inventory.js) key for key.
Map<String, dynamic> partJson(
  String id,
  String partNo,
  String description, {
  String uomCode = 'EA',
  bool isActive = true,
}) =>
    {
      'id': id,
      'partNo': partNo,
      'description': description,
      'uomCode': uomCode,
      'isActive': isActive,
    };

/// One Store as `GET /api/maintenance/sites/:siteId/stores` and
/// `GET /api/maintenance/stores/:id` send it (issue #80) — mirrors `toStore`
/// (inventory.js) key for key.
Map<String, dynamic> storeJson(
  String id,
  String code,
  String name, {
  String siteId = '1',
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  bool isActive = true,
}) =>
    {
      'id': id,
      'siteId': siteId,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'code': code,
      'name': name,
      'isActive': isActive,
    };

/// One row of a store's stock as `GET
/// /api/maintenance/stores/:storeId/stock` sends it (issue #80) — mirrors
/// `toStockLevel` (inventory.js) key for key.
Map<String, dynamic> stockLevelJson(
  String partId,
  String partNo,
  String description,
  num quantity, {
  String uomCode = 'EA',
}) =>
    {
      'partId': partId,
      'partNo': partNo,
      'description': description,
      'uomCode': uomCode,
      'quantity': quantity,
    };

Map<String, dynamic> pendingJson(
  String id,
  String email,
  DateTime since, {
  Map<String, dynamic>? suggestedEmployee,
}) =>
    {
      'id': id,
      'email': email,
      'createdAt': since.toUtc().toIso8601String(),
      'suggestedEmployee': suggestedEmployee,
    };

/// The minimal Employee reference `GET /accounts/pending`'s own
/// `suggestedEmployee` sends (issue #116, ADR-0022) — `{id, employeeNo,
/// displayName}`, nothing else.
Map<String, dynamic> suggestedEmployeeJson(String id, String employeeNo, String displayName) =>
    {'id': id, 'employeeNo': employeeNo, 'displayName': displayName};

/// The Account left linked to a just-Departed Employee, as
/// `POST .../departure`'s own `linkedAccount` sends it (issue #116,
/// ADR-0022).
Map<String, dynamic> linkedAccountJson(String id, String email, {bool isActive = true}) =>
    {'id': id, 'email': email, 'isActive': isActive};

Map<String, dynamic> siteJson(
  String id,
  String code,
  String name, {
  String timezone = 'Europe/London',
  String? countryCode,
}) =>
    {
      'id': id,
      'code': code,
      'name': name,
      'timezone': timezone,
      'countryCode': countryCode,
    };

/// One row of `GET /api/people/assessment-questions` (issue #588) exactly as
/// `toQuestion` (assessment-questions.js) sends it. [correctOption] and
/// [explanation] are nullable on purpose: null is how the server says "not
/// yours to read".
Map<String, dynamic> assessmentQuestionJson(
  int id,
  String orgUnitId,
  String questionText, {
  String optionA = 'Mở cửa bảo vệ',
  String optionB = 'Gọi Team Leader',
  String optionC = 'Nhấn nút dừng khẩn cấp',
  String? correctOption = 'C',
  String? explanation = 'Dừng khẩn cấp trước.',
  bool isActive = true,
}) =>
    {
      'id': '$id',
      'orgUnitId': orgUnitId,
      'questionText': questionText,
      'optionA': optionA,
      'optionB': optionB,
      'optionC': optionC,
      'correctOption': correctOption,
      'explanation': explanation,
      'isActive': isActive,
    };

/// One Assessment row as `GET /api/people/assessments` sends it (issue #588,
/// slice 3): the six facts, the process name, and the four sitting counts.
Map<String, dynamic> assessmentJson(
  int id, {
  String orgUnitId = '11',
  String orgUnitName = 'Braiding',
  String? number,
  String title = 'Kiểm tra quy trình Braiding',
  int questionCount = 10,
  int minutes = 20,
  int passMark = 8,
  int attemptsAllowed = 1,
  String? dueOn,
  String status = 'assigned',
  int assignedCount = 0,
  int runningCount = 0,
  int awaitingMarkingCount = 0,
  int markedCount = 0,
  List<Map<String, dynamic>> attempts = const [],
  bool viewerMayChange = true,
  bool viewerMayMark = true,
}) =>
    {
      'id': '$id',
      'siteId': '1',
      'siteCode': 'HCM',
      'viewerMayChange': viewerMayChange,
      'viewerMayMark': viewerMayMark,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'number': number ?? 'AS-HCM-2026-0000$id',
      'title': title,
      'questionCount': questionCount,
      'minutes': minutes,
      'passMark': passMark,
      'attemptsAllowed': attemptsAllowed,
      'dueOn': dueOn,
      'status': status,
      'assignedCount': assignedCount,
      'runningCount': runningCount,
      'awaitingMarkingCount': awaitingMarkingCount,
      'markedCount': markedCount,
      if (attempts.isNotEmpty) 'attempts': attempts,
    };

/// One Attempt row, as the Assessment detail read and `/assessment-attempts/mine`
/// send it. `mine` adds the flattened Assessment fields.
Map<String, dynamic> assessmentAttemptJson(
  int id, {
  String assessmentId = '1',
  String employeeId = '7',
  String? employeeName = 'Sitter Person',
  int attemptNo = 1,
  String status = 'assigned',
  bool submittedLate = false,
  int otherAnswerCount = 0,
  int blankCount = 0,
  String? startedAt,
  String? deadlineAt,
  String? submittedAt,
  String? assessmentNumber,
  String? assessmentTitle,
  String? processName,
  int? questionCount,
  int? passMark,
  String? dueOn,
  bool isCounting = false,
  bool isLatest = true,
  String? retakeReason,
  bool viewerMayChange = true,
  int? finalScore,
  bool? passed,
  bool? scoreHidden,
  String? markedByName,
}) =>
    {
      'id': '$id',
      'assessmentId': assessmentId,
      'employeeId': employeeId,
      'attemptNo': attemptNo,
      'orgUnitId': '11',
      'isCounting': isCounting,
      'isLatest': isLatest,
      'retakeReason': retakeReason,
      'viewerMayChange': viewerMayChange,
      'finalScore': ?finalScore,
      'score': ?finalScore,
      'passed': ?passed,
      'scoreHidden': ?scoreHidden,
      'markedByName': ?markedByName,
      'orgUnitResolvedOn': '2026-11-24',
      'status': status,
      'startedAt': startedAt,
      'deadlineAt': deadlineAt,
      'submittedAt': submittedAt,
      'submittedLate': submittedLate,
      'otherAnswerCount': otherAnswerCount,
      'blankCount': blankCount,
      'employeeName': ?employeeName,
      'assessmentNumber': ?assessmentNumber,
      'assessmentTitle': ?assessmentTitle,
      'processName': ?processName,
      'questionCount': ?questionCount,
      'passMark': ?passMark,
      'dueOn': ?dueOn,
    };

/// One drawn Question of a paper. There is deliberately no `correctOption` and
/// no `explanation`: the server does not send them before marking, and a fake
/// that did would let a Screen read what production never gives it.
Map<String, dynamic> assessmentPaperQuestionJson(
  int position, {
  String? questionText,
  String? chosenOption,
  String? otherText,
}) =>
    {
      'position': position,
      'questionText': questionText ?? 'Câu số $position của quy trình này là gì?',
      'optionA': 'Phương án A $position',
      'optionB': 'Phương án B $position',
      'optionC': 'Phương án C $position',
      'chosenOption': chosenOption,
      'otherText': otherText,
    };

/// One Attempt's paper, as `POST .../start` and `GET /assessment-attempts/:id`
/// answer: the Attempt, the drawn paper and the server's own `now`.
Map<String, dynamic> assessmentPaperJson({
  int attemptId = 1,
  int assessmentId = 1,
  int questions = 10,
  String status = 'in_progress',
  String? deadlineAt = '2026-11-24T10:20:00.000Z',
  String serverNow = '2026-11-24T10:00:00.000Z',
  Map<int, (String?, String?)> answers = const {},
}) {
  final attempt = assessmentAttemptJson(
    attemptId,
    assessmentId: '$assessmentId',
    status: status,
    startedAt: status == 'in_progress' ? '2026-11-24T10:00:00.000Z' : null,
    deadlineAt: deadlineAt,
    assessmentNumber: 'AS-HCM-2026-00001',
    assessmentTitle: 'Kiểm tra quy trình Braiding',
    processName: 'Braiding',
    questionCount: questions,
    passMark: 8,
  );
  return {
    'attempt': attempt,
    'paper': [
      for (var position = 1; position <= questions; position += 1)
        assessmentPaperQuestionJson(
          position,
          chosenOption: answers[position]?.$1,
          otherText: answers[position]?.$2,
        ),
    ],
    'serverNow': serverNow,
  };
}

/// One Question as the Marker's paper and the result send it: the paper's own
/// fields plus the key, the explanation and the point (slice 4).
Map<String, dynamic> assessmentMarkedQuestionJson(
  int position, {
  String? chosenOption,
  String? otherText,
  int points = 0,
  String correctOption = 'C',
}) =>
    {
      ...assessmentPaperQuestionJson(position, chosenOption: chosenOption, otherText: otherText),
      'correctOption': correctOption,
      'explanation': 'Lý do $position.',
      'points': points,
    };

/// `GET /assessment-attempts/:id/marking`: ten Questions, six keyed, the seventh
/// an Other answer scored 0 by the machine — the paper of the card's own case.
Map<String, dynamic> assessmentMarkingPaperJson({
  int attemptId = 1,
  String status = 'submitted',
  int? finalScore,
}) =>
    {
      'attempt': {
        ...assessmentAttemptJson(
          attemptId,
          status: status,
          submittedAt: '2026-11-24T10:15:00.000Z',
          assessmentNumber: 'AS-HCM-2026-00001',
          assessmentTitle: 'Kiểm tra quy trình Braiding',
          processName: 'Braiding',
          questionCount: 10,
          passMark: 8,
        ),
        'employeeName': 'Sitter Person',
        'score': 6,
        'finalScore': finalScore,
        'passed': finalScore == null ? null : finalScore >= 8,
      },
      'questions': [
        for (var position = 1; position <= 10; position += 1)
          assessmentMarkedQuestionJson(
            position,
            chosenOption: position <= 6 ? 'C' : null,
            otherText: position == 7 ? 'E. Dừng máy rồi báo Team Leader' : null,
            points: position <= 6 ? 1 : (position == 7 && finalScore == 7 ? 1 : 0),
          ),
      ],
    };

/// `GET /assessment-attempts/:id/result` of a marked Attempt: 7/10 against a
/// pass mark of 8, so not passed.
Map<String, dynamic> assessmentResultJson({int attemptId = 1}) {
  final paper = assessmentMarkingPaperJson(attemptId: attemptId, status: 'marked', finalScore: 7);
  return {
    'attempt': paper['attempt'],
    'verdict': {'score': 6, 'finalScore': 7, 'passMark': 8, 'questionCount': 10, 'passed': false},
    'questions': paper['questions'],
  };
}

/// An Org Unit row exactly as `plant.js` sends one — `parentId` included,
/// because a root-level response can legitimately carry a non-null one.
Map<String, dynamic> orgUnitJson(
  String id,
  String name, {
  String? parentId,
  String unitType = 'area',
  String? path,
  List<Map<String, String>> ancestors = const [],
  String siteId = '1',
}) {
  final row = <String, dynamic>{
    'id': id,
    // `toOrgUnit` (plant.js) carries the Site id on every row it sends; a
    // fixture that moves an Asset between Sites needs it, which is why it is
    // here rather than left out.
    'siteId': siteId,
    'parentId': parentId,
    'code': name.toUpperCase().replaceAll(' ', '-'),
    'name': name,
    'unitType': unitType,
    // Real rows carry the full root-first ancestor chain (`n<id>.n<id>...`,
    // issue #130) — a caller revealing a deeply nested search hit passes
    // its own [path] explicitly; the bare id is only a fixture default for
    // the many existing tests that never look past this node's own row.
    'path': path ?? id,
    'sortOrder': 0,
    'isActive': true,
  };
  // Only the search route resolves ancestors (`plant.searchOrgUnits`, issue
  // #145, ADR-0024); a browsed level's response omits the key entirely, so
  // this fake does too — which is what exercises the client's absent-key
  // fallback in `_orgUnitNodeFrom`. A search fixture that cares about a hit's
  // breadcrumb passes `ancestors` explicitly.
  if (ancestors.isNotEmpty) {
    row['ancestors'] = ancestors;
  }
  return row;
}

/// One Account as `GET /api/people/accounts` sends it.
Map<String, dynamic> accountJson(
  String id,
  String email, {
  String role = Roles.operator,
  bool isActive = true,
  String approvalStatus = 'approved',
  List<Map<String, dynamic>> grants = const [],
  DateTime? createdAt,
  String? employeeId,
}) =>
    {
      'id': id,
      'email': email,
      'displayName': email.split('@').first,
      'role': role,
      'isActive': isActive,
      'approvalStatus': approvalStatus,
      'grants': grants,
      'createdAt': (createdAt ?? DateTime.now()).toUtc().toIso8601String(),
      'employeeId': employeeId,
    };

/// One Grant on an Account row, as the accounts listing sends it.
/// `qualityAuthority` is the flag independent of the level (issue #204,
/// ADR-0035), and `safetyAuthority` is the same shape again (issue #225) —
/// both false unless a test gives them, the same default the server's own
/// columns have.
Map<String, dynamic> grantJson(
  String orgUnitId, {
  String name = 'Assembly',
  String siteName = 'Ho Chi Minh',
  bool canWrite = false,
  bool qualityAuthority = false,
  bool safetyAuthority = false,
}) =>
    {
      'orgUnitId': orgUnitId,
      'parentId': null,
      'code': name.toUpperCase().replaceAll(' ', '-'),
      'name': name,
      'unitType': 'area',
      'siteId': '1',
      'siteName': siteName,
      'canWrite': canWrite,
      'qualityAuthority': qualityAuthority,
      'safetyAuthority': safetyAuthority,
    };

/// One KPI as `GET /api/maintenance/sites/:siteId/board` sends it (issue #76).
/// `value` and `targetValue` are `number | null` on the wire: a null `value`
/// is an unmeasured KPI, never a zero.
Map<String, dynamic> boardKpiJson(
  String code,
  String name, {
  String unit = '',
  String direction = 'higher_better',
  int decimalPlaces = 1,
  String formulaText = 'a formula',
  num? value,
  required String status,
  num? targetValue,
}) =>
    {
      'code': code,
      'name': name,
      'unit': unit,
      'direction': direction,
      'decimalPlaces': decimalPlaces,
      'formulaText': formulaText,
      'value': value,
      'status': status,
      'targetValue': targetValue,
    };

/// One Pillar as the board sends it. [hasData] defaults to whether any of
/// [kpis] carries a measured `value`, the same rule the server applies.
Map<String, dynamic> boardPillarJson(
  String code,
  String name, {
  int sortOrder = 0,
  required List<Map<String, dynamic>> kpis,
  bool? hasData,
}) =>
    {
      'code': code,
      'name': name,
      'sortOrder': sortOrder,
      'hasData': hasData ?? kpis.any((kpi) => kpi['value'] != null),
      'kpis': kpis,
    };

/// A JSON answer declared UTF-8. `http.Response` decodes a bare string body as
/// Latin-1, which cannot hold the Vietnamese a Question is written in, so the
/// bank's routes answer through this.
http.Response _utf8Json(Object body, int status) => http.Response(
      jsonEncode(body),
      status,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

/// The wire, faked: `/me` answers the role under test, and the queue endpoints
/// answer whatever the test scripted. Every request is recorded so a test can
/// assert what was — and was not — sent.
/// One Crew as `GET /api/people/sites/:siteId/crews` sends it.
Map<String, dynamic> crewJson(
  String id,
  String name, {
  String siteId = '1',
  String? code,
  bool isActive = true,
  int employeeCount = 0,
}) {
  return {
    'id': id,
    'siteId': siteId,
    'code': code ?? 'CREW$id',
    'name': name,
    'isActive': isActive,
    'employeeCount': employeeCount,
  };
}

class FakeWire {
  FakeWire({
    this.role = Roles.admin,
    this.selfId = '1',
    this.selfEmployeeId,
    List<Map<String, dynamic>>? queue,
    this.queueStatus = 200,
    this.rejectStatus = 200,
    this.approveStatus = 200,
    this.approveMessage = 'The Platform could not admit that Account.',
    this.approveCode,
    List<Map<String, dynamic>>? accounts,
    this.accountsStatus = 200,
    this.patchStatus = 200,
    this.putEmployeeLinkStatus = 200,
    this.putEmployeeLinkMessage = 'That Employee link could not be changed.',
    // The roles editor (issue #492, ADR-0061). `/me`'s own permission codes are
    // the two `me…` fields, because what a caller may reach is answered there
    // rather than by a second request.
    this.mePermissions = const <String>[],
    this.meRoleCodes = const <String>[],
    List<Map<String, dynamic>>? roles,
    List<Map<String, dynamic>>? permissions,
    Map<String, Map<String, dynamic>>? accountRoles,
    this.rolesStatus = 200,
    this.permissionsStatus = 200,
    this.createRoleStatus = 201,
    this.createRoleMessage = 'a role with this code already exists',
    this.updateRoleStatus = 200,
    this.updateRoleMessage = 'That role could not be changed.',
    this.setRolePermissionsStatus = 200,
    this.setRolePermissionsMessage = 'That role could not be changed.',
    this.accountRolesStatus = 200,
    this.assignAccountRolesStatus = 200,
    this.assignAccountRolesMessage =
        'ROLE_STANDARD is held automatically by the Accounts it applies to and is not assignable',
    Map<String, Map<String, dynamic>>? employeeLinkedAccounts,
    List<Map<String, dynamic>>? sites,
    Map<String?, List<Map<String, dynamic>>>? orgUnits,
    this.sitesStatus = 200,
    this.orgUnitsStatus = 200,
    List<String>? timezones,
    this.timezonesStatus = 200,
    this.timezonesMessage = 'The timezone list is unavailable.',
    this.orgUnitScope,
    this.createSiteStatus = 201,
    this.createSiteMessage = 'a Site with this code already exists',
    this.patchSiteStatus = 200,
    this.patchSiteMessage = 'This Site already has a shift calendar, so its timezone cannot be corrected',
    this.createOrgUnitStatus = 201,
    this.createOrgUnitMessage = 'That Org Unit could not be added.',
    this.patchOrgUnitStatus = 200,
    this.patchOrgUnitMessage = 'That Org Unit could not be changed.',
    List<Map<String, dynamic>>? orgUnitSearchResults,
    this.orgUnitSearchStatus = 200,
    this.orgUnitSearchTruncated = false,
    this.importOrgUnitsStatus = 201,
    this.importOrgUnitsMessage = 'The import contains invalid rows',
    List<Map<String, dynamic>>? importOrgUnitsErrors,
    Map<String, List<Map<String, dynamic>>>? assets,
    this.assetsStatus = 200,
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
    this.createAssetStatus = 201,
    this.createAssetMessage = 'an Asset with this code already exists',
    this.patchAssetStatus = 200,
    this.patchAssetMessage = 'That Asset could not be changed.',
    Map<String, List<Map<String, dynamic>>>? workOrders,
    this.workOrdersStatus = 200,
    this.createWorkOrderStatus = 201,
    this.createWorkOrderMessage = 'That Work order could not be raised.',
    List<Map<String, dynamic>>? assigneeCandidates,
    this.assigneeCandidatesStatus = 200,
    this.assignWorkOrderStatus = 200,
    this.assignWorkOrderMessage = 'That Work order could not be assigned.',
    this.startWorkOrderStatus = 200,
    this.startWorkOrderMessage = 'That Work order could not be started.',
    this.completeWorkOrderStatus = 200,
    this.completeWorkOrderMessage = 'That Work order could not be completed.',
    this.cancelWorkOrderStatus = 200,
    this.cancelWorkOrderMessage = 'That Work order could not be cancelled.',
    Map<String, List<Map<String, dynamic>>>? triageRequests,
    this.requestsStatus = 200,
    Map<String, List<Map<String, dynamic>>>? myRequests,
    this.myRequestsStatus = 200,
    this.createRequestStatus = 201,
    this.createRequestMessage = 'That Request could not be raised.',
    this.acceptRequestStatus = 200,
    this.acceptRequestMessage = 'That Request could not be accepted.',
    this.declineRequestStatus = 200,
    this.declineRequestMessage = 'That Request could not be declined.',
    this.duplicateRequestStatus = 200,
    this.duplicateRequestMessage = 'That Request could not be marked a duplicate.',
    Map<String, List<Map<String, dynamic>>>? downtime,
    this.downtimeStatus = 200,
    List<Map<String, dynamic>>? downtimeReasons,
    this.downtimeReasonsStatus = 200,
    this.createDowntimeStatus = 201,
    this.createDowntimeMessage = 'That Breakdown could not be reported.',
    this.closeDowntimeStatus = 200,
    this.closeDowntimeMessage = 'That stop could not be closed.',
    this.classifyDowntimeStatus = 200,
    this.classifyDowntimeMessage = 'That stop could not be classified.',
    List<Map<String, dynamic>>? employees,
    this.employeesStatus = 200,
    Map<String, Map<String, dynamic>>? employeeDetails,
    this.employeeDetailStatus = 200,
    this.employeeDetailMessage = 'That Employee record could not be read.',
    List<Map<String, dynamic>>? jobRoles,
    this.jobRolesStatus = 200,
    // The assessment Question bank (issue #588).
    List<Map<String, dynamic>>? assessmentQuestions,
    this.assessmentQuestionsStatus = 200,
    this.assessmentRevealKey = true,
    this.createAssessmentQuestionStatus = 201,
    this.createAssessmentQuestionMessage = 'That Question could not be added.',
    this.correctAssessmentQuestionStatus = 200,
    this.correctAssessmentQuestionMessage = 'That Question could not be corrected.',
    this.assessmentBulkStatus = 201,
    this.assessmentBulkMessage = 'That paste could not be filed.',
    this.assessmentBulkLine,
    // The two cost catalogues (issue #252).
    List<Map<String, dynamic>>? costRates,
    this.costRatesStatus = 200,
    List<Map<String, dynamic>>? costRateScopes,
    this.costRateScopesStatus = 200,
    this.createCostRateStatus = 201,
    this.createCostRateMessage = 'That cost rate could not be added.',
    this.updateCostRateStatus = 200,
    this.updateCostRateMessage = 'That cost rate could not be corrected.',
    this.reviseCostRateStatus = 201,
    this.reviseCostRateMessage = 'That cost rate could not be revised.',
    List<Map<String, dynamic>>? productCosts,
    this.productCostsStatus = 200,
    List<Map<String, dynamic>>? costableProducts,
    this.costableProductsStatus = 200,
    this.createProductCostStatus = 201,
    this.createProductCostMessage = 'That standard cost could not be added.',
    this.updateProductCostStatus = 200,
    this.updateProductCostMessage = 'That standard cost could not be corrected.',
    this.reviseProductCostStatus = 201,
    this.reviseProductCostMessage = 'That standard cost could not be revised.',
    this.createEmployeeStatus = 201,
    this.createEmployeeMessage = 'That Employee could not be added.',
    this.updateEmployeeStatus = 200,
    this.updateEmployeeMessage = 'That Employee record could not be corrected.',
    this.departEmployeeStatus = 200,
    this.departEmployeeMessage = 'That departure could not be recorded.',
    this.reinstateEmployeeStatus = 200,
    this.reinstateEmployeeMessage = 'That Employee could not be reinstated.',
    this.createAssignmentStatus = 201,
    this.createAssignmentMessage = 'That Assignment could not be recorded.',
    this.createJobRoleStatus = 201,
    this.createJobRoleMessage = 'That job role could not be added.',
    this.updateJobRoleStatus = 200,
    this.updateJobRoleMessage = 'That job role could not be corrected.',
    List<Map<String, dynamic>>? skills,
    this.skillsStatus = 200,
    this.createSkillStatus = 201,
    this.createSkillMessage = 'That skill could not be added.',
    this.updateSkillStatus = 200,
    this.updateSkillMessage = 'That skill could not be corrected.',
    this.recordEmployeeSkillStatus = 200,
    this.recordEmployeeSkillMessage = 'That assessment could not be recorded.',
    List<Map<String, dynamic>>? qualifiedEmployees,
    this.qualifiedEmployeesStatus = 200,
    Map<String, List<Map<String, dynamic>>>? skillCoverage,
    this.skillCoverageStatus = 200,
    this.attendanceSheet,
    List<Map<String, dynamic>>? attendanceRecords,
    List<Map<String, dynamic>>? shiftInstances,
    this.shiftInstancesStatus = 200,
    this.shiftInstancesMessage = 'The shifts could not be read.',
    this.attendanceSheetStatus = 200,
    this.attendanceSheetMessage = 'The attendance sheet is unavailable.',
    this.confirmAttendanceSheetStatus = 200,
    this.confirmAttendanceSheetMessage = 'That sheet could not be confirmed.',
    this.updateAttendanceRecordStatus = 200,
    this.updateAttendanceRecordMessage = 'That row could not be corrected.',
    this.addStandInStatus = 201,
    this.addStandInMessage = 'That stand-in could not be added.',
    this.removeAttendanceRecordStatus = 204,
    List<Map<String, dynamic>>? absenceReasons,
    this.absenceReasonsStatus = 200,
    List<Map<String, dynamic>>? attendanceToConfirm,
    this.attendanceToConfirmStatus = 200,
    this.attendanceToConfirmMessage = 'The attendance-to-confirm worklist is unavailable.',
    List<Map<String, dynamic>>? leaveRequestsMine,
    List<Map<String, dynamic>>? leaveRequestsToDecide,
    this.leaveRequestsStatus = 200,
    this.leaveRequestWriteStatus = 200,
    this.leaveRequestWriteMessage = 'That leave request could not be saved.',
    List<Map<String, dynamic>>? trainingRecords,
    this.trainingStatus = 200,
    this.trainingTruncated = false,
    this.trainingWriteStatus = 201,
    this.trainingWriteMessage = 'That Training record could not be saved.',
    this.recordWriteStatus = 200,
    this.recordWriteMessage = 'That Training record could not be changed.',
    this.traineeWriteStatus = 200,
    this.traineeWriteMessage = 'That Trainee could not be saved.',
    List<Map<String, dynamic>>? trainingToConfirm,
    this.trainingToConfirmStatus = 200,
    this.trainingSendStatus = 200,
    this.trainingSendMessage = 'A Training record needs a trainer before it is sent',
    this.trainingAnswerStatus = 200,
    this.trainingAnswerMessage = 'Only the Trainee can answer for themselves',
    Map<String, dynamic>? employeeWorkedHours,
    this.employeeWorkedHoursStatus = 200,
    this.employeeWorkedHoursMessage = 'The worked-hours summary is unavailable.',
    List<Map<String, dynamic>>? jobPlans,
    this.jobPlansStatus = 200,
    this.createJobPlanStatus = 201,
    this.createJobPlanMessage = 'That Job plan could not be added.',
    this.patchJobPlanStatus = 200,
    this.patchJobPlanMessage = 'That Job plan could not be changed.',
    Map<String, List<Map<String, dynamic>>>? pmSchedules,
    this.pmSchedulesStatus = 200,
    this.createPmScheduleStatus = 201,
    this.createPmScheduleMessage = 'That PM schedule could not be created.',
    this.patchPmScheduleStatus = 200,
    this.patchPmScheduleMessage = 'That PM schedule could not be changed.',
    List<Map<String, dynamic>>? unitsOfMeasure,
    this.unitsOfMeasureStatus = 200,
    Map<String, List<Map<String, dynamic>>>? meters,
    this.metersStatus = 200,
    this.createMeterStatus = 201,
    this.createMeterMessage = 'this Asset already has a meter with that code',
    this.recordReadingStatus = 201,
    this.recordReadingMessage =
        'a cumulative meter cannot read lower than its last reading; record a rollover if the counter was reset',
    this.rolloverStatus = 201,
    this.rolloverMessage = 'That rollover could not be recorded.',
    Map<String, List<Map<String, dynamic>>>? workOrderTasks,
    this.workOrderDetailStatus = 200,
    Map<String, Map<String, dynamic>>? workOrderCosts,
    this.labourBookingStatus = 201,
    this.labourBookingMessage = 'That labour could not be booked.',
    this.partBookingStatus = 201,
    this.partBookingMessage = 'That part could not be booked.',
    this.board,
    this.boardStatus = 200,
    this.boardMessage = 'The tier board is unavailable.',
    List<Map<String, dynamic>>? parts,
    this.partsStatus = 200,
    this.createPartStatus = 201,
    this.createPartMessage = 'a Part with this part number already exists',
    Map<String, List<Map<String, dynamic>>>? stores,
    this.storesStatus = 200,
    Map<String, Map<String, dynamic>>? storeRows,
    Map<String, List<Map<String, dynamic>>>? stock,
    this.storeStockStatus = 200,
    this.createReceiptStatus = 201,
    this.createReceiptMessage = 'Part X has only 0 EA on the shelf; this movement would take it below zero.',
    Map<String, dynamic>? floor,
    List<Map<String, dynamic>>? floorWorkOrders,
    this.floorWorkOrdersStatus = 200,
    this.floorIdentifyStatus = 200,
    this.floorIdentifyMessage = 'That Employee number and PIN were not recognised',
    this.floorIdentificationToken = 'identification-1',
    Map<String, dynamic>? floorEmployee,
    this.floorCataloguesStatus = 200,
    this.floorNonconformanceStatus = 201,
    this.floorNonconformanceMessage = "Outside the caller's granted Org Units",
    List<Map<String, dynamic>>? products,
    this.productsStatus = 200,
    this.createProductStatus = 201,
    this.createProductMessage = 'a Product with this code already exists',
    this.updateProductStatus = 200,
    this.updateProductMessage = 'That Product could not be changed.',
    List<Map<String, dynamic>>? defectCodes,
    this.defectCodesStatus = 200,
    this.createDefectCodeStatus = 201,
    this.createDefectCodeMessage = 'a Defect code with this code already exists',
    this.updateDefectCodeStatus = 200,
    this.updateDefectCodeMessage = 'That Defect code could not be changed.',
    List<Map<String, dynamic>>? customers,
    this.customersStatus = 200,
    this.createCustomerStatus = 201,
    this.createCustomerMessage = 'a Customer with this code already exists',
    this.updateCustomerStatus = 200,
    this.updateCustomerMessage = 'That Customer could not be changed.',
    Map<String, List<Map<String, dynamic>>>? complaints,
    this.complaintsStatus = 200,
    this.complaintDetailStatus = 200,
    this.complaintsTruncated = false,
    this.createComplaintStatus = 201,
    this.createComplaintMessage = 'customerId must be a valid Customer id',
    this.respondToComplaintStatus = 200,
    this.respondToComplaintMessage = 'responseNote is required to close a complaint',
    this.complaintNonconformanceStatus = 201,
    this.complaintNonconformanceMessage = 'that Non-conformance is about another Product',
    this.linkComplaintStatus = 200,
    this.linkComplaintMessage = 'this Customer complaint already names a Non-conformance',
    List<Map<String, dynamic>>? suppliers,
    this.suppliersStatus = 200,
    this.createSupplierStatus = 201,
    this.createSupplierMessage = 'a Supplier with this code already exists',
    this.updateSupplierStatus = 200,
    this.updateSupplierMessage = 'That Supplier could not be changed.',
    Map<String, List<Map<String, dynamic>>>? supplierNcrs,
    this.supplierNcrsStatus = 200,
    this.supplierNcrDetailStatus = 200,
    this.supplierNcrsTruncated = false,
    this.createSupplierNcrStatus = 201,
    this.createSupplierNcrMessage = 'supplierId must be a valid Supplier id',
    this.supplierNcrDispositionStatus = 200,
    this.supplierNcrDispositionMessage = 'disposition must be one of: return_to_supplier, scrap',
    this.supplierNcrCloseStatus = 200,
    this.supplierNcrCloseMessage = 'that supplier NCR is closed and cannot be changed',
    this.supplierNcrNonconformanceStatus = 201,
    this.supplierNcrNonconformanceMessage =
        'productId is required: this supplier NCR carries no Product to record the Non-conformance about',
    this.linkSupplierNcrStatus = 200,
    this.linkSupplierNcrMessage = 'this supplier NCR already names a Non-conformance',
    Map<String, List<Map<String, dynamic>>>? nonconformances,
    this.nonconformancesStatus = 200,
    this.nonconformancesTruncated = false,
    this.createNonconformanceStatus = 201,
    this.createNonconformanceMessage = 'productId must be a valid Product id',
    this.changeNonconformanceStatus = 200,
    this.changeNonconformanceMessage = 'severity cannot be lowered; only a holder of Quality authority may do that',
    this.increaseNonconformanceQuantityStatus = 200,
    this.increaseNonconformanceQuantityMessage = 'the affected quantity can only be increased',
    this.recordNonconformanceActStatus = 201,
    this.recordNonconformanceActMessage =
        'that is more than the quantity still undecided on this Non-conformance',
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
    // The Production Module's Shift handover (issue #339).
    Map<String, Map<String, dynamic>>? sectionDays,
    Map<String, List<Map<String, dynamic>>>? sectionAssets,
    Map<String, List<Map<String, dynamic>>>? sectionAbnormalAssets,
    Map<String, Map<String, dynamic>>? handovers,
    this.submitHandoverStatus = 200,
    this.submitHandoverRefusal,
    this.acknowledgedLatencyMinutes = 95,
    // The Production Module's output declaration.
    Map<String, Map<String, dynamic>>? outputDeclarations,
    // The per-person reads (issue #644): the signed-in person's day, and the
    // Section's day per person with its CSV.
    this.outputsMine,
    this.outputsSummary,
    // The carton QC check (issue #673): the matrix as `cartonQcMatrixJson`
    // builds it, and the details keyed by carton id. Reassigned by a test to
    // change what the next read answers.
    this.cartonQcMatrix,
    Map<String, Map<String, dynamic>>? cartonQcDetails,
    Map<String, Map<String, dynamic>>? cartonQcLookups,
    Set<String>? outputsMineOutsideReach,
    this.outputsCsv = 'employeeId,employeeName,cartons,bags,pcs\r\n',
    this.outputScanStatus = 201,
    this.outputScanMessage = 'This carton tem was already scanned on 2026-05-05',
    this.outputScanCode = 'LABEL_ALREADY_SCANNED',
    // The KPI Module (ADR-0055).
    List<Map<String, dynamic>>? kpis,
    Map<int, Map<String, dynamic>>? kpiTargets,
    List<Map<String, dynamic>>? kpiReviewRows,
    this.kpiReviewDate,
    this.kpiCatalogueStatus = 200,
    this.kpiCatalogueMessage = 'The KPI catalogue could not be read.',
    this.kpiTargetsStatus = 200,
    this.kpiAddKpiStatus = 201,
    this.kpiAddKpiMessage = 'A KPI with that name already exists',
    this.kpiAddTargetStatus = 201,
    this.kpiAddTargetMessage = 'That Target is already recorded for this KPI, grain and date',
    this.kpiReviewStatus = 200,
    this.kpiSaveReviewStatus = 201,
    this.kpiSaveReviewMessage = 'A note of at least 10 characters is required',
  })  : queue = queue ?? [],
        assets = assets ?? {},
        actions = actions ?? {},
        actionDetails = actionDetails ?? {},
        pillars = pillars ??
            [
              pillarJson('S', 'Safety', 1),
              pillarJson('Q', 'Quality', 2),
              pillarJson('D', 'Delivery', 3),
              pillarJson('C', 'Cost', 4),
              pillarJson('P', 'People', 5),
            ],
        accounts = accounts ?? [],
        employeeLinkedAccounts = employeeLinkedAccounts ?? {},
        sites = sites ?? [],
        orgUnits = orgUnits ?? {},
        timezones = timezones ?? [],
        orgUnitSearchResults = orgUnitSearchResults ?? [],
        importOrgUnitsErrors = importOrgUnitsErrors ?? [],
        workOrders = workOrders ?? {},
        triageRequests = triageRequests ?? {},
        myRequests = myRequests ?? {},
        downtime = downtime ?? {},
        downtimeReasons = downtimeReasons ?? [],
        assigneeCandidates = assigneeCandidates ?? [],
        employees = employees ?? [],
        employeeDetails = employeeDetails ?? {},
        jobRoles = jobRoles ?? [],
        roles = roles ?? [],
        permissions = permissions ?? [],
        accountRoles = accountRoles ?? {},
        assessmentQuestions = assessmentQuestions ?? [],
        costRates = costRates ?? [],
        costRateScopes = costRateScopes ?? [],
        productCosts = productCosts ?? [],
        costableProducts = costableProducts ?? [],
        skills = skills ?? [],
        qualifiedEmployees = qualifiedEmployees ?? [],
        skillCoverage = skillCoverage ?? {},
        attendanceRecords = attendanceRecords ?? [],
        shiftInstances = shiftInstances ?? [],
        absenceReasons = absenceReasons ??
            [
              absenceReasonJson('SICK', 'Sickness'),
              absenceReasonJson('HOL', 'Annual leave', isPlanned: true, countsAsAbsenteeism: false),
            ],
        attendanceToConfirm = attendanceToConfirm ?? [],
        leaveRequestsMine = leaveRequestsMine ?? [],
        leaveRequestsToDecide = leaveRequestsToDecide ?? [],
        trainingRecords = trainingRecords ?? [],
        trainingToConfirm = trainingToConfirm ?? [],
        employeeWorkedHours = employeeWorkedHours ??
            {'days': const [], 'totals': {'scheduledMinutes': 0, 'workedMinutes': 0, 'overtimeMinutes': 0}},
        jobPlans = jobPlans ?? [],
        pmSchedules = pmSchedules ?? {},
        unitsOfMeasure = unitsOfMeasure ??
            [
              unitOfMeasureJson('H', 'Hour'),
              unitOfMeasureJson('EA', 'Each', dimension: 'count'),
            ],
        meters = meters ?? {},
        workOrderTasks = workOrderTasks ?? {},
        workOrderCosts = workOrderCosts ?? {},
        parts = parts ?? [],
        stores = stores ?? {},
        storeRows = storeRows ?? {},
        stock = stock ?? {},
        floor = floor ?? {'orgUnitId': '10', 'orgUnitName': 'Line 1', 'siteId': '1'},
        floorWorkOrders = floorWorkOrders ?? [],
        floorEmployee = floorEmployee ??
            {'id': '20', 'employeeNo': 'EMP-20', 'displayName': 'Tess Technician'},
        products = products ?? [],
        defectCodes = defectCodes ?? [],
        customers = customers ?? [],
        complaints = complaints ?? {},
        suppliers = suppliers ?? [],
        supplierNcrs = supplierNcrs ?? {},
        nonconformances = nonconformances ?? {},
        injuryTypes = injuryTypes ?? [],
        bodyParts = bodyParts ?? [],
        safetyIncidents = safetyIncidents ?? {},
        safetyObservations = safetyObservations ?? {},
        capas = capas ?? {},
        sectionDays = sectionDays ?? {},
        sectionAssets = sectionAssets ?? {},
        sectionAbnormalAssets = sectionAbnormalAssets ?? {},
        handovers = handovers ?? {},
        outputDeclarations = outputDeclarations ?? {},
        cartonQcDetails = cartonQcDetails ?? {},
        cartonQcLookups = cartonQcLookups ?? {},
        outputsMineOutsideReach = outputsMineOutsideReach ?? <String>{},
        kpis = kpis ?? [],
        kpiTargets = kpiTargets ?? {},
        kpiReviewRows = kpiReviewRows ?? [];

  /// `GET /api/kpi/catalogue` (ADR-0055) — the catalogue's rows as
  /// [kpiCatalogueRowJson] builds them. A successful `POST /api/kpi/catalogue`
  /// appends the KPI it was sent, so the Screen's re-read shows it.
  final List<Map<String, dynamic>> kpis;

  /// `GET /api/kpi/targets`, keyed by `kpi_id`, as [kpiTargetsJson] builds
  /// them. An unknown KPI is a 404 `KPI not found`, as the route sends.
  final Map<int, Map<String, dynamic>> kpiTargets;

  /// `GET /api/kpi/review` — the day's rows as [kpiReviewRowJson] builds them.
  /// A successful `POST /api/kpi/review` writes its entries into them (with
  /// `app_user` [kpiFakeAppUser]), so the Screen's re-read shows what was saved.
  final List<Map<String, dynamic>> kpiReviewRows;

  /// The `review_date` a read that carried no `date` answers (the Site's last
  /// working day on the real server). `'2026-10-30'` when null. A read that
  /// carried a `date` answers that date back, as the routes do.
  String? kpiReviewDate;

  /// The Site's today the server reports as `site_today` on a Review read.
  /// `'2026-10-30'` when null.
  String? kpiSiteToday;

  int kpiCatalogueStatus;
  String kpiCatalogueMessage;
  int kpiTargetsStatus;
  int kpiAddKpiStatus;
  String kpiAddKpiMessage;
  int kpiAddTargetStatus;
  String kpiAddTargetMessage;
  int kpiReviewStatus;
  int kpiSaveReviewStatus;
  String kpiSaveReviewMessage;

  /// The name the fake server writes as `app_user` on a saved Review — the
  /// real one writes the signed-in Account's display name.
  static const String kpiFakeAppUser = 'A B';

  /// Every KPI read's full URI, in the order it reached the wire (the
  /// recorded `requests` list carries the path and not the query).
  final List<Uri> kpiReads = [];

  /// The decoded body of every `POST /api/kpi/catalogue` that reached the wire.
  final List<Map<String, dynamic>> kpiPosts = [];

  /// The decoded body of every `POST /api/kpi/targets`.
  final List<Map<String, dynamic>> targetPosts = [];

  /// The decoded body of every `POST /api/kpi/review` — it carries the day as
  /// `date`, so a test can assert which day a save was for.
  final List<Map<String, dynamic>> reviewPosts = [];

  int _kpiSequence = 100;

  /// The KPI Module's routes (ADR-0055), or null for any other path.
  http.Response? _kpi(http.Request request) {
    final path = request.url.path;
    if (!path.startsWith('/api/kpi/')) return null;
    http.Response refusal(int status, String message) =>
        http.Response(jsonEncode({'message': message}), status);

    if (request.method == 'GET') {
      kpiReads.add(request.url);
      final query = request.url.queryParameters;
      final date = query['date'] ?? kpiReviewDate ?? '2026-10-30';
      if (path == '/api/kpi/catalogue') {
        if (kpiCatalogueStatus != 200) return refusal(kpiCatalogueStatus, kpiCatalogueMessage);
        return http.Response(
          jsonEncode({'site_id': int.tryParse(query['site_id'] ?? ''), 'review_date': date, 'kpis': kpis}),
          200,
          // UTF-8 as Express sends it: a Vietnamese title is not Latin-1.
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (path == '/api/kpi/targets') {
        if (kpiTargetsStatus != 200) return refusal(kpiTargetsStatus, 'The Targets are unavailable.');
        final targets = kpiTargets[int.tryParse(query['kpi_id'] ?? '')];
        if (targets == null) return refusal(404, 'KPI not found');
        return http.Response(jsonEncode(targets), 200);
      }
      if (path == '/api/kpi/review') {
        if (kpiReviewStatus != 200) return refusal(kpiReviewStatus, 'The KPI Review is unavailable.');
        return http.Response(jsonEncode({'review_date': date, 'site_today': kpiSiteToday ?? '2026-10-30', 'rows': kpiReviewRows}),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      }
      return http.Response('{}', 404);
    }

    final body = jsonDecode(request.body) as Map<String, dynamic>;
    if (path == '/api/kpi/catalogue') {
      kpiPosts.add(body);
      if (kpiAddKpiStatus != 201) return refusal(kpiAddKpiStatus, kpiAddKpiMessage);
      final kpiId = _kpiSequence++;
      kpis.add(
        kpiCatalogueRowJson(
          kpiId,
          body['kpi'] as String,
          body['title'] as String,
          unit: body['unit'] as String? ?? '',
          direction: body['direction'] as String,
          decimals: body['decimals'] as int,
          valueMeasure: body['value_measure'] as String?,
        ),
      );
      return http.Response(jsonEncode({'kpi_id': kpiId}), 201);
    }
    if (path == '/api/kpi/targets') {
      targetPosts.add(body);
      if (kpiAddTargetStatus != 201) return refusal(kpiAddTargetStatus, kpiAddTargetMessage);
      return http.Response(jsonEncode({'target_id': _kpiSequence++}), 201);
    }
    if (path == '/api/kpi/review') {
      reviewPosts.add(body);
      if (kpiSaveReviewStatus != 201) return refusal(kpiSaveReviewStatus, kpiSaveReviewMessage);
      final entries = body['entries'] as List<dynamic>;
      for (final raw in entries) {
        final entry = raw as Map<String, dynamic>;
        final index = kpiReviewRows.indexWhere((row) => row['kpi_id'] == entry['kpi_id']);
        if (index == -1) continue;
        kpiReviewRows[index] = {
          ...kpiReviewRows[index],
          'status': entry['status'],
          'observed': entry['observed'],
          'note': entry['note'],
          'app_user': kpiFakeAppUser,
          'entered_at': '${body['date']}T08:12:00.000Z',
        };
      }
      return http.Response(jsonEncode({'saved': entries.length, 'review_date': body['date']}), 201);
    }
    return http.Response('{}', 404);
  }

  /// `GET /api/production/sections/:orgUnitId/handovers` (issue #339) — a
  /// Section's production day, keyed by the Section's id, as
  /// [sectionDayJson] builds it. The fake answers the scripted day whatever
  /// `?date=` asked for; every read is in [productionReads] for a test to
  /// assert the day it asked for.
  final Map<String, Map<String, dynamic>> sectionDays;

  /// `GET /api/production/sections/:orgUnitId/assets` — a Section's active
  /// Assets, keyed by the Section's id.
  final Map<String, List<Map<String, dynamic>>> sectionAssets;

  /// The Assets each Section's shift instance flags as abnormal, as the server
  /// derives them from `downtime_events` (ADR-0065) — what a draft opened here
  /// answers as its `abnormalAssets`.
  final Map<String, List<Map<String, dynamic>>> sectionAbnormalAssets;

  /// Every Shift handover the fake holds, keyed by id, as
  /// [shiftHandoverJson] builds it. Each write changes the record and answers
  /// it whole, the way the real routes do.
  final Map<String, Map<String, dynamic>> handovers;

  /// `POST /api/production/handovers/:id/submit` — a status other than 200
  /// answers [submitHandoverRefusal] as the body (submit's
  /// `INCOMPLETE_HANDOVER` refusal, with its named gaps).
  int submitHandoverStatus;
  Map<String, dynamic>? submitHandoverRefusal;

  /// The latency the server would report once a handover is acknowledged —
  /// minutes from the shift's own start, which the fake does not compute.
  num acknowledgedLatencyMinutes;

  /// A shift's output declaration, keyed by the shift instance's id, as
  /// [outputDeclarationJson] builds it. A write answers it whole and records
  /// what was sent in [productionWrites]; the fake does not count bags itself —
  /// the count is the server's, and the test scripts the answer it wants.
  final Map<String, Map<String, dynamic>> outputDeclarations;

  /// `GET /api/production/outputs/mine` — the person's day, as [outputsMineJson]
  /// builds it. Reassigned by a test to change what the next read answers (a
  /// scan does not count bags itself). An Account with no Employee link and no
  /// `employeeId` in the query is refused 400 `EMPLOYEE_REQUIRED`, as the server
  /// does.
  Map<String, dynamic>? outputsMine;

  /// `GET /api/production/outputs/summary` — as [outputsSummaryJson] builds it;
  /// `format=csv` answers [outputsCsv] instead.
  Map<String, dynamic>? outputsSummary;

  /// Employee ids `GET /outputs/mine?employeeId=` refuses with a 403
  /// `OUTSIDE_GRANTED_ORG_UNITS`, as a caller whose reach does not cover them.
  final Set<String> outputsMineOutsideReach;
  String outputsCsv;

  /// A write's status and body when it is not a 201. 201 answers the scripted
  /// declaration with the carton the scan touched.
  int outputScanStatus;
  String outputScanMessage;
  String outputScanCode;

  /// How many bags the next carton a scan opens is expected to hold. The fake
  /// does not read the tem, so a test that wants a short carton says so here.
  int outputOpenedExpectedBags = 18;

  /// `GET /api/production/carton-qc/cartons` — the matrix, as
  /// [cartonQcMatrixJson] builds it. A read with `?date=` echoes that date back
  /// as the matrix's own `date`, as the server answers the day it was asked for;
  /// without one the scripted `date` stands for the plant's today. Every read is
  /// in [productionReads].
  Map<String, dynamic>? cartonQcMatrix;

  /// `GET /api/production/carton-qc/cartons/:id` — a carton's detail, as
  /// [cartonQcDetailJson] builds it, keyed by carton id.
  final Map<String, Map<String, dynamic>> cartonQcDetails;

  /// `GET /api/production/carton-qc/lookup?serial=` — the detail a scanned
  /// serial resolves to, keyed by the serial. A serial that is not here is a 404
  /// `SERIAL_NOT_FOUND`; one in [cartonQcCancelledSerials] a 409
  /// `CARTON_CANCELLED`.
  final Map<String, Map<String, dynamic>> cartonQcLookups;
  final Set<String> cartonQcCancelledSerials = {};

  /// `GET /api/production/carton-qc/measurements` — the measurement list, as
  /// [cartonQcMeasurementRowJson] builds each row. The fake filters them by
  /// `productCode` and `batch` as the server does, refuses a read with neither
  /// `from` nor `to` (400 `DATE_RANGE_REQUIRED`), and answers
  /// [cartonQcMeasurementsCsv] for `format=csv`. Every read is in
  /// [productionReads].
  final List<Map<String, dynamic>> cartonQcMeasurementRows = [];
  String cartonQcMeasurementsCsv = 'serial,result\r\n';

  /// When set, the next `POST /carton-qc/...` write is refused with this status
  /// and `{message, code}` and changes nothing (a 409 race, say). Cleared once
  /// used. Every write's body is recorded in [productionWrites].
  (int, String, String)? cartonQcWriteRefusal;
  int _cartonQcCheckIds = 900;

  /// Every Production read that reached the wire.
  final List<Uri> productionReads = [];

  /// Every Production write that reached the wire: method, path, decoded body
  /// (null for a DELETE) — so a test asserts what was sent, and what was not.
  final List<(String, String, Map<String, dynamic>?)> productionWrites = [];

  int _productionSequence = 0;

  Map<String, dynamic>? _shiftOf(String handoverId) {
    for (final day in sectionDays.values) {
      for (final shift in day['shifts'] as List<dynamic>) {
        final handover = (shift as Map<String, dynamic>)['handover'] as Map<String, dynamic>?;
        if (handover != null && handover['id'] == handoverId) return shift;
      }
    }
    return null;
  }

  Map<String, dynamic>? _assetOf(String orgUnitId, String assetId) {
    for (final asset in sectionAssets[orgUnitId] ?? const <Map<String, dynamic>>[]) {
      if (asset['id'] == assetId) return asset;
    }
    return null;
  }

  /// The Production Module's routes (issue #339), or null for any other path.
  http.Response? _production(http.Request request) {
    final path = request.url.path;
    const base = '/api/production';
    if (!path.startsWith('$base/')) return null;
    final segments = path.substring(base.length + 1).split('/');
    final method = request.method;
    Map<String, dynamic>? body;
    if (method != 'GET' && request.body.isNotEmpty) {
      body = jsonDecode(request.body) as Map<String, dynamic>;
    }
    http.Response answer(Map<String, dynamic> handover, [int status = 200]) =>
        http.Response(jsonEncode({'handover': handover}), status);

    // The carton QC writes: record a check (201, the check) and cancel one
    // (200, the check). Each changes the stored detail so a re-read shows it,
    // and each body is recorded in [productionWrites].
    if (segments.isNotEmpty && segments[0] == 'carton-qc' && method == 'POST') {
      productionWrites.add((method, path, body));
      const qcHeaders = {'content-type': 'application/json; charset=utf-8'};
      final refusal = cartonQcWriteRefusal;
      if (refusal != null) {
        cartonQcWriteRefusal = null;
        return http.Response(jsonEncode({'message': refusal.$2, 'code': refusal.$3}), refusal.$1, headers: qcHeaders);
      }
      if (segments.length == 4 && segments[1] == 'cartons' && segments[3] == 'checks') {
        final detail = cartonQcDetails[segments[2]];
        if (detail == null) {
          return http.Response(jsonEncode({'message': 'No carton', 'code': 'CARTON_NOT_FOUND'}), 404, headers: qcHeaders);
        }
        final check = cartonQcCheckJson(
          '${_cartonQcCheckIds++}',
          cartonId: segments[2],
          result: body?['result'] as String? ?? 'pass',
          note: body?['note'] as String?,
        );
        (detail['checks'] as List).add(check);
        return http.Response(jsonEncode(check), 201, headers: qcHeaders);
      }
      if (segments.length == 2 && segments[1] == 'measurements') {
        // Record a bag measurement (201, the measurement): the serial must be a
        // bag of a scripted carton, else 404, as the server answers.
        final serial = body?['serial'] as String?;
        for (final entry in cartonQcDetails.entries) {
          for (final bag in entry.value['bags'] as List) {
            if ((bag as Map<String, dynamic>)['serial'] != serial) continue;
            List<num> readings(Object? value) => [for (final n in value as List) n as num];
            Map<String, num> stats(List<num> values) {
              num round1(num n) => (n * 10).round() / 10;
              return {
                'min': round1(values.reduce((a, b) => a < b ? a : b)),
                'max': round1(values.reduce((a, b) => a > b ? a : b)),
                'avg': round1(values.reduce((a, b) => a + b) / values.length),
              };
            }

            final overlap = readings(body?['overlapMm']);
            final length = readings(body?['lengthMm']);
            final measurement = {
              ...cartonQcMeasurementJson(
                '${_cartonQcCheckIds++}',
                bagId: bag['id'] as String,
                cartonId: entry.key,
                result: body?['result'] as String? ?? 'pass',
                note: body?['note'] as String?,
                overlapMm: overlap,
                lengthMm: length,
              ),
              'overlapStats': stats(overlap),
              'lengthStats': stats(length),
            };
            (entry.value['measurements'] as List).add(measurement);
            return http.Response(jsonEncode(measurement), 201, headers: qcHeaders);
          }
        }
        return http.Response(
          jsonEncode({'message': 'No bag has that serial', 'code': 'SERIAL_NOT_FOUND'}),
          404,
          headers: qcHeaders,
        );
      }
      if (segments.length == 4 && segments[1] == 'measurements' && segments[3] == 'cancel') {
        for (final detail in cartonQcDetails.values) {
          final measurements = detail['measurements'] as List;
          for (var i = 0; i < measurements.length; i++) {
            final measurement = measurements[i] as Map<String, dynamic>;
            if (measurement['id'] != segments[2]) continue;
            final cancelled = {
              ...measurement,
              'status': 'cancelled',
              'cancelledAt': '2026-06-08T04:00:00.000Z',
              'cancelledByAccountId': '9',
              'cancelledByName': 'Quynh Inspector',
              'cancelReason': body?['reason'],
            };
            measurements[i] = cancelled;
            return http.Response(jsonEncode(cancelled), 200, headers: qcHeaders);
          }
        }
        return http.Response(
          jsonEncode({'message': 'No measurement', 'code': 'MEASUREMENT_NOT_FOUND'}),
          404,
          headers: qcHeaders,
        );
      }
      if (segments.length == 4 && segments[1] == 'checks' && segments[3] == 'cancel') {
        for (final detail in cartonQcDetails.values) {
          final checks = detail['checks'] as List;
          for (var i = 0; i < checks.length; i++) {
            final check = checks[i] as Map<String, dynamic>;
            if (check['id'] != segments[2]) continue;
            final cancelled = cartonQcCheckJson(
              segments[2],
              cartonId: check['cartonId'] as String,
              result: check['result'] as String,
              note: check['note'] as String?,
              status: 'cancelled',
              cancelReason: body?['reason'] as String?,
            );
            checks[i] = cancelled;
            return http.Response(jsonEncode(cancelled), 200, headers: qcHeaders);
          }
        }
        return http.Response(jsonEncode({'message': 'No QC check', 'code': 'CHECK_NOT_FOUND'}), 404, headers: qcHeaders);
      }
    }

    // The carton QC check (issue #673): the matrix, a lookup by one scanned
    // serial, and a carton's detail. Reads are recorded in [productionReads].
    if (segments.isNotEmpty && segments[0] == 'carton-qc' && method == 'GET') {
      productionReads.add(request.url);
      const qcHeaders = {'content-type': 'application/json; charset=utf-8'};
      if (segments.length == 2 && segments[1] == 'cartons') {
        final matrix = cartonQcMatrix;
        if (matrix == null) return http.Response(jsonEncode({'message': 'Not scripted'}), 404);
        final asked = request.url.queryParameters['date'];
        return http.Response(
          jsonEncode(asked == null ? matrix : {...matrix, 'date': asked}),
          200,
          headers: qcHeaders,
        );
      }
      if (segments.length == 2 && segments[1] == 'measurements') {
        final query = request.url.queryParameters;
        if (query['from'] == null && query['to'] == null) {
          return http.Response(
            jsonEncode({'message': 'Give a date range', 'code': 'DATE_RANGE_REQUIRED'}),
            400,
            headers: qcHeaders,
          );
        }
        if (query['format'] == 'csv') {
          return http.Response.bytes(
            [0xEF, 0xBB, 0xBF, ...utf8.encode(cartonQcMeasurementsCsv)],
            200,
            headers: {'content-type': 'text/csv; charset=utf-8'},
          );
        }
        final rows = [
          for (final row in cartonQcMeasurementRows)
            if ((query['productCode'] == null || row['productCode'] == query['productCode']) &&
                (query['batch'] == null || row['batch'] == query['batch']))
              row,
        ];
        return http.Response(jsonEncode({'rows': rows}), 200, headers: qcHeaders);
      }
      if (segments.length == 2 && segments[1] == 'lookup') {
        final serial = request.url.queryParameters['serial'] ?? '';
        if (cartonQcCancelledSerials.contains(serial)) {
          return http.Response(
            jsonEncode({'message': 'This carton was cancelled', 'code': 'CARTON_CANCELLED'}),
            409,
            headers: qcHeaders,
          );
        }
        final detail = cartonQcLookups[serial];
        if (detail == null) {
          return http.Response(
            jsonEncode({'message': 'No carton or bag was found with that serial', 'code': 'SERIAL_NOT_FOUND'}),
            404,
            headers: qcHeaders,
          );
        }
        return http.Response(jsonEncode(detail), 200, headers: qcHeaders);
      }
      if (segments.length == 3 && segments[1] == 'cartons') {
        final detail = cartonQcDetails[segments[2]];
        if (detail == null) {
          return http.Response(
            jsonEncode({'message': 'No carton with that id was found', 'code': 'CARTON_NOT_FOUND'}),
            404,
            headers: qcHeaders,
          );
        }
        return http.Response(jsonEncode(detail), 200, headers: qcHeaders);
      }
    }

    // The output declaration (the "khai báo sản lượng" card): one read, two
    // scans. A write answers the scripted declaration whole, with the carton
    // the scan touched, and every write's body is recorded for the test.
    //
    // Its answers carry a UTF-8 content type because the record names people:
    // `http.Response(body)` would encode a Vietnamese name as Latin-1 and the
    // client would refuse the body, which is not a failure the app has.
    const jsonHeaders = {'content-type': 'application/json; charset=utf-8'};
    if (segments.length == 2 && segments[0] == 'outputs' && method == 'GET') {
      productionReads.add(request.url);
      if (segments[1] == 'mine') {
        if (outputsMineOutsideReach.contains(request.url.queryParameters['employeeId'])) {
          return http.Response(
            jsonEncode({
              'message': 'That person works outside the Org Units you may act in',
              'code': 'OUTSIDE_GRANTED_ORG_UNITS',
            }),
            403,
            headers: jsonHeaders,
          );
        }
        if (selfEmployeeId == null && request.url.queryParameters['employeeId'] == null) {
          return http.Response(
            jsonEncode({'message': 'This Account is not linked to an Employee', 'code': 'EMPLOYEE_REQUIRED'}),
            400,
            headers: jsonHeaders,
          );
        }
        final mine = outputsMine;
        if (mine == null) return http.Response(jsonEncode({'message': 'Not scripted'}), 404);
        return http.Response(jsonEncode(mine), 200, headers: jsonHeaders);
      }
      if (segments[1] == 'summary') {
        if (request.url.queryParameters['format'] == 'csv') {
          return http.Response.bytes(
            [0xEF, 0xBB, 0xBF, ...utf8.encode(outputsCsv)],
            200,
            headers: {'content-type': 'text/csv; charset=utf-8'},
          );
        }
        final summary = outputsSummary;
        if (summary == null) return http.Response(jsonEncode({'message': 'Not scripted'}), 404);
        return http.Response(jsonEncode(summary), 200, headers: jsonHeaders);
      }
    }
    if (segments.length >= 5 &&
        segments[0] == 'sections' &&
        segments[2] == 'shift-instances' &&
        segments[4] == 'outputs') {
      if (method == 'GET') productionReads.add(request.url);
      final declaration = outputDeclarations[segments[3]];
      if (declaration == null) {
        return http.Response(jsonEncode({'message': 'Shift instance not found'}), 404);
      }
      if (method == 'GET') {
        return http.Response(jsonEncode(declaration), 200, headers: jsonHeaders);
      }

      productionWrites.add((method, path, body));
      if (outputScanStatus != 201) {
        return http.Response(
          jsonEncode({'message': outputScanMessage, 'code': outputScanCode}),
          outputScanStatus,
          headers: jsonHeaders,
        );
      }
      // Cancelling a carton (`POST …/outputs/cartons/:id/cancel`): the carton
      // stays, marked, in the scripted declaration and in the person's own day,
      // so the next read shows it as history. The totals are scripted, never
      // counted here.
      if (segments.length == 8 && segments[5] == 'cartons' && segments[7] == 'cancel') {
        final cartonId = segments[6];
        void mark(Object? list) {
          if (list is! List<dynamic>) return;
          for (final carton in list.cast<Map<String, dynamic>>()) {
            if (carton['id'] != cartonId) continue;
            carton['status'] = 'cancelled';
            carton['cancelledAt'] = '2026-05-05T02:30:00.000Z';
            carton['cancelledByDisplayName'] = 'Lê Văn Giám';
            carton['cancelReason'] = body?['reason'];
          }
        }

        mark(declaration['cartons']);
        mark(outputsMine?['cartons']);
        return http.Response(jsonEncode(declaration), 200, headers: jsonHeaders);
      }
      // The carton count is the server's, and the fake keeps it the way the
      // server does: a bag raises `scannedBags` of its carton by one and the
      // carton is `complete` the moment that reaches `expectedBags`; a carton
      // open appends a new open carton. The scripted declaration is changed in
      // place, so the next scan counts on from this one.
      final cartons = [...(declaration['cartons'] as List<dynamic>).cast<Map<String, dynamic>>()];
      declaration['cartons'] = cartons;
      final scanned = Map<String, dynamic>.from(declaration);
      if (segments.length == 6 && segments[5] == 'bags') {
        final asked = body?['cartonId'];
        Map<String, dynamic>? carton;
        for (final candidate in cartons) {
          final fits = asked != null ? candidate['id'] == asked : candidate['status'] == 'open';
          if (fits) {
            carton = candidate;
            break;
          }
        }
        if (carton == null || carton['status'] == 'complete') {
          return http.Response(
            jsonEncode({
              'message': carton == null ? 'No open carton for this bag' : 'This carton is already full',
              'code': carton == null ? 'NO_OPEN_CARTON_FOR_EMPLOYEE' : 'CARTON_ALREADY_COMPLETE',
            }),
            409,
            headers: jsonHeaders,
          );
        }
        carton['scannedBags'] = (carton['scannedBags'] as int) + 1;
        final complete = carton['scannedBags'] == carton['expectedBags'];
        if (complete) {
          carton['status'] = 'complete';
          carton['completedAt'] = '2026-05-05T01:30:00.000Z';
        }
        scanned['carton'] = carton;
        scanned['cartonId'] = carton['id'];
        scanned['cartonComplete'] = complete;
      } else {
        final opened = outputCartonJson(
          'n${++_productionSequence}',
          expectedBags: outputOpenedExpectedBags,
          labelId: 'L$_productionSequence',
        );
        cartons.add(opened);
        scanned['cartons'] = cartons;
        scanned['carton'] = opened;
      }
      return http.Response(jsonEncode(scanned), 201, headers: jsonHeaders);
    }

    if (method == 'GET') {
      productionReads.add(request.url);
      if (segments.length == 3 && segments[0] == 'sections' && segments[2] == 'handovers') {
        final day = sectionDays[segments[1]];
        if (day == null) return http.Response(jsonEncode({'message': 'Org Unit not found'}), 404);
        return http.Response(jsonEncode(day), 200);
      }
      if (segments.length == 3 && segments[0] == 'sections' && segments[2] == 'assets') {
        return http.Response(
          jsonEncode({
            'section': {'id': segments[1]},
            'assets': sectionAssets[segments[1]] ?? const [],
          }),
          200,
        );
      }
      if (segments.length == 2 && segments[0] == 'handovers') {
        final handover = handovers[segments[1]];
        if (handover == null) return http.Response(jsonEncode({'message': 'Shift handover not found'}), 404);
        return answer(handover);
      }
      return http.Response('{}', 404);
    }

    productionWrites.add((method, path, body));

    if (method == 'POST' && segments.length == 1 && segments[0] == 'handovers') {
      final orgUnitId = body!['orgUnitId'] as String;
      final shiftInstanceId = body['shiftInstanceId'] as String;
      final id = 'h${++_productionSequence}';
      final handover = shiftHandoverJson(
        id,
        orgUnitId: orgUnitId,
        shiftInstanceId: shiftInstanceId,
        // The opening read carries the derivation the Machines block seeds
        // itself from (ADR-0065).
        abnormalAssets: sectionAbnormalAssets[orgUnitId] ?? const [],
      );
      handovers[id] = handover;
      return answer(handover, 201);
    }

    if (segments.length < 2 || segments[0] != 'handovers') return http.Response('{}', 404);
    final handover = handovers[segments[1]];
    if (handover == null) return http.Response(jsonEncode({'message': 'Shift handover not found'}), 404);
    final rest = segments.sublist(2);

    if (method == 'PATCH' && rest.isEmpty) {
      handover.addAll(body!);
      return answer(handover);
    }
    if (method == 'PUT' && rest.length == 2 && rest[0] == 'machine-lines') {
      final asset = _assetOf(handover['orgUnitId'] as String, rest[1]) ?? {'id': rest[1], 'code': '', 'name': ''};
      final lines = (handover['machineLines'] as List<dynamic>)
        ..removeWhere((line) => (line as Map<String, dynamic>)['assetId'] == rest[1]);
      lines.add({
        'id': 'ml${++_productionSequence}',
        'assetId': rest[1],
        'assetCode': asset['code'],
        'assetName': asset['name'],
        ...body!,
      });
      return answer(handover);
    }
    if (method == 'POST' && rest.length == 1 && rest[0] == 'change-points') {
      final dimension = body!['dimension'] as String;
      final grouped = handover['changePoints'] as Map<String, dynamic>;
      (grouped[dimension] as List<dynamic>).add(
        changePointJson(
          'cp${++_productionSequence}',
          dimension: dimension,
          description: body['description'] as String,
          watchNote: body['watchNote'] as String,
        ),
      );
      return answer(handover, 201);
    }
    if (method == 'DELETE' && rest.length == 2 && rest[0] == 'change-points') {
      for (final group in (handover['changePoints'] as Map<String, dynamic>).values) {
        (group as List<dynamic>).removeWhere((point) => (point as Map<String, dynamic>)['id'] == rest[1]);
      }
      return answer(handover);
    }
    if (method == 'POST' && rest.length == 1 && rest[0] == 'actions') {
      final open = handover['openActions'] as List<dynamic>;
      final action = open.cast<Map<String, dynamic>>().firstWhere((each) => each['id'] == body!['actionId']);
      open.remove(action);
      (handover['actions'] as List<dynamic>).add({
        'id': 'l${++_productionSequence}',
        'disposition': body!['disposition'],
        'ownerEmployeeId': body['ownerEmployeeId'],
        'ownerName': null,
        'closureNote': body['closureNote'],
        'ageShifts': body['disposition'] == 'closed' ? 0 : 1,
        'action': action,
      });
      return answer(handover, 201);
    }
    if (method == 'POST' && rest.length == 1 && rest[0] == 'submit') {
      if (submitHandoverStatus != 200) {
        return http.Response(jsonEncode(submitHandoverRefusal ?? const {}), submitHandoverStatus);
      }
      handover['status'] = 'submitted';
      handover['submittedAt'] = '2026-05-06T07:05:00Z';
      return answer(handover);
    }
    if (method == 'POST' && rest.length == 1 && rest[0] == 'acknowledge') {
      handover['status'] = 'acknowledged';
      handover['acknowledgedAt'] = '2026-05-06T08:35:00Z';
      handover['acknowledgementNote'] = body!['note'];
      for (final result in body['changePointResults'] as List<dynamic>) {
        final answered = result as Map<String, dynamic>;
        for (final group in (handover['changePoints'] as Map<String, dynamic>).values) {
          for (final point in (group as List<dynamic>).cast<Map<String, dynamic>>()) {
            if (point['id'] == answered['changePointId']) {
              point['watchResult'] = answered['result'];
              point['watchResultNote'] = answered['note'];
            }
          }
        }
      }
      // The day the board reads again: the live handover acknowledged, its
      // latency the server's, and the unacknowledged exception gone.
      final shift = _shiftOf(handover['id'] as String);
      if (shift != null) {
        final summary = shift['handover'] as Map<String, dynamic>;
        summary['status'] = 'acknowledged';
        summary['acknowledgedAt'] = handover['acknowledgedAt'];
        shift['acknowledgementLatencyMinutes'] = acknowledgedLatencyMinutes;
        (shift['exceptions'] as List<dynamic>).remove('unacknowledged');
      }
      return answer(handover);
    }
    return http.Response('{}', 404);
  }

  /// `GET /api/quality/products` (issue #203) — the Product catalogue.
  List<Map<String, dynamic>> products;

  int productsStatus;

  /// `POST /api/quality/products` (administrator only).
  int createProductStatus;
  String createProductMessage;

  /// `PATCH /api/quality/products/:id` (administrator only).
  int updateProductStatus;
  String updateProductMessage;

  /// Every Product create body that actually reached the wire, decoded — so a
  /// test can assert exactly one request was sent and what it carried.
  final List<Map<String, dynamic>> productPosts = [];

  /// Every Product correction body that actually reached the wire, as
  /// `(id, body)` — so a test can assert that a correction sent only the field
  /// that changed, and that a non-administrator's Screen sent nothing at all.
  final List<(String, Map<String, dynamic>)> productPatches = [];

  /// Every Product list request's query parameters, in the order they reached
  /// the wire — `includeInactive` and `search` carried through exactly as sent,
  /// so a test proves what the Screen asked for rather than what the Fake Wire
  /// happened to apply.
  final List<Map<String, String>> productListRequests = [];

  /// `GET /api/quality/defect-codes`.
  List<Map<String, dynamic>> defectCodes;

  int defectCodesStatus;

  /// `POST /api/quality/defect-codes` (administrator only).
  int createDefectCodeStatus;
  String createDefectCodeMessage;

  /// `PATCH /api/quality/defect-codes/:id` (administrator only).
  int updateDefectCodeStatus;
  String updateDefectCodeMessage;

  /// Every Defect code create body that actually reached the wire, decoded.
  final List<Map<String, dynamic>> defectCodePosts = [];

  /// Every Defect code correction body that actually reached the wire, as
  /// `(id, body)`.
  final List<(String, Map<String, dynamic>)> defectCodePatches = [];

  /// Every Defect code list request's query parameters.
  final List<Map<String, String>> defectCodeListRequests = [];

  /// `GET /api/quality/customers` (issue #214) — the Customer list.
  List<Map<String, dynamic>> customers;
  int customersStatus;

  /// `POST /api/quality/customers` (administrator only).
  int createCustomerStatus;
  String createCustomerMessage;

  /// `PATCH /api/quality/customers/:id` (administrator only).
  int updateCustomerStatus;
  String updateCustomerMessage;

  /// Every Customer create body that reached the wire, decoded.
  final List<Map<String, dynamic>> customerPosts = [];

  /// Every Customer correction body that reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> customerPatches = [];

  /// Every Customer list request's query parameters.
  final List<Map<String, String>> customerListRequests = [];

  /// `GET /api/quality/sites/:siteId/complaints` (issue #214) — the register,
  /// keyed by Site id. The wire applies the two filters the address takes:
  /// `status`, and `orgUnitId` with everything beneath it (by walking the same
  /// `orgUnits` fixture the Non-conformance register uses).
  Map<String, List<Map<String, dynamic>>> complaints;
  int complaintsStatus;

  /// `GET /api/quality/complaints/:id` — the record's own read. A status other
  /// than 200 answers that status with a message, so a test can pump a failed
  /// read and assert what the page still carries.
  int complaintDetailStatus;

  bool complaintsTruncated;

  /// `POST /api/quality/sites/:siteId/complaints` — recording one.
  int createComplaintStatus;
  String createComplaintMessage;

  /// `POST /api/quality/complaints/:id/respond` — closing it with its
  /// response.
  int respondToComplaintStatus;
  String respondToComplaintMessage;

  /// `POST /api/quality/complaints/:id/nonconformance` — recording the record
  /// that controls the complained-of product.
  int complaintNonconformanceStatus;
  String complaintNonconformanceMessage;

  /// `POST /api/quality/complaints/:id/link` — linking an existing one.
  int linkComplaintStatus;
  String linkComplaintMessage;

  /// Every complaint record body that reached the wire, decoded.
  final List<Map<String, dynamic>> complaintPosts = [];

  /// Every complaint response body, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> complaintResponds = [];

  /// Every record-from-complaint body, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> complaintNonconformancePosts = [];

  /// Every link body, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> complaintLinks = [];

  /// Every complaint list request's query parameters, in the order they reached
  /// the wire — so a test proves what the Screen asked for rather than what
  /// this Fake Wire happened to apply.
  final List<Map<String, String>> complaintListRequests = [];

  /// Every complaint detail read's path, in order.
  final List<String> complaintReads = [];

  /// `GET /api/quality/suppliers` (issue #215) — the Supplier list.
  List<Map<String, dynamic>> suppliers;
  int suppliersStatus;

  /// `POST /api/quality/suppliers` (administrator only).
  int createSupplierStatus;
  String createSupplierMessage;

  /// `PATCH /api/quality/suppliers/:id` (administrator only).
  int updateSupplierStatus;
  String updateSupplierMessage;

  /// Every Supplier create body that reached the wire, decoded.
  final List<Map<String, dynamic>> supplierPosts = [];

  /// Every Supplier correction body that reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> supplierPatches = [];

  /// Every Supplier list request's query parameters.
  final List<Map<String, String>> supplierListRequests = [];

  /// `GET /api/quality/sites/:siteId/supplier-ncrs` (issue #215) — the register,
  /// keyed by Site id. The wire applies the three filters the address takes:
  /// `status`, `supplierId`, and `orgUnitId` with everything beneath it (by
  /// walking the same `orgUnits` fixture the Non-conformance register uses).
  Map<String, List<Map<String, dynamic>>> supplierNcrs;
  int supplierNcrsStatus;

  /// `GET /api/quality/supplier-ncrs/:id` — the record's own read, failing on
  /// any status but 200. See [complaintDetailStatus].
  int supplierNcrDetailStatus;

  bool supplierNcrsTruncated;

  /// `POST /api/quality/sites/:siteId/supplier-ncrs` — recording one.
  int createSupplierNcrStatus;
  String createSupplierNcrMessage;

  /// `POST /api/quality/supplier-ncrs/:id/disposition` — the Supplier's
  /// disposition and what was recovered.
  int supplierNcrDispositionStatus;
  String supplierNcrDispositionMessage;

  /// `POST /api/quality/supplier-ncrs/:id/close` — the one transition.
  int supplierNcrCloseStatus;
  String supplierNcrCloseMessage;

  /// `POST /api/quality/supplier-ncrs/:id/nonconformance` — recording the record
  /// that controls the received lot.
  int supplierNcrNonconformanceStatus;
  String supplierNcrNonconformanceMessage;

  /// `POST /api/quality/supplier-ncrs/:id/link` — linking an existing one.
  int linkSupplierNcrStatus;
  String linkSupplierNcrMessage;

  /// Every supplier NCR record body that reached the wire, decoded.
  final List<Map<String, dynamic>> supplierNcrPosts = [];

  /// Every disposition body, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> supplierNcrDispositions = [];

  /// Every close, as the id it named.
  final List<String> supplierNcrCloses = [];

  /// Every record-from-NCR body, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> supplierNcrNonconformancePosts = [];

  /// Every link body, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> supplierNcrLinks = [];

  /// Every supplier NCR list request's query parameters, in the order they
  /// reached the wire — so a test proves what the Screen asked for rather than
  /// what this Fake Wire happened to apply.
  final List<Map<String, String>> supplierNcrListRequests = [];

  /// Every supplier NCR detail read's path, in order.
  final List<String> supplierNcrReads = [];

  /// `GET /api/quality/sites/:siteId/nonconformances` (issue #205) — the
  /// register, keyed by Site id.
  ///
  /// The wire applies the filters it has enough on a row to honour honestly:
  /// `orgUnitId` (the row's own Org Unit or any descendant of it, by walking
  /// the `orgUnits` fixture), `status`, `defectCodeId`, `productId`,
  /// `severity` and the production-day range. `serve` is a client-side read
  /// filter, and what the *Screen* asked for is asserted from
  /// [nonconformanceListRequests] rather than from this.
  Map<String, List<Map<String, dynamic>>> nonconformances;
  int nonconformancesStatus;
  bool nonconformancesTruncated;

  /// `POST /api/quality/sites/:siteId/nonconformances` — recording one. A
  /// refusal is scripted with [createNonconformanceStatus], the shape every
  /// other write's `status` field keeps.
  int createNonconformanceStatus;
  String createNonconformanceMessage;

  /// `PATCH /api/quality/nonconformances/:id` — raising the severity and
  /// recording containment.
  int changeNonconformanceStatus;
  String changeNonconformanceMessage;

  /// `POST /api/quality/nonconformances/:id/quantity` — increasing the
  /// affected quantity.
  int increaseNonconformanceQuantityStatus;
  String increaseNonconformanceQuantityMessage;

  /// The five writes issue #206 adds — the Disposition, the Concession, the
  /// lowered severity, the reopen and the cancel. One refusal pair for all
  /// five: a test scripts the answer the API would give (a 409 for a
  /// Disposition larger than what is undecided, a 403 for a caller without
  /// Quality authority) and points it at whichever address it is about.
  int recordNonconformanceActStatus;
  String recordNonconformanceActMessage;

  /// Every Non-conformance list request's query parameters, in the order they
  /// reached the wire — so a test proves what the Screen asked for (which
  /// filters, and only the filters that are set) rather than what this Fake
  /// Wire happened to apply.
  final List<Map<String, String>> nonconformanceListRequests = [];

  /// Every Non-conformance detail read's path, in order — `GET
  /// /api/quality/nonconformances/:id`, so a test can prove which record the
  /// Screen went and read.
  final List<String> nonconformanceReads = [];

  /// Every recording body that actually reached the wire, decoded.
  final List<Map<String, dynamic>> nonconformancePosts = [];

  /// Every change body that reached the wire, as `(id, body)` — a severity
  /// raising or a containment, never both in one request.
  final List<(String, Map<String, dynamic>)> nonconformancePatches = [];

  /// Every quantity body that reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> nonconformanceQuantityPosts = [];

  /// Every Disposition body that reached the wire, as `(id, body)` (issue
  /// #206) — a record against an id, never the register.
  final List<(String, Map<String, dynamic>)> nonconformanceDispositionPosts = [];

  /// Every Concession body that reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> nonconformanceConcessionPosts = [];

  /// Every lowered-severity body that reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> nonconformanceLowerSeverityPosts = [];

  /// Every reopen body that reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> nonconformanceReopenPosts = [];

  /// Every cancel body that reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> nonconformanceCancelPosts = [];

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

  int _nextSafetyObservationId = 2000;

  /// The production day a Safety observation row is filed against — mirrors
  /// [_safetyIncidentDayOf] exactly.
  String _safetyObservationDayOf(Map<String, dynamic> row) {
    final productionDate = row['productionDate'] as String?;
    if (productionDate != null && productionDate.isNotEmpty) return productionDate;
    final observedAt = row['observedAt'] as String?;
    if (observedAt == null || observedAt.length < 10) return '';
    return observedAt.substring(0, 10);
  }

  /// Worst-first by severity potential, mirroring the server's own
  /// `array_position` ordering in `listSafetyObservations`.
  static const List<String> _severityPotentialOrder = ['low', 'medium', 'high', 'fatal'];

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
      for (final entry in orgUnits.entries) {
        final parent = entry.key;
        if (parent == null || !found.contains(parent)) continue;
        for (final child in entry.value) {
          if (found.add(child['id'] as String)) grew = true;
        }
      }
    }
    return found;
  }

  int _nextSafetyIncidentId = 1000;

  /// The production day a Safety incident row is filed against — mirrors
  /// [_nonconformanceDayOf] exactly.
  String _safetyIncidentDayOf(Map<String, dynamic> row) {
    final productionDate = row['productionDate'] as String?;
    if (productionDate != null && productionDate.isNotEmpty) return productionDate;
    final occurredAt = row['occurredAt'] as String?;
    if (occurredAt == null || occurredAt.length < 10) return '';
    return occurredAt.substring(0, 10);
  }

  /// Looks a Non-conformance up by id across every Site's list, which is what
  /// the detail route does — a record read by address, not by Site.
  Map<String, dynamic>? nonconformanceById(String id) {
    for (final rows in nonconformances.values) {
      for (final row in rows) {
        if (row['id'] == id) return row;
      }
    }
    return null;
  }

  /// [orgUnitId] and every Org Unit beneath it, read off the `orgUnits`
  /// fixture (keyed by parent id) — what `?orgUnitId=` means on the real
  /// register, where the narrowing is the baseline's own ltree walk
  /// (`ou.path <@ $path`).
  Set<String> nonconformanceOrgUnitScope(String orgUnitId) {
    final found = <String>{orgUnitId};
    var grew = true;
    while (grew) {
      grew = false;
      for (final entry in orgUnits.entries) {
        final parent = entry.key;
        if (parent == null || !found.contains(parent)) continue;
        for (final child in entry.value) {
          if (found.add(child['id'] as String)) grew = true;
        }
      }
    }
    return found;
  }

  final String role;

  /// What `/me` reports as this caller's own Org Unit scope (issue #43).
  final Map<String, dynamic>? orgUnitScope;

  /// `GET /api/maintenance/sites/:siteId/assets`, keyed by Site id.
  Map<String, List<Map<String, dynamic>>> assets;
  int assetsStatus;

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

  /// The Non-conformance rows a link answers with, keyed by Concern id — what
  /// a test scripts the Concern's own read to show after a link. The fake
  /// appends to a stored detail when it can, and this is the escape hatch for
  /// a case where the stored detail is not the one under test.
  Map<String, List<Map<String, dynamic>>> linkedNonconformances = {};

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
    for (final employee in employees) {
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

  /// `POST /api/maintenance/assets`.
  int createAssetStatus;
  String createAssetMessage;

  /// Every Asset body that actually reached the wire, decoded — so a test can
  /// assert that exactly one request was sent and what Org Unit it carried.
  final List<Map<String, dynamic>> assetPosts = [];

  /// `PATCH /api/maintenance/assets/:id` — retiring, reinstating, nesting and
  /// detaching all land here (issue #61).
  int patchAssetStatus;
  String patchAssetMessage;

  /// Every Asset PATCH that actually reached the wire, as `(id, body)` — so a
  /// test can assert exactly one request was sent and what it carried.
  final List<(String, Map<String, dynamic>)> assetPatches = [];

  /// When set, an Asset PATCH hangs until the test completes it — the same
  /// device [patchGate] uses for Accounts, needed to prove a second row
  /// action while this one is in flight is reported rather than dropped.
  Completer<void>? assetPatchGate;

  /// When set, an Asset listing hangs until the test completes it.
  Completer<void>? assetsGate;

  /// `GET /api/maintenance/sites/:siteId/work-orders`, keyed by Site id.
  Map<String, List<Map<String, dynamic>>> workOrders;
  int workOrdersStatus;

  /// Overrides [workOrders] for one particular `(siteId, orgUnitId)` narrow,
  /// keyed as `'$siteId|$orgUnitId'` — set by a test that wants to prove a
  /// narrowed request answers with a different list than the whole Site's,
  /// distinct from a test that only cares whether `orgUnitId` was sent.
  final Map<String, List<Map<String, dynamic>>> workOrdersByFilter = {};

  /// Every Work order request as `(siteId, orgUnitId, includeHistory)`, so a
  /// test can prove the filter — and the history opt-in (issue #63) — was
  /// actually sent, or not, as the caller chose.
  final List<(String, String?, bool)> workOrderRequests = [];

  /// When set, a Work order listing hangs until the test completes it — the
  /// same device [assetsGate] uses, needed to prove the list shows its own
  /// placeholders while a read is still in flight.
  Completer<void>? workOrdersGate;

  /// `POST /api/maintenance/work-orders`.
  int createWorkOrderStatus;
  String createWorkOrderMessage;

  /// Every Work order body that actually reached the wire, decoded — so a
  /// test can assert exactly one request was sent and what it carried.
  final List<Map<String, dynamic>> workOrderPosts = [];

  /// `GET /api/people/employees/assignee-candidates` (issue #62).
  List<Map<String, dynamic>> assigneeCandidates;
  int assigneeCandidatesStatus;

  /// `PUT /api/maintenance/work-orders/:id/assignee`.
  int assignWorkOrderStatus;
  String assignWorkOrderMessage;

  /// Every assign request that actually reached the wire, as `(id, body)` —
  /// so a test can assert exactly one request was sent and what Employee it
  /// carried.
  final List<(String, Map<String, dynamic>)> workOrderAssignRequests = [];

  /// When set, an assign hangs until the test completes it — the same device
  /// [assetPatchGate] uses, needed to prove the assign action is not offered
  /// a second time while one is already in flight.
  Completer<void>? workOrderAssignGate;

  /// `POST /api/maintenance/work-orders/:id/start` (issue #63).
  int startWorkOrderStatus;
  String startWorkOrderMessage;

  /// `POST /api/maintenance/work-orders/:id/complete`.
  int completeWorkOrderStatus;
  String completeWorkOrderMessage;

  /// `POST /api/maintenance/work-orders/:id/cancel`.
  int cancelWorkOrderStatus;
  String cancelWorkOrderMessage;

  /// Every Work order id started, in the order the requests actually reached
  /// the wire — so a test can assert exactly one request was sent.
  final List<String> workOrderStarts = [];

  /// Every complete request that actually reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> workOrderCompletions = [];

  /// Every cancel request that actually reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> workOrderCancellations = [];

  /// When set, a start/complete/cancel hangs until the test completes it —
  /// one gate for all three transitions, the same shape [workOrderAssignGate]
  /// uses, needed to prove no transition is offered a second time while one
  /// is already in flight.
  Completer<void>? workOrderTransitionGate;

  /// `GET /api/maintenance/sites/:siteId/requests` — the triage queue, keyed
  /// by Site id.
  Map<String, List<Map<String, dynamic>>> triageRequests;
  int requestsStatus;

  /// Every triage-queue read's Site id, in the order it reached the wire.
  final List<String> triageRequestSites = [];

  /// When set, a triage-queue read hangs until the test completes it — the
  /// same device [workOrdersGate] uses, needed to prove the queue shows its
  /// own placeholders while a read is still in flight. Also gates the return
  /// from a triage action, since those routes update [triageRequests].
  Completer<void>? requestsGate;

  /// When set, a Request accept hangs until the test completes it — to hold a
  /// triage act open and read the row's controls while it is in flight.
  Completer<void>? requestAcceptGate;

  /// `GET /api/maintenance/sites/:siteId/requests/mine` — the caller's own
  /// Requests, keyed by Site id.
  Map<String, List<Map<String, dynamic>>> myRequests;
  int myRequestsStatus;

  /// Every my-requests read's Site id, in the order it reached the wire.
  final List<String> myRequestSites = [];

  /// When set, a my-requests read hangs until the test completes it.
  Completer<void>? myRequestsGate;

  /// `POST /api/maintenance/requests`.
  int createRequestStatus;
  String createRequestMessage;

  /// Every Request body that actually reached the wire, decoded — so a test
  /// can assert exactly one request was sent and what it carried.
  final List<Map<String, dynamic>> requestPosts = [];

  /// `POST /api/maintenance/requests/:id/accept`.
  int acceptRequestStatus;
  String acceptRequestMessage;

  /// Every accept request that actually reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> requestAccepts = [];

  /// `POST /api/maintenance/requests/:id/decline`.
  int declineRequestStatus;
  String declineRequestMessage;

  /// Every decline request that actually reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> requestDeclines = [];

  /// `POST /api/maintenance/requests/:id/duplicate`.
  int duplicateRequestStatus;
  String duplicateRequestMessage;

  /// Every duplicate request that actually reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> requestDuplicates = [];

  /// `GET /api/maintenance/sites/:siteId/downtime` — open stops by default,
  /// keyed by Site id. Mirrors the server's own default read.
  Map<String, List<Map<String, dynamic>>> downtime;
  int downtimeStatus;

  /// Whether the Downtime list says the server capped it (ADR-0026).
  bool downtimeTruncated = false;

  /// Whether the Work orders list says the server capped it (ADR-0026).
  bool workOrdersTruncated = false;

  /// Every downtime read's Site id, in the order it reached the wire.
  final List<String> downtimeSites = [];

  /// When set, a downtime read hangs until the test completes it — the same
  /// device [requestsGate] uses, needed to prove the list shows its own
  /// placeholders while a read is still in flight.
  Completer<void>? downtimeGate;

  /// When set, a downtime close hangs until the test completes it — to hold a
  /// mutation open and read the row's controls while it is in flight.
  Completer<void>? downtimeCloseGate;

  /// `GET /api/maintenance/downtime-reasons` — the classify picker's own
  /// catalogue.
  List<Map<String, dynamic>> downtimeReasons;
  int downtimeReasonsStatus;

  /// `POST /api/maintenance/downtime`.
  int createDowntimeStatus;
  String createDowntimeMessage;

  /// Every Breakdown body that actually reached the wire, decoded — so a test
  /// can assert exactly one request was sent and what Asset it carried.
  final List<Map<String, dynamic>> downtimePosts = [];

  /// `POST /api/maintenance/downtime/:id/close`.
  int closeDowntimeStatus;
  String closeDowntimeMessage;

  /// Every close request that actually reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> downtimeCloses = [];

  /// `POST /api/maintenance/downtime/:id/classify`.
  int classifyDowntimeStatus;
  String classifyDowntimeMessage;

  /// Every classify request that actually reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> downtimeClassifications = [];

  /// The caller's own Account id, as `/me` reports it — what the Accounts
  /// Screen compares each row against (issue #53).
  final String selfId;

  /// The Employee the caller's own Account is linked to, as `/me` reports it
  /// (issue #210) — `app_users.employee_id`, which the server has always
  /// answered with. Null is the ordinary case for an administrator, who need
  /// not be an Employee; a test that wants the caller on a CAPA's *team* sets
  /// this to an Employee the CAPA names, which is the whole second half of the
  /// write rule for a CAPA's chains.
  final String? selfEmployeeId;
  List<Map<String, dynamic>> queue;
  int queueStatus;
  int rejectStatus;
  int approveStatus;
  String approveMessage;

  /// The `code` alongside [approveMessage] (issue #119) — null reproduces a
  /// refusal that carries no code at all; a test that needs to drive
  /// [isEmployeeLinkRefusal]'s branching sets this to one of
  /// `EMPLOYEE_DEPARTED`, `EMPLOYEE_ALREADY_LINKED` or
  /// `APPROVAL_STATUS_CHANGED`, the same codes `service.js` sends.
  String? approveCode;

  /// `GET /api/people/accounts` — every Account, pending ones included.
  List<Map<String, dynamic>> accounts;
  int accountsStatus;

  /// `PATCH /api/people/accounts/:id`.
  int patchStatus;

  /// When set, a PATCH hangs until the test completes it — the same device
  /// [approvalGate] uses, needed to prove what happens when a second action
  /// is dispatched while this one is still in flight.
  Completer<void>? patchGate;

  /// Every activation change that reached the wire, as `(accountId, isActive)`.
  final List<(String, bool)> activations = [];

  /// `PUT /api/people/accounts/:id/employee` (issue #116, ADR-0022).
  int putEmployeeLinkStatus;
  String putEmployeeLinkMessage;

  /// Every Employee-link PUT that reached the wire, as `(accountId,
  /// employeeId)` — `employeeId` null both when the request cleared the link
  /// and (impossible to tell apart from here) when the field truly was
  /// `null`, the same "prove what was sent" idiom [employeeLinkedAccounts]'s
  /// own neighbours already use.
  final List<(String, String?)> employeeLinkPuts = [];

  /// `POST /api/people/accounts/:id/password` (issue #270): the status to
  /// answer with and, for a refusal, the `message` it carries.
  int resetPasswordStatus = 200;
  String resetPasswordMessage = 'The password could not be changed.';

  /// Every password reset that reached the wire, as `(accountId, body)`.
  final List<(String, Map<String, dynamic>)> passwordResets = [];

  /// `PUT /api/people/me/password` (issue #270), the same two knobs.
  int changePasswordStatus = 200;
  String changePasswordMessage = 'Current password is not correct.';

  /// Every own-password change that reached the wire, as its body.
  final List<Map<String, dynamic>> passwordChanges = [];

  /// The Account a given Employee id is linked to, as `POST
  /// .../departure`'s own `linkedAccount` reports it (issue #116, ADR-0022) —
  /// scripted per test, since this Fake Wire keeps no real link between
  /// [accounts] and [employees] the way the real schema's `employee_id`
  /// column does.
  Map<String, Map<String, dynamic>> employeeLinkedAccounts;

  /// `GET /api/people/sites`.
  List<Map<String, dynamic>> sites;
  int sitesStatus;

  /// A test holds this open to see the Org Units page's own loading state —
  /// see [employeeDetailGate].
  Completer<void>? sitesGate;

  /// `GET /api/people/sites/:id/org-units` **at the root level** — the tree's
  /// own read, gated the same way [sitesGate] gates the Site list, so a test
  /// can see what the tree shows while its roots are still in flight.
  ///
  /// Only the root read is gated: that is the one the Screen draws its own
  /// placeholder for, and until this gate existed a bare spinner put in its
  /// place went unnoticed by the whole suite (#392). A child level's read is
  /// left ungated because nothing asserts on it.
  Completer<void>? orgUnitTreeGate;

  /// `GET /api/people/timezones` (issue #123/#127, ADR-0023) — the whole
  /// list `SiteFormDialog` fetches once when it opens. A test asserting the
  /// fetch happened only once reads [requests] for
  /// `'GET /api/people/timezones'`, the same generic device every other
  /// once-per-open fetch in this suite already uses.
  List<String> timezones;
  int timezonesStatus;
  String timezonesMessage;

  /// `GET /api/people/sites/:id/org-units`, keyed by the `parentId` asked for
  /// — the null key is the root level, which is a different request, not a
  /// different filter over the same one.
  Map<String?, List<Map<String, dynamic>>> orgUnits;
  int orgUnitsStatus;

  /// Every Org Unit request as `(siteId, parentId)`, so a test can prove
  /// children were asked for by parent and only on expansion — and, for
  /// issue #90, by a level's own refresh after a write.
  final List<(String, String?)> orgUnitRequests = [];

  /// `POST /api/people/sites` (issue #90, administrator only).
  int createSiteStatus;
  String createSiteMessage;

  /// Every Site create body that actually reached the wire, decoded.
  final List<Map<String, dynamic>> sitePosts = [];

  /// `PATCH /api/people/sites/:id` (issue #137) — correcting a Site. The
  /// default 409 message reproduces ADR-0025's refusal, the case a widget test
  /// most needs to surface.
  int patchSiteStatus;
  String patchSiteMessage;

  /// Every Site correction that actually reached the wire, as `(siteId, body)`.
  final List<(String, Map<String, dynamic>)> sitePatches = [];

  /// `POST /api/people/sites/:siteId/org-units` (issue #90) — gated server-side
  /// by `requireOrgUnitCreateScope` (ADR-0008), not reproduced here: this Fake
  /// Wire always honours the request, the same "prove what was sent, not that
  /// the server enforced anything" idiom [employeeRequests] already follows.
  int createOrgUnitStatus;
  String createOrgUnitMessage;

  /// Every Org Unit create request as `(siteId, body)`.
  final List<(String, Map<String, dynamic>)> orgUnitPosts = [];

  /// `PATCH /api/people/org-units/:id` (issue #90) — retiring and reinstating
  /// both land here, the same single route [setOrgUnitActive] uses.
  int patchOrgUnitStatus;
  String patchOrgUnitMessage;

  /// Every Org Unit PATCH that actually reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> orgUnitPatches = [];

  /// `GET /api/people/sites/:siteId/org-units/search` (issue #90/#35) — one
  /// scripted list, the same shape [qualifiedEmployees] already uses: a test
  /// proves `search` was sent by asserting [orgUnitSearchRequests], not by
  /// asserting the list narrowed.
  List<Map<String, dynamic>> orgUnitSearchResults;
  int orgUnitSearchStatus;

  /// Whether the scripted [orgUnitSearchResults] should be reported truncated
  /// (AC5) — carried on the response exactly as `plant.searchOrgUnits` would.
  bool orgUnitSearchTruncated;

  /// Every search request as `(siteId, search)`.
  final List<(String, String?)> orgUnitSearchRequests = [];

  /// `GET /api/people/sites/:siteId/crews` — one scripted list of Crews as the
  /// server sends them (see [crewJson]), and every request as `(siteId, search)`.
  List<Map<String, dynamic>> crewSearchResults = [];
  final List<(String, String?)> crewSearchRequests = [];

  /// `POST /api/people/sites/:siteId/org-units/import` (issue #90, ADR-0011).
  /// `201` by default; set to `422` alongside [importOrgUnitsErrors] to prove
  /// a caller renders every row's own reason, not only the first.
  int importOrgUnitsStatus;
  String importOrgUnitsMessage;

  /// One entry per offending row (`{row, code, field, message}`,
  /// `org-unit-import.js`'s own shape) — sent back only when
  /// [importOrgUnitsStatus] is `422`.
  List<Map<String, dynamic>> importOrgUnitsErrors;

  /// Every import request as `(siteId, body)` — `body` is the whole decoded
  /// `{orgUnits: [...]}` envelope, so a test can assert exactly one request
  /// was sent and what it carried.
  final List<(String, Map<String, dynamic>)> orgUnitImportPosts = [];

  /// When set, an Approval hangs until the test completes it — which is what
  /// "in flight" means to a widget test.
  Completer<void>? approvalGate;

  final List<String> requests = [];

  /// Every Approval body that actually reached the wire, decoded.
  final List<Map<String, dynamic>> approvals = [];

  /// `GET /api/people/employees` (issue #86) — the whole Directory this Fake
  /// Wire knows about. Filtered by [FakeWire.client] itself for `search` (a
  /// case-insensitive substring of `displayName`) and `includeDeparted`
  /// (`isActive`), the two filters the wire has enough on a row to honour
  /// honestly, plus `limit` (issue #123/#128 — `AppSearchField`'s own
  /// suggestion fetch), applied the same way `listEmployees`'s own SQL `LIMIT`
  /// does: after every other filter, truncating the match set rather than the
  /// whole Directory; `orgUnitId` and `jobRoleId` are recorded on
  /// [employeeRequests] but not applied — the real `listEmployees` filters by
  /// a current Assignment this Fake Wire has no equivalent row for (Employee
  /// rows carry no Org Unit or job role at all — see `Employee`'s own
  /// header), so a test proves those two filters by asserting what was SENT,
  /// not by asserting the list narrowed.
  List<Map<String, dynamic>> employees;
  int employeesStatus;

  /// Every `GET /api/people/employees` request's query parameters, in the
  /// order they reached the wire. `limit` (issue #123) is carried through
  /// exactly as sent, unparsed — a test that cares whether a caller bounded
  /// its own fetch asserts this key directly rather than the (unfiltered)
  /// [employees] list length.
  final List<Map<String, String?>> employeeRequests = [];

  /// `GET /api/people/employees/:id` and `GET /api/people/employees/me`,
  /// keyed by Employee id — `'me'` is the key `GET .../me` itself is served
  /// from, distinct from any real Employee id.
  Map<String, Map<String, dynamic>> employeeDetails;
  int employeeDetailStatus;
  String employeeDetailMessage;

  /// A test holds this open to see the Employee detail's own loading state —
  /// the device `assetsGate`/`approvalGate` already give the Maintenance and
  /// People registers: `..employeeDetailGate = Completer<void>()`, assert on
  /// the skeleton, then `complete()` and settle.
  Completer<void>? employeeDetailGate;

  /// `GET /api/people/job-roles`.
  List<Map<String, dynamic>> jobRoles;
  int jobRolesStatus;

  // ---------------------------------------------------------------------
  // The roles editor (issue #492, ADR-0061): the permission catalogue, the
  // groups that carry it, and one Account's view of them.
  // ---------------------------------------------------------------------

  /// `/me`'s `permissions` — the caller's effective codes. Empty means "the
  /// server sent none", which is what makes `destinationsFor` fall back to the
  /// role sets, so every test written before this field existed keeps passing.
  List<String> mePermissions;
  List<String> meRoleCodes;

  /// `GET /api/people/roles`.
  List<Map<String, dynamic>> roles;
  int rolesStatus;

  /// `GET /api/people/permissions`.
  List<Map<String, dynamic>> permissions;
  int permissionsStatus;

  /// `GET`/`PUT` `/api/people/accounts/:id/roles`, keyed by Account id.
  Map<String, Map<String, dynamic>> accountRoles;
  int accountRolesStatus;
  int assignAccountRolesStatus;
  String assignAccountRolesMessage;

  int createRoleStatus;
  String createRoleMessage;

  /// Every role create body that actually reached the wire, decoded.
  final List<Map<String, dynamic>> rolePosts = [];

  int updateRoleStatus;
  String updateRoleMessage;

  /// Every role correction body that reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> rolePatches = [];

  int setRolePermissionsStatus;
  String setRolePermissionsMessage;

  /// Every permission-set replacement that reached the wire, as
  /// `(id, codes)` — what a test asserts on to prove the whole set was sent
  /// rather than a patch.
  final List<(String, List<String>)> rolePermissionPuts = [];

  /// Every assignment that reached the wire, as `(accountId, roleIds)`.
  final List<(String, List<String>)> accountRolePuts = [];

  // ---------------------------------------------------------------------
  // The assessment Question bank (issue #588). One flat list of Questions, each
  // carrying its own `orgUnitId`; the list route filters by the `orgUnitId`,
  // `q`, `includeInactive`, `limit` and `offset` it was asked for, as the
  // server does, and withholds `correctOption` and `explanation` (null, never
  // absent) when [assessmentRevealKey] is false.
  // ---------------------------------------------------------------------

  /// `GET /api/people/assessment-questions`.
  List<Map<String, dynamic>> assessmentQuestions;
  int assessmentQuestionsStatus;
  bool assessmentRevealKey;

  // ---------------------------------------------------------------------
  // Assessments and their Attempts (issue #588, slice 3). The register's rows,
  // the caller's own Attempts, the paper the sitting Screen draws, and the four
  // writes. Scripted rather than derived: a test states what the server would
  // answer and asserts what the Screen did with it.
  // ---------------------------------------------------------------------

  /// `GET /api/people/assessments` — both the plain register and `mine=true`.
  List<Map<String, dynamic>> assessmentRegister = [];
  int assessmentRegisterStatus = 200;

  /// `POST /api/people/assessments`, and the refusal a test wants.
  int createAssessmentStatus = 201;
  String createAssessmentMessage = 'That assessment could not be created.';
  final List<Map<String, dynamic>> assessmentPosts = [];

  /// `POST /api/people/assessments/:id/assign`, and its refusal (a thin bank is
  /// a 409 carrying `available` and `required`).
  int assignAssessmentStatus = 201;
  String assignAssessmentMessage = 'That assessment could not be assigned.';
  int? assignAssessmentAvailable;
  int? assignAssessmentRequired;
  final List<(String, Map<String, dynamic>)> assessmentAssigns = [];

  /// The ids `POST /api/people/assessments/:id/close` reached.
  final List<String> assessmentCloses = [];

  /// `GET /api/people/assessments/assign-preview`.
  int assignPreviewCount = 0;
  List<String> assignPreviewUnresolvedNames = [];
  final List<String> assignPreviewReads = [];

  /// Every `GET /api/people/assessments` as its query parameters, in order, so a
  /// test can assert which filters were sent (and that unset ones were not).
  final List<Map<String, String>> assessmentRegisterReads = [];

  /// `POST /assessment-attempts/:id/cancel|retake|end-sitting` (slice 6): what
  /// reached the wire as (attempt id, body), and the refusal a test wants.
  final List<(String, Map<String, dynamic>)> assessmentAttemptCancels = [];
  final List<(String, Map<String, dynamic>)> assessmentAttemptRetakes = [];
  final List<String> assessmentSittingEnds = [];
  int assessmentAttemptWriteStatus = 200;
  String assessmentAttemptWriteMessage = 'That Attempt could not be changed.';

  /// `GET /api/people/assessment-attempts/mine`. A 403 is the Account with no
  /// Employee, which the register treats as an empty list.
  List<Map<String, dynamic>> myAssessmentAttempts = [];
  int myAssessmentAttemptsStatus = 200;

  /// Marking and the result (issue #588, slice 4). `GET /assessment-marking`.
  List<Map<String, dynamic>> assessmentMarkingQueue = [];
  int assessmentMarkingQueueStatus = 200;

  /// `GET .../:id/marking`, and what `POST .../:id/mark` answers with.
  Map<String, dynamic>? assessmentMarkingPaper;
  int assessmentMarkingPaperStatus = 200;

  /// `POST .../:id/mark`, as `(attemptId, body)`, and its refusal.
  int markAssessmentStatus = 200;
  final List<(String, Map<String, dynamic>)> assessmentMarks = [];

  /// `GET .../:id/result`. A 409 is "not marked yet".
  Map<String, dynamic>? assessmentResult;
  int assessmentResultStatus = 200;

  /// `POST .../start` and `GET /assessment-attempts/:id`: the paper.
  Map<String, dynamic>? assessmentPaper;
  int assessmentPaperStatus = 200;
  String assessmentPaperMessage = 'That assessment is not available.';

  /// `PATCH .../answers/:position`, as `(attemptId, position, body)`.
  int saveAssessmentAnswerStatus = 200;
  final List<(String, int, Map<String, dynamic>)> assessmentAnswers = [];

  /// `POST .../submit`, as the attempt ids submitted.
  int submitAssessmentStatus = 200;
  final List<String> assessmentSubmits = [];

  /// Every list read that reached the wire, as the request's path and query
  /// string, so a test can assert what was asked.
  final List<String> assessmentQuestionReads = [];

  /// `POST /api/people/assessment-questions`.
  int createAssessmentQuestionStatus;
  String createAssessmentQuestionMessage;
  final List<Map<String, dynamic>> assessmentQuestionPosts = [];

  /// `PATCH /api/people/assessment-questions/:id`, as `(id, body)`.
  int correctAssessmentQuestionStatus;
  String correctAssessmentQuestionMessage;
  final List<(String, Map<String, dynamic>)> assessmentQuestionPatches = [];

  /// `DELETE /api/people/assessment-questions/:id`, the ids retired.
  final List<String> assessmentQuestionRetires = [];

  /// `POST /api/people/assessment-questions/bulk`. A non-201 status answers
  /// [assessmentBulkMessage] with [assessmentBulkLine] and files nothing.
  int assessmentBulkStatus;
  String assessmentBulkMessage;
  int? assessmentBulkLine;
  final List<Map<String, dynamic>> assessmentBulkPosts = [];
  int _nextAssessmentQuestionId = 1000;

  // ---------------------------------------------------------------------
  // The two cost catalogues (issue #252). Both are versioned, so beside the
  // ordinary create and correct there is a *revision*, which closes the row it
  // names and opens a new one — this wire does the same, so a test can assert
  // on what the list looks like afterwards rather than only on the request.
  // ---------------------------------------------------------------------

  /// `GET /api/people/cost-rates`.
  List<Map<String, dynamic>> costRates;
  int costRatesStatus;

  /// `GET /api/people/cost-rates/scopes`.
  List<Map<String, dynamic>> costRateScopes;
  int costRateScopesStatus;

  /// `POST /api/people/cost-rates` (administrator only).
  int createCostRateStatus;
  String createCostRateMessage;

  /// Every cost rate create body that actually reached the wire, decoded.
  final List<Map<String, dynamic>> costRatePosts = [];

  /// `PATCH /api/people/cost-rates/:id` (administrator only).
  int updateCostRateStatus;
  String updateCostRateMessage;

  /// Every cost rate correction that reached the wire, as `(id, body)` — so a
  /// test can assert exactly one request was sent and that it carried only the
  /// fields that actually changed.
  final List<(String, Map<String, dynamic>)> costRatePatches = [];

  /// `POST /api/people/cost-rates/:id/revision` (administrator only).
  int reviseCostRateStatus;
  String reviseCostRateMessage;

  /// Every cost rate revision that reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> costRateRevisions = [];

  /// `GET /api/people/product-costs`.
  List<Map<String, dynamic>> productCosts;
  int productCostsStatus;

  /// `GET /api/people/product-costs/products`.
  List<Map<String, dynamic>> costableProducts;
  int costableProductsStatus;

  /// `POST /api/people/product-costs` (administrator only).
  int createProductCostStatus;
  String createProductCostMessage;
  final List<Map<String, dynamic>> productCostPosts = [];

  /// `PATCH /api/people/product-costs/:id` (administrator only).
  int updateProductCostStatus;
  String updateProductCostMessage;
  final List<(String, Map<String, dynamic>)> productCostPatches = [];

  /// `POST /api/people/product-costs/:id/revision` (administrator only).
  int reviseProductCostStatus;
  String reviseProductCostMessage;
  final List<(String, Map<String, dynamic>)> productCostRevisions = [];

  int _nextCostRateId = 900;
  int _nextProductCostId = 950;

  /// The scoped record's own name, resolved out of [costRateScopes] the way the
  /// server resolves it out of its own joins — so a rate created through this
  /// wire renders with a real scope name rather than a placeholder.
  String _scopeNameFor(String scopeType, String scopeId) {
    for (final scope in costRateScopes) {
      if (scope['scopeType'] == scopeType && scope['id'] == scopeId) {
        return scope['name'] as String;
      }
    }
    return 'Scope $scopeId';
  }

  /// `POST /api/people/employees` (issue #87, administrator only).
  int createEmployeeStatus;
  String createEmployeeMessage;

  /// Every create body that actually reached the wire, decoded — so a test
  /// can assert exactly one request was sent and what it carried.
  final List<Map<String, dynamic>> employeePosts = [];

  /// `PATCH /api/people/employees/:id`.
  int updateEmployeeStatus;
  String updateEmployeeMessage;

  /// Every correction body that actually reached the wire, as `(id, body)` —
  /// so a test can assert exactly one request was sent and that it carried
  /// only the field that actually changed.
  final List<(String, Map<String, dynamic>)> employeePatches = [];

  /// `POST /api/people/employees/:id/departure`.
  int departEmployeeStatus;
  String departEmployeeMessage;

  /// Every departure body that actually reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> employeeDepartures = [];

  /// `POST /api/people/employees/:id/reinstatement`.
  int reinstateEmployeeStatus;
  String reinstateEmployeeMessage;

  /// Every Employee id reinstated, in the order the requests reached the wire.
  final List<String> employeeReinstatements = [];

  /// `POST /api/people/employees/:id/assignments` (issue #88) — not
  /// administrator only, unlike every write above (ADR-0010).
  int createAssignmentStatus;
  String createAssignmentMessage;

  /// Every assignment body that actually reached the wire, as `(employeeId,
  /// body)` — so a test can assert exactly one request was sent and what it
  /// carried.
  final List<(String, Map<String, dynamic>)> assignmentPosts = [];

  /// `POST /api/people/job-roles` (issue #88, administrator only).
  int createJobRoleStatus;
  String createJobRoleMessage;

  /// Every job role create body that actually reached the wire, decoded.
  final List<Map<String, dynamic>> jobRolePosts = [];

  /// `PATCH /api/people/job-roles/:id` (issue #88, administrator only).
  int updateJobRoleStatus;
  String updateJobRoleMessage;

  /// Every job role correction body that actually reached the wire, as
  /// `(id, body)`.
  final List<(String, Map<String, dynamic>)> jobRolePatches = [];

  /// `GET /api/people/skills` (issue #89).
  List<Map<String, dynamic>> skills;
  int skillsStatus;

  /// When set, a `GET /api/people/skills` read hangs until the test completes
  /// it — the same device [workOrdersGate] uses, needed to prove the catalogue
  /// shows its placeholder while the read is in flight rather than a bare
  /// spinner (issue #189).
  Completer<void>? skillsGate;

  /// `POST /api/people/skills` (administrator only).
  int createSkillStatus;
  String createSkillMessage;

  /// Every skill create body that actually reached the wire, decoded.
  final List<Map<String, dynamic>> skillPosts = [];

  /// `PATCH /api/people/skills/:id` (administrator only).
  int updateSkillStatus;
  String updateSkillMessage;

  /// Every skill correction body that actually reached the wire, as
  /// `(id, body)`.
  final List<(String, Map<String, dynamic>)> skillPatches = [];

  /// `PUT /api/people/employees/:id/skills/:skillId` — an upsert, so a
  /// second call for the same pair is a re-assessment, not a duplicate
  /// (skill-routes.js's own header). Administrator only.
  int recordEmployeeSkillStatus;
  String recordEmployeeSkillMessage;

  /// Every assessment PUT that actually reached the wire, as
  /// `(employeeId, skillId, body)` — so a test can assert exactly one
  /// request was sent, and that a re-assessment sent the same PUT rather
  /// than a second, different one.
  final List<(String, String, Map<String, dynamic>)> employeeSkillPuts = [];

  /// `GET /api/people/skills/:id/qualified-employees` — one scripted list,
  /// same shape [assigneeCandidates] already uses: a test proves `orgUnitId`
  /// and `minimumLevel` were sent by asserting [qualifiedEmployeeRequests],
  /// not by asserting the list narrowed.
  List<Map<String, dynamic>> qualifiedEmployees;
  int qualifiedEmployeesStatus;

  /// Every qualified-employees request as `(skillId, orgUnitId,
  /// minimumLevel)`.
  final List<(String, String?, String?)> qualifiedEmployeeRequests = [];

  /// `GET /api/people/sites/:siteId/skill-coverage`, keyed by Site id
  /// (administrator only).
  Map<String, List<Map<String, dynamic>>> skillCoverage;
  int skillCoverageStatus;

  /// When set, a `GET .../skill-coverage` read hangs until the test completes
  /// it — the same device [skillsGate] is, so a test can hold a Site's report
  /// open and measure the page's own loading state (issue #394: the frame that
  /// used to throw "Vertical viewport was given unbounded height").
  Completer<void>? skillCoverageGate;

  /// Every Site id a coverage report was asked for, in the order the
  /// requests reached the wire.
  final List<String> skillCoverageRequests = [];

  /// `GET /api/people/shift-instances/:id/attendance-sheet` (issue #249) —
  /// one scenario at a time, the same simplification [employees] etc.
  /// already make: not keyed by shift instance id, since every attendance
  /// test in this suite works with exactly one shift instance's sheet at a
  /// time. Null [attendanceSheet] with a non-empty [attendanceRecords] is
  /// not a state the real API can answer (a sheet is created the moment it
  /// is first pre-filled) — a test scripts both together, or neither.
  Map<String, dynamic>? attendanceSheet;
  List<Map<String, dynamic>> attendanceRecords;
  int attendanceSheetStatus;
  String attendanceSheetMessage;

  /// `GET /api/people/org-units/:id/shift-instances` (issue #249) — the
  /// Attendance picker's own listing. One day's worth, not keyed by Org Unit:
  /// the same one-scenario-at-a-time simplification [attendanceSheet] makes.
  List<Map<String, dynamic>> shiftInstances;

  /// The status the shift-instances read answers with, and the message it
  /// carries when it is not 200 — the picker's failed-read case.
  int shiftInstancesStatus;
  String shiftInstancesMessage;

  /// Every Org Unit id the picker asked for shifts at, in the order the
  /// requests reached the wire.
  final List<String> shiftInstanceRequests = [];

  /// Every shift instance id a sheet was opened for, in the order the
  /// requests reached the wire.
  final List<String> attendanceSheetRequests = [];

  /// `POST /api/people/shift-instances/:id/attendance-sheet/confirm`.
  int confirmAttendanceSheetStatus;
  String confirmAttendanceSheetMessage;

  /// Every shift instance id confirmed, in the order the requests reached
  /// the wire.
  final List<String> attendanceConfirmRequests = [];

  /// `PATCH /api/people/shift-instances/:id/attendance-records/:recordId`.
  int updateAttendanceRecordStatus;
  String updateAttendanceRecordMessage;

  /// Every correction body that actually reached the wire, as `(recordId,
  /// body)` — so a test can assert exactly one request was sent and what it
  /// carried.
  final List<(String, Map<String, dynamic>)> attendanceRecordPatches = [];

  /// `POST /api/people/shift-instances/:id/attendance-records` — a
  /// stand-in, drawn from the Directory.
  int addStandInStatus;
  String addStandInMessage;

  /// Every stand-in body that actually reached the wire, as
  /// `(shiftInstanceId, body)`.
  final List<(String, Map<String, dynamic>)> attendanceStandInPosts = [];

  /// `DELETE /api/people/shift-instances/:id/attendance-records/:recordId`.
  int removeAttendanceRecordStatus;

  /// Every Attendance record id removed, in the order the requests reached
  /// the wire.
  final List<String> attendanceRecordDeletes = [];

  /// `GET /api/people/absence-reasons` (issue #249) — the shared catalogue,
  /// seeded with two entries by default (mirroring the baseline's own
  /// `SICK`/`HOL` rows) so a test that never scripts it still sees a
  /// non-empty dropdown.
  List<Map<String, dynamic>> absenceReasons;
  int absenceReasonsStatus;

  /// `GET /api/people/attendance-to-confirm` (issue #250) — the worklist,
  /// empty by default so a test that never scripts it sees the genuine empty
  /// state rather than a fixture row nobody asked for.
  List<Map<String, dynamic>> attendanceToConfirm;
  int attendanceToConfirmStatus;
  String attendanceToConfirmMessage;

  /// Every request's own query string, in the order the requests reached the
  /// wire — so a test can assert exactly which `orgUnitId`/`from`/`to`
  /// filters were actually sent, not merely that a request happened.
  final List<Map<String, String>> attendanceToConfirmRequests = [];

  /// `GET /api/people/leave-requests` (issue #265) — the two views, empty by
  /// default. A successful write updates them the way the real list would
  /// change: a submitted request joins "mine", a decision or cancellation
  /// changes the row's status and clears its action flags.
  List<Map<String, dynamic>> leaveRequestsMine;
  List<Map<String, dynamic>> leaveRequestsToDecide;
  int leaveRequestsStatus;

  /// The status (and `{message}`) every leave request `POST` answers with;
  /// 200 means the write succeeds (a submit answers 201).
  int leaveRequestWriteStatus;
  String leaveRequestWriteMessage;

  /// Every list read's query string, and every write's path and decoded body,
  /// in the order they reached the wire.
  final List<Map<String, String>> leaveRequestReads = [];
  final List<(String, Map<String, dynamic>)> leaveRequestWrites = [];

  /// `GET /api/people/training` (issue #287) — the register, empty by default.
  /// A successful `POST` puts the new draft at the head of it.
  List<Map<String, dynamic>> trainingRecords;
  int trainingStatus;

  /// Whether the register read says it was capped (`truncated`).
  bool trainingTruncated;

  /// The status (and `{message}`) the Training record `POST` answers with; 201
  /// means the write succeeds.
  int trainingWriteStatus;
  String trainingWriteMessage;

  /// Every register read's query string, and every `POST`'s decoded body, in
  /// the order they reached the wire.
  final List<Map<String, String>> trainingReads = [];
  final List<Map<String, dynamic>> trainingWrites = [];

  /// The record's own correction and discard (issue #291):
  /// `PATCH .../training/:id` and `DELETE .../training/:id`. Any status but 200
  /// refuses both with `{message}`; 200 lets a correction restate the record's
  /// facts (answering the whole record) and a discard remove it (answering
  /// 204). Every one is recorded as its request line with its decoded body
  /// (empty for a DELETE).
  int recordWriteStatus;
  String recordWriteMessage;
  final List<(String, Map<String, dynamic>)> recordWrites = [];

  /// The Trainee writes (issue #288): `POST .../training/:id/trainees` and
  /// `DELETE .../training/:id/trainees/:traineeId`. Any status but 200 refuses
  /// both with `{message}`; 200 lets them succeed (the add answering 201), the
  /// record in [trainingRecords] gaining or losing the row. Every one is
  /// recorded as its request line (`POST /api/people/training/1/trainees`)
  /// with its decoded body (empty for a DELETE).
  int traineeWriteStatus;
  String traineeWriteMessage;
  final List<(String, Map<String, dynamic>)> traineeWrites = [];

  /// The caller's own Signature (issue #317): `GET /api/people/me/signature`
  /// answers [mySignature] as `image/png`, or a 404 when it is null; `PUT`
  /// keeps the image it is sent (and records the decoded body in
  /// [signatureWrites]); `DELETE` clears it. A status other than 200 makes the
  /// read, or the write, answer that status with `{message}`.
  Uint8List? mySignature;
  int mySignatureStatus = 200;

  /// Holds the Signature read open, so a test can measure the loading state the
  /// way `sitesGate`/`employeeDetailGate` let the People registers' be measured.
  Completer<void>? mySignatureGate;
  int keepSignatureStatus = 200;
  String keepSignatureMessage = 'That Signature could not be kept.';
  int removeSignatureStatus = 200;
  String removeSignatureMessage = 'That Signature could not be removed.';
  final List<(String, Map<String, dynamic>)> signatureWrites = [];

  /// An administrator's door to an Employee's Signature (issue #320):
  /// [employeeSignatures] by Employee id with [employeeSignatureSetBy] (the
  /// `/details` body); `PUT`/`DELETE` record into [employeeSignatureWrites]
  /// and answer [employeeSignatureWriteStatus] with `{message}` when not 200.
  final Map<String, Uint8List> employeeSignatures = {};
  final Map<String, Map<String, dynamic>> employeeSignatureSetBy = {};
  int employeeSignatureWriteStatus = 200;
  String employeeSignatureWriteMessage = 'That Signature could not be kept.';
  final List<(String, Map<String, dynamic>)> employeeSignatureWrites = [];

  /// `GET /api/people/training/to-confirm` (issue #289) — the caller's own
  /// outstanding answers, empty by default. A successful answer removes its
  /// row.
  List<Map<String, dynamic>> trainingToConfirm;
  int trainingToConfirmStatus;

  /// The floor door onto the same queue (issue #293): `GET
  /// /api/maintenance/floor/training/to-confirm` lists
  /// [floorTrainingToConfirm] and `POST
  /// /api/maintenance/floor/training/trainees/:id/answer` removes the row it
  /// answers. Every request is recorded with the device credential, the
  /// identification and (for an answer) the decoded body.
  List<Map<String, dynamic>> floorTrainingToConfirm = [];
  int floorTrainingToConfirmStatus = 200;
  int floorTrainingAnswerStatus = 200;
  String floorTrainingAnswerMessage = 'That answer could not be saved.';
  final List<Map<String, dynamic>> floorTrainingRequests = [];

  /// The floor door onto an Assessment (issue #588, slice 5). `GET
  /// /api/maintenance/floor/assessments/mine` lists [floorAssessmentsMine]; `POST
  /// .../:id/start` answers [floorAssessmentPaper] with a sitting token
  /// ([floorSittingToken]); the sitting routes answer under `x-assessment-sitting`
  /// only, refusing any other token with 401, and [floorSittingStatus] forces a
  /// status on them (401 is the sitting being ended). A `PATCH` is applied to the
  /// stored paper, so what the dialog reads back is what it saved. Every request
  /// is recorded with its device credential, identification and sitting header.
  List<Map<String, dynamic>> floorAssessmentsMine = [];
  Map<String, dynamic>? floorAssessmentPaper;
  Map<String, dynamic>? floorAssessmentResult;
  String floorSittingToken = 'sitting-1';
  int floorSittingStatus = 200;
  int floorAssessmentStartStatus = 200;
  final List<Map<String, dynamic>> floorAssessmentRequests = [];

  /// The identified Employee's kept Signature at the device (issue #319):
  /// `GET /api/maintenance/floor/signature` answers it as `image/png`, or a
  /// 404 when null. Recorded in [floorTrainingRequests] like the rest.
  Uint8List? floorSignature;

  /// The status (and `{message}`) the send and the answer answer with; 200
  /// means the write succeeds. A send flips the record to `sent`; an answer
  /// writes the answer onto the Trainee row.
  int trainingSendStatus;
  String trainingSendMessage;
  int trainingAnswerStatus;
  String trainingAnswerMessage;

  /// Every send's request line (`POST /api/people/training/1/send`), and every
  /// answer's request line with its decoded body.
  final List<String> trainingSends = [];
  final List<(String, Map<String, dynamic>)> trainingAnswers = [];

  /// The image applied to a Trainee's answer (issue #318): `GET
  /// /api/people/training/trainees/:id/signature` answers
  /// [traineeSignatures] for that Trainee row id as `image/png`, a 404 where
  /// there is none, and [traineeSignatureStatus] when it is not 200. Every read
  /// is recorded in [traineeSignatureReads].
  final Map<String, Uint8List> traineeSignatures = {};
  int traineeSignatureStatus = 200;
  final List<String> traineeSignatureReads = [];

  /// Every Trainee evaluation's request line
  /// (`PATCH /api/people/training/1/trainees/t1`) with its decoded body
  /// (issue #290). A [traineeWriteStatus] other than 200 refuses it too.
  final List<(String, Map<String, dynamic>)> traineeEvaluations = [];

  /// Every `GET /api/people/absence-reasons` query string.
  final List<Map<String, String>> absenceReasonRequests = [];

  /// `GET /api/people/employees/:employeeId/work-hours` (issue #263) — the
  /// per-Employee worked-hours summary, empty by default so a test that never
  /// scripts it sees the genuine empty state rather than invented hours.
  Map<String, dynamic> employeeWorkedHours;
  int employeeWorkedHoursStatus;
  String employeeWorkedHoursMessage;

  /// Every request's own query string, in the order requests reached the
  /// wire — so a test can assert exactly which `from`/`to` filters were
  /// actually sent, the same shape `attendanceToConfirmRequests` records for
  /// the worklist.
  final List<(String, Map<String, String>)> employeeWorkedHoursRequests = [];

  /// `GET /api/maintenance/job-plans` (issue #74) — the shared catalogue,
  /// deactivated rows included by default, the same shape the real route's
  /// own includeInactive handling follows.
  List<Map<String, dynamic>> jobPlans;
  int jobPlansStatus;

  /// `POST /api/maintenance/job-plans` (administrator only).
  int createJobPlanStatus;
  String createJobPlanMessage;

  /// Every Job plan create body that actually reached the wire, decoded — so a
  /// test can assert exactly one request was sent and what tasks and Skill it
  /// carried.
  final List<Map<String, dynamic>> jobPlanPosts = [];

  /// `PATCH /api/maintenance/job-plans/:id` (administrator only) — deactivate
  /// and reactivate both land here.
  int patchJobPlanStatus;
  String patchJobPlanMessage;

  /// Every Job plan PATCH that reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> jobPlanPatches = [];

  /// When set, a Job plan read hangs until the test completes it — the same
  /// device [downtimeGate] uses, needed to prove the list shows placeholders
  /// while a read is in flight.
  Completer<void>? jobPlansGate;

  /// `GET /api/maintenance/sites/:siteId/pm-schedules`, keyed by Site id.
  Map<String, List<Map<String, dynamic>>> pmSchedules;
  int pmSchedulesStatus;

  /// `POST /api/maintenance/pm-schedules`.
  int createPmScheduleStatus;
  String createPmScheduleMessage;

  /// Every PM schedule create body that actually reached the wire, decoded.
  final List<Map<String, dynamic>> pmSchedulePosts = [];

  /// `PATCH /api/maintenance/pm-schedules/:id` — deactivate and reactivate
  /// both land here.
  int patchPmScheduleStatus;
  String patchPmScheduleMessage;

  /// Every PM schedule PATCH that reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> pmSchedulePatches = [];

  /// When set, a PM schedule read hangs until the test completes it.
  Completer<void>? pmSchedulesGate;

  /// `GET /api/maintenance/units-of-measure` (issue #79, reused by #80) — the
  /// unit picker the meter form and the Part form both read.
  List<Map<String, dynamic>> unitsOfMeasure;
  int unitsOfMeasureStatus;

  /// `GET /api/maintenance/sites/:siteId/meters` (issue #79), keyed by Site id.
  Map<String, List<Map<String, dynamic>>> meters;
  int metersStatus;

  /// Every meter read's Site id, in the order it reached the wire.
  final List<String> meterSites = [];

  /// When set, a meter read hangs until the test completes it.
  Completer<void>? metersGate;

  /// `POST /api/maintenance/meters`.
  int createMeterStatus;
  String createMeterMessage;

  /// Every meter create body that actually reached the wire, decoded.
  final List<Map<String, dynamic>> meterPosts = [];

  /// `POST /api/maintenance/meters/:id/readings`.
  int recordReadingStatus;
  String recordReadingMessage;

  /// Every reading that reached the wire, as `(meterId, body)`.
  final List<(String, Map<String, dynamic>)> meterReadingPosts = [];

  /// `POST /api/maintenance/meters/:id/rollover`.
  int rolloverStatus;
  String rolloverMessage;

  /// Every rollover that reached the wire, as `(meterId, body)`.
  final List<(String, Map<String, dynamic>)> meterRolloverPosts = [];

  /// Every Work order task reading that reached the wire, as
  /// `(workOrderId, taskId, body)` (issue #79).
  final List<(String, String, Map<String, dynamic>)> taskReadingPosts = [];

  /// `GET /api/maintenance/work-orders/:id` (issue #74) — the tasks copied
  /// onto each Work order, keyed by Work order id, merged onto whatever row
  /// [workOrders] holds for the same id.
  Map<String, List<Map<String, dynamic>>> workOrderTasks;
  int workOrderDetailStatus;

  /// Every Work order id a detail read was made for, in the order the
  /// requests reached the wire.
  final List<String> workOrderDetailRequests = [];

  /// When set, a Work order detail read hangs until the test completes it.
  Completer<void>? workOrderDetailGate;

  /// What a Work order has cost so far (issue #75), keyed by Work order id —
  /// the `cost` object the detail read answers with. Absent means the empty
  /// cost. A booking handler appends to this so the re-read reflects it.
  Map<String, Map<String, dynamic>> workOrderCosts;

  /// `POST /api/maintenance/work-orders/:id/labour` (issue #75).
  int labourBookingStatus;
  String labourBookingMessage;

  /// Every labour booking that reached the wire, as `(workOrderId, body)` — so
  /// a test can assert exactly one request was sent and what window and
  /// activity it carried.
  final List<(String, Map<String, dynamic>)> labourPosts = [];

  /// `POST /api/maintenance/work-orders/:id/parts` (issue #75).
  int partBookingStatus;
  String partBookingMessage;

  /// Every part booking that reached the wire, as `(workOrderId, body)`.
  final List<(String, Map<String, dynamic>)> partBookingPosts = [];

  /// `GET /api/maintenance/sites/:siteId/board` (issue #76) — the scripted
  /// board body, or null for an empty board (no Pillars). The Site, Org Unit,
  /// period and date the request carried are scripted onto the body by the
  /// test; this fake answers the same body whoever asks.
  Map<String, dynamic>? board;
  int boardStatus;
  String boardMessage;

  /// Every board read as `(siteId, orgUnitId, periodType, date)`, in the order
  /// the requests reached the wire — so a test can prove a control change sent
  /// exactly one request carrying the new value.
  final List<(String, String?, String, String?)> boardRequests = [];

  /// When set, a board read hangs until the test completes it — the same
  /// device [pmSchedulesGate] uses, needed to prove the board shows its own
  /// placeholder while a read is still in flight.
  Completer<void>? boardGate;

  /// `GET /api/maintenance/parts` (issue #80) — the shared catalogue.
  List<Map<String, dynamic>> parts;
  int partsStatus;

  /// `POST /api/maintenance/parts` (administrator only).
  int createPartStatus;
  String createPartMessage;

  /// Every Part body that actually reached the wire, decoded — so a test can
  /// assert exactly one request was sent and what it carried.
  final List<Map<String, dynamic>> partPosts = [];

  /// `GET /api/maintenance/sites/:siteId/stores`, keyed by Site id.
  Map<String, List<Map<String, dynamic>>> stores;
  int storesStatus;

  /// Every Site id a stores read was made for, in the order it reached the
  /// wire.
  final List<String> storeSites = [];

  /// The single store rows `GET /api/maintenance/stores/:id` and
  /// `GET /api/maintenance/stores/:id/stock` answer with, keyed by store id.
  Map<String, Map<String, dynamic>> storeRows;

  /// `GET /api/maintenance/stores/:storeId/stock`, keyed by store id.
  Map<String, List<Map<String, dynamic>>> stock;
  int storeStockStatus;

  /// Every stock read's store id, in the order it reached the wire.
  final List<String> stockReads = [];

  /// `POST /api/maintenance/stores/:storeId/receipts`.
  int createReceiptStatus;
  String createReceiptMessage;

  /// Every receipt that actually reached the wire, as `(storeId, body)` — so a
  /// test can assert exactly one request was sent and what it carried.
  final List<(String, Map<String, dynamic>)> receiptPosts = [];

  /// `GET /api/maintenance/floor/work-orders` (issue #77) — the device's own
  /// read. [floor] is the Org Unit context the server names, and
  /// [floorWorkOrders] the Open work it returns.
  Map<String, dynamic> floor;
  List<Map<String, dynamic>> floorWorkOrders;
  int floorWorkOrdersStatus;

  /// Every floor read's device credential, in the order it reached the wire.
  final List<String> floorReads = [];

  /// When set, a floor read hangs until the test completes it — the same
  /// device [workOrdersGate] uses, needed to prove the placeholders show while
  /// the read is still in flight.
  Completer<void>? floorGate;

  /// `POST /api/maintenance/floor/identify` (issue #77).
  int floorIdentifyStatus;
  String floorIdentifyMessage;
  String floorIdentificationToken;

  /// The Employee the identify exchange resolves to.
  Map<String, dynamic> floorEmployee;

  /// Every identify request that reached the wire, as `{employeeNo, pin,
  /// device}` — so a test can assert the credential the technician typed and
  /// the device it was presented to.
  final List<Map<String, dynamic>> floorIdentifications = [];

  /// Every floor start that reached the wire, as `{id, device,
  /// identification}` — so a test can assert the transition carried an
  /// individual identification rather than a device credential alone.
  final List<Map<String, dynamic>> floorWorkOrderStarts = [];

  /// Every floor complete that reached the wire, the same shape.
  final List<Map<String, dynamic>> floorWorkOrderCompletions = [];

  /// `GET /api/quality/floor/products` and `.../defect-codes` (issue #207) —
  /// the shared device's own reads of the two catalogues it must choose from.
  /// Served off the [products]/[defectCodes] fixtures above, so a test seeds
  /// one list and both doors answer with it, the way one `products` table
  /// backs both addresses in the real API.
  int floorCataloguesStatus;

  /// Every floor catalogue read's device credential, in the order it reached
  /// the wire.
  final List<String> floorCatalogueReads = [];

  /// `POST /api/quality/floor/nonconformances` (issue #207) — recording one
  /// from a device. A refusal is scripted with [floorNonconformanceStatus],
  /// the shape every other write's `status` field keeps.
  int floorNonconformanceStatus;
  String floorNonconformanceMessage;

  /// Every floor recording that reached the wire, as `{device,
  /// identification, body}` — so a test can assert that the device credential
  /// and the individual identification each crossed the wire and exactly what
  /// was recorded.
  final List<Map<String, dynamic>> floorNonconformancePosts = [];

  int _nextEmployeeId = 900;
  int _nextAttendanceRecordId = 600;
  int _nextAssignmentId = 500;
  int _nextJobRoleId = 950;
  int _nextRoleId = 970;
  int _nextSkillId = 970;
  int _nextEmployeeSkillId = 800;
  int _nextSiteId = 90;
  int _nextOrgUnitId = 990;
  int _nextProductId = 700;
  int _nextDefectCodeId = 750;
  int _nextNonconformanceId = 900;
  int _nextCustomerId = 600;
  int _nextComplaintId = 700;

  /// One complaint wherever it sits, by id — what every complaint write in this
  /// fake re-reads after changing it, since the real routes answer the whole
  /// record rather than a patch.
  Map<String, dynamic>? complaintById(String id) {
    for (final rows in complaints.values) {
      for (final row in rows) {
        if (row['id'] == id) return row;
      }
    }
    return null;
  }

  /// Replaces one complaint row wherever it sits, keeping the list's order.
  void _replaceComplaint(String id, Map<String, dynamic> updated) {
    complaints = {
      for (final entry in complaints.entries)
        entry.key: [
          for (final row in entry.value)
            if (row['id'] == id) updated else row,
        ],
    };
  }

  int _nextSupplierId = 500;
  int _nextSupplierNcrId = 800;

  /// One supplier NCR wherever it sits, by id — what every write in this fake
  /// re-reads after changing it, since the real routes answer the whole record
  /// rather than a patch.
  Map<String, dynamic>? supplierNcrById(String id) {
    for (final rows in supplierNcrs.values) {
      for (final row in rows) {
        if (row['id'] == id) return row;
      }
    }
    return null;
  }

  /// Replaces one supplier NCR row wherever it sits, keeping the list's order.
  void _replaceSupplierNcr(String id, Map<String, dynamic> updated) {
    supplierNcrs = {
      for (final entry in supplierNcrs.entries)
        entry.key: [
          for (final row in entry.value)
            if (row['id'] == id) updated else row,
        ],
    };
  }

  /// Replaces one Non-conformance row wherever it sits, keeping the list's
  /// order — what every write in this fake answers with, since the real
  /// routes answer the whole record rather than a patch.
  void _replaceNonconformance(String id, Map<String, dynamic> updated) {
    nonconformances = {
      for (final entry in nonconformances.entries)
        entry.key: [
          for (final row in entry.value)
            if (row['id'] == id) updated else row,
        ],
    };
  }

  /// Replaces one Safety incident row wherever it sits, mirroring
  /// [_replaceNonconformance] exactly (issue #228).
  void _replaceSafetyIncident(String id, Map<String, dynamic> updated) {
    safetyIncidents = {
      for (final entry in safetyIncidents.entries)
        entry.key: [
          for (final row in entry.value)
            if (row['id'] == id) updated else row,
        ],
    };
  }

  /// Replaces one Safety observation row wherever it sits, mirroring
  /// [_replaceSafetyIncident] exactly (issue #231).
  void _replaceSafetyObservation(String id, Map<String, dynamic> updated) {
    safetyObservations = {
      for (final entry in safetyObservations.entries)
        entry.key: [
          for (final row in entry.value)
            if (row['id'] == id) updated else row,
        ],
    };
  }

  /// Recomputes a row's cached disposition total and the status that follows
  /// from it, the way `settleDispositionStatus` (nonconformances.js) does for a
  /// real record (issue #206): the whole quantity having a Disposition closes
  /// it, part of it makes it `dispositioned`. A cancelled row is left alone,
  /// since a cancelled Non-conformance accepts nothing further.
  Map<String, dynamic> _settleDispositions(Map<String, dynamic> row) {
    if (row['status'] == 'cancelled') return row;
    final dispositions = (row['dispositions'] as List<dynamic>? ?? const []);
    var total = 0.0;
    for (final disposition in dispositions) {
      total += (disposition as Map<String, dynamic>)['quantity'] as num;
    }
    final affected = (row['quantityAffected'] as num).toDouble();
    final closed = total >= affected;
    return {
      ...row,
      'quantityDispositioned': total,
      'status': closed ? 'closed' : 'dispositioned',
      'closedAt': closed ? DateTime.now().toUtc().toIso8601String() : null,
    };
  }

  /// The production day a row is filed against — the row's own
  /// `productionDate` where it has one, and the detected date otherwise, which
  /// is the same fallback the real register's date range applies (ADR-0017's
  /// documented case of a Site with no shift calendar covering the moment).
  String _nonconformanceDayOf(Map<String, dynamic> row) {
    final productionDate = row['productionDate'] as String?;
    if (productionDate != null && productionDate.isNotEmpty) return productionDate;
    final detectedAt = row['detectedAt'] as String?;
    if (detectedAt == null || detectedAt.length < 10) return '';
    return detectedAt.substring(0, 10);
  }

  /// The Org Unit row for [orgUnitId], resolved off whatever tree rows this
  /// Fake Wire was given (any `parentId` key) — there is no Org Unit lookup
  /// endpoint for this client to call instead, the same reason
  /// `GrantedOrgUnit.where` (org_unit.dart) has no better source either.
  Map<String, dynamic>? _orgUnitRowFor(String orgUnitId) {
    for (final nodes in orgUnits.values) {
      for (final node in nodes) {
        if (node['id'] == orgUnitId) return node;
      }
    }
    return null;
  }

  /// The Org Unit name for [orgUnitId] — see [_orgUnitRowFor] for why it has
  /// to be resolved off the fixture rather than fetched.
  String _orgUnitNameFor(String orgUnitId) =>
      _orgUnitRowFor(orgUnitId)?['name'] as String? ?? 'Org Unit $orgUnitId';

  String? _jobRoleNameFor(String? jobRoleId) {
    if (jobRoleId == null) return null;
    for (final jobRole in jobRoles) {
      if (jobRole['id'] == jobRoleId) return jobRole['name'] as String;
    }
    return null;
  }

  /// Mirrors `createAssignment`'s own transfer semantics (directory.js): the
  /// Employee's currently open Assignment (`effectiveTo == null`), if there is
  /// one, is closed with the new row's own `effectiveFrom`; the new
  /// Assignment is inserted as current. Applied to every `employeeDetails`
  /// entry naming this Employee, the same `_applyEmployeeChanges` shape uses.
  Map<String, dynamic> _applyAssignment(String employeeId, Map<String, dynamic> body) {
    final orgUnitId = body['orgUnitId'] as String;
    final jobRoleId = body['jobRoleId'] as String?;
    final effectiveFrom = body['effectiveFrom'] as String;
    final newId = (_nextAssignmentId++).toString();

    final created = employeeAssignmentJson(
      newId,
      orgUnitId: orgUnitId,
      orgUnitName: _orgUnitNameFor(orgUnitId),
      jobRoleId: jobRoleId,
      jobRoleName: _jobRoleNameFor(jobRoleId),
      isCurrent: true,
      effectiveFrom: effectiveFrom,
    );

    Map<String, dynamic> close(Map<String, dynamic> detail) {
      final existing = (detail['assignments'] as List<dynamic>? ?? const [])
          .cast<Map<String, dynamic>>();
      final closed = [
        for (final assignment in existing)
          if (assignment['effectiveTo'] == null)
            {...assignment, 'effectiveTo': effectiveFrom, 'isCurrent': false}
          else
            assignment,
      ];
      return {...detail, 'assignments': [created, ...closed]};
    }

    employeeDetails = {
      for (final entry in employeeDetails.entries)
        entry.key: entry.value['id'] == employeeId ? close(entry.value) : entry.value,
    };

    return created;
  }

  /// The skill's own `(code, name)` for [skillId], resolved off whatever
  /// catalogue this Fake Wire was given — the same "no lookup endpoint, so
  /// resolve off what is already on hand" idiom [_orgUnitNameFor] follows.
  (String, String) _skillCodeNameFor(String skillId) {
    for (final skill in skills) {
      if (skill['id'] == skillId) return (skill['code'] as String, skill['name'] as String);
    }
    return ('SKILL-$skillId', 'Skill $skillId');
  }

  /// A lapsed qualification the same way `QUALIFICATION_IS_CURRENT_SQL`
  /// decides it server-side: expired against *today*, an expiry of null
  /// meaning "never expires". Mirrors the real trigger's own reasoning
  /// closely enough for this Fake Wire's own upsert below to answer an
  /// honest `isLapsed` after a PUT — a widget test that cares about a
  /// *specific* lapsed row still scripts `isLapsed` explicitly on
  /// `employeeSkillJson` rather than relying on this.
  bool _isLapsedFor(String? expiresOn) {
    if (expiresOn == null) return false;
    final expiry = DateTime.tryParse(expiresOn);
    if (expiry == null) return false;
    final today = DateTime.now();
    return expiry.isBefore(DateTime(today.year, today.month, today.day));
  }

  /// Records, or re-assesses, an Employee holding a skill — mirrors
  /// `recordEmployeeSkill`'s own upsert (skills.js): a second call for the
  /// same `(employeeId, skillId)` pair updates the existing row in place
  /// rather than appending a duplicate. Applied to every `employeeDetails`
  /// entry naming this Employee, the same shape [_applyAssignment] uses.
  /// Returns the bare `employeeSkill` row, the same shape the real route's
  /// own response carries — unused by `PeopleApi.recordEmployeeSkill` itself
  /// (it re-reads the record instead, per its own header), but built anyway
  /// so this Fake Wire answers something shaped like the real response.
  Map<String, dynamic> _applyEmployeeSkill(String employeeId, String skillId, Map<String, dynamic> body) {
    final (code, name) = _skillCodeNameFor(skillId);
    final proficiencyLevel = body['proficiencyLevel'] as int;
    final expiresOn = body['expiresOn'] as String?;
    final isLapsed = _isLapsedFor(expiresOn);

    Map<String, dynamic>? existingRow;
    for (final detail in employeeDetails.values) {
      if (detail['id'] != employeeId) continue;
      for (final row in (detail['skills'] as List<dynamic>? ?? const [])) {
        final mapped = row as Map<String, dynamic>;
        if ((mapped['skill'] as Map<String, dynamic>)['id'] == skillId) existingRow = mapped;
      }
    }
    final rowId = (existingRow?['id'] as String?) ?? (_nextEmployeeSkillId++).toString();
    final updated = employeeSkillJson(
      rowId,
      skillId,
      code,
      name,
      proficiencyLevel: proficiencyLevel,
      expiresOn: expiresOn,
      isLapsed: isLapsed,
    );

    Map<String, dynamic> upsert(Map<String, dynamic> detail) {
      final existing = (detail['skills'] as List<dynamic>? ?? const []).cast<Map<String, dynamic>>();
      final matchedIndex =
          existing.indexWhere((row) => (row['skill'] as Map<String, dynamic>)['id'] == skillId);
      final rows = [...existing];
      if (matchedIndex >= 0) {
        rows[matchedIndex] = updated;
      } else {
        rows.add(updated);
      }
      return {...detail, 'skills': rows};
    }

    employeeDetails = {
      for (final entry in employeeDetails.entries)
        entry.key: entry.value['id'] == employeeId ? upsert(entry.value) : entry.value,
    };

    return updated;
  }

  /// Applies a triage action's own changes to every Request row this Fake Wire
  /// holds naming [id] — both the triage queue ([triageRequests]) and the caller's
  /// own list ([myRequests]) — so a re-read honestly shows the change. Returns
  /// the updated row, or null when no list holds it.
  Map<String, dynamic>? _applyRequestChanges(String id, Map<String, dynamic> changes) {
    Map<String, dynamic>? updated;
    Map<String, List<Map<String, dynamic>>> apply(Map<String, List<Map<String, dynamic>>> source) => {
          for (final entry in source.entries)
            entry.key: [
              for (final row in entry.value)
                if (row['id'] == id) (updated = {...row, ...changes}) else row,
            ],
        };
    triageRequests = apply(triageRequests);
    myRequests = apply(myRequests);
    return updated;
  }

  /// Applies a downtime action's own changes to every Downtime event row this
  /// Fake Wire holds naming [id], across every Site's list. Returns the updated
  /// row, or null when no list holds it — so a close/classify response honestly
  /// carries the updated row the real server would send.
  Map<String, dynamic>? _applyDowntimeChanges(String id, Map<String, dynamic> changes) {
    Map<String, dynamic>? updated;
    downtime = {
      for (final entry in downtime.entries)
        entry.key: [
          for (final row in entry.value)
            if (row['id'] == id) (updated = {...row, ...changes}) else row,
        ],
    };
    return updated;
  }

  /// The Site whose Asset register holds [assetId], so a reported Breakdown
  /// lands in the same Site's list — the Fake Wire keeps no real Assets-to-Site
  /// link beyond [assets] itself.
  String? _siteOfAsset(String assetId) {
    for (final entry in assets.entries) {
      for (final asset in entry.value) {
        if (asset['id'] == assetId) return entry.key;
      }
    }
    return null;
  }

  /// The meter row this Fake Wire holds naming [id], or null.
  Map<String, dynamic>? _meterRow(String id) {
    for (final list in meters.values) {
      for (final meter in list) {
        if (meter['id'] == id) return meter;
      }
    }
    return null;
  }

  /// Applies a reading's or rollover's own changes to every meter row this
  /// Fake Wire holds naming [id], across every Site's list. Returns the updated
  /// row, or null when no list holds it.
  Map<String, dynamic>? _applyMeterChanges(String id, Map<String, dynamic> changes) {
    Map<String, dynamic>? updated;
    meters = {
      for (final entry in meters.entries)
        entry.key: [
          for (final row in entry.value)
            if (row['id'] == id) (updated = {...row, ...changes}) else row,
        ],
    };
    return updated;
  }

  /// The Downtime event row this Fake Wire holds naming [id], or null.
  Map<String, dynamic>? _downtimeRow(String id) {
    for (final list in downtime.values) {
      for (final row in list) {
        if (row['id'] == id) return row;
      }
    }
    return null;
  }

  /// Applies a write's own changes to every row this Fake Wire holds naming
  /// [id] — both [employees] (the listing) and [employeeDetails] (the detail
  /// view, keyed by id or by `'me'`) — so a re-read after a successful write,
  /// exactly what `DirectoryBloc`/`EmployeeDetailBloc` do rather than splice
  /// the write's own bare response in, actually shows the change.
  void _applyEmployeeChanges(String id, Map<String, dynamic> changes) {
    Map<String, dynamic> merge(Map<String, dynamic> row) {
      final merged = {...row, ...changes};
      // `display_name` is a Postgres GENERATED column (`first_name || ' ' ||
      // last_name`, baseline migration) — recomputed here so a correction to
      // either name is honestly reflected, the same way the real column
      // would be, rather than left stale until some unrelated field changed.
      if (changes.containsKey('firstName') || changes.containsKey('lastName')) {
        merged['displayName'] = '${merged['firstName']} ${merged['lastName']}';
      }
      return merged;
    }

    employees = [
      for (final e in employees)
        if (e['id'] == id) merge(e) else e,
    ];
    employeeDetails = {
      for (final entry in employeeDetails.entries)
        entry.key: entry.value['id'] == id ? merge(entry.value) : entry.value,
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

  // -------------------------------------------------------------------------
  // Pictures of a Quality issue, and the Site's slide show (issue #419).
  //
  // Their own section rather than branches inside the two registers' blocks:
  // the picture addresses hang off the same records, and the show is a Site
  // read, so putting them here keeps `_qualityPictures` the one place that
  // knows the four shapes and lets the existing register handlers stay as they
  // are. `issueImages` is what each record holds, keyed `<kind>:<id>`; a test
  // seeds it, or uploads into it.
  // -------------------------------------------------------------------------

  /// The pictures each record holds, keyed `'<kind>:<id>'`.
  final Map<String, List<Map<String, dynamic>>> issueImages = {};

  /// The bytes every picture address answers with. One picture's worth is
  /// enough for a widget test, and a real PNG so `Image.memory` can decode it.
  Uint8List issueImageBytes = onePixelPng;

  /// One Site's chosen issues, as `GET /sites/:siteId/slide-show` sends them.
  List<Map<String, dynamic>> slideShowIssues = [];

  int slideShowStatus = 200;
  String slideShowMessage = 'The slide show is unavailable.';
  int uploadImageStatus = 201;
  String uploadImageMessage = 'that picture is 9000000 bytes; the most a slide can hold is 5242880';
  int slideShowChoiceStatus = 200;
  String slideShowChoiceMessage = "Outside the caller's granted Org Units";
  int deleteImageStatus = 204;

  /// What was sent, for a test that asks what the Screen asked for.
  final List<(String, String, String?)> uploadImageRequests = [];

  /// (kind, id, chosen) for every slide-show toggle.
  final List<(String, String, bool)> slideShowChoiceRequests = [];

  /// The ordered list every `PUT .../slide-show/order` sent.
  final List<List<Map<String, dynamic>>> slideShowOrderRequests = [];

  http.Response? _qualityPictures(http.Request request) {
    final path = request.url.path;
    final method = request.method;

    // One picture's bytes, and its removal: `.../:id/images/:imageId`.
    final imageAddress = RegExp(
      r'^/api/quality/(nonconformances|complaints)/([^/]+)/images/([^/]+)$',
    ).firstMatch(path);
    if (imageAddress != null) {
      final id = imageAddress.group(3)!;
      if (method == 'GET') {
        return http.Response.bytes(issueImageBytes, 200, headers: {'content-type': 'image/png'});
      }
      if (method == 'DELETE') {
        if (deleteImageStatus != 204) {
          return http.Response(jsonEncode({'message': "Outside the caller's granted Org Units"}), deleteImageStatus);
        }
        final key = '${_kindOf(imageAddress.group(1)!)}:${imageAddress.group(2)!}';
        issueImages[key] = [
          for (final image in issueImages[key] ?? const <Map<String, dynamic>>[])
            if (image['id'] != id) image,
        ];
        return http.Response('', 204);
      }
    }

    // The list and the upload: `.../:id/images`.
    final listAddress = RegExp(
      r'^/api/quality/(nonconformances|complaints)/([^/]+)/images$',
    ).firstMatch(path);
    if (listAddress != null) {
      final key = '${_kindOf(listAddress.group(1)!)}:${listAddress.group(2)!}';
      if (method == 'GET') {
        return http.Response(jsonEncode({'images': issueImages[key] ?? const []}), 200);
      }
      if (method == 'POST') {
        uploadImageRequests.add((
          _kindOf(listAddress.group(1)!),
          listAddress.group(2)!,
          request.url.queryParameters['caption'],
        ));
        if (uploadImageStatus != 201) {
          return http.Response(jsonEncode({'message': uploadImageMessage}), uploadImageStatus);
        }
        final rows = [...(issueImages[key] ?? const <Map<String, dynamic>>[])];
        final image = {
          'id': '${rows.length + 1}',
          'kind': _kindOf(listAddress.group(1)!),
          'contentType': request.headers['content-type'] ?? 'image/png',
          'width': 800,
          'height': 600,
          'bytes': request.bodyBytes.length,
          'caption': request.url.queryParameters['caption'],
          'createdAt': '2026-11-02T08:00:00.000Z',
        };
        issueImages[key] = [...rows, image];
        return http.Response(jsonEncode({'image': image}), 201);
      }
    }

    // The order the show plays in.
    final orderAddress = RegExp(r'^/api/quality/sites/([^/]+)/slide-show/order$').firstMatch(path);
    if (orderAddress != null && method == 'PUT') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final slides = (body['slides'] as List<dynamic>).cast<Map<String, dynamic>>();
      slideShowOrderRequests.add(slides);
      final reordered = [
        for (var index = 0; index < slides.length; index++)
          for (final issue in slideShowIssues)
            if (issue['kind'] == slides[index]['kind'] && issue['id'] == slides[index]['id'])
              {...issue, 'position': index + 1},
      ];
      slideShowIssues = reordered;
      return http.Response(jsonEncode({'siteId': orderAddress.group(1), 'issues': slideShowIssues}), 200);
    }

    // One Site's show.
    final showAddress = RegExp(r'^/api/quality/sites/([^/]+)/slide-show$').firstMatch(path);
    if (showAddress != null && method == 'GET') {
      slideShowSiteRequests.add(showAddress.group(1)!);
      if (slideShowStatus != 200) {
        return http.Response(jsonEncode({'message': slideShowMessage}), slideShowStatus);
      }
      return http.Response(
        jsonEncode({'siteId': showAddress.group(1), 'issues': slideShowIssues}),
        200,
      );
    }

    // Choose an issue, or take it off the wall.
    final choiceAddress =
        RegExp(r'^/api/quality/slide-show/(nonconformance|complaint)/([^/]+)$').firstMatch(path);
    if (choiceAddress != null && method == 'PUT') {
      final kind = choiceAddress.group(1)!;
      final id = choiceAddress.group(2)!;
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final chosen = body['chosen'] == true;
      slideShowChoiceRequests.add((kind, id, chosen));
      if (slideShowChoiceStatus != 200) {
        return http.Response(jsonEncode({'message': slideShowChoiceMessage}), slideShowChoiceStatus);
      }
      // The record's own flag is what the register row and the detail Screen
      // re-read, so the fake moves it too — otherwise a Screen that re-reads
      // (as the real one does) would answer the old value and the test would
      // be asserting a lie.
      if (kind == 'nonconformance') {
        final row = nonconformanceById(id);
        if (row != null) _replaceNonconformance(id, {...row, 'inSlideShow': chosen});
      } else {
        final row = complaintById(id);
        if (row != null) _replaceComplaint(id, {...row, 'inSlideShow': chosen});
      }
      return http.Response(
        jsonEncode({'kind': kind, 'id': id, 'inSlideShow': chosen, 'position': chosen ? 1 : null}),
        200,
      );
    }

    return null;
  }

  String _kindOf(String pathSegment) =>
      pathSegment == 'nonconformances' ? 'nonconformance' : 'complaint';

  /// The siteId of every `GET .../slide-show`, so a test can prove which Site
  /// the wall asked about.
  final List<String> slideShowSiteRequests = [];

  http.Client get client => MockClient((request) async {
        final path = request.url.path;
        requests.add('${request.method} $path');
        final pictureAnswer = _qualityPictures(request);
        if (pictureAnswer != null) return pictureAnswer;
        if (path == '/api/maintenance/floor/work-orders') {
          floorReads.add(request.headers['x-floor-device'] ?? '');
          if (floorGate != null) await floorGate!.future;
          if (floorWorkOrdersStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The floor work is unavailable.'}),
              floorWorkOrdersStatus,
            );
          }
          return http.Response(
            jsonEncode({'floor': floor, 'workOrders': floorWorkOrders}),
            200,
          );
        }
        final floorAssessmentPath =
            RegExp(r'^/api/maintenance/floor/assessments/(mine|[0-9]+)(/start|/submit|/result|/answers/([0-9]+))?$')
                .firstMatch(path);
        if (floorAssessmentPath != null) {
          final target = floorAssessmentPath.group(1)!;
          final action = floorAssessmentPath.group(2);
          final sitting = request.headers['x-assessment-sitting'];
          final recorded = <String, dynamic>{
            'request': '${request.method} $path',
            'device': request.headers['x-floor-device'],
            'identification': request.headers['x-technician-identification'],
            'sitting': sitting,
            if (request.method == 'PATCH' || request.method == 'POST') 'body': request.body.isEmpty ? null : jsonDecode(request.body),
          };
          floorAssessmentRequests.add(recorded);
          http.Response refuse(int status, String message) => _utf8Json({'message': message}, status);
          if (target == 'mine') {
            return _utf8Json({'attempts': floorAssessmentsMine}, 200);
          }
          if (action == '/start') {
            if (floorAssessmentStartStatus != 200) {
              return refuse(floorAssessmentStartStatus, 'That assessment could not be started.');
            }
            return _utf8Json({...?floorAssessmentPaper, 'sittingToken': floorSittingToken}, 200);
          }
          // Every other floor route is a sitting route.
          if (sitting != floorSittingToken || floorSittingStatus == 401) {
            return refuse(401, 'This sitting is invalid or has ended; identify again to continue');
          }
          if (floorSittingStatus != 200) return refuse(floorSittingStatus, 'That sitting could not be read.');
          final paper = floorAssessmentPaper!;
          if (action == '/result') {
            if (floorAssessmentResult == null) return refuse(409, 'this Assessment has not been marked yet');
            return _utf8Json(floorAssessmentResult!, 200);
          }
          if (action != null && action.startsWith('/answers/')) {
            final position = int.parse(floorAssessmentPath.group(3)!);
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            for (final question in (paper['paper'] as List<dynamic>).cast<Map<String, dynamic>>()) {
              if (question['position'] == position) {
                question['chosenOption'] = sent['chosenOption'];
                question['otherText'] = sent['otherText'];
              }
            }
          }
          if (action == '/submit') {
            (paper['attempt'] as Map<String, dynamic>)['status'] = 'submitted';
          }
          // Each answer is a fresh payload whose `serverNow` has moved on.
          paper['serverNow'] = '2026-11-24T10:00:30.000Z';
          return _utf8Json(paper, 200);
        }
        if (path == '/api/maintenance/floor/training/to-confirm' && request.method == 'GET') {
          floorTrainingRequests.add({
            'request': 'GET $path',
            'device': request.headers['x-floor-device'],
            'identification': request.headers['x-technician-identification'],
          });
          if (floorTrainingToConfirmStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'Your training is unavailable.'}),
              floorTrainingToConfirmStatus,
            );
          }
          return http.Response(jsonEncode({'trainingToConfirm': floorTrainingToConfirm}), 200);
        }
        if (path == '/api/maintenance/floor/signature' && request.method == 'GET') {
          floorTrainingRequests.add({
            'request': 'GET $path',
            'device': request.headers['x-floor-device'],
            'identification': request.headers['x-technician-identification'],
          });
          if (floorSignature == null) {
            return http.Response(jsonEncode({'message': 'Signature not found'}), 404);
          }
          return http.Response.bytes(floorSignature!, 200, headers: {'content-type': 'image/png'});
        }
        final floorAnswerPath =
            RegExp(r'^/api/maintenance/floor/training/trainees/([^/]+)/answer$').firstMatch(path);
        if (request.method == 'POST' && floorAnswerPath != null) {
          final traineeId = floorAnswerPath.group(1)!;
          floorTrainingRequests.add({
            'request': 'POST $path',
            'device': request.headers['x-floor-device'],
            'identification': request.headers['x-technician-identification'],
            'body': jsonDecode(request.body),
          });
          if (floorTrainingAnswerStatus != 200) {
            return http.Response(
              jsonEncode({'message': floorTrainingAnswerMessage}),
              floorTrainingAnswerStatus,
            );
          }
          floorTrainingToConfirm = [
            for (final row in floorTrainingToConfirm)
              if (row['traineeId'] != traineeId) row,
          ];
          return http.Response(jsonEncode({'trainingRecord': trainingRecordJson('1')}), 200);
        }
        if (request.method == 'POST' && path == '/api/maintenance/floor/identify') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          floorIdentifications.add({
            'employeeNo': sent['employeeNo'],
            'pin': sent['pin'],
            'device': request.headers['x-floor-device'],
          });
          if (floorIdentifyStatus != 200) {
            return http.Response(jsonEncode({'message': floorIdentifyMessage}), floorIdentifyStatus);
          }
          return http.Response(
            jsonEncode({
              'identification': floorIdentificationToken,
              'expiresAt': DateTime.now().add(const Duration(minutes: 2)).toUtc().toIso8601String(),
              'employee': floorEmployee,
            }),
            200,
          );
        }
        // The Supplier list and the supplier NCRs (issue #215). Mirrors
        // supplier-routes.js and supplier-ncr-routes.js: the list applies
        // `includeInactive` and `search`, the register applies the Supplier, the
        // status and the Org Unit with everything beneath it, and every write
        // answers the whole record the way the real routes do.
        if (request.method == 'POST' && path == '/api/quality/suppliers') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          supplierPosts.add(sent);
          if (createSupplierStatus != 201) {
            return http.Response(
              jsonEncode({'message': createSupplierMessage}),
              createSupplierStatus,
            );
          }
          final id = (_nextSupplierId++).toString();
          final created = supplierJson(
            id,
            sent['code'] as String,
            sent['name'] as String,
            contactEmail: sent['contactEmail'] as String?,
          );
          suppliers = [...suppliers, created];
          return http.Response(jsonEncode({'supplier': created}), 201);
        }
        if (request.method == 'PATCH' && path.startsWith('/api/quality/suppliers/')) {
          final id = path.substring('/api/quality/suppliers/'.length);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          supplierPatches.add((id, body));
          if (updateSupplierStatus != 200) {
            return http.Response(
              jsonEncode({'message': updateSupplierMessage}),
              updateSupplierStatus,
            );
          }
          Map<String, dynamic>? updated;
          suppliers = [
            for (final row in suppliers)
              if (row['id'] == id) (updated = {...row, ...body}) else row,
          ];
          if (updated == null) {
            return http.Response(jsonEncode({'message': 'Supplier not found'}), 404);
          }
          return http.Response(jsonEncode({'supplier': updated}), 200);
        }
        if (path == '/api/quality/suppliers') {
          supplierListRequests.add(request.url.queryParameters);
          if (suppliersStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The Supplier list is unavailable.'}),
              suppliersStatus,
            );
          }
          final query = request.url.queryParameters;
          final includeInactive = query['includeInactive'] == 'true';
          final term = (query['search'] ?? '').trim().toLowerCase();
          final sent = [
            for (final row in suppliers)
              if (includeInactive || row['isActive'] != false)
                if (term.isEmpty ||
                    (row['code'] as String).toLowerCase().contains(term) ||
                    (row['name'] as String).toLowerCase().contains(term))
                  row,
          ];
          return http.Response(jsonEncode({'suppliers': sent}), 200);
        }
        if (path.startsWith('/api/quality/sites/') && path.endsWith('/supplier-ncrs')) {
          final siteId = path.split('/')[4];
          if (request.method == 'POST') {
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            supplierNcrPosts.add(sent);
            if (createSupplierNcrStatus != 201) {
              return http.Response(
                jsonEncode({'message': createSupplierNcrMessage}),
                createSupplierNcrStatus,
              );
            }
            final supplierId = sent['supplierId'] as String;
            final orgUnitId = sent['orgUnitId'] as String;
            Map<String, dynamic>? supplier;
            for (final row in suppliers) {
              if (row['id'] == supplierId) supplier = row;
            }
            if (supplier == null) {
              return http.Response(jsonEncode({'message': 'Supplier not found'}), 404);
            }
            final productId = sent['productId'] as String?;
            Map<String, dynamic>? product;
            for (final row in products) {
              if (row['id'] == productId) product = row;
            }
            final defectCodeId = sent['defectCodeId'] as String?;
            Map<String, dynamic>? defectCode;
            for (final code in defectCodes) {
              if (code['id'] == defectCodeId) defectCode = code;
            }
            final quantity = sent['quantity'] as num?;
            final responseDueDate = sent['responseDueDate'] as String?;
            final id = (_nextSupplierNcrId++).toString();
            final created = supplierNcrJson(
              id,
              'SN-2026-${id.padLeft(5, '0')}',
              supplierId: supplierId,
              supplierCode: supplier['code'] as String? ?? 'SUP-?',
              supplierName: supplier['name'] as String? ?? 'Supplier',
              productId: productId,
              productCode: product?['code'] as String?,
              productName: product?['name'] as String?,
              defectCodeId: defectCodeId,
              defectCodeCode: defectCode?['code'] as String?,
              defectCodeName: defectCode?['name'] as String?,
              orgUnitId: orgUnitId,
              orgUnitName: _orgUnitNameFor(orgUnitId),
              siteId: siteId,
              incomingLotRef: sent['incomingLotRef'] as String?,
              purchaseRef: sent['purchaseRef'] as String?,
              quantityAffected: quantity ?? 0,
              uomCode: sent['uomCode'] as String? ??
                  product?['uomCode'] as String? ??
                  'EA',
              disposition: sent['disposition'] as String? ?? 'return_to_supplier',
              responseDueDate: responseDueDate,
              responseDueAt: responseDueDate == null
                  ? null
                  : '${responseDueDate}T23:59:59.999999+07:00',
              description: sent['description'] as String?,
            );
            supplierNcrs = {
              ...supplierNcrs,
              siteId: [created, ...(supplierNcrs[siteId] ?? const [])],
            };
            return http.Response(jsonEncode({'supplierNcr': created}), 201);
          }
          supplierNcrListRequests.add(request.url.queryParameters);
          if (supplierNcrsStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The supplier NCR register is unavailable.'}),
              supplierNcrsStatus,
            );
          }
          final query = request.url.queryParameters;
          final orgUnitId = query['orgUnitId'];
          final scope = orgUnitId == null ? null : nonconformanceOrgUnitScope(orgUnitId);
          final status = query['status'];
          final supplierId = query['supplierId'];
          final sent = [
            for (final row in supplierNcrs[siteId] ?? const <Map<String, dynamic>>[])
              if (scope == null || scope.contains(row['orgUnitId']))
                if (status == null || row['status'] == status)
                  if (supplierId == null || row['supplierId'] == supplierId) row,
          ];
          return http.Response(
            jsonEncode({'supplierNcrs': sent, 'truncated': supplierNcrsTruncated}),
            200,
          );
        }
        if (path.startsWith('/api/quality/supplier-ncrs/')) {
          final remainder = path.substring('/api/quality/supplier-ncrs/'.length);

          if (remainder.endsWith('/disposition') && request.method == 'POST') {
            final id = remainder.substring(0, remainder.length - '/disposition'.length);
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            supplierNcrDispositions.add((id, sent));
            final row = supplierNcrById(id);
            if (row == null) {
              return http.Response(jsonEncode({'message': 'Supplier NCR not found'}), 404);
            }
            if (supplierNcrDispositionStatus != 200) {
              return http.Response(
                jsonEncode({'message': supplierNcrDispositionMessage}),
                supplierNcrDispositionStatus,
              );
            }
            final disposition = sent['disposition'] as String?;
            const allowed = [
              'return_to_supplier',
              'scrap',
              'rework_at_cost',
              'sort',
              'use_as_is',
            ];
            if (disposition == null || !allowed.contains(disposition)) {
              return http.Response(
                jsonEncode({
                  'message': 'disposition must be one of: ${allowed.join(', ')}',
                }),
                400,
              );
            }
            final cost = sent['costRecovered'] as num?;
            if (cost != null && cost < 0) {
              return http.Response(
                jsonEncode({'message': 'costRecovered must be at least 0'}),
                400,
              );
            }
            final updated = {
              ...row,
              'disposition': disposition,
              'costRecovered': cost,
              'currency': sent['currency'] as String? ?? row['currency'],
            };
            _replaceSupplierNcr(id, updated);
            return http.Response(jsonEncode({'supplierNcr': updated}), 200);
          }

          if (remainder.endsWith('/close') && request.method == 'POST') {
            final id = remainder.substring(0, remainder.length - '/close'.length);
            supplierNcrCloses.add(id);
            final row = supplierNcrById(id);
            if (row == null) {
              return http.Response(jsonEncode({'message': 'Supplier NCR not found'}), 404);
            }
            if (supplierNcrCloseStatus != 200) {
              return http.Response(
                jsonEncode({'message': supplierNcrCloseMessage}),
                supplierNcrCloseStatus,
              );
            }
            if (row['status'] == 'closed' || row['status'] == 'rejected') {
              return http.Response(
                jsonEncode({
                  'message': 'that supplier NCR is ${row['status']} and cannot be changed',
                }),
                409,
              );
            }
            final closed = {
              ...row,
              'status': 'closed',
              'closedAt': DateTime.now().toUtc().toIso8601String(),
              // A closed NCR is never marked late — the real read's own rule
              // (supplier-ncrs.js).
              'isOverdue': false,
            };
            _replaceSupplierNcr(id, closed);
            return http.Response(jsonEncode({'supplierNcr': closed}), 200);
          }

          if (remainder.endsWith('/nonconformance') && request.method == 'POST') {
            final id = remainder.substring(0, remainder.length - '/nonconformance'.length);
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            supplierNcrNonconformancePosts.add((id, sent));
            final row = supplierNcrById(id);
            if (row == null) {
              return http.Response(jsonEncode({'message': 'Supplier NCR not found'}), 404);
            }
            if (supplierNcrNonconformanceStatus != 201) {
              return http.Response(
                jsonEncode({'message': supplierNcrNonconformanceMessage}),
                supplierNcrNonconformanceStatus,
              );
            }
            final productId = (sent['productId'] as String?) ?? row['productId'] as String?;
            if (productId == null) {
              return http.Response(
                jsonEncode({
                  'message': 'productId is required: this supplier NCR carries no Product to '
                      'record the Non-conformance about',
                }),
                400,
              );
            }
            final defectCodeId =
                (sent['defectCodeId'] as String?) ?? row['defectCodeId'] as String?;
            if (defectCodeId == null) {
              return http.Response(
                jsonEncode({
                  'message': 'defectCodeId is required: this supplier NCR carries no Defect '
                      'code to record the Non-conformance with',
                }),
                400,
              );
            }
            Map<String, dynamic>? product;
            for (final candidate in products) {
              if (candidate['id'] == productId) product = candidate;
            }
            final siteId = row['siteId'] as String;
            final ncId = (_nextNonconformanceId++).toString();
            final recorded = nonconformanceJson(
              ncId,
              'NC-HCM-2026-${ncId.padLeft(5, '0')}',
              detectionPoint: 'incoming',
              severity: row['severity'] as String? ?? 'major',
              quantityAffected: (sent['quantity'] as num?) ??
                  (row['quantityAffected'] as num?) ??
                  1,
              lotRef: row['incomingLotRef'] as String?,
              description: sent['description'] as String? ?? row['description'] as String?,
              immediateContainment: sent['immediateContainment'] as String?,
              orgUnitId: row['orgUnitId'] as String,
              orgUnitName: row['orgUnitName'] as String,
              siteId: siteId,
              productId: productId,
              productCode: product?['code'] as String? ?? 'PRD-?',
              productName: product?['name'] as String? ?? 'Product',
              defectCodeId: defectCodeId,
              defectCodeCode: row['defectCodeCode'] as String? ?? 'CODE-?',
              defectCodeName: row['defectCodeName'] as String? ?? 'Defect code',
            );
            nonconformances = {
              ...nonconformances,
              siteId: [recorded, ...(nonconformances[siteId] ?? const [])],
            };
            final linked = {
              ...row,
              'productId': productId,
              'productCode': product?['code'] as String? ?? row['productCode'],
              'productName': product?['name'] as String? ?? row['productName'],
              'defectCodeId': defectCodeId,
              'nonconformance': supplierNcrNonconformanceJson(
                ncId,
                recorded['issueNo'] as String,
                detectionPoint: 'incoming',
                severity: recorded['severity'] as String,
                quantityAffected: recorded['quantityAffected'] as num?,
              ),
            };
            _replaceSupplierNcr(id, linked);
            return http.Response(
              jsonEncode({'nonconformance': recorded, 'supplierNcr': linked}),
              201,
            );
          }

          if (remainder.endsWith('/link') && request.method == 'POST') {
            final id = remainder.substring(0, remainder.length - '/link'.length);
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            supplierNcrLinks.add((id, sent));
            final row = supplierNcrById(id);
            if (row == null) {
              return http.Response(jsonEncode({'message': 'Supplier NCR not found'}), 404);
            }
            if (linkSupplierNcrStatus != 200) {
              return http.Response(
                jsonEncode({'message': linkSupplierNcrMessage}),
                linkSupplierNcrStatus,
              );
            }
            if (row['nonconformance'] != null) {
              return http.Response(
                jsonEncode({'message': 'this supplier NCR already names a Non-conformance'}),
                409,
              );
            }
            final nonconformanceId = sent['nonconformanceId'] as String?;
            Map<String, dynamic>? candidate;
            for (final rows in nonconformances.values) {
              for (final nc in rows) {
                if (nc['id'] == nonconformanceId) candidate = nc;
              }
            }
            if (candidate == null) {
              return http.Response(
                jsonEncode({'message': 'Non-conformance not found'}),
                404,
              );
            }
            final linked = {
              ...row,
              'nonconformance': supplierNcrNonconformanceJson(
                nonconformanceId!,
                candidate['issueNo'] as String,
                detectionPoint: candidate['detectionPoint'] as String? ?? 'incoming',
                severity: candidate['severity'] as String? ?? 'major',
                quantityAffected: candidate['quantityAffected'] as num?,
              ),
            };
            _replaceSupplierNcr(id, linked);
            return http.Response(jsonEncode({'supplierNcr': linked}), 200);
          }

          if (request.method == 'GET') {
            supplierNcrReads.add(path);
            if (supplierNcrDetailStatus != 200) {
              return http.Response(
                jsonEncode({'message': 'The Supplier NCR could not be read.'}),
                supplierNcrDetailStatus,
              );
            }
            final row = supplierNcrById(remainder);
            if (row == null) {
              return http.Response(jsonEncode({'message': 'Supplier NCR not found'}), 404);
            }
            return http.Response(jsonEncode({'supplierNcr': row}), 200);
          }
        }
        // The Customer list and the customer complaints (issue #214). Mirrors
        // customer-routes.js and customer-complaint-routes.js: the list applies
        // `includeInactive` and `search`, the register applies the status and
        // the Org Unit with everything beneath it, and every complaint write
        // answers the whole record the way the real routes do.
        if (request.method == 'POST' && path == '/api/quality/customers') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          customerPosts.add(sent);
          if (createCustomerStatus != 201) {
            return http.Response(
              jsonEncode({'message': createCustomerMessage}),
              createCustomerStatus,
            );
          }
          final id = (_nextCustomerId++).toString();
          final created = customerJson(
            id,
            sent['code'] as String,
            sent['name'] as String,
            contactEmail: sent['contactEmail'] as String?,
          );
          customers = [...customers, created];
          return http.Response(jsonEncode({'customer': created}), 201);
        }
        if (request.method == 'PATCH' && path.startsWith('/api/quality/customers/')) {
          final id = path.substring('/api/quality/customers/'.length);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          customerPatches.add((id, body));
          if (updateCustomerStatus != 200) {
            return http.Response(
              jsonEncode({'message': updateCustomerMessage}),
              updateCustomerStatus,
            );
          }
          Map<String, dynamic>? updated;
          customers = [
            for (final row in customers)
              if (row['id'] == id) (updated = {...row, ...body}) else row,
          ];
          if (updated == null) {
            return http.Response(jsonEncode({'message': 'Customer not found'}), 404);
          }
          return http.Response(jsonEncode({'customer': updated}), 200);
        }
        if (path == '/api/quality/customers') {
          customerListRequests.add(request.url.queryParameters);
          if (customersStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The Customer list is unavailable.'}),
              customersStatus,
            );
          }
          final query = request.url.queryParameters;
          final includeInactive = query['includeInactive'] == 'true';
          final term = (query['search'] ?? '').trim().toLowerCase();
          final sent = [
            for (final row in customers)
              if (includeInactive || row['isActive'] != false)
                if (term.isEmpty ||
                    (row['code'] as String).toLowerCase().contains(term) ||
                    (row['name'] as String).toLowerCase().contains(term))
                  row,
          ];
          return http.Response(jsonEncode({'customers': sent}), 200);
        }
        if (path.startsWith('/api/quality/sites/') && path.endsWith('/complaints')) {
          final siteId = path.split('/')[4];
          if (request.method == 'POST') {
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            complaintPosts.add(sent);
            if (createComplaintStatus != 201) {
              return http.Response(
                jsonEncode({'message': createComplaintMessage}),
                createComplaintStatus,
              );
            }
            final customerId = sent['customerId'] as String;
            final productId = sent['productId'] as String;
            final orgUnitId = sent['orgUnitId'] as String;
            Map<String, dynamic>? customer;
            for (final row in customers) {
              if (row['id'] == customerId) customer = row;
            }
            Map<String, dynamic>? product;
            for (final row in products) {
              if (row['id'] == productId) product = row;
            }
            final defectCodeId = sent['defectCodeId'] as String?;
            Map<String, dynamic>? defectCode;
            for (final code in defectCodes) {
              if (code['id'] == defectCodeId) defectCode = code;
            }
            final quantity = sent['quantity'] as num?;
            final responseDueDate = sent['responseDueDate'] as String?;
            final id = (_nextComplaintId++).toString();
            final created = customerComplaintJson(
              id,
              'CC-2026-${id.padLeft(5, '0')}',
              customerId: customerId,
              customerCode: customer?['code'] as String? ?? 'CUST-?',
              customerName: customer?['name'] as String? ?? 'Customer',
              productId: productId,
              productCode: product?['code'] as String? ?? 'PRD-?',
              productName: product?['name'] as String? ?? 'Product',
              defectCodeId: defectCodeId,
              defectCodeCode: defectCode?['code'] as String?,
              defectCodeName: defectCode?['name'] as String?,
              orgUnitId: orgUnitId,
              orgUnitName: _orgUnitNameFor(orgUnitId),
              siteId: siteId,
              complaintType: sent['complaintType'] as String? ?? 'quality',
              severity: sent['severity'] as String? ?? 'major',
              quantityAffected: quantity,
              uomCode: quantity == null ? null : (product?['uomCode'] as String? ?? 'EA'),
              customerRef: sent['customerRef'] as String?,
              lotRef: sent['lotRef'] as String?,
              description: sent['description'] as String? ?? '',
              responseDueDate: responseDueDate,
              responseDueAt:
                  responseDueDate == null ? null : '${responseDueDate}T23:59:59.999999+07:00',
              isWarranty: sent['isWarranty'] == true,
            );
            complaints = {
              ...complaints,
              siteId: [created, ...(complaints[siteId] ?? const [])],
            };
            return http.Response(jsonEncode({'complaint': created}), 201);
          }
          complaintListRequests.add(request.url.queryParameters);
          if (complaintsStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The complaint register is unavailable.'}),
              complaintsStatus,
            );
          }
          final query = request.url.queryParameters;
          final orgUnitId = query['orgUnitId'];
          final scope = orgUnitId == null ? null : nonconformanceOrgUnitScope(orgUnitId);
          final status = query['status'];
          final sent = [
            for (final row in complaints[siteId] ?? const <Map<String, dynamic>>[])
              if (scope == null || scope.contains(row['orgUnitId']))
                if (status == null || row['status'] == status) row,
          ];
          return http.Response(
            jsonEncode({'complaints': sent, 'truncated': complaintsTruncated}),
            200,
          );
        }
        if (path.startsWith('/api/quality/complaints/')) {
          final remainder = path.substring('/api/quality/complaints/'.length);

          if (remainder.endsWith('/respond') && request.method == 'POST') {
            final id = remainder.substring(0, remainder.length - '/respond'.length);
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            complaintResponds.add((id, sent));
            final row = complaintById(id);
            if (row == null) {
              return http.Response(jsonEncode({'message': 'Customer complaint not found'}), 404);
            }
            if (respondToComplaintStatus != 200) {
              return http.Response(
                jsonEncode({'message': respondToComplaintMessage}),
                respondToComplaintStatus,
              );
            }
            final note = (sent['responseNote'] as String?)?.trim() ?? '';
            if (note.isEmpty) {
              return http.Response(
                jsonEncode({'message': 'responseNote is required to close a complaint'}),
                400,
              );
            }
            final closed = {
              ...row,
              'status': 'closed',
              'closedAt': DateTime.now().toUtc().toIso8601String(),
              'firstResponseAt': row['firstResponseAt'] ??
                  DateTime.now().toUtc().toIso8601String(),
              'responseNote': note,
              // A complaint that is finished with is never marked late — the
              // real read's own rule (customer-complaints.js).
              'isOverdue': false,
            };
            _replaceComplaint(id, closed);
            return http.Response(jsonEncode({'complaint': closed}), 200);
          }

          if (remainder.endsWith('/nonconformance') && request.method == 'POST') {
            final id = remainder.substring(0, remainder.length - '/nonconformance'.length);
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            complaintNonconformancePosts.add((id, sent));
            final row = complaintById(id);
            if (row == null) {
              return http.Response(jsonEncode({'message': 'Customer complaint not found'}), 404);
            }
            if (complaintNonconformanceStatus != 201) {
              return http.Response(
                jsonEncode({'message': complaintNonconformanceMessage}),
                complaintNonconformanceStatus,
              );
            }
            final siteId = row['siteId'] as String;
            final ncId = (_nextNonconformanceId++).toString();
            final recorded = nonconformanceJson(
              ncId,
              'NC-HCM-2026-${ncId.padLeft(5, '0')}',
              detectionPoint: 'customer',
              severity: row['severity'] as String? ?? 'major',
              quantityAffected: (sent['quantity'] as num?) ??
                  (row['quantityAffected'] as num?) ??
                  1,
              lotRef: row['lotRef'] as String?,
              description: sent['description'] as String? ?? row['description'] as String?,
              immediateContainment: sent['immediateContainment'] as String?,
              orgUnitId: row['orgUnitId'] as String,
              orgUnitName: row['orgUnitName'] as String,
              siteId: siteId,
              productId: row['productId'] as String,
              productCode: row['productCode'] as String,
              productName: row['productName'] as String,
              defectCodeId: (sent['defectCodeId'] as String?) ?? row['defectCodeId'] as String,
              defectCodeCode: row['defectCodeCode'] as String? ?? 'CODE-?',
              defectCodeName: row['defectCodeName'] as String? ?? 'Defect code',
            );
            nonconformances = {
              ...nonconformances,
              siteId: [recorded, ...(nonconformances[siteId] ?? const [])],
            };
            final linked = {
              ...row,
              'nonconformance': complaintNonconformanceJson(
                ncId,
                recorded['issueNo'] as String,
                detectionPoint: 'customer',
                severity: recorded['severity'] as String,
                quantityAffected: recorded['quantityAffected'] as num,
              ),
            };
            _replaceComplaint(id, linked);
            return http.Response(
              jsonEncode({'nonconformance': recorded, 'complaint': linked}),
              201,
            );
          }

          if (remainder.endsWith('/link') && request.method == 'POST') {
            final id = remainder.substring(0, remainder.length - '/link'.length);
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            complaintLinks.add((id, sent));
            final row = complaintById(id);
            if (row == null) {
              return http.Response(jsonEncode({'message': 'Customer complaint not found'}), 404);
            }
            if (linkComplaintStatus != 200) {
              return http.Response(
                jsonEncode({'message': linkComplaintMessage}),
                linkComplaintStatus,
              );
            }
            final candidateId = sent['nonconformanceId'] as String;
            final candidate = nonconformanceById(candidateId);
            if (candidate == null) {
              return http.Response(jsonEncode({'message': 'Non-conformance not found'}), 404);
            }
            final linked = {
              ...row,
              'nonconformance': complaintNonconformanceJson(
                candidateId,
                candidate['issueNo'] as String,
                status: candidate['status'] as String,
                detectionPoint: candidate['detectionPoint'] as String,
                severity: candidate['severity'] as String,
                quantityAffected: candidate['quantityAffected'] as num,
              ),
            };
            _replaceComplaint(id, linked);
            return http.Response(jsonEncode({'complaint': linked}), 200);
          }

          if (remainder.isNotEmpty && !remainder.contains('/')) {
            complaintReads.add(path);
            if (complaintDetailStatus != 200) {
              return http.Response(
                jsonEncode({'message': 'The Customer complaint could not be read.'}),
                complaintDetailStatus,
              );
            }
            final row = complaintById(remainder);
            if (row == null) {
              return http.Response(jsonEncode({'message': 'Customer complaint not found'}), 404);
            }
            return http.Response(jsonEncode({'complaint': row}), 200);
          }
        }
        // The Quality Module's floor door (issue #207): the two catalogues a
        // device must choose from, and the recording it makes. Mirrors
        // quality/floor-routes.js — the reads answer the same catalogues the
        // Account-facing addresses above answer (active rows only, which is
        // all the floor read offers), and the write answers the row the API
        // would have written, with the identified Employee as its detected-by
        // and no Account at all.
        if (request.method == 'GET' &&
            (path == '/api/quality/floor/products' ||
                path == '/api/quality/floor/defect-codes')) {
          floorCatalogueReads.add(request.headers['x-floor-device'] ?? '');
          if (floorCataloguesStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The floor catalogue is unavailable.'}),
              floorCataloguesStatus,
            );
          }
          if (path.endsWith('/defect-codes')) {
            return http.Response(
              jsonEncode({
                'defectCodes': [
                  for (final code in defectCodes)
                    if (code['isActive'] != false) code,
                ],
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'products': [
                for (final product in products)
                  if (product['isActive'] != false) product,
              ],
            }),
            200,
          );
        }
        if (request.method == 'POST' && path == '/api/quality/floor/nonconformances') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          floorNonconformancePosts.add({
            'device': request.headers['x-floor-device'],
            'identification': request.headers['x-technician-identification'],
            'body': sent,
          });
          if (floorNonconformanceStatus != 201) {
            return http.Response(
              jsonEncode({'message': floorNonconformanceMessage}),
              floorNonconformanceStatus,
            );
          }
          final productId = sent['productId'] as String;
          final defectCodeId = sent['defectCodeId'] as String;
          final orgUnitId = sent['orgUnitId'] as String;
          Map<String, dynamic>? product;
          for (final row in products) {
            if (row['id'] == productId) product = row;
          }
          Map<String, dynamic>? defectCode;
          for (final code in defectCodes) {
            if (code['id'] == defectCodeId) defectCode = code;
          }
          final containment = sent['immediateContainment'] as String?;
          final id = (_nextNonconformanceId++).toString();
          final created = {
            ...nonconformanceJson(
              id,
              'NC-HCM-2026-${id.padLeft(5, '0')}',
              status: containment == null ? 'open' : 'contained',
              detectionPoint: sent['detectionPoint'] as String,
              severity:
                  sent['severity'] as String? ?? (defectCode?['defaultSeverity'] as String? ?? 'minor'),
              quantityAffected: sent['quantity'] as num,
              uomCode: product?['uomCode'] as String? ?? 'EA',
              lotRef: sent['lotRef'] as String?,
              // The floor door names an Employee and no Account — the two are
              // never both filled (nonconformances.js's own note).
              recordedByAccountId: null,
              description: sent['description'] as String?,
              immediateContainment: containment,
              orgUnitId: orgUnitId,
              orgUnitName: _orgUnitNameFor(orgUnitId),
              productId: productId,
              productCode: product?['code'] as String? ?? 'PRD-?',
              productName: product?['name'] as String? ?? 'Product',
              defectCodeId: defectCodeId,
              defectCodeCode: defectCode?['code'] as String? ?? 'CODE-?',
              defectCodeName: defectCode?['name'] as String? ?? 'Defect code',
              defectCodeDefaultSeverity:
                  defectCode?['defaultSeverity'] as String? ?? 'minor',
            ),
            'detectedBy': floorEmployee['id'],
          };
          return http.Response(jsonEncode({'nonconformance': created}), 201);
        }
        // The Quality Module's two catalogues (issue #203). Each pair of
        // handlers mirrors its own route file: the write answers the row the
        // real one answers with, and the read applies `includeInactive` and
        // `search` the way products.js's listProducts does — after every other
        // filter, so a test can prove a search the way the registration test
        // proves a query.
        if (request.method == 'POST' && path == '/api/quality/products') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          productPosts.add(sent);
          if (createProductStatus != 201) {
            return http.Response(jsonEncode({'message': createProductMessage}), createProductStatus);
          }
          final id = (_nextProductId++).toString();
          final uomCode = sent['uomCode'] as String;
          String? uomName;
          for (final row in unitsOfMeasure) {
            if (row['code'] == uomCode) uomName = row['name'] as String?;
          }
          final created = productJson(
            id,
            sent['code'] as String,
            sent['name'] as String,
            uomCode: uomCode,
            uomName: uomName ?? uomCode,
          );
          products = [...products, created];
          return http.Response(jsonEncode({'product': created}), 201);
        }
        if (request.method == 'PATCH' && path.startsWith('/api/quality/products/')) {
          final id = path.substring('/api/quality/products/'.length);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          productPatches.add((id, body));
          if (updateProductStatus != 200) {
            return http.Response(jsonEncode({'message': updateProductMessage}), updateProductStatus);
          }
          Map<String, dynamic>? updated;
          products = [
            for (final product in products)
              if (product['id'] == id) (updated = {...product, ...body}) else product,
          ];
          if (updated == null) {
            return http.Response(jsonEncode({'message': 'Product not found'}), 404);
          }
          return http.Response(jsonEncode({'product': updated}), 200);
        }
        if (path == '/api/quality/products') {
          productListRequests.add(request.url.queryParameters);
          if (productsStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The Product catalogue is unavailable.'}),
              productsStatus,
            );
          }
          final includeInactive = request.url.queryParameters['includeInactive'] == 'true';
          final search = request.url.queryParameters['search'];
          var sent = includeInactive
              ? products
              : [for (final product in products) if (product['isActive'] != false) product];
          if (search != null && search.isNotEmpty) {
            final needle = search.toLowerCase();
            sent = [
              for (final product in sent)
                if ((product['code'] as String).toLowerCase().contains(needle) ||
                    (product['name'] as String).toLowerCase().contains(needle))
                  product,
            ];
          }
          return http.Response(jsonEncode({'products': sent}), 200);
        }
        if (request.method == 'POST' && path == '/api/quality/defect-codes') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          defectCodePosts.add(sent);
          if (createDefectCodeStatus != 201) {
            return http.Response(
              jsonEncode({'message': createDefectCodeMessage}),
              createDefectCodeStatus,
            );
          }
          final id = (_nextDefectCodeId++).toString();
          final created = defectCodeJson(
            id,
            sent['code'] as String,
            sent['name'] as String,
            parentId: sent['parentId']?.toString(),
            category: sent['category'] as String? ?? 'product',
            defaultSeverity: sent['defaultSeverity'] as String? ?? 'minor',
          );
          defectCodes = [...defectCodes, created];
          return http.Response(jsonEncode({'defectCode': created}), 201);
        }
        if (request.method == 'PATCH' && path.startsWith('/api/quality/defect-codes/')) {
          final id = path.substring('/api/quality/defect-codes/'.length);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          defectCodePatches.add((id, body));
          if (updateDefectCodeStatus != 200) {
            return http.Response(
              jsonEncode({'message': updateDefectCodeMessage}),
              updateDefectCodeStatus,
            );
          }
          Map<String, dynamic>? updated;
          defectCodes = [
            for (final code in defectCodes)
              if (code['id'] == id) (updated = {...code, ...body}) else code,
          ];
          if (updated == null) {
            return http.Response(jsonEncode({'message': 'Defect code not found'}), 404);
          }
          return http.Response(jsonEncode({'defectCode': updated}), 200);
        }
        if (path == '/api/quality/defect-codes') {
          defectCodeListRequests.add(request.url.queryParameters);
          if (defectCodesStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The Defect code catalogue is unavailable.'}),
              defectCodesStatus,
            );
          }
          final includeInactive = request.url.queryParameters['includeInactive'] == 'true';
          final sent = includeInactive
              ? defectCodes
              : [for (final code in defectCodes) if (code['isActive'] != false) code];
          return http.Response(jsonEncode({'defectCodes': sent}), 200);
        }
        // The Non-conformance register, and one record with its own quantity
        // history (issue #205). Mirrors nonconformance-routes.js: the list
        // applies the filters the address takes — Org Unit and everything
        // beneath it, status, Defect code, Product, severity, a production-day
        // range — the record answers the row the API would have written, and
        // every write answers the whole record the way the real routes do.
        if (path.startsWith('/api/quality/sites/') && path.endsWith('/nonconformances')) {
          final siteId = path.split('/')[4];
          if (request.method == 'POST') {
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            nonconformancePosts.add(sent);
            if (createNonconformanceStatus != 201) {
              return http.Response(
                jsonEncode({'message': createNonconformanceMessage}),
                createNonconformanceStatus,
              );
            }
            final productId = sent['productId'] as String;
            final defectCodeId = sent['defectCodeId'] as String;
            final orgUnitId = sent['orgUnitId'] as String;
            Map<String, dynamic>? product;
            for (final row in products) {
              if (row['id'] == productId) product = row;
            }
            Map<String, dynamic>? defectCode;
            for (final code in defectCodes) {
              if (code['id'] == defectCodeId) defectCode = code;
            }
            final severity =
                sent['severity'] as String? ?? (defectCode?['defaultSeverity'] as String? ?? 'minor');
            final containment = sent['immediateContainment'] as String?;
            final id = (_nextNonconformanceId++).toString();
            final created = nonconformanceJson(
              id,
              'NC-HCM-2026-${id.padLeft(5, '0')}',
              status: containment == null ? 'open' : 'contained',
              detectionPoint: sent['detectionPoint'] as String,
              severity: severity,
              quantityAffected: sent['quantity'] as num,
              uomCode: product?['uomCode'] as String? ?? 'EA',
              lotRef: sent['lotRef'] as String?,
              recordedByAccountId: '1',
              description: sent['description'] as String?,
              immediateContainment: containment,
              orgUnitId: orgUnitId,
              orgUnitName: _orgUnitNameFor(orgUnitId),
              siteId: siteId,
              productId: productId,
              productCode: product?['code'] as String? ?? 'PRD-?',
              productName: product?['name'] as String? ?? 'Product',
              defectCodeId: defectCodeId,
              defectCodeCode: defectCode?['code'] as String? ?? 'CODE-?',
              defectCodeName: defectCode?['name'] as String? ?? 'Defect code',
              defectCodeDefaultSeverity:
                  defectCode?['defaultSeverity'] as String? ?? 'minor',
              assetId: sent['assetId'] as String?,
              detectedAt: sent['detectedAt'] as String?,
            );
            nonconformances = {
              ...nonconformances,
              siteId: [created, ...(nonconformances[siteId] ?? const [])],
            };
            return http.Response(jsonEncode({'nonconformance': created}), 201);
          }
          nonconformanceListRequests.add(request.url.queryParameters);
          if (nonconformancesStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The register is unavailable.'}),
              nonconformancesStatus,
            );
          }
          final query = request.url.queryParameters;
          final orgUnitId = query['orgUnitId'];
          final scope = orgUnitId == null ? null : nonconformanceOrgUnitScope(orgUnitId);
          final status = query['status'];
          final defectCodeId = query['defectCodeId'];
          final productId = query['productId'];
          final severity = query['severity'];
          final from = query['from'];
          final to = query['to'];
          final sent = [
            for (final row in nonconformances[siteId] ?? const <Map<String, dynamic>>[])
              if (scope == null || scope.contains(row['orgUnitId']))
                if (status == null || row['status'] == status)
                  if (defectCodeId == null || row['defectCodeId'] == defectCodeId)
                    if (productId == null || row['productId'] == productId)
                      if (severity == null || row['severity'] == severity)
                        if (from == null || _nonconformanceDayOf(row).compareTo(from) >= 0)
                          if (to == null || _nonconformanceDayOf(row).compareTo(to) <= 0) row,
          ];
          return http.Response(
            jsonEncode({'nonconformances': sent, 'truncated': nonconformancesTruncated}),
            200,
          );
        }
        if (path.startsWith('/api/quality/nonconformances/')) {
          final remainder = path.substring('/api/quality/nonconformances/'.length);
          if (remainder.endsWith('/quantity') && request.method == 'POST') {
            final id = remainder.substring(0, remainder.length - '/quantity'.length);
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            nonconformanceQuantityPosts.add((id, sent));
            final row = nonconformanceById(id);
            if (row == null) {
              return http.Response(jsonEncode({'message': 'Non-conformance not found'}), 404);
            }
            final quantity = sent['quantity'] as num;
            final current = row['quantityAffected'] as num;
            if (increaseNonconformanceQuantityStatus != 200) {
              return http.Response(
                jsonEncode({'message': increaseNonconformanceQuantityMessage}),
                increaseNonconformanceQuantityStatus,
              );
            }
            // Mirrors the real route's own refusal, so a widget test that
            // sends a decrease sees what a client sees rather than a fake
            // that quietly accepts it.
            if (quantity <= current) {
              return http.Response(
                jsonEncode({
                  'message': quantity == current
                      ? 'the affected quantity is already that; a change records a difference'
                      : 'the affected quantity can only be increased'
                }),
                409,
              );
            }
            final changes = [
              ...(row['quantityChanges'] as List<dynamic>? ?? const []),
              quantityChangeJson(
                '$id-${(row['quantityChanges'] as List<dynamic>? ?? const []).length + 1}',
                current,
                quantity,
                note: sent['note'] as String?,
                changedByAccountName: 'Ann Operator',
              ),
            ];
            final updated = {...row, 'quantityAffected': quantity, 'quantityChanges': changes};
            _replaceNonconformance(id, updated);
            return http.Response(jsonEncode({'nonconformance': updated}), 200);
          }
          // The five writes issue #206 adds, each its own address: the
          // Disposition, the Concession, the lowered severity, the reopen and
          // the cancel. Each answers the whole record, as the real routes do.
          const actAddresses = <String>[
            '/dispositions',
            '/concession',
            '/lower-severity',
            '/reopen',
            '/cancel',
          ];
          String? act;
          if (request.method == 'POST') {
            for (final suffix in actAddresses) {
              if (remainder.endsWith(suffix)) act = suffix;
            }
          }
          if (act != null) {
            final id = remainder.substring(0, remainder.length - act.length);
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            final row = nonconformanceById(id);
            if (row == null) {
              return http.Response(jsonEncode({'message': 'Non-conformance not found'}), 404);
            }
            switch (act) {
              case '/dispositions':
                nonconformanceDispositionPosts.add((id, sent));
              case '/concession':
                nonconformanceConcessionPosts.add((id, sent));
              case '/lower-severity':
                nonconformanceLowerSeverityPosts.add((id, sent));
              case '/reopen':
                nonconformanceReopenPosts.add((id, sent));
              case '/cancel':
                nonconformanceCancelPosts.add((id, sent));
            }
            if (recordNonconformanceActStatus != 201) {
              return http.Response(
                jsonEncode({'message': recordNonconformanceActMessage}),
                recordNonconformanceActStatus,
              );
            }
            final corrections = [
              ...(row['corrections'] as List<dynamic>? ?? const []),
            ];
            Map<String, dynamic> updated = {...row};
            switch (act) {
              case '/dispositions':
              case '/concession':
                final concession = act == '/concession';
                final disposition = dispositionJson(
                  '$id-d${(row['dispositions'] as List<dynamic>? ?? const []).length + 1}',
                  dispositionType:
                      concession ? 'use_as_is' : sent['dispositionType'] as String,
                  isConcession: concession,
                  quantity: sent['quantity'] as num,
                  uomCode: row['uomCode'] as String,
                  reworkMinutes: (sent['reworkMinutes'] as num?) ?? 0,
                  reference: sent['reference'] as String?,
                  note: sent['note'] as String?,
                  decidedByAccountName: 'Ann Operator',
                );
                updated = {
                  ...row,
                  'dispositions': [
                    ...(row['dispositions'] as List<dynamic>? ?? const []),
                    disposition,
                  ],
                };
                updated = _settleDispositions(updated);
              case '/lower-severity':
                corrections.add(
                  correctionJson(
                    '$id-c${corrections.length + 1}',
                    kind: 'severity_lowered',
                    previousSeverity: row['severity'] as String?,
                    newSeverity: sent['severity'] as String?,
                    note: sent['note'] as String,
                    correctedByAccountName: 'Ann Operator',
                  ),
                );
                updated = {
                  ...row,
                  'severity': sent['severity'],
                  'corrections': corrections,
                };
              case '/reopen':
                corrections.add(
                  correctionJson(
                    '$id-c${corrections.length + 1}',
                    kind: 'reopened',
                    previousSeverity: null,
                    newSeverity: null,
                    previousStatus: row['status'] as String?,
                    newStatus: 'dispositioned',
                    note: sent['note'] as String,
                    correctedByAccountName: 'Ann Operator',
                  ),
                );
                updated = {
                  ...row,
                  'status': 'dispositioned',
                  'closedAt': null,
                  'corrections': corrections,
                };
              case '/cancel':
                corrections.add(
                  correctionJson(
                    '$id-c${corrections.length + 1}',
                    kind: 'cancelled',
                    previousSeverity: null,
                    newSeverity: null,
                    previousStatus: row['status'] as String?,
                    newStatus: 'cancelled',
                    note: sent['note'] as String,
                    correctedByAccountName: 'Ann Operator',
                  ),
                );
                updated = {
                  ...row,
                  'status': 'cancelled',
                  'closedAt': DateTime.now().toUtc().toIso8601String(),
                  'corrections': corrections,
                };
            }
            _replaceNonconformance(id, updated);
            return http.Response(
              jsonEncode({'nonconformance': updated}),
              act == '/dispositions' || act == '/concession' ? 201 : 200,
            );
          }
          if (request.method == 'PATCH') {
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            nonconformancePatches.add((remainder, sent));
            final row = nonconformanceById(remainder);
            if (row == null) {
              return http.Response(jsonEncode({'message': 'Non-conformance not found'}), 404);
            }
            if (changeNonconformanceStatus != 200) {
              return http.Response(
                jsonEncode({'message': changeNonconformanceMessage}),
                changeNonconformanceStatus,
              );
            }
            final updated = {...row};
            if (sent['severity'] != null) updated['severity'] = sent['severity'];
            if (sent['immediateContainment'] != null) {
              updated['immediateContainment'] = sent['immediateContainment'];
              if (updated['status'] == 'open') updated['status'] = 'contained';
            }
            _replaceNonconformance(remainder, updated);
            return http.Response(jsonEncode({'nonconformance': updated}), 200);
          }
          nonconformanceReads.add(path);
          if (nonconformancesStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The register is unavailable.'}),
              nonconformancesStatus,
            );
          }
          final row = nonconformanceById(remainder);
          if (row == null) {
            return http.Response(jsonEncode({'message': 'Non-conformance not found'}), 404);
          }
          return http.Response(jsonEncode({'nonconformance': row}), 200);
        }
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
            reportedBy: floorEmployee['id'] as String?,
            reportedByName: floorEmployee['displayName'] as String?,
            orgUnitId: orgUnitId,
            orgUnitName: _orgUnitNameFor(orgUnitId),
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
            observerEmployeeId: floorEmployee['id'] as String?,
            observerEmployeeName: floorEmployee['displayName'] as String?,
            orgUnitId: orgUnitId,
            orgUnitName: _orgUnitNameFor(orgUnitId),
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
              for (final rows in assets.values) {
                for (final row in rows) {
                  if (row['id'] == assetId) asset = row;
                }
              }
            }
            final employeeId = sent['employeeId'] as String?;
            Map<String, dynamic>? employee;
            if (employeeId != null) {
              for (final row in employees) {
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
              orgUnitName: _orgUnitNameFor(orgUnitId),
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
              orgUnitName: _orgUnitNameFor(orgUnitId),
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
          _replaceSafetyIncident(id, updated);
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
                  for (final candidate in employees) {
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
            _replaceSafetyIncident(id, updated);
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
        if (path == '/api/people/me') {
          return http.Response(
            jsonEncode(_meBody(
              role,
              selfId,
              selfEmployeeId,
              orgUnitScope,
              permissions: mePermissions,
              roleCodes: meRoleCodes,
            )),
            200,
          );
        }
        if (path.startsWith('/api/maintenance/sites/') && path.endsWith('/board')) {
          final siteId = path.split('/')[4];
          final orgUnitId = request.url.queryParameters['orgUnitId'];
          final periodType = request.url.queryParameters['periodType'] ?? '';
          final date = request.url.queryParameters['date'];
          boardRequests.add((siteId, orgUnitId, periodType, date));
          if (boardGate != null) await boardGate!.future;
          if (boardStatus != 200) {
            return http.Response(jsonEncode({'message': boardMessage}), boardStatus);
          }
          return http.Response(
            jsonEncode(
              board ??
                  {
                    'site': {'id': siteId, 'name': 'Site', 'timezone': 'Europe/London'},
                    'orgUnit': null,
                    'period': {'type': periodType, 'start': '2026-01-01', 'end': '2026-01-01'},
                    'pillars': const <dynamic>[],
                  },
            ),
            200,
          );
        }
        if (path == '/api/maintenance/downtime-reasons') {
          if (downtimeReasonsStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The downtime reasons are unavailable.'}),
              downtimeReasonsStatus,
            );
          }
          return http.Response(jsonEncode({'downtimeReasons': downtimeReasons}), 200);
        }
        if (path.startsWith('/api/maintenance/sites/') && path.endsWith('/downtime')) {
          final siteId = path.split('/')[4];
          downtimeSites.add(siteId);
          if (downtimeGate != null) await downtimeGate!.future;
          if (downtimeStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The downtime events are unavailable.'}),
              downtimeStatus,
            );
          }
          final includeClosed = request.url.queryParameters['includeClosed'] == 'true';
          final siteEvents = downtime[siteId] ?? [];
          // Mirrors the server's own default read: a closed stop is out unless
          // history was asked for by name.
          final sent = includeClosed
              ? siteEvents
              : [
                  for (final event in siteEvents)
                    if (event['endedAt'] == null) event,
                ];
          return http.Response(jsonEncode({'downtimeEvents': sent, 'truncated': downtimeTruncated}), 200);
        }
        if (request.method == 'POST' && path == '/api/maintenance/downtime') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          downtimePosts.add(sent);
          if (createDowntimeStatus != 201) {
            return http.Response(jsonEncode({'message': createDowntimeMessage}), createDowntimeStatus);
          }
          final startedAt = sent['startedAt'] as String?;
          final created = downtimeJson(
            '900',
            assetId: sent['assetId'] as String,
            startedAt: startedAt == null ? null : DateTime.parse(startedAt),
            description: sent['description'] as String?,
          );
          final siteId = _siteOfAsset(created['assetId'] as String);
          if (siteId != null) {
            downtime = {
              ...downtime,
              siteId: [created, ...(downtime[siteId] ?? [])],
            };
          }
          final workOrder = workOrderJson('900', 'WO-900', 'Breakdown');
          return http.Response(
            jsonEncode({'downtimeEvent': created, 'workOrder': workOrder}),
            201,
          );
        }
        if (request.method == 'POST' &&
            path.startsWith('/api/maintenance/downtime/') &&
            path.endsWith('/close')) {
          final id = path.split('/')[4];
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          downtimeCloses.add((id, body));
          if (downtimeCloseGate != null) await downtimeCloseGate!.future;
          if (closeDowntimeStatus != 200) {
            return http.Response(jsonEncode({'message': closeDowntimeMessage}), closeDowntimeStatus);
          }
          final current = _downtimeRow(id);
          if (current == null) {
            return http.Response(jsonEncode({'message': 'That Downtime event does not exist.'}), 404);
          }
          final endedAt = body['endedAt'] as String? ?? DateTime.now().toUtc().toIso8601String();
          final started = DateTime.tryParse(current['startedAt'] as String? ?? '');
          final ended = DateTime.tryParse(endedAt);
          final updated = _applyDowntimeChanges(id, {
            'endedAt': endedAt,
            'status': current['downtimeReasonId'] != null ? 'closed' : 'unclassified',
            if (started != null && ended != null)
              'durationMinutes': ended.difference(started).inMinutes,
          });
          return http.Response(jsonEncode({'downtimeEvent': updated}), 200);
        }
        if (request.method == 'POST' &&
            path.startsWith('/api/maintenance/downtime/') &&
            path.endsWith('/classify')) {
          final id = path.split('/')[4];
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          downtimeClassifications.add((id, body));
          if (classifyDowntimeStatus != 200) {
            return http.Response(
              jsonEncode({'message': classifyDowntimeMessage}),
              classifyDowntimeStatus,
            );
          }
          final current = _downtimeRow(id);
          if (current == null) {
            return http.Response(jsonEncode({'message': 'That Downtime event does not exist.'}), 404);
          }
          final reasonId = body['downtimeReasonId']?.toString();
          String? reasonName;
          for (final reason in downtimeReasons) {
            if (reason['id'].toString() == reasonId) reasonName = reason['name'] as String;
          }
          final updated = _applyDowntimeChanges(id, {
            'downtimeReasonId': reasonId,
            'downtimeReasonName': reasonName,
            if (body['description'] != null) 'description': body['description'],
            'classifiedAt': DateTime.now().toUtc().toIso8601String(),
            'status': current['endedAt'] == null ? 'open' : 'closed',
          });
          return http.Response(jsonEncode({'downtimeEvent': updated}), 200);
        }
        if (path.startsWith('/api/maintenance/sites/') && path.endsWith('/assets')) {
          if (assetsGate != null) await assetsGate!.future;
          if (assetsStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The register is unavailable.'}),
              assetsStatus,
            );
          }
          final siteId = path.split('/')[4];
          final includeRetired = request.url.queryParameters['includeRetired'] == 'true';
          final siteAssets = assets[siteId] ?? [];
          final sent = includeRetired
              ? siteAssets
              : [
                  for (final a in siteAssets)
                    if (a['isActive'] != false) a,
                ];
          return http.Response(jsonEncode({'assets': sent}), 200);
        }
        if (request.method == 'POST' && path == '/api/maintenance/assets') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          assetPosts.add(sent);
          if (createAssetStatus != 201) {
            return http.Response(jsonEncode({'message': createAssetMessage}), createAssetStatus);
          }
          final created = assetJson(
            '900',
            sent['code'] as String,
            sent['name'] as String,
            orgUnitId: sent['orgUnitId'] as String,
            assetType: sent['assetType'] as String,
            criticality: sent['criticality'] as String,
          );
          return http.Response(jsonEncode({'asset': created}), 201);
        }
        if (request.method == 'PATCH' && path.startsWith('/api/maintenance/assets/')) {
          final id = path.split('/').last;
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          assetPatches.add((id, body));
          if (assetPatchGate != null) await assetPatchGate!.future;
          if (patchAssetStatus != 200) {
            return http.Response(jsonEncode({'message': patchAssetMessage}), patchAssetStatus);
          }
          // A move (issue #171) is the one Asset PATCH whose answer the fake
          // cannot produce by echoing the request back: the real server
          // re-reads the row through its own Org Unit join, so the caller sees
          // where the Asset arrived — name included — rather than the id it
          // named. A fake that only echoed the id would let a passing test
          // assert a row the server could never send.
          final movedTo = body['orgUnitId'] as String?;
          final movedToRow = movedTo == null ? null : _orgUnitRowFor(movedTo);
          Map<String, dynamic>? updated;
          assets = {
            for (final entry in assets.entries)
              entry.key: [
                for (final a in entry.value)
                  if (a['id'] == id)
                    (updated = {
                      ...a,
                      ...body,
                      if (movedToRow != null) ...{
                        'orgUnitName': movedToRow['name'] as String,
                        'orgUnitCode': movedToRow['code'] as String,
                        // The Org Unit's own Site, as `toOrgUnit` sends it —
                        // this is what tells the client a move left the Site
                        // the register is showing.
                        'siteId': movedToRow['siteId'] ?? a['siteId'],
                      },
                    })
                  else a,
              ],
          };
          if (updated == null) {
            return http.Response(jsonEncode({'message': 'That Asset does not exist.'}), 404);
          }
          return http.Response(jsonEncode({'asset': updated}), 200);
        }
        if (request.method == 'POST' && path == '/api/maintenance/job-plans') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          jobPlanPosts.add(sent);
          if (createJobPlanStatus != 201) {
            return http.Response(jsonEncode({'message': createJobPlanMessage}), createJobPlanStatus);
          }
          final created = jobPlanJson(
            '900',
            sent['code'] as String,
            sent['name'] as String,
            description: sent['description'] as String?,
            workType: sent['workType'] as String,
            estimatedHours: sent['estimatedHours'] as num?,
            requiresShutdown: sent['requiresShutdown'] == true,
            safetyNote: sent['safetyNote'] as String?,
            tasks: [
              for (final row in (sent['tasks'] as List<dynamic>? ?? const []))
                jobPlanTaskJson(
                  't${(row as Map<String, dynamic>)['stepNo']}',
                  (row['stepNo'] as num).toInt(),
                  row['instruction'] as String,
                  skillId: row['skillId']?.toString(),
                  skillName: row['skillId'] == null
                      ? null
                      : _skillCodeNameFor(row['skillId'].toString()).$2,
                  estimatedHours: row['estimatedHours'] as num?,
                ),
            ],
          );
          jobPlans = [...jobPlans, created];
          return http.Response(jsonEncode({'jobPlan': created}), 201);
        }
        if (request.method == 'PATCH' && path.startsWith('/api/maintenance/job-plans/')) {
          final id = path.split('/')[4];
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          jobPlanPatches.add((id, body));
          if (patchJobPlanStatus != 200) {
            return http.Response(jsonEncode({'message': patchJobPlanMessage}), patchJobPlanStatus);
          }
          Map<String, dynamic>? updated;
          jobPlans = [
            for (final plan in jobPlans)
              if (plan['id'] == id) (updated = {...plan, ...body}) else plan,
          ];
          if (updated == null) {
            return http.Response(jsonEncode({'message': 'Job plan not found'}), 404);
          }
          return http.Response(jsonEncode({'jobPlan': updated}), 200);
        }
        if (path == '/api/maintenance/job-plans') {
          if (jobPlansGate != null) await jobPlansGate!.future;
          if (jobPlansStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The Job plans are unavailable.'}),
              jobPlansStatus,
            );
          }
          final includeInactive = request.url.queryParameters['includeInactive'] != 'false';
          final sent = includeInactive
              ? jobPlans
              : [for (final plan in jobPlans) if (plan['isActive'] != false) plan];
          return http.Response(jsonEncode({'jobPlans': sent}), 200);
        }
        if (request.method == 'POST' && path == '/api/maintenance/pm-schedules') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          pmSchedulePosts.add(sent);
          if (createPmScheduleStatus != 201) {
            return http.Response(jsonEncode({'message': createPmScheduleMessage}), createPmScheduleStatus);
          }
          final assetId = sent['assetId'] as String;
          final jobPlanId = sent['jobPlanId'] as String;
          final siteId = _siteOfAsset(assetId);
          final siteAssets = siteId == null ? const <Map<String, dynamic>>[] : (assets[siteId] ?? []);
          final asset = siteAssets.firstWhere(
            (a) => a['id'] == assetId,
            orElse: () => const <String, dynamic>{},
          );
          final jobPlan = jobPlans.firstWhere(
            (p) => p['id'] == jobPlanId,
            orElse: () => const <String, dynamic>{},
          );
          final meterId = sent['assetMeterId'] as String?;
          final meter = meterId == null ? null : _meterRow(meterId);
          final intervalMeter = sent['intervalMeter'] as num?;
          final created = pmScheduleJson(
            '900',
            'PM-900',
            '${jobPlan['name'] ?? 'Job plan'} - ${asset['name'] ?? 'Asset'}',
            assetId: assetId,
            assetCode: asset['code'] as String? ?? 'ASSET',
            assetName: asset['name'] as String? ?? 'Asset',
            jobPlanId: jobPlanId,
            jobPlanName: jobPlan['name'] as String? ?? 'Job plan',
            intervalDays: (sent['intervalDays'] as num?)?.toInt(),
            assetMeterId: meterId,
            meterCode: meter?['code'] as String?,
            meterName: meter?['name'] as String?,
            meterType: meter?['meterType'] as String?,
            intervalMeter: intervalMeter,
            currentMeter: meter?['accumulatedUse'] as num?,
            nextDueMeter: meter == null || intervalMeter == null
                ? null
                : (meter['accumulatedUse'] as num) + intervalMeter,
            anchor: sent['anchor'] as String? ?? 'completed',
            leadTimeDays: (sent['leadTimeDays'] as num?)?.toInt() ?? 7,
            priority: (sent['priority'] as num?)?.toInt() ?? 3,
            nextDueOn: sent['nextDueOn'] as String?,
          );
          if (siteId != null) {
            pmSchedules = {
              ...pmSchedules,
              siteId: [...(pmSchedules[siteId] ?? []), created],
            };
          }
          return http.Response(jsonEncode({'pmSchedule': created}), 201);
        }
        if (request.method == 'PATCH' && path.startsWith('/api/maintenance/pm-schedules/')) {
          final id = path.split('/')[4];
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          pmSchedulePatches.add((id, body));
          if (patchPmScheduleStatus != 200) {
            return http.Response(jsonEncode({'message': patchPmScheduleMessage}), patchPmScheduleStatus);
          }
          Map<String, dynamic>? updated;
          pmSchedules = {
            for (final entry in pmSchedules.entries)
              entry.key: [
                for (final schedule in entry.value)
                  if (schedule['id'] == id) (updated = {...schedule, ...body}) else schedule,
              ],
          };
          if (updated == null) {
            return http.Response(jsonEncode({'message': 'PM schedule not found'}), 404);
          }
          return http.Response(jsonEncode({'pmSchedule': updated}), 200);
        }
        if (path.startsWith('/api/maintenance/sites/') && path.endsWith('/pm-schedules')) {
          final siteId = path.split('/')[4];
          if (pmSchedulesGate != null) await pmSchedulesGate!.future;
          if (pmSchedulesStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The PM schedules are unavailable.'}),
              pmSchedulesStatus,
            );
          }
          final includeInactive = request.url.queryParameters['includeInactive'] == 'true';
          final siteSchedules = pmSchedules[siteId] ?? [];
          final sent = includeInactive
              ? siteSchedules
              : [for (final schedule in siteSchedules) if (schedule['isActive'] != false) schedule];
          return http.Response(jsonEncode({'pmSchedules': sent}), 200);
        }
        if (path == '/api/maintenance/units-of-measure') {
          if (unitsOfMeasureStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The units of measure are unavailable.'}),
              unitsOfMeasureStatus,
            );
          }
          return http.Response(jsonEncode({'unitsOfMeasure': unitsOfMeasure}), 200);
        }
        if (request.method == 'POST' && path == '/api/maintenance/meters') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          meterPosts.add(sent);
          if (createMeterStatus != 201) {
            return http.Response(jsonEncode({'message': createMeterMessage}), createMeterStatus);
          }
          final assetId = sent['assetId'] as String;
          final siteId = _siteOfAsset(assetId);
          final siteAssets = siteId == null ? const <Map<String, dynamic>>[] : (assets[siteId] ?? []);
          final asset = siteAssets.firstWhere(
            (a) => a['id'] == assetId,
            orElse: () => const <String, dynamic>{},
          );
          final created = meterJson(
            '900',
            sent['code'] as String,
            sent['name'] as String,
            assetId: assetId,
            assetCode: asset['code'] as String? ?? 'ASSET',
            assetName: asset['name'] as String? ?? 'Asset',
            orgUnitId: asset['orgUnitId'] as String? ?? '10',
            orgUnitName: asset['orgUnitName'] as String? ?? 'Line 1',
            uomCode: sent['uomCode'] as String,
            meterType: sent['meterType'] as String? ?? 'cumulative',
          );
          if (siteId != null) {
            meters = {
              ...meters,
              siteId: [...(meters[siteId] ?? []), created],
            };
          }
          return http.Response(jsonEncode({'meter': created}), 201);
        }
        if (request.method == 'POST' &&
            path.startsWith('/api/maintenance/meters/') &&
            path.endsWith('/readings')) {
          final meterId = path.split('/')[4];
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          meterReadingPosts.add((meterId, body));
          if (recordReadingStatus != 201) {
            return http.Response(jsonEncode({'message': recordReadingMessage}), recordReadingStatus);
          }
          final current = _meterRow(meterId);
          if (current == null) {
            return http.Response(jsonEncode({'message': 'Meter not found'}), 404);
          }
          final reading = body['reading'] as num;
          final updated = _applyMeterChanges(meterId, {
            'latestReading': reading,
            'latestReadAt': DateTime.now().toUtc().toIso8601String(),
            'accumulatedUse': reading + (current['rolloverOffset'] as num),
          });
          return http.Response(
            jsonEncode({
              'reading': {'id': '900', 'assetMeterId': meterId, 'reading': reading, 'source': 'manual'},
              'meter': updated,
            }),
            201,
          );
        }
        if (request.method == 'POST' &&
            path.startsWith('/api/maintenance/meters/') &&
            path.endsWith('/rollover')) {
          final meterId = path.split('/')[4];
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          meterRolloverPosts.add((meterId, body));
          if (rolloverStatus != 201) {
            return http.Response(jsonEncode({'message': rolloverMessage}), rolloverStatus);
          }
          final current = _meterRow(meterId);
          if (current == null) {
            return http.Response(jsonEncode({'message': 'Meter not found'}), 404);
          }
          final carried = current['accumulatedUse'] as num;
          final newReading = (body['reading'] as num?) ?? 0;
          final updated = _applyMeterChanges(meterId, {
            'rolloverOffset': carried,
            'latestReading': newReading,
            'latestReadAt': DateTime.now().toUtc().toIso8601String(),
            'accumulatedUse': carried + newReading,
          });
          return http.Response(
            jsonEncode({
              'reading': {'id': '901', 'assetMeterId': meterId, 'reading': newReading, 'source': 'manual'},
              'meter': updated,
            }),
            201,
          );
        }
        if (path.startsWith('/api/maintenance/sites/') && path.endsWith('/meters')) {
          final siteId = path.split('/')[4];
          meterSites.add(siteId);
          if (metersGate != null) await metersGate!.future;
          if (metersStatus != 200) {
            return http.Response(jsonEncode({'message': 'The meters are unavailable.'}), metersStatus);
          }
          final assetId = request.url.queryParameters['assetId'];
          final includeInactive = request.url.queryParameters['includeInactive'] == 'true';
          var sent = meters[siteId] ?? [];
          if (assetId != null) {
            sent = [for (final meter in sent) if (meter['assetId'] == assetId) meter];
          }
          if (!includeInactive) {
            sent = [for (final meter in sent) if (meter['isActive'] != false) meter];
          }
          return http.Response(jsonEncode({'meters': sent}), 200);
        }
        if (request.method == 'POST' &&
            path.startsWith('/api/maintenance/work-orders/') &&
            path.contains('/tasks/') &&
            path.endsWith('/reading')) {
          // '', 'api', 'maintenance', 'work-orders', ':id', 'tasks', ':taskId', 'reading'.
          final segments = path.split('/');
          final workOrderId = segments[4];
          final taskId = segments[6];
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          taskReadingPosts.add((workOrderId, taskId, body));
          final reading = body['reading'] as num;
          Map<String, dynamic>? updatedTask;
          final tasks = workOrderTasks[workOrderId] ?? [];
          workOrderTasks = {
            ...workOrderTasks,
            workOrderId: [
              for (final task in tasks)
                if (task['id'] == taskId) (updatedTask = {...task, 'reading': reading}) else task,
            ],
          };
          if (updatedTask == null) {
            return http.Response(jsonEncode({'message': 'Work order task not found'}), 404);
          }
          return http.Response(
            jsonEncode({
              'reading': {'id': '902', 'reading': reading, 'source': 'manual'},
              'task': updatedTask,
            }),
            201,
          );
        }
        if (request.method == 'GET' && path.startsWith('/api/maintenance/work-orders/')) {
          final id = path.split('/')[4];
          workOrderDetailRequests.add(id);
          if (workOrderDetailGate != null) await workOrderDetailGate!.future;
          if (workOrderDetailStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'That Work order could not be read.'}),
              workOrderDetailStatus,
            );
          }
          Map<String, dynamic>? row;
          for (final list in workOrders.values) {
            for (final workOrder in list) {
              if (workOrder['id'] == id) row = workOrder;
            }
          }
          if (row == null) {
            return http.Response(jsonEncode({'message': 'That Work order does not exist.'}), 404);
          }
          return http.Response(
            jsonEncode({
              'workOrder': {
                ...row,
                'pmScheduleId': null,
                'tasks': workOrderTasks[id] ?? const [],
                'cost': workOrderCosts[id] ?? workOrderCostJson(),
              },
            }),
            200,
          );
        }
        if (request.method == 'POST' &&
            path.startsWith('/api/maintenance/work-orders/') &&
            path.endsWith('/labour')) {
          final workOrderId = path.split('/')[4];
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          labourPosts.add((workOrderId, body));
          if (labourBookingStatus != 201) {
            return http.Response(jsonEncode({'message': labourBookingMessage}), labourBookingStatus);
          }
          // Reflect the booking on the next detail read, the same way the
          // server recomputes the cost: the hours follow from the window.
          final start = DateTime.parse(body['startedAt'] as String);
          final end = DateTime.parse(body['endedAt'] as String);
          final hours = end.difference(start).inMinutes / 60;
          final prior = workOrderCosts[workOrderId] ?? workOrderCostJson();
          final activities = [
            for (final row in (prior['labourByActivity'] as List<dynamic>).cast<Map<String, dynamic>>())
              Map<String, dynamic>.from(row),
          ];
          activities.add(labourActivityJson(
            body['activity'] as String,
            hours,
            overtimeHours: body['isOvertime'] == true ? hours : 0,
          ));
          final totalHours = activities.fold<num>(0, (sum, row) => sum + (row['hours'] as num));
          final overtime = activities.fold<num>(0, (sum, row) => sum + (row['overtimeHours'] as num));
          workOrderCosts = {
            ...workOrderCosts,
            workOrderId: {
              ...prior,
              'labourHours': totalHours,
              'overtimeHours': overtime,
              'labourByActivity': activities,
            },
          };
          return http.Response(jsonEncode({'labour': {'id': '900', ...body, 'hours': hours}}), 201);
        }
        if (request.method == 'POST' &&
            path.startsWith('/api/maintenance/work-orders/') &&
            path.endsWith('/parts')) {
          final workOrderId = path.split('/')[4];
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          partBookingPosts.add((workOrderId, body));
          if (partBookingStatus != 201) {
            return http.Response(jsonEncode({'message': partBookingMessage}), partBookingStatus);
          }
          final quantity = body['quantity'] as num;
          final unitCost = body['unitCost'] as num?;
          final totalCost = unitCost == null ? null : quantity * unitCost;
          final partNo = body['partNo'] as String?;
          // A `stores` booking derives its part number from the catalogue; the
          // fake resolves it off the scripted parts, the same way the real
          // server does.
          final catalogue = body['partId'] == null
              ? null
              : parts.firstWhere(
                  (p) => p['id'].toString() == body['partId'].toString(),
                  orElse: () => const <String, dynamic>{},
                );
          final prior = workOrderCosts[workOrderId] ?? workOrderCostJson();
          final booked = workOrderPartJson(
            '900',
            partNo: (partNo ?? catalogue?['partNo']) as String?,
            description: (body['description'] as String?) ??
                (catalogue?['description'] as String?) ??
                'Booked part',
            quantity: quantity,
            uomCode: (body['uomCode'] as String?) ?? (catalogue?['uomCode'] as String?) ?? 'EA',
            unitCost: unitCost,
            totalCost: totalCost,
            sourced: body['sourced'] as String? ?? 'stores',
          );
          final bookedParts = [
            ...(prior['parts'] as List<dynamic>).cast<Map<String, dynamic>>(),
            booked,
          ];
          final priced = bookedParts.where((p) => p['totalCost'] != null);
          workOrderCosts = {
            ...workOrderCosts,
            workOrderId: {
              ...prior,
              'parts': bookedParts,
              'partsCost': priced.isEmpty
                  ? null
                  : priced.fold<num>(0, (sum, p) => sum + (p['totalCost'] as num)),
            },
          };
          return http.Response(jsonEncode({'part': booked}), 201);
        }
        if (path.startsWith('/api/maintenance/sites/') && path.endsWith('/work-orders')) {
          final siteId = path.split('/')[4];
          final orgUnitId = request.url.queryParameters['orgUnitId'];
          final includeHistory = request.url.queryParameters['includeHistory'] == 'true';
          workOrderRequests.add((siteId, orgUnitId, includeHistory));
          if (workOrdersGate != null) await workOrdersGate!.future;
          if (workOrdersStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'Work orders are unavailable.'}),
              workOrdersStatus,
            );
          }
          final scripted = workOrdersByFilter['$siteId|${orgUnitId ?? ''}'];
          final siteWorkOrders = scripted ?? (workOrders[siteId] ?? []);
          // Mirrors the Asset register's own `includeRetired` filtering
          // above: completed/cancelled rows are excluded unless history was
          // asked for (issue #63).
          const historyStatuses = {'completed', 'cancelled'};
          final sent = includeHistory
              ? siteWorkOrders
              : [
                  for (final wo in siteWorkOrders)
                    if (!historyStatuses.contains(wo['status'])) wo,
                ];
          return http.Response(jsonEncode({'workOrders': sent, 'truncated': workOrdersTruncated}), 200);
        }
        if (request.method == 'POST' &&
            path.startsWith('/api/maintenance/work-orders/') &&
            (path.endsWith('/start') || path.endsWith('/complete') || path.endsWith('/cancel'))) {
          // '', 'api', 'maintenance', 'work-orders', ':id', 'start'|'complete'|
          // 'cancel' — segment 4 is the Work order id, segment 5 the action.
          final segments = path.split('/');
          final workOrderId = segments[4];
          final action = segments[5];
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          // A floor request is the same endpoint behind a different door
          // (issue #77): recorded separately so a test can prove the device
          // credential and the individual identification each crossed the
          // wire, without disturbing the Account-path lists above.
          final floorDevice = request.headers['x-floor-device'];
          final floorIdentification = request.headers['x-technician-identification'];
          final int status;
          final String message;
          final Map<String, dynamic> update;
          switch (action) {
            case 'start':
              workOrderStarts.add(workOrderId);
              if (floorDevice != null) {
                floorWorkOrderStarts.add({
                  'id': workOrderId,
                  'device': floorDevice,
                  'identification': floorIdentification,
                });
              }
              status = startWorkOrderStatus;
              message = startWorkOrderMessage;
              update = {'status': 'in_progress'};
            case 'complete':
              workOrderCompletions.add((workOrderId, body));
              if (floorDevice != null) {
                floorWorkOrderCompletions.add({
                  'id': workOrderId,
                  'device': floorDevice,
                  'identification': floorIdentification,
                  'note': body['note'],
                });
              }
              status = completeWorkOrderStatus;
              message = completeWorkOrderMessage;
              update = {'status': 'completed', 'completionNote': body['note']};
            case 'cancel':
            default:
              workOrderCancellations.add((workOrderId, body));
              status = cancelWorkOrderStatus;
              message = cancelWorkOrderMessage;
              update = {'status': 'cancelled', 'completionNote': body['reason']};
          }
          if (workOrderTransitionGate != null) await workOrderTransitionGate!.future;
          if (status != 200) {
            return http.Response(jsonEncode({'message': message}), status);
          }
          Map<String, dynamic>? updated;
          if (floorDevice != null) {
            floorWorkOrders = [
              for (final wo in floorWorkOrders)
                if (wo['id'] == workOrderId) (updated = {...wo, ...update}) else wo,
            ];
          } else {
            workOrders = {
              for (final entry in workOrders.entries)
                entry.key: [
                  for (final wo in entry.value)
                    if (wo['id'] == workOrderId) (updated = {...wo, ...update}) else wo,
                ],
            };
          }
          if (updated == null) {
            return http.Response(jsonEncode({'message': 'That Work order does not exist.'}), 404);
          }
          return http.Response(jsonEncode({'workOrder': updated}), 200);
        }
        if (request.method == 'PUT' &&
            path.startsWith('/api/maintenance/work-orders/') &&
            path.endsWith('/assignee')) {
          // '', 'api', 'maintenance', 'work-orders', ':id', 'assignee' —
          // segment 4 is the Work order id.
          final workOrderId = path.split('/')[4];
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          // Recorded before the gate, exactly as the asset PATCH handler
          // does — so a test can assert what was sent while the response
          // still hangs.
          workOrderAssignRequests.add((workOrderId, body));
          if (workOrderAssignGate != null) await workOrderAssignGate!.future;
          if (assignWorkOrderStatus != 200) {
            return http.Response(
              jsonEncode({'message': assignWorkOrderMessage}),
              assignWorkOrderStatus,
            );
          }
          final employeeId = body['employeeId'] as String?;
          String? assigneeName;
          for (final candidate in assigneeCandidates) {
            if (candidate['id'] == employeeId) {
              assigneeName = candidate['displayName'] as String;
              break;
            }
          }
          Map<String, dynamic>? updated;
          workOrders = {
            for (final entry in workOrders.entries)
              entry.key: [
                for (final wo in entry.value)
                  if (wo['id'] == workOrderId)
                    (updated = {...wo, 'assignedTo': employeeId, 'assigneeName': assigneeName})
                  else
                    wo,
              ],
          };
          if (updated == null) {
            return http.Response(jsonEncode({'message': 'That Work order does not exist.'}), 404);
          }
          return http.Response(jsonEncode({'workOrder': updated}), 200);
        }
        if (request.method == 'POST' && path == '/api/maintenance/work-orders') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          workOrderPosts.add(sent);
          if (createWorkOrderStatus != 201) {
            return http.Response(
              jsonEncode({'message': createWorkOrderMessage}),
              createWorkOrderStatus,
            );
          }
          final created = workOrderJson(
            '900',
            'WO-900',
            sent['summary'] as String,
            assetId: sent['assetId'] as String,
            workType: sent['workType'] as String,
            priority: sent['priority'] as int,
          );
          return http.Response(jsonEncode({'workOrder': created}), 201);
        }
        if (request.method == 'POST' && path == '/api/maintenance/requests') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          requestPosts.add(sent);
          if (createRequestStatus != 201) {
            return http.Response(jsonEncode({'message': createRequestMessage}), createRequestStatus);
          }
          final created = requestJson(
            '900',
            'MR-900',
            sent['summary'] as String,
            assetId: sent['assetId'] as String,
            description: sent['description'] as String?,
            urgency: sent['urgency'] as String? ?? 'normal',
            productionStopped: sent['productionStopped'] == true,
          );
          return http.Response(jsonEncode({'request': created}), 201);
        }
        if (request.method == 'POST' &&
            path.startsWith('/api/maintenance/requests/') &&
            path.endsWith('/accept')) {
          final id = path.split('/')[4];
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          requestAccepts.add((id, body));
          if (requestAcceptGate != null) await requestAcceptGate!.future;
          if (acceptRequestStatus != 200) {
            return http.Response(jsonEncode({'message': acceptRequestMessage}), acceptRequestStatus);
          }
          final workOrder = requestWorkOrderJson('900', 'WO-900');
          final updated = _applyRequestChanges(id, {
            'status': 'accepted',
            'triagedAt': DateTime.now().toUtc().toIso8601String(),
            'workOrder': workOrder,
          });
          if (updated == null) {
            return http.Response(jsonEncode({'message': 'That Request does not exist.'}), 404);
          }
          return http.Response(jsonEncode({'request': updated, 'workOrder': workOrder}), 200);
        }
        if (request.method == 'POST' &&
            path.startsWith('/api/maintenance/requests/') &&
            path.endsWith('/decline')) {
          final id = path.split('/')[4];
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          requestDeclines.add((id, body));
          if (declineRequestStatus != 200) {
            return http.Response(jsonEncode({'message': declineRequestMessage}), declineRequestStatus);
          }
          final updated = _applyRequestChanges(id, {
            'status': 'rejected',
            'rejectionReason': body['reason'],
            'triagedAt': DateTime.now().toUtc().toIso8601String(),
          });
          if (updated == null) {
            return http.Response(jsonEncode({'message': 'That Request does not exist.'}), 404);
          }
          return http.Response(jsonEncode({'request': updated}), 200);
        }
        if (request.method == 'POST' &&
            path.startsWith('/api/maintenance/requests/') &&
            path.endsWith('/duplicate')) {
          final id = path.split('/')[4];
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          requestDuplicates.add((id, body));
          if (duplicateRequestStatus != 200) {
            return http.Response(
              jsonEncode({'message': duplicateRequestMessage}),
              duplicateRequestStatus,
            );
          }
          final updated = _applyRequestChanges(id, {
            'status': 'duplicate',
            'duplicateOfId': body['duplicateOfId']?.toString(),
            'triagedAt': DateTime.now().toUtc().toIso8601String(),
          });
          if (updated == null) {
            return http.Response(jsonEncode({'message': 'That Request does not exist.'}), 404);
          }
          return http.Response(jsonEncode({'request': updated}), 200);
        }
        if (path.startsWith('/api/maintenance/sites/') && path.endsWith('/requests/mine')) {
          final siteId = path.split('/')[4];
          myRequestSites.add(siteId);
          if (myRequestsGate != null) await myRequestsGate!.future;
          if (myRequestsStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'Your requests are unavailable.'}),
              myRequestsStatus,
            );
          }
          return http.Response(jsonEncode({'requests': myRequests[siteId] ?? []}), 200);
        }
        if (path.startsWith('/api/maintenance/sites/') && path.endsWith('/requests')) {
          final siteId = path.split('/')[4];
          triageRequestSites.add(siteId);
          if (requestsGate != null) await requestsGate!.future;
          if (requestsStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The requests are unavailable.'}),
              requestsStatus,
            );
          }
          return http.Response(jsonEncode({'requests': triageRequests[siteId] ?? []}), 200);
        }
        if (path == '/api/people/employees/assignee-candidates') {
          if (assigneeCandidatesStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The candidates are unavailable.'}),
              assigneeCandidatesStatus,
            );
          }
          return http.Response(jsonEncode({'candidates': assigneeCandidates}), 200);
        }
        if (request.method == 'POST' && path == '/api/people/employees') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          employeePosts.add(sent);
          if (createEmployeeStatus != 201) {
            return http.Response(jsonEncode({'message': createEmployeeMessage}), createEmployeeStatus);
          }
          final id = (_nextEmployeeId++).toString();
          final firstName = sent['firstName'] as String? ?? '';
          final lastName = sent['lastName'] as String? ?? '';
          final displayName = [firstName, lastName].where((n) => n.isNotEmpty).join(' ');
          final created = employeeJson(
            id,
            sent['employeeNo'] as String,
            displayName,
            employmentType: sent['employmentType'] as String? ?? 'permanent',
          );
          employees = [...employees, created];
          // The real route's own RETURNING clause answers the bare
          // `toEmployee` shape — no `orgUnit`, no `jobRole` — so this mirrors
          // that exactly rather than the listing row [employees] itself just
          // got, which does carry both (issue #87's own trap).
          final bare = {...created}..remove('orgUnit')..remove('jobRole');
          return http.Response(jsonEncode({'employee': bare}), 201);
        }
        if (request.method == 'PATCH' && path.startsWith('/api/people/employees/')) {
          final id = path.substring('/api/people/employees/'.length);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          employeePatches.add((id, body));
          if (updateEmployeeStatus != 200) {
            return http.Response(jsonEncode({'message': updateEmployeeMessage}), updateEmployeeStatus);
          }
          _applyEmployeeChanges(id, body);
          final matched = [
            for (final e in employees) if (e['id'] == id) e,
            for (final d in employeeDetails.values) if (d['id'] == id) d,
          ];
          if (matched.isEmpty) {
            return http.Response(jsonEncode({'message': 'Employee not found'}), 404);
          }
          final bare = {...matched.first}..remove('orgUnit')..remove('jobRole');
          return http.Response(jsonEncode({'employee': bare}), 200);
        }
        if (request.method == 'POST' &&
            path.startsWith('/api/people/employees/') &&
            path.endsWith('/departure')) {
          // '', 'api', 'people', 'employees', ':id', 'departure'.
          final id = path.split('/')[4];
          final body = request.body.isEmpty
              ? const <String, dynamic>{}
              : jsonDecode(request.body) as Map<String, dynamic>;
          employeeDepartures.add((id, body));
          if (departEmployeeStatus != 200) {
            return http.Response(jsonEncode({'message': departEmployeeMessage}), departEmployeeStatus);
          }
          final terminatedOn = body['terminatedOn'] as String? ?? '2024-06-01';
          _applyEmployeeChanges(id, {'isActive': false, 'terminatedOn': terminatedOn});
          final matched = [
            for (final e in employees) if (e['id'] == id) e,
            for (final d in employeeDetails.values) if (d['id'] == id) d,
          ];
          if (matched.isEmpty) {
            return http.Response(jsonEncode({'message': 'Employee not found'}), 404);
          }
          final bare = {...matched.first}..remove('orgUnit')..remove('jobRole');
          // `linkedAccount` rides along on this one response only (issue
          // #116, ADR-0022) — null when nothing was scripted for this
          // Employee id.
          bare['linkedAccount'] = employeeLinkedAccounts[id];
          return http.Response(jsonEncode({'employee': bare}), 200);
        }
        if (request.method == 'POST' &&
            path.startsWith('/api/people/employees/') &&
            path.endsWith('/reinstatement')) {
          final id = path.split('/')[4];
          employeeReinstatements.add(id);
          if (reinstateEmployeeStatus != 200) {
            return http.Response(
              jsonEncode({'message': reinstateEmployeeMessage}),
              reinstateEmployeeStatus,
            );
          }
          _applyEmployeeChanges(id, {'isActive': true, 'terminatedOn': null});
          final matched = [
            for (final e in employees) if (e['id'] == id) e,
            for (final d in employeeDetails.values) if (d['id'] == id) d,
          ];
          if (matched.isEmpty) {
            return http.Response(jsonEncode({'message': 'Employee not found'}), 404);
          }
          final bare = {...matched.first}..remove('orgUnit')..remove('jobRole');
          return http.Response(jsonEncode({'employee': bare}), 200);
        }
        if (request.method == 'POST' &&
            path.startsWith('/api/people/employees/') &&
            path.endsWith('/assignments')) {
          // '', 'api', 'people', 'employees', ':id', 'assignments'.
          final id = path.split('/')[4];
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          assignmentPosts.add((id, body));
          if (createAssignmentStatus != 201) {
            return http.Response(
              jsonEncode({'message': createAssignmentMessage}),
              createAssignmentStatus,
            );
          }
          final created = _applyAssignment(id, body);
          return http.Response(jsonEncode({'assignment': created}), 201);
        }
        if (request.method == 'PUT' &&
            path.startsWith('/api/people/employees/') &&
            path.contains('/skills/')) {
          // '', 'api', 'people', 'employees', ':id', 'skills', ':skillId'.
          final segments = path.split('/');
          final employeeId = segments[4];
          final skillId = segments[6];
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          employeeSkillPuts.add((employeeId, skillId, body));
          if (recordEmployeeSkillStatus != 200) {
            return http.Response(
              jsonEncode({'message': recordEmployeeSkillMessage}),
              recordEmployeeSkillStatus,
            );
          }
          // Always 200, never 201 — an upsert, mirroring skill-routes.js's
          // own PUT exactly (this file's own header on why).
          final employeeSkill = _applyEmployeeSkill(employeeId, skillId, body);
          return http.Response(jsonEncode({'employeeSkill': employeeSkill}), 200);
        }
        if (path == '/api/people/employees') {
          final search = request.url.queryParameters['search'];
          final orgUnitId = request.url.queryParameters['orgUnitId'];
          final jobRoleId = request.url.queryParameters['jobRoleId'];
          final includeDeparted = request.url.queryParameters['includeDeparted'] == 'true';
          final limit = request.url.queryParameters['limit'];
          employeeRequests.add({
            'search': search,
            'orgUnitId': orgUnitId,
            'jobRoleId': jobRoleId,
            'includeDeparted': includeDeparted.toString(),
            'limit': limit,
          });
          if (employeesStatus != 200) {
            return http.Response(jsonEncode({'message': 'The Directory is unavailable.'}), employeesStatus);
          }
          var sent = employees;
          if (!includeDeparted) {
            sent = [for (final e in sent) if (e['isActive'] != false) e];
          }
          if (search != null && search.isNotEmpty) {
            final needle = search.toLowerCase();
            sent = [
              for (final e in sent)
                if ((e['displayName'] as String).toLowerCase().contains(needle)) e,
            ];
          }
          final limitValue = limit == null ? null : int.tryParse(limit);
          if (limitValue != null && limitValue > 0 && sent.length > limitValue) {
            sent = sent.sublist(0, limitValue);
          }
          return http.Response(jsonEncode({'employees': sent}), 200);
        }
        // GET /api/people/employees/:employeeId/work-hours (issue #263) — the
        // per-Employee worked-hours summary. It must be matched before the
        // `/api/people/employees/` catch-all directly below, whose `:id`
        // segment would otherwise swallow `:employeeId/work-hours` whole; the
        // two are told apart exactly as directory-routes.js's own
        // declaration order does (`work-hours` is not a plausible Employee id,
        // the same trick `/employees/me` plays against `/employees/:id`).
        if (request.method == 'GET' && path.endsWith('/work-hours') &&
            path.startsWith('/api/people/employees/')) {
          final employeeId = path.substring(
            '/api/people/employees/'.length,
            path.length - '/work-hours'.length,
          );
          employeeWorkedHoursRequests.add((employeeId, request.url.queryParameters));
          if (employeeWorkedHoursStatus != 200) {
            return http.Response(
              jsonEncode({'message': employeeWorkedHoursMessage}),
              employeeWorkedHoursStatus,
            );
          }
          return http.Response(jsonEncode(employeeWorkedHours), 200);
        }
        // An administrator's door to an Employee's Signature (issue #320).
        final employeeSignaturePath =
            RegExp(r'^/api/people/employees/([^/]+)/signature(/details)?$').firstMatch(path);
        if (employeeSignaturePath != null) {
          final id = employeeSignaturePath.group(1)!;
          final isDetails = employeeSignaturePath.group(2) != null;
          if (request.method == 'GET') {
            final image = employeeSignatures[id];
            if (image == null) return http.Response(jsonEncode({'message': 'Signature not found'}), 404);
            if (isDetails) {
              return http.Response(
                jsonEncode({'signature': employeeSignatureSetBy[id] ?? {'setByName': 'Test Admin', 'setForEmployee': true, 'origin': 'upload'}}),
                200,
              );
            }
            return http.Response.bytes(image, 200, headers: {'content-type': 'image/png'});
          }
          if (request.method == 'PUT') {
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            employeeSignatureWrites.add(('PUT $path', sent));
            if (employeeSignatureWriteStatus != 200) {
              return http.Response(
                jsonEncode({'message': employeeSignatureWriteMessage}),
                employeeSignatureWriteStatus,
              );
            }
            employeeSignatures[id] = base64Decode(sent['image'] as String);
            employeeSignatureSetBy[id] = {
              'setByName': 'Test Admin',
              'setForEmployee': true,
              'origin': sent['origin'],
            };
            return http.Response(jsonEncode({'signature': {'id': '1', 'origin': sent['origin']}}), 200);
          }
          if (request.method == 'DELETE') {
            employeeSignatureWrites.add(('DELETE $path', const {}));
            if (employeeSignatureWriteStatus != 200) {
              return http.Response(
                jsonEncode({'message': employeeSignatureWriteMessage}),
                employeeSignatureWriteStatus,
              );
            }
            employeeSignatures.remove(id);
            return http.Response('', 204);
          }
        }
        // GET /api/people/employees/me and GET /api/people/employees/:id
        // (issue #86) — `me` is a distinct fixture key, not a real Employee
        // id, mirroring directory-routes.js's own declaration-order trick
        // (GET /employees/me is matched before :id could ever swallow it).
        if (path.startsWith('/api/people/employees/')) {
          final id = path.substring('/api/people/employees/'.length);
          // A test can hold the read open to see the Screen's own loading state.
          if (employeeDetailGate != null) await employeeDetailGate!.future;
          if (employeeDetailStatus != 200) {
            return http.Response(jsonEncode({'message': employeeDetailMessage}), employeeDetailStatus);
          }
          final detail = employeeDetails[id];
          if (detail == null) {
            return http.Response(
              jsonEncode({
                'message': id == 'me'
                    ? 'This Account has no linked Employee record'
                    : 'Employee not found',
              }),
              404,
            );
          }
          return http.Response(jsonEncode({'employee': detail}), 200);
        }
        // --- Assessments and their Attempts (issue #588, slice 3) ----------
        // `/assessments/assign-preview` is matched before `/assessments/:id`,
        // exactly as the server declares it: `assign-preview` is not an id.
        if (path == '/api/people/assessments/assign-preview' && request.method == 'GET') {
          assignPreviewReads.add(request.url.toString().replaceFirst(RegExp(r'^[a-z]+://[^/]*'), ''));
          return _utf8Json({
            'count': assignPreviewCount,
            'employees': const [],
            'unresolvedCount': assignPreviewUnresolvedNames.length,
            'unresolved': [
              for (final name in assignPreviewUnresolvedNames)
                {'employeeId': '0', 'displayName': name},
            ],
          }, 200);
        }
        if (path == '/api/people/assessments' && request.method == 'GET') {
          assessmentRegisterReads.add(Map<String, String>.of(request.url.queryParameters));
          final mine = request.url.queryParameters['mine'] == 'true';
          final rows = mine ? assessmentRegister.take(1).toList() : assessmentRegister;
          return _utf8Json({
            'assessments': rows,
            'total': rows.length,
            'truncated': false,
          }, assessmentRegisterStatus);
        }
        if (path == '/api/people/assessments' && request.method == 'POST') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          assessmentPosts.add(sent);
          if (createAssessmentStatus != 201) {
            return _utf8Json({'message': createAssessmentMessage}, createAssessmentStatus);
          }
          final created = assessmentJson(
            900 + assessmentPosts.length,
            orgUnitId: sent['orgUnitId'] as String,
            title: sent['title'] as String,
            questionCount: (sent['questionCount'] as num).toInt(),
            minutes: (sent['minutes'] as num?)?.toInt() ?? 20,
            passMark: (sent['passMark'] as num?)?.toInt() ?? 8,
            dueOn: sent['dueOn'] as String?,
            status: 'draft',
          );
          assessmentRegister = [created, ...assessmentRegister];
          return _utf8Json({'assessment': created}, 201);
        }
        final assessmentAction = RegExp(r'^/api/people/assessments/([0-9]+)(/assign|/close)?$')
            .firstMatch(path);
        if (assessmentAction != null) {
          final id = assessmentAction.group(1)!;
          final action = assessmentAction.group(2);
          if (action == '/assign' && request.method == 'POST') {
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            assessmentAssigns.add((id, sent));
            if (assignAssessmentStatus != 201) {
              return _utf8Json({
                'message': assignAssessmentMessage,
                if (assignAssessmentAvailable != null) 'available': assignAssessmentAvailable,
                if (assignAssessmentRequired != null) 'required': assignAssessmentRequired,
              }, assignAssessmentStatus);
            }
            final row = assessmentRegister.firstWhere((entry) => entry['id'] == id);
            return _utf8Json({'assigned': 1, 'assessment': row}, 201);
          }
          if (action == '/close' && request.method == 'POST') {
            assessmentCloses.add(id);
            final row = assessmentRegister.firstWhere((entry) => entry['id'] == id);
            return _utf8Json({'assessment': {...row, 'status': 'closed'}}, 200);
          }
          if (action == null && request.method == 'GET') {
            final row = assessmentRegister.firstWhere(
              (entry) => entry['id'] == id,
              orElse: () => const {},
            );
            if (row.isEmpty) return _utf8Json({'message': 'Assessment not found'}, 404);
            return _utf8Json({'assessment': row}, 200);
          }
          if (action == null && request.method == 'DELETE') {
            assessmentRegister = [
              for (final entry in assessmentRegister)
                if (entry['id'] != id) entry,
            ];
            return http.Response('', 204);
          }
          if (action == null && request.method == 'PATCH') {
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            final row = assessmentRegister.firstWhere((entry) => entry['id'] == id);
            return _utf8Json({'assessment': {...row, ...sent}}, 200);
          }
        }
        final attemptWrite = RegExp(r'^/api/people/assessment-attempts/([0-9]+)/(cancel|retake|end-sitting)$')
            .firstMatch(path);
        if (attemptWrite != null && request.method == 'POST') {
          final attemptId = attemptWrite.group(1)!;
          final action = attemptWrite.group(2)!;
          final sent = request.body.isEmpty
              ? <String, dynamic>{}
              : jsonDecode(request.body) as Map<String, dynamic>;
          if (action == 'cancel') assessmentAttemptCancels.add((attemptId, sent));
          if (action == 'retake') assessmentAttemptRetakes.add((attemptId, sent));
          if (action == 'end-sitting') assessmentSittingEnds.add(attemptId);
          if (assessmentAttemptWriteStatus >= 300) {
            return _utf8Json({'message': assessmentAttemptWriteMessage}, assessmentAttemptWriteStatus);
          }
          return _utf8Json({'attempt': assessmentAttemptJson(int.parse(attemptId))}, action == 'retake' ? 201 : 200);
        }
        if (path == '/api/people/assessment-marking' && request.method == 'GET') {
          if (assessmentMarkingQueueStatus != 200) {
            return _utf8Json({'message': 'This Account lacks a permission.'}, assessmentMarkingQueueStatus);
          }
          return _utf8Json({
            'attempts': assessmentMarkingQueue,
            'total': assessmentMarkingQueue.length,
            'truncated': false,
          }, 200);
        }
        final markingRoute =
            RegExp(r'^/api/people/assessment-attempts/([0-9]+)/(marking|mark|result)$').firstMatch(path);
        if (markingRoute != null) {
          final attemptId = markingRoute.group(1)!;
          final which = markingRoute.group(2);
          if (which == 'marking' && request.method == 'GET') {
            if (assessmentMarkingPaperStatus != 200) {
              return _utf8Json({'message': 'Outside the caller\'s granted Org Units'}, assessmentMarkingPaperStatus);
            }
            return _utf8Json(assessmentMarkingPaper ?? assessmentMarkingPaperJson(attemptId: int.parse(attemptId)), 200);
          }
          if (which == 'mark' && request.method == 'POST') {
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            assessmentMarks.add((attemptId, sent));
            if (markAssessmentStatus != 200) {
              return _utf8Json({'message': 'this Assessment has already been marked'}, markAssessmentStatus);
            }
            return _utf8Json(
              assessmentMarkingPaper ??
                  assessmentMarkingPaperJson(attemptId: int.parse(attemptId), status: 'marked', finalScore: 7),
              200,
            );
          }
          if (which == 'result' && request.method == 'GET') {
            if (assessmentResultStatus != 200) {
              return _utf8Json({'message': 'this Assessment has not been marked yet'}, assessmentResultStatus);
            }
            return _utf8Json(assessmentResult ?? assessmentResultJson(attemptId: int.parse(attemptId)), 200);
          }
        }
        if (path == '/api/people/assessment-attempts/mine' && request.method == 'GET') {
          if (myAssessmentAttemptsStatus != 200) {
            return _utf8Json({
              'message': 'this Account is not linked to an Employee, so it has no Assessment of its own',
            }, myAssessmentAttemptsStatus);
          }
          return _utf8Json({'attempts': myAssessmentAttempts}, 200);
        }
        final attemptAction = RegExp(r'^/api/people/assessment-attempts/([0-9]+)(/start|/submit|/answers/([0-9]+))?$')
            .firstMatch(path);
        if (attemptAction != null) {
          final attemptId = attemptAction.group(1)!;
          final action = attemptAction.group(2);
          if (action == '/start' && request.method == 'POST') {
            if (assessmentPaperStatus != 200) {
              return _utf8Json({'message': assessmentPaperMessage}, assessmentPaperStatus);
            }
            // The real route refuses a closed Attempt with a 409 rather than
            // handing its paper back (`assessments.js` `startAttempt`), so a
            // fake that answered 200 here would let a Screen pass a case
            // production fails. Only an Attempt that can still be sat starts.
            final storedStatus =
                (assessmentPaper?['attempt'] as Map<String, dynamic>?)?['status'] as String?;
            if (storedStatus != null && !const {'assigned', 'in_progress'}.contains(storedStatus)) {
              return _utf8Json({'message': assessmentPaperMessage}, 409);
            }
            return _utf8Json(assessmentPaper ?? assessmentPaperJson(), 200);
          }
          if (action == '/submit' && request.method == 'POST') {
            assessmentSubmits.add(attemptId);
            if (submitAssessmentStatus != 200) {
              return _utf8Json(
                {'message': 'the deadline passed and this Assessment was submitted automatically'},
                submitAssessmentStatus,
              );
            }
            return _utf8Json(
              assessmentPaperJson(attemptId: int.parse(attemptId), status: 'submitted'),
              200,
            );
          }
          if (action != null && action.startsWith('/answers/') && request.method == 'PATCH') {
            final position = int.parse(attemptAction.group(3)!);
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            assessmentAnswers.add((attemptId, position, sent));
            if (saveAssessmentAnswerStatus != 200) {
              return _utf8Json({
                'message': 'the deadline passed and this Assessment was submitted automatically',
              }, saveAssessmentAnswerStatus);
            }
            return _utf8Json(
              assessmentPaper ??
                  assessmentPaperJson(
                    attemptId: int.parse(attemptId),
                    answers: {
                      position: (sent['chosenOption'] as String?, sent['otherText'] as String?),
                    },
                  ),
              200,
            );
          }
          if (action == null && request.method == 'GET') {
            if (assessmentPaperStatus != 200) {
              return _utf8Json({'message': assessmentPaperMessage}, assessmentPaperStatus);
            }
            return _utf8Json(assessmentPaper ?? assessmentPaperJson(), 200);
          }
        }
        // --- The assessment Question bank (issue #588) --------------------
        if (path == '/api/people/assessment-questions/bulk' && request.method == 'POST') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          assessmentBulkPosts.add(sent);
          if (assessmentBulkStatus != 201) {
            return _utf8Json({
              'message': assessmentBulkMessage,
              if (assessmentBulkLine != null) 'line': assessmentBulkLine,
            }, assessmentBulkStatus);
          }
          // One Question per 'Câu hỏi:' / 'Question:' line, as a stand-in for
          // the server's own parse: the test asserts what was sent.
          final created = RegExp(r'^\s*(câu hỏi|question)\s*:', caseSensitive: false, multiLine: true)
              .allMatches(sent['text'] as String)
              .length;
          return _utf8Json({'created': created, 'questions': const []}, 201);
        }
        if (path == '/api/people/assessment-questions' && request.method == 'POST') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          assessmentQuestionPosts.add(sent);
          if (createAssessmentQuestionStatus != 201) {
            return _utf8Json({'message': createAssessmentQuestionMessage}, createAssessmentQuestionStatus);
          }
          final created = assessmentQuestionJson(
            _nextAssessmentQuestionId++,
            sent['orgUnitId'] as String,
            sent['questionText'] as String,
            optionA: sent['optionA'] as String,
            optionB: sent['optionB'] as String,
            optionC: sent['optionC'] as String,
            correctOption: sent['correctOption'] as String?,
            explanation: sent['explanation'] as String?,
          );
          assessmentQuestions = [...assessmentQuestions, created];
          return _utf8Json({'question': created}, 201);
        }
        if (path == '/api/people/assessment-questions' && request.method == 'GET') {
          assessmentQuestionReads.add(request.url.toString().replaceFirst(RegExp(r'^[a-z]+://[^/]*'), ''));
          if (assessmentQuestionsStatus != 200) {
            return _utf8Json({'message': 'The Question bank is unavailable.'}, assessmentQuestionsStatus);
          }
          final query = request.url.queryParameters;
          final inProcess = [
            for (final row in assessmentQuestions)
              if (row['orgUnitId'] == query['orgUnitId']) row,
          ];
          final term = (query['q'] ?? '').toLowerCase();
          final shown = [
            for (final row in inProcess)
              if ((query['includeInactive'] == 'true' || row['isActive'] != false) &&
                  (term.isEmpty || (row['questionText'] as String).toLowerCase().contains(term)))
                row,
          ];
          final limit = int.tryParse(query['limit'] ?? '') ?? 50;
          final offset = int.tryParse(query['offset'] ?? '') ?? 0;
          final page = [
            for (final row in shown.skip(offset).take(limit))
              assessmentRevealKey ? row : {...row, 'correctOption': null, 'explanation': null},
          ];
          return _utf8Json({
            'questions': page,
            'total': shown.length,
            'activeCount': inProcess.where((row) => row['isActive'] != false).length,
          }, 200);
        }
        if (path.startsWith('/api/people/assessment-questions/') && request.method == 'PATCH') {
          final id = path.substring('/api/people/assessment-questions/'.length);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          assessmentQuestionPatches.add((id, body));
          if (correctAssessmentQuestionStatus != 200) {
            return _utf8Json({'message': correctAssessmentQuestionMessage}, correctAssessmentQuestionStatus);
          }
          Map<String, dynamic>? updated;
          assessmentQuestions = [
            for (final row in assessmentQuestions)
              if (row['id'] == id) (updated = {...row, ...body}) else row,
          ];
          if (updated == null) {
            return _utf8Json({'message': 'Question not found'}, 404);
          }
          return _utf8Json({'question': updated}, 200);
        }
        if (path.startsWith('/api/people/assessment-questions/') && request.method == 'DELETE') {
          final id = path.substring('/api/people/assessment-questions/'.length);
          assessmentQuestionRetires.add(id);
          assessmentQuestions = [
            for (final row in assessmentQuestions)
              if (row['id'] == id) {...row, 'isActive': false} else row,
          ];
          return http.Response('', 204);
        }
        // --- The cost rate catalogue (issue #252) -------------------------
        if (request.method == 'POST' && path == '/api/people/cost-rates') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          costRatePosts.add(sent);
          if (createCostRateStatus != 201) {
            return http.Response(
              jsonEncode({'message': createCostRateMessage}),
              createCostRateStatus,
            );
          }
          final id = (_nextCostRateId++).toString();
          final created = costRateJson(
            id,
            scopeType: sent['scopeType'] as String,
            scopeId: sent['scopeId'] as String,
            scopeName: _scopeNameFor(sent['scopeType'] as String, sent['scopeId'] as String),
            rateType: sent['rateType'] as String,
            amount: sent['amount'] as num,
            currency: sent['currency'] as String? ?? 'USD',
            effectiveFrom: sent['effectiveFrom'] as String,
            effectiveTo: sent['effectiveTo'] as String?,
            note: sent['note'] as String?,
          );
          costRates = [...costRates, created];
          return http.Response(jsonEncode({'costRate': created}), 201);
        }
        if (request.method == 'POST' && path.startsWith('/api/people/cost-rates/') &&
            path.endsWith('/revision')) {
          final id = path.substring(
            '/api/people/cost-rates/'.length,
            path.length - '/revision'.length,
          );
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          costRateRevisions.add((id, body));
          if (reviseCostRateStatus != 201) {
            return http.Response(
              jsonEncode({'message': reviseCostRateMessage}),
              reviseCostRateStatus,
            );
          }
          final existing = costRates.where((rate) => rate['id'] == id).toList();
          if (existing.isEmpty) {
            return http.Response(jsonEncode({'message': 'Cost rate not found'}), 404);
          }
          // Exactly what the server does: close the old row on the day the new
          // one starts, and open a new one carrying the old row's own scope.
          final closed = {...existing.single, 'effectiveTo': body['effectiveFrom']};
          final opened = {
            ...existing.single,
            'id': (_nextCostRateId++).toString(),
            'amount': body['amount'],
            'currency': body['currency'] ?? existing.single['currency'],
            'effectiveFrom': body['effectiveFrom'],
            'effectiveTo': existing.single['effectiveTo'],
            'note': body['note'],
          };
          costRates = [
            for (final rate in costRates)
              if (rate['id'] == id) closed else rate,
            opened,
          ];
          return http.Response(jsonEncode({'closed': closed, 'opened': opened}), 201);
        }
        if (request.method == 'PATCH' && path.startsWith('/api/people/cost-rates/')) {
          final id = path.substring('/api/people/cost-rates/'.length);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          costRatePatches.add((id, body));
          if (updateCostRateStatus != 200) {
            return http.Response(
              jsonEncode({'message': updateCostRateMessage}),
              updateCostRateStatus,
            );
          }
          Map<String, dynamic>? updated;
          costRates = [
            for (final rate in costRates)
              if (rate['id'] == id) (updated = {...rate, ...body}) else rate,
          ];
          if (updated == null) {
            return http.Response(jsonEncode({'message': 'Cost rate not found'}), 404);
          }
          return http.Response(jsonEncode({'costRate': updated}), 200);
        }
        if (path == '/api/people/cost-rates/scopes') {
          if (costRateScopesStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The scope list is unavailable.'}),
              costRateScopesStatus,
            );
          }
          return http.Response(jsonEncode({'scopes': costRateScopes}), 200);
        }
        if (path == '/api/people/cost-rates') {
          if (costRatesStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'Cost rates are unavailable.'}),
              costRatesStatus,
            );
          }
          return http.Response(jsonEncode({'costRates': costRates}), 200);
        }

        // --- The product standard cost catalogue (issue #252) --------------
        if (request.method == 'POST' && path == '/api/people/product-costs') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          productCostPosts.add(sent);
          if (createProductCostStatus != 201) {
            return http.Response(
              jsonEncode({'message': createProductCostMessage}),
              createProductCostStatus,
            );
          }
          final id = (_nextProductCostId++).toString();
          final product = costableProducts
              .where((row) => row['id'] == sent['productId'])
              .toList();
          final created = productCostJson(
            id,
            productId: sent['productId'] as String,
            productCode: product.isEmpty ? 'PRD-?' : product.single['code'] as String,
            productName: product.isEmpty ? 'Unknown' : product.single['name'] as String,
            standardCost: sent['standardCost'] as num,
            currency: sent['currency'] as String? ?? 'USD',
            effectiveFrom: sent['effectiveFrom'] as String,
            effectiveTo: sent['effectiveTo'] as String?,
            note: sent['note'] as String?,
          );
          productCosts = [...productCosts, created];
          return http.Response(jsonEncode({'productCost': created}), 201);
        }
        if (request.method == 'POST' && path.startsWith('/api/people/product-costs/') &&
            path.endsWith('/revision')) {
          final id = path.substring(
            '/api/people/product-costs/'.length,
            path.length - '/revision'.length,
          );
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          productCostRevisions.add((id, body));
          if (reviseProductCostStatus != 201) {
            return http.Response(
              jsonEncode({'message': reviseProductCostMessage}),
              reviseProductCostStatus,
            );
          }
          final existing = productCosts.where((cost) => cost['id'] == id).toList();
          if (existing.isEmpty) {
            return http.Response(jsonEncode({'message': 'Product standard cost not found'}), 404);
          }
          final closed = {...existing.single, 'effectiveTo': body['effectiveFrom']};
          final opened = {
            ...existing.single,
            'id': (_nextProductCostId++).toString(),
            'standardCost': body['standardCost'],
            'currency': body['currency'] ?? existing.single['currency'],
            'effectiveFrom': body['effectiveFrom'],
            'effectiveTo': existing.single['effectiveTo'],
            'note': body['note'],
          };
          productCosts = [
            for (final cost in productCosts)
              if (cost['id'] == id) closed else cost,
            opened,
          ];
          return http.Response(jsonEncode({'closed': closed, 'opened': opened}), 201);
        }
        if (request.method == 'PATCH' && path.startsWith('/api/people/product-costs/')) {
          final id = path.substring('/api/people/product-costs/'.length);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          productCostPatches.add((id, body));
          if (updateProductCostStatus != 200) {
            return http.Response(
              jsonEncode({'message': updateProductCostMessage}),
              updateProductCostStatus,
            );
          }
          Map<String, dynamic>? updated;
          productCosts = [
            for (final cost in productCosts)
              if (cost['id'] == id) (updated = {...cost, ...body}) else cost,
          ];
          if (updated == null) {
            return http.Response(jsonEncode({'message': 'Product standard cost not found'}), 404);
          }
          return http.Response(jsonEncode({'productCost': updated}), 200);
        }
        if (path == '/api/people/product-costs/products') {
          if (costableProductsStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The Product list is unavailable.'}),
              costableProductsStatus,
            );
          }
          return http.Response(jsonEncode({'products': costableProducts}), 200);
        }
        if (path == '/api/people/product-costs') {
          if (productCostsStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'Standard costs are unavailable.'}),
              productCostsStatus,
            );
          }
          return http.Response(jsonEncode({'productCosts': productCosts}), 200);
        }

        // --- The roles editor (issue #492, ADR-0061) ---------------------
        if (request.method == 'GET' && path == '/api/people/permissions') {
          if (permissionsStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'This action requires the ADM_ROLES_DISPLAY permission.',
                'code': 'PERMISSION_REQUIRED', 'permission': 'ADM_ROLES_DISPLAY'}),
              permissionsStatus,
            );
          }
          return http.Response(jsonEncode({'permissions': permissions}), 200);
        }
        if (request.method == 'POST' && path == '/api/people/roles') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          rolePosts.add(sent);
          if (createRoleStatus != 201) {
            return http.Response(jsonEncode({'message': createRoleMessage}), createRoleStatus);
          }
          final id = (_nextRoleId++).toString();
          final created = appRoleJson(
            id,
            (sent['code'] as String).trim().toUpperCase(),
            name: sent['name'] as String,
            description: sent['description'] as String? ?? '',
            permissionCodes: [
              for (final code in (sent['permissions'] as List<dynamic>? ?? const []))
                if (permissions.any((permission) => permission['code'] == code)) code as String,
            ],
          );
          roles = [...roles, created];
          return http.Response(jsonEncode({'role': created}), 201);
        }
        if (request.method == 'PUT' &&
            path.startsWith('/api/people/roles/') &&
            path.endsWith('/permissions')) {
          final id = path.substring(
            '/api/people/roles/'.length,
            path.length - '/permissions'.length,
          );
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          final codes = [
            for (final code in (sent['permissions'] as List<dynamic>? ?? const [])) code as String,
          ];
          rolePermissionPuts.add((id, codes));
          if (setRolePermissionsStatus != 200) {
            return http.Response(
              jsonEncode({'message': setRolePermissionsMessage}),
              setRolePermissionsStatus,
            );
          }
          Map<String, dynamic>? updated;
          roles = [
            for (final role in roles)
              if (role['id'] == id)
                (updated = {...role, 'permissionCodes': codes})
              else
                role,
          ];
          if (updated == null) {
            return http.Response(jsonEncode({'message': 'Role not found'}), 404);
          }
          return http.Response(jsonEncode({'role': updated}), 200);
        }
        if (request.method == 'PATCH' && path.startsWith('/api/people/roles/')) {
          final id = path.substring('/api/people/roles/'.length);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          rolePatches.add((id, body));
          if (updateRoleStatus != 200) {
            return http.Response(jsonEncode({'message': updateRoleMessage}), updateRoleStatus);
          }
          Map<String, dynamic>? updated;
          roles = [
            for (final role in roles)
              if (role['id'] == id) (updated = {...role, ...body}) else role,
          ];
          if (updated == null) {
            return http.Response(jsonEncode({'message': 'Role not found'}), 404);
          }
          return http.Response(jsonEncode({'role': updated}), 200);
        }
        if (path == '/api/people/roles') {
          if (rolesStatus != 200) {
            return http.Response(jsonEncode({'message': 'Roles are unavailable.'}), rolesStatus);
          }
          final includeInactive = request.url.queryParameters['includeInactive'] == 'true';
          final sent = includeInactive
              ? roles
              : [for (final role in roles) if (role['isActive'] != false) role];
          return http.Response(jsonEncode({'roles': sent}), 200);
        }
        if (path.startsWith('/api/people/accounts/') && path.endsWith('/roles')) {
          final id = path.substring(
            '/api/people/accounts/'.length,
            path.length - '/roles'.length,
          );
          if (request.method == 'PUT') {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final wanted = [
              for (final roleId in (body['roleIds'] as List<dynamic>? ?? const []))
                roleId.toString(),
            ];
            accountRolePuts.add((id, wanted));
            if (assignAccountRolesStatus != 200) {
              return http.Response(
                jsonEncode({'message': assignAccountRolesMessage}),
                assignAccountRolesStatus,
              );
            }
            // The automatic roles stay automatic; the rest are ticked exactly
            // when an assignment names them — the server's own replace.
            final ownRole = (accountRoles[id]?['accountRole'] as String?) ?? 'operator';
            final view = [
              for (final role in roles)
                {
                  ...role,
                  'isAutomatic': role['isDefault'] == true || role['legacyRole'] == ownRole,
                  'isAssignable': role['isDefault'] != true && role['legacyRole'] == null,
                  'isAssigned':
                      role['isDefault'] != true &&
                      role['legacyRole'] == null &&
                      wanted.contains(role['id']),
                },
            ];
            final answered = accountRolesJson(id, accountRole: ownRole, roles: view);
            accountRoles[id] = answered;
            return http.Response(jsonEncode(answered), 200);
          }
          if (accountRolesStatus != 200) {
            return http.Response(jsonEncode({'message': 'Roles are unavailable.'}), accountRolesStatus);
          }
          final stored = accountRoles[id] ?? accountRolesJson(id, roles: roles);
          return http.Response(jsonEncode(stored), 200);
        }
        if (request.method == 'POST' && path == '/api/people/job-roles') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          jobRolePosts.add(sent);
          if (createJobRoleStatus != 201) {
            return http.Response(jsonEncode({'message': createJobRoleMessage}), createJobRoleStatus);
          }
          final id = (_nextJobRoleId++).toString();
          final created = jobRoleJson(id, sent['code'] as String, sent['name'] as String);
          jobRoles = [...jobRoles, created];
          return http.Response(jsonEncode({'jobRole': created}), 201);
        }
        if (request.method == 'PATCH' && path.startsWith('/api/people/job-roles/')) {
          final id = path.substring('/api/people/job-roles/'.length);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          jobRolePatches.add((id, body));
          if (updateJobRoleStatus != 200) {
            return http.Response(jsonEncode({'message': updateJobRoleMessage}), updateJobRoleStatus);
          }
          Map<String, dynamic>? updated;
          jobRoles = [
            for (final jobRole in jobRoles)
              if (jobRole['id'] == id) (updated = {...jobRole, ...body}) else jobRole,
          ];
          if (updated == null) {
            return http.Response(jsonEncode({'message': 'Job role not found'}), 404);
          }
          return http.Response(jsonEncode({'jobRole': updated}), 200);
        }
        if (path == '/api/people/job-roles') {
          if (jobRolesStatus != 200) {
            return http.Response(jsonEncode({'message': 'Job roles are unavailable.'}), jobRolesStatus);
          }
          final includeInactive = request.url.queryParameters['includeInactive'] == 'true';
          final sent = includeInactive
              ? jobRoles
              : [for (final jobRole in jobRoles) if (jobRole['isActive'] != false) jobRole];
          return http.Response(jsonEncode({'jobRoles': sent}), 200);
        }
        if (request.method == 'POST' && path == '/api/people/skills') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          skillPosts.add(sent);
          if (createSkillStatus != 201) {
            return http.Response(jsonEncode({'message': createSkillMessage}), createSkillStatus);
          }
          final id = (_nextSkillId++).toString();
          final created = skillJson(
            id,
            sent['code'] as String,
            sent['name'] as String,
            skillCategory: sent['skillCategory'] as String? ?? 'operation',
            requiresCertification: sent['requiresCertification'] == true,
            revalidationMonths: (sent['revalidationMonths'] as num?)?.toInt(),
          );
          skills = [...skills, created];
          return http.Response(jsonEncode({'skill': created}), 201);
        }
        if (request.method == 'PATCH' &&
            path.startsWith('/api/people/skills/') &&
            !path.endsWith('/qualified-employees')) {
          final id = path.substring('/api/people/skills/'.length);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          skillPatches.add((id, body));
          if (updateSkillStatus != 200) {
            return http.Response(jsonEncode({'message': updateSkillMessage}), updateSkillStatus);
          }
          Map<String, dynamic>? updated;
          skills = [
            for (final skill in skills)
              if (skill['id'] == id) (updated = {...skill, ...body}) else skill,
          ];
          if (updated == null) {
            return http.Response(jsonEncode({'message': 'Skill not found'}), 404);
          }
          return http.Response(jsonEncode({'skill': updated}), 200);
        }
        if (path.startsWith('/api/people/skills/') && path.endsWith('/qualified-employees')) {
          // '', 'api', 'people', 'skills', ':id', 'qualified-employees'.
          final skillId = path.split('/')[4];
          final orgUnitId = request.url.queryParameters['orgUnitId'];
          final minimumLevel = request.url.queryParameters['minimumLevel'];
          qualifiedEmployeeRequests.add((skillId, orgUnitId, minimumLevel));
          if (qualifiedEmployeesStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'That skill could not be read.'}),
              qualifiedEmployeesStatus,
            );
          }
          if (orgUnitId == null) {
            return http.Response(
              jsonEncode({'message': 'orgUnitId is required and must be a valid Org Unit id'}),
              400,
            );
          }
          return http.Response(jsonEncode({'employees': qualifiedEmployees}), 200);
        }
        if (path == '/api/people/skills') {
          if (skillsGate != null) await skillsGate!.future;
          if (skillsStatus != 200) {
            return http.Response(jsonEncode({'message': 'The skill catalogue is unavailable.'}), skillsStatus);
          }
          final includeInactive = request.url.queryParameters['includeInactive'] == 'true';
          final skillCategory = request.url.queryParameters['skillCategory'];
          var sent = includeInactive ? skills : [for (final skill in skills) if (skill['isActive'] != false) skill];
          if (skillCategory != null) {
            sent = [for (final skill in sent) if (skill['skillCategory'] == skillCategory) skill];
          }
          return http.Response(jsonEncode({'skills': sent}), 200);
        }
        if (path.startsWith('/api/people/sites/') && path.endsWith('/skill-coverage')) {
          final siteId = path.split('/')[4];
          skillCoverageRequests.add(siteId);
          if (skillCoverageGate != null) await skillCoverageGate!.future;
          if (skillCoverageStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'Skill coverage is unavailable.'}),
              skillCoverageStatus,
            );
          }
          return http.Response(jsonEncode({'coverage': skillCoverage[siteId] ?? []}), 200);
        }
        // A production day's shift instances at one Org Unit (issue #249) —
        // the Attendance picker's own listing.
        if (path.startsWith('/api/people/org-units/') && path.endsWith('/shift-instances')) {
          final orgUnitId = path.split('/')[4];
          shiftInstanceRequests.add(orgUnitId);
          if (shiftInstancesStatus != 200) {
            return http.Response(
              jsonEncode({'message': shiftInstancesMessage}),
              shiftInstancesStatus,
            );
          }
          return http.Response(jsonEncode({'shiftInstances': shiftInstances}), 200);
        }
        // The attendance sheet (issue #249) — GET .../attendance-sheet,
        // POST .../attendance-sheet/confirm, POST/PATCH/DELETE
        // .../attendance-records[/:id]. One scenario at a time, not keyed by
        // shift instance id — see [attendanceSheet]'s own doc comment.
        if (path.startsWith('/api/people/shift-instances/') && path.endsWith('/attendance-sheet')) {
          final shiftInstanceId = path.split('/')[4];
          attendanceSheetRequests.add(shiftInstanceId);
          if (attendanceSheetStatus != 200) {
            return http.Response(jsonEncode({'message': attendanceSheetMessage}), attendanceSheetStatus);
          }
          // `started` mirrors the real route's own Grant-gated rule (issue
          // #249's fix): a sheet exists (and is returned) only once someone
          // who could record has started it — derived here from whether
          // [attendanceSheet] was scripted at all, so a test scripting the
          // not-started state simply leaves it (and [attendanceRecords]) at
          // their defaults rather than needing a third field to say so.
          return http.Response(
            jsonEncode({
              'started': attendanceSheet != null,
              'sheet': attendanceSheet,
              'records': attendanceSheet != null ? attendanceRecords : const <Map<String, dynamic>>[],
            }),
            200,
          );
        }
        if (request.method == 'POST' &&
            path.startsWith('/api/people/shift-instances/') &&
            path.endsWith('/attendance-sheet/confirm')) {
          final shiftInstanceId = path.split('/')[4];
          attendanceConfirmRequests.add(shiftInstanceId);
          if (confirmAttendanceSheetStatus != 200) {
            return http.Response(
              jsonEncode({'message': confirmAttendanceSheetMessage}),
              confirmAttendanceSheetStatus,
            );
          }
          attendanceSheet = {
            ...?attendanceSheet,
            'confirmedAt': DateTime.now().toUtc().toIso8601String(),
            'confirmedByAccountId': selfId,
          };
          return http.Response(jsonEncode({'sheet': attendanceSheet}), 200);
        }
        if (request.method == 'POST' &&
            path.startsWith('/api/people/shift-instances/') &&
            path.endsWith('/attendance-records')) {
          final shiftInstanceId = path.split('/')[4];
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          attendanceStandInPosts.add((shiftInstanceId, sent));
          if (addStandInStatus != 201) {
            return http.Response(jsonEncode({'message': addStandInMessage}), addStandInStatus);
          }
          final created = attendanceRecordJson(
            (_nextAttendanceRecordId++).toString(),
            sent['employeeId'] as String,
            'Stand-in Employee',
          );
          attendanceRecords = [...attendanceRecords, created];
          return http.Response(jsonEncode({'record': created}), 201);
        }
        if (path.startsWith('/api/people/shift-instances/') &&
            path.contains('/attendance-records/')) {
          // '', 'api', 'people', 'shift-instances', ':id', 'attendance-records', ':recordId'.
          final recordId = path.split('/')[6];
          if (request.method == 'PATCH') {
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            attendanceRecordPatches.add((recordId, sent));
            if (updateAttendanceRecordStatus != 200) {
              return http.Response(
                jsonEncode({'message': updateAttendanceRecordMessage}),
                updateAttendanceRecordStatus,
              );
            }
            attendanceRecords = [
              for (final r in attendanceRecords) if (r['id'] == recordId) {...r, ...sent} else r,
            ];
            final updated = attendanceRecords.firstWhere((r) => r['id'] == recordId);
            return http.Response(jsonEncode({'record': updated}), 200);
          }
          if (request.method == 'DELETE') {
            attendanceRecordDeletes.add(recordId);
            if (removeAttendanceRecordStatus != 204) {
              return http.Response(
                jsonEncode({'message': 'That row could not be removed.'}),
                removeAttendanceRecordStatus,
              );
            }
            attendanceRecords = [for (final r in attendanceRecords) if (r['id'] != recordId) r];
            return http.Response('', 204);
          }
        }
        if (path == '/api/people/absence-reasons') {
          absenceReasonRequests.add(request.url.queryParameters);
          if (absenceReasonsStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The absence reason catalogue is unavailable.'}),
              absenceReasonsStatus,
            );
          }
          final requestableOnly = request.url.queryParameters['requestable'] == 'true';
          return http.Response(
            jsonEncode({
              'absenceReasons': [
                for (final r in absenceReasons)
                  if (!requestableOnly || r['isRequestable'] == true) r,
              ],
            }),
            200,
          );
        }
        // The caller's own Signature (issue #317).
        if (path == '/api/people/me/signature') {
          if (request.method == 'GET') {
            if (mySignatureGate != null) await mySignatureGate!.future;
            if (mySignatureStatus != 200) {
              return http.Response(jsonEncode({'message': 'Your Signature is unavailable.'}), mySignatureStatus);
            }
            if (mySignature == null) {
              return http.Response(jsonEncode({'message': 'Signature not found'}), 404);
            }
            return http.Response.bytes(mySignature!, 200, headers: {'content-type': 'image/png'});
          }
          if (request.method == 'PUT') {
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            signatureWrites.add(('PUT $path', sent));
            if (keepSignatureStatus != 200) {
              return http.Response(jsonEncode({'message': keepSignatureMessage}), keepSignatureStatus);
            }
            mySignature = base64Decode(sent['image'] as String);
            return http.Response(jsonEncode({'signature': {'id': '1', 'origin': sent['origin']}}), 200);
          }
          if (request.method == 'DELETE') {
            signatureWrites.add(('DELETE $path', const {}));
            if (removeSignatureStatus != 200) {
              return http.Response(jsonEncode({'message': removeSignatureMessage}), removeSignatureStatus);
            }
            mySignature = null;
            return http.Response('', 204);
          }
        }
        // /api/people/training (issue #287).
        if (path == '/api/people/training' || path.startsWith('/api/people/training/')) {
          if (request.method == 'GET' && path == '/api/people/training/to-confirm') {
            if (trainingToConfirmStatus != 200) {
              return http.Response(
                jsonEncode({'message': 'Your Training to confirm is unavailable.'}),
                trainingToConfirmStatus,
              );
            }
            return http.Response(jsonEncode({'trainingToConfirm': trainingToConfirm}), 200);
          }
          final sendPath = RegExp(r'^/api/people/training/([^/]+)/send$').firstMatch(path);
          if (request.method == 'POST' && sendPath != null) {
            trainingSends.add('POST $path');
            if (trainingSendStatus != 200) {
              return http.Response(jsonEncode({'message': trainingSendMessage}), trainingSendStatus);
            }
            final index = trainingRecords.indexWhere((row) => row['id'] == sendPath.group(1));
            if (index < 0) return http.Response(jsonEncode({'message': 'Training record not found'}), 404);
            final record = {...trainingRecords[index], 'status': 'sent', 'sentAt': '2026-05-05T08:00:00.000Z'};
            trainingRecords = [...trainingRecords]..[index] = record;
            return http.Response(jsonEncode({'trainingRecord': record}), 200);
          }
          final answerPath = RegExp(r'^/api/people/training/trainees/([^/]+)/answer$').firstMatch(path);
          if (request.method == 'POST' && answerPath != null) {
            final traineeId = answerPath.group(1)!;
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            trainingAnswers.add(('POST $path', sent));
            if (trainingAnswerStatus != 200) {
              return http.Response(jsonEncode({'message': trainingAnswerMessage}), trainingAnswerStatus);
            }
            trainingToConfirm = [for (final row in trainingToConfirm) if (row['traineeId'] != traineeId) row];
            Map<String, dynamic>? answered;
            for (var i = 0; i < trainingRecords.length; i++) {
              final trainees = (trainingRecords[i]['trainees'] as List<dynamic>).cast<Map<String, dynamic>>();
              if (!trainees.any((t) => t['id'] == traineeId)) continue;
              final updated = [
                for (final t in trainees)
                  if (t['id'] == traineeId)
                    {
                      ...t,
                      'answer': sent['answer'],
                      'answeredAt': '2026-05-06T09:30:00.000Z',
                      'answeredOn': '2026-05-06',
                      'answeredVia': 'account',
                      'signatureAppliedAs': sent['signature'] == null
                          ? null
                          : ((sent['signature'] as Map<String, dynamic>).containsKey('use') ? 'stored' : 'drawn'),
                      'hasSignature': sent['signature'] != null,
                    }
                  else
                    t,
              ];
              answered = {...trainingRecords[i], 'trainees': updated, ..._trainingReading(updated)};
              trainingRecords = [...trainingRecords]..[i] = answered;
              break;
            }
            return http.Response(jsonEncode({'trainingRecord': answered ?? trainingRecordJson('0')}), 200);
          }
          final signaturePath = RegExp(r'^/api/people/training/trainees/([^/]+)/signature$').firstMatch(path);
          if (request.method == 'GET' && signaturePath != null) {
            traineeSignatureReads.add('GET $path');
            if (traineeSignatureStatus != 200) {
              return http.Response(jsonEncode({'message': 'Signature unavailable.'}), traineeSignatureStatus);
            }
            final image = traineeSignatures[signaturePath.group(1)];
            if (image == null) return http.Response(jsonEncode({'message': 'Signature not found'}), 404);
            return http.Response.bytes(image, 200, headers: {'content-type': 'image/png'});
          }
          if (request.method == 'GET') {
            if (path == '/api/people/training') {
              trainingReads.add(request.url.queryParameters);
              if (trainingStatus != 200) {
                return http.Response(
                  jsonEncode({'message': 'Training records are unavailable.'}),
                  trainingStatus,
                );
              }
              return http.Response(
                jsonEncode({'trainingRecords': trainingRecords, 'truncated': trainingTruncated}),
                200,
              );
            }
            final id = path.substring('/api/people/training/'.length);
            for (final row in trainingRecords) {
              if (row['id'] == id) return http.Response(jsonEncode({'trainingRecord': row}), 200);
            }
            return http.Response(jsonEncode({'message': 'Training record not found'}), 404);
          }
          final recordPath = RegExp(r'^/api/people/training/([^/]+)$').firstMatch(path);
          if (recordPath != null && (request.method == 'PATCH' || request.method == 'DELETE')) {
            final sent = request.body.isEmpty
                ? <String, dynamic>{}
                : jsonDecode(request.body) as Map<String, dynamic>;
            recordWrites.add(('${request.method} $path', sent));
            if (recordWriteStatus != 200) {
              return http.Response(jsonEncode({'message': recordWriteMessage}), recordWriteStatus);
            }
            final index = trainingRecords.indexWhere((row) => row['id'] == recordPath.group(1));
            if (index < 0) return http.Response(jsonEncode({'message': 'Training record not found'}), 404);
            if (request.method == 'DELETE') {
              trainingRecords = [...trainingRecords]..removeAt(index);
              return http.Response('', 204);
            }
            final record = {...trainingRecords[index], ...sent};
            trainingRecords = [...trainingRecords]..[index] = record;
            return http.Response(jsonEncode({'trainingRecord': record}), 200);
          }
          final evaluationPath = RegExp(r'^/api/people/training/([^/]+)/trainees/([^/]+)$').firstMatch(path);
          if (request.method == 'PATCH' && evaluationPath != null) {
            final sent = jsonDecode(request.body) as Map<String, dynamic>;
            traineeEvaluations.add(('PATCH $path', sent));
            if (traineeWriteStatus != 200) {
              return http.Response(jsonEncode({'message': traineeWriteMessage}), traineeWriteStatus);
            }
            final index = trainingRecords.indexWhere((row) => row['id'] == evaluationPath.group(1));
            if (index < 0) return http.Response(jsonEncode({'message': 'Training record not found'}), 404);
            final trainees = (trainingRecords[index]['trainees'] as List<dynamic>).cast<Map<String, dynamic>>();
            final updated = [
              for (final t in trainees)
                if (t['id'] == evaluationPath.group(2)) {...t, 'evaluation': sent['evaluation']} else t,
            ];
            final record = {...trainingRecords[index], 'trainees': updated};
            trainingRecords = [...trainingRecords]..[index] = record;
            return http.Response(jsonEncode({'trainingRecord': record}), 200);
          }
          final traineePath = RegExp(r'^/api/people/training/([^/]+)/trainees(?:/([^/]+))?$').firstMatch(path);
          if (traineePath != null) {
            final recordId = traineePath.group(1)!;
            final traineeId = traineePath.group(2);
            final sent = request.body.isEmpty
                ? <String, dynamic>{}
                : jsonDecode(request.body) as Map<String, dynamic>;
            traineeWrites.add(('${request.method} $path', sent));
            if (traineeWriteStatus != 200) {
              return http.Response(jsonEncode({'message': traineeWriteMessage}), traineeWriteStatus);
            }
            final index = trainingRecords.indexWhere((row) => row['id'] == recordId);
            if (index < 0) return http.Response(jsonEncode({'message': 'Training record not found'}), 404);
            final record = {...trainingRecords[index]};
            var trainees = [...(record['trainees'] as List<dynamic>).cast<Map<String, dynamic>>()];
            if (request.method == 'POST') {
              final employee = employees.firstWhere((row) => row['id'] == sent['employeeId']);
              trainees = [
                ...trainees,
                traineeJson(
                  'tr-${trainees.length + 1}',
                  employee['id'] as String,
                  employee['employeeNo'] as String,
                  employee['displayName'] as String,
                ),
              ];
            } else {
              trainees = [for (final t in trainees) if (t['id'] != traineeId) t];
            }
            record['trainees'] = trainees;
            record.addAll(_trainingReading(trainees));
            trainingRecords = [...trainingRecords]..[index] = record;
            return http.Response(jsonEncode({'trainingRecord': record}), request.method == 'POST' ? 201 : 200);
          }
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          trainingWrites.add(body);
          if (trainingWriteStatus != 201) {
            return http.Response(jsonEncode({'message': trainingWriteMessage}), trainingWriteStatus);
          }
          final created = trainingRecordJson(
            'new-${trainingRecords.length + 1}',
            number: 'TR-HCM-2026-${(trainingRecords.length + 1).toString().padLeft(5, '0')}',
            title: body['title'] as String,
            orgUnitId: body['orgUnitId'].toString(),
            trainedOn: body['trainedOn'] as String,
            durationHours: (body['durationHours'] as num).toDouble(),
            trainerEmployeeId: body['trainerEmployeeId']?.toString(),
            objective: body['objective'] as String?,
          );
          trainingRecords = [created, ...trainingRecords];
          return http.Response(jsonEncode({'trainingRecord': created}), 201);
        }
        // /api/people/leave-requests (issue #265).
        if (path.startsWith('/api/people/leave-requests')) {
          if (request.method == 'GET') {
            leaveRequestReads.add(request.url.queryParameters);
            if (leaveRequestsStatus != 200) {
              return http.Response(
                jsonEncode({'message': 'Leave requests are unavailable.'}),
                leaveRequestsStatus,
              );
            }
            final rows =
                request.url.queryParameters['view'] == 'to-decide' ? leaveRequestsToDecide : leaveRequestsMine;
            return http.Response(jsonEncode({'leaveRequests': rows}), 200);
          }
          final body = request.body.isEmpty
              ? <String, dynamic>{}
              : jsonDecode(request.body) as Map<String, dynamic>;
          leaveRequestWrites.add((path, body));
          if (leaveRequestWriteStatus != 200) {
            return http.Response(
              jsonEncode({'message': leaveRequestWriteMessage}),
              leaveRequestWriteStatus,
            );
          }
          final segments = path.split('/');
          if (segments.length == 4) {
            final created = leaveRequestJson(
              'new-${leaveRequestsMine.length + 1}',
              note: body['note'] as String?,
              startsOn: body['startsOn'] as String,
              endsOn: body['endsOn'] as String,
              canCancel: true,
            );
            leaveRequestsMine = [created, ...leaveRequestsMine];
            return http.Response(jsonEncode({'leaveRequest': created}), 201);
          }
          final id = segments[4];
          final newStatus = switch (segments[5]) {
            'approve' => 'approved',
            'reject' => 'rejected',
            _ => 'cancelled',
          };
          Map<String, dynamic> settle(Map<String, dynamic> row) => row['id'] == id
              ? {...row, 'status': newStatus, 'decisionNote': body['note'], 'canDecide': false, 'canCancel': false}
              : row;
          leaveRequestsMine = [for (final r in leaveRequestsMine) settle(r)];
          leaveRequestsToDecide = [
            for (final r in leaveRequestsToDecide)
              if (r['id'] != id || newStatus == 'cancelled') settle(r),
          ];
          final all = [...leaveRequestsMine, ...leaveRequestsToDecide];
          return http.Response(
            jsonEncode({'leaveRequest': all.firstWhere((r) => r['id'] == id, orElse: () => leaveRequestJson(id, status: newStatus))}),
            200,
          );
        }
        if (path == '/api/people/attendance-to-confirm') {
          attendanceToConfirmRequests.add(request.url.queryParameters);
          if (attendanceToConfirmStatus != 200) {
            return http.Response(
              jsonEncode({'message': attendanceToConfirmMessage}),
              attendanceToConfirmStatus,
            );
          }
          return http.Response(jsonEncode({'entries': attendanceToConfirm}), 200);
        }
        if (request.method == 'POST' && path == '/api/people/sites') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          sitePosts.add(sent);
          if (createSiteStatus != 201) {
            return http.Response(jsonEncode({'message': createSiteMessage}), createSiteStatus);
          }
          final id = (_nextSiteId++).toString();
          final created = siteJson(id, sent['code'] as String, sent['name'] as String);
          sites = [...sites, created];
          return http.Response(jsonEncode({'site': created}), 201);
        }
        if (path == '/api/people/sites') {
          if (sitesGate != null) await sitesGate!.future;
          if (sitesStatus != 200) {
            return http.Response(jsonEncode({'message': 'Sites are unavailable.'}), sitesStatus);
          }
          return http.Response(jsonEncode({'sites': sites}), 200);
        }
        if (request.method == 'PATCH' && path.startsWith('/api/people/sites/')) {
          // '', 'api', 'people', 'sites', ':siteId'.
          final siteId = path.split('/')[4];
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          sitePatches.add((siteId, sent));
          if (patchSiteStatus != 200) {
            return http.Response(jsonEncode({'message': patchSiteMessage}), patchSiteStatus);
          }
          final index = sites.indexWhere((site) => site['id'] == siteId);
          final updated = {
            if (index != -1) ...sites[index],
            ...sent,
            'id': siteId,
          };
          if (index != -1) sites[index] = updated;
          return http.Response(jsonEncode({'site': updated}), 200);
        }
        if (path == '/api/people/timezones') {
          if (timezonesStatus != 200) {
            return http.Response(jsonEncode({'message': timezonesMessage}), timezonesStatus);
          }
          return http.Response(jsonEncode({'timezones': timezones}), 200);
        }
        if (request.method == 'GET' &&
            RegExp(r'^/api/people/sites/[^/]+/crews$').hasMatch(path)) {
          // '', 'api', 'people', 'sites', ':siteId', 'crews'.
          crewSearchRequests.add((path.split('/')[4], request.url.queryParameters['search']));
          return _utf8Json({'crews': crewSearchResults}, 200);
        }
        if (path.startsWith('/api/people/sites/') && path.endsWith('/org-units/search')) {
          // '', 'api', 'people', 'sites', ':siteId', 'org-units', 'search'.
          final siteId = path.split('/')[4];
          final search = request.url.queryParameters['search'];
          orgUnitSearchRequests.add((siteId, search));
          if (orgUnitSearchStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'Search is unavailable.'}),
              orgUnitSearchStatus,
            );
          }
          return http.Response(
            jsonEncode({'orgUnits': orgUnitSearchResults, 'truncated': orgUnitSearchTruncated}),
            200,
          );
        }
        if (request.method == 'POST' &&
            path.startsWith('/api/people/sites/') &&
            path.endsWith('/org-units/import')) {
          // '', 'api', 'people', 'sites', ':siteId', 'org-units', 'import'.
          final siteId = path.split('/')[4];
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          orgUnitImportPosts.add((siteId, sent));
          if (importOrgUnitsStatus == 422) {
            return http.Response(
              jsonEncode({'message': importOrgUnitsMessage, 'errors': importOrgUnitsErrors}),
              422,
            );
          }
          if (importOrgUnitsStatus != 201) {
            return http.Response(jsonEncode({'message': importOrgUnitsMessage}), importOrgUnitsStatus);
          }
          // A best-effort application, not a real topological insert: rows
          // are applied in payload order, each resolved against whatever this
          // Fake Wire already knows by `code` (an existing Org Unit, or an
          // earlier row in the same payload) — enough for a widget test to
          // prove a successful import actually shows up on a re-read, without
          // reimplementing org-unit-import.js's own validation here.
          final codeToId = <String, String>{
            for (final entry in orgUnits.entries)
              for (final node in entry.value) node['code'] as String: node['id'] as String,
          };
          final created = <Map<String, dynamic>>[];
          for (final row in (sent['orgUnits'] as List<dynamic>).cast<Map<String, dynamic>>()) {
            final parentCode = row['parentCode'] as String?;
            final parentId = parentCode == null ? null : codeToId[parentCode];
            final id = (_nextOrgUnitId++).toString();
            final node = orgUnitJson(
              id,
              row['name'] as String,
              parentId: parentId,
              unitType: row['unitType'] as String? ?? 'area',
            )..['code'] = row['code'];
            codeToId[row['code'] as String] = id;
            created.add(node);
            orgUnits = {
              ...orgUnits,
              parentId: [...(orgUnits[parentId] ?? []), node],
            };
          }
          return http.Response(jsonEncode({'orgUnits': created}), 201);
        }
        if (request.method == 'POST' &&
            path.startsWith('/api/people/sites/') &&
            path.endsWith('/org-units')) {
          final siteId = path.split('/')[4];
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          orgUnitPosts.add((siteId, sent));
          if (createOrgUnitStatus != 201) {
            return http.Response(jsonEncode({'message': createOrgUnitMessage}), createOrgUnitStatus);
          }
          final parentId = sent['parentId'] as String?;
          final id = (_nextOrgUnitId++).toString();
          final created = orgUnitJson(
            id,
            sent['name'] as String,
            parentId: parentId,
            unitType: sent['unitType'] as String,
          )..['code'] = sent['code'];
          orgUnits = {
            ...orgUnits,
            parentId: [...(orgUnits[parentId] ?? []), created],
          };
          return http.Response(jsonEncode({'orgUnit': created}), 201);
        }
        if (path.startsWith('/api/people/sites/') && path.endsWith('/org-units')) {
          final siteId = path.split('/')[4];
          final parentId = request.url.queryParameters['parentId'];
          orgUnitRequests.add((siteId, parentId));
          // The tree's own root read, held open on request — the device
          // [sitesGate] gives the Site list (issue #392).
          if (orgUnitTreeGate != null && parentId == null) {
            await orgUnitTreeGate!.future;
          }
          if (orgUnitsStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The tree is unavailable.'}),
              orgUnitsStatus,
            );
          }
          return http.Response(jsonEncode({'orgUnits': orgUnits[parentId] ?? []}), 200);
        }
        if (request.method == 'PATCH' && path.startsWith('/api/people/org-units/')) {
          final id = path.substring('/api/people/org-units/'.length);
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          orgUnitPatches.add((id, body));
          if (patchOrgUnitStatus != 200) {
            return http.Response(jsonEncode({'message': patchOrgUnitMessage}), patchOrgUnitStatus);
          }
          Map<String, dynamic>? updated;
          orgUnits = {
            for (final entry in orgUnits.entries)
              entry.key: [
                for (final node in entry.value)
                  if (node['id'] == id) (updated = {...node, ...body}) else node,
              ],
          };
          if (updated == null) {
            return http.Response(jsonEncode({'message': 'That Org Unit does not exist.'}), 404);
          }
          return http.Response(jsonEncode({'orgUnit': updated}), 200);
        }
        if (request.method == 'POST' &&
            path.startsWith('/api/people/accounts/') &&
            path.endsWith('/password')) {
          // '', 'api', 'people', 'accounts', ':id', 'password'.
          final id = path.split('/')[4];
          passwordResets.add((id, jsonDecode(request.body) as Map<String, dynamic>));
          if (resetPasswordStatus != 200) {
            return http.Response(
              jsonEncode({'message': resetPasswordMessage}),
              resetPasswordStatus,
            );
          }
          return http.Response(jsonEncode({'account': {'id': id}}), 200);
        }
        if (request.method == 'PUT' && path == '/api/people/me/password') {
          passwordChanges.add(jsonDecode(request.body) as Map<String, dynamic>);
          if (changePasswordStatus != 200) {
            return http.Response(
              jsonEncode({'message': changePasswordMessage}),
              changePasswordStatus,
            );
          }
          return http.Response(jsonEncode({'account': {'id': '1'}}), 200);
        }
        if (path == '/api/people/accounts') {
          if (accountsStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'The Accounts are unavailable.'}),
              accountsStatus,
            );
          }
          return http.Response(jsonEncode({'accounts': accounts}), 200);
        }
        if (request.method == 'PATCH' && path.startsWith('/api/people/accounts/')) {
          final id = path.split('/')[4];
          final isActive = (jsonDecode(request.body) as Map<String, dynamic>)['isActive'] == true;
          activations.add((id, isActive));
          if (patchGate != null) await patchGate!.future;
          if (patchStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'That Account could not be changed.'}),
              patchStatus,
            );
          }
          accounts = [
            for (final a in accounts)
              if (a['id'] == id) {...a, 'isActive': isActive} else a,
          ];
          return http.Response(jsonEncode({'account': {'id': id}}), 200);
        }
        if (request.method == 'PUT' &&
            path.startsWith('/api/people/accounts/') &&
            path.endsWith('/employee')) {
          // '', 'api', 'people', 'accounts', ':id', 'employee'.
          final id = path.split('/')[4];
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final employeeId = body['employeeId'] as String?;
          employeeLinkPuts.add((id, employeeId));
          if (putEmployeeLinkStatus != 200) {
            return http.Response(jsonEncode({'message': putEmployeeLinkMessage}), putEmployeeLinkStatus);
          }
          accounts = [
            for (final a in accounts)
              if (a['id'] == id) {...a, 'employeeId': employeeId} else a,
          ];
          return http.Response(jsonEncode({'account': {'id': id, 'employeeId': employeeId}}), 200);
        }
        if (path == '/api/people/accounts/pending') {
          if (queueStatus != 200) {
            return http.Response(jsonEncode({'message': 'The queue is unavailable.'}), queueStatus);
          }
          return http.Response(jsonEncode({'accounts': queue}), 200);
        }
        if (path.endsWith('/approval')) {
          approvals.add(jsonDecode(request.body) as Map<String, dynamic>);
          if (approvalGate != null) await approvalGate!.future;
          if (approveStatus != 200) {
            return http.Response(
              jsonEncode({'message': approveMessage, if (approveCode != null) 'code': approveCode}),
              approveStatus,
            );
          }
          final id = path.split('/')[4];
          queue = [for (final a in queue) if (a['id'] != id) a];
          final sent = approvals.last;
          // `employeeId` is optional (issue #116, ADR-0022): omitted leaves
          // whatever link the Account already holds untouched, the same
          // "only touch a key that was actually sent" contract
          // `approveAccount`'s own `parseOptionalEmployeeId` keeps server-side
          // — so this only ever writes the field when the request actually
          // carried the key, never defaulting a bare absence to null.
          accounts = [
            for (final a in accounts)
              if (a['id'] == id)
                {
                  ...a,
                  'role': sent['role'],
                  'isActive': true,
                  'approvalStatus': 'approved',
                  if (sent.containsKey('employeeId')) 'employeeId': sent['employeeId'],
                  'grants': [
                    for (final g in (sent['grants'] as List<dynamic>))
                      grantJson(
                        (g as Map<String, dynamic>)['orgUnitId'] as String,
                        canWrite: g['canWrite'] == true,
                        // Quality authority (issue #204, ADR-0035) — carried
                        // through exactly as sent, so a test that ticks the
                        // picker's box sees it come back on the row rather
                        // than only on the request.
                        qualityAuthority: g['qualityAuthority'] == true,
                        // Safety authority (issue #225, ADR-0035 applied a
                        // second time) — the same round trip as
                        // qualityAuthority above.
                        safetyAuthority: g['safetyAuthority'] == true,
                      ),
                  ],
                }
              else
                a,
          ];
          return http.Response(jsonEncode({'account': {'id': id}}), 200);
        }
        if (path.endsWith('/rejection')) {
          if (rejectStatus != 200) {
            return http.Response(
              jsonEncode({'message': 'This Account is no longer pending.'}),
              rejectStatus,
            );
          }
          final id = path.split('/')[4];
          queue = [for (final a in queue) if (a['id'] != id) a];
          return http.Response(jsonEncode({'account': {'id': id}}), 200);
        }
        if (request.method == 'POST' && path == '/api/maintenance/parts') {
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          partPosts.add(sent);
          if (createPartStatus != 201) {
            return http.Response(jsonEncode({'message': createPartMessage}), createPartStatus);
          }
          final created = partJson(
            '900',
            sent['partNo'] as String,
            sent['description'] as String,
            uomCode: sent['uomCode'] as String,
          );
          parts = [...parts, created];
          return http.Response(jsonEncode({'part': created}), 201);
        }
        if (path == '/api/maintenance/parts') {
          if (partsStatus != 200) {
            return http.Response(jsonEncode({'message': 'The parts catalogue is unavailable.'}), partsStatus);
          }
          final includeInactive = request.url.queryParameters['includeInactive'] == 'true';
          final sent = includeInactive ? parts : [for (final p in parts) if (p['isActive'] != false) p];
          return http.Response(jsonEncode({'parts': sent}), 200);
        }
        if (path.startsWith('/api/maintenance/sites/') && path.endsWith('/stores')) {
          final siteId = path.split('/')[4];
          storeSites.add(siteId);
          if (storesStatus != 200) {
            return http.Response(jsonEncode({'message': 'The stores are unavailable.'}), storesStatus);
          }
          final includeInactive = request.url.queryParameters['includeInactive'] == 'true';
          final siteStores = stores[siteId] ?? [];
          final sent = includeInactive
              ? siteStores
              : [for (final s in siteStores) if (s['isActive'] != false) s];
          return http.Response(jsonEncode({'stores': sent}), 200);
        }
        if (request.method == 'POST' &&
            path.startsWith('/api/maintenance/stores/') &&
            path.endsWith('/receipts')) {
          final storeId = path.split('/')[4];
          final sent = jsonDecode(request.body) as Map<String, dynamic>;
          receiptPosts.add((storeId, sent));
          if (createReceiptStatus != 201) {
            return http.Response(jsonEncode({'message': createReceiptMessage}), createReceiptStatus);
          }
          final partId = sent['partId'].toString();
          final quantity = sent['quantity'] as num;
          final existing = [...(stock[storeId] ?? const <Map<String, dynamic>>[])];
          final index = existing.indexWhere((row) => row['partId'].toString() == partId);
          final prior = index >= 0 ? existing[index]['quantity'] as num : 0;
          final onHand = prior + quantity;
          final part = parts.firstWhere(
            (p) => p['id'].toString() == partId,
            orElse: () => const <String, dynamic>{},
          );
          final row = stockLevelJson(
            partId,
            part['partNo'] as String? ?? 'PART',
            part['description'] as String? ?? '',
            onHand,
            uomCode: part['uomCode'] as String? ?? 'EA',
          );
          if (index >= 0) {
            existing[index] = row;
          } else {
            existing.add(row);
          }
          stock = {...stock, storeId: existing};
          return http.Response(
            jsonEncode({
              'movement': {
                'id': '900',
                'partId': partId,
                'partNo': row['partNo'],
                'description': row['description'],
                'uomCode': row['uomCode'],
                'storeId': storeId,
                'quantity': quantity,
                'movementType': 'receipt',
                'reason': sent['reason'] ?? 'received',
                'occurredAt': DateTime.now().toUtc().toIso8601String(),
              },
              'onHand': onHand,
            }),
            201,
          );
        }
        if (path.startsWith('/api/maintenance/stores/') && path.endsWith('/stock')) {
          final storeId = path.split('/')[4];
          stockReads.add(storeId);
          if (storeStockStatus != 200) {
            return http.Response(jsonEncode({'message': 'That store could not be read.'}), storeStockStatus);
          }
          final store = storeRows[storeId];
          if (store == null) {
            return http.Response(jsonEncode({'message': 'Store not found'}), 404);
          }
          return http.Response(jsonEncode({'store': store, 'stock': stock[storeId] ?? []}), 200);
        }
        if (request.method == 'GET' &&
            path.startsWith('/api/maintenance/stores/') &&
            path.split('/').length == 5) {
          final storeId = path.split('/')[4];
          final store = storeRows[storeId];
          if (store == null) {
            return http.Response(jsonEncode({'message': 'Store not found'}), 404);
          }
          return http.Response(jsonEncode({'store': store}), 200);
        }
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
          final row = nonconformanceById(nonconformanceId);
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
          _replaceNonconformance(nonconformanceId, {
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
          final row = safetyIncidentById(safetyIncidentId);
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
          _replaceSafetyIncident(safetyIncidentId, {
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
          final row = safetyObservationById(safetyObservationId);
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
          final row = nonconformanceById(nonconformanceId);
          if (row != null) {
            _replaceNonconformance(nonconformanceId, {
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
          final row = nonconformanceById(nonconformanceId);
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
          _replaceNonconformance(nonconformanceId, {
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
          capa['effectivenessVerifiedBy'] = {'accountId': selfId, 'name': 'A B'};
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
        final kpi = _kpi(request);
        if (kpi != null) return kpi;
        final production = _production(request);
        if (production != null) return production;
        return http.Response('{}', 404);
      });
}

/// One Shift handover as `GET /api/production/handovers/:id` sends it
/// (issue #339) — the client-side counterpart of the backend's own
/// `getHandoverDetail`. A draft by default: no snapshot numbers, no lines.
Map<String, dynamic> shiftHandoverJson(
  String id, {
  required String orgUnitId,
  required String shiftInstanceId,
  String status = 'draft',
  String sectionName = 'Self-Closing',
  String productionDate = '2026-05-05',
  bool? late,
  String? authorDisplayName,
  bool changePointsNone = false,
  Map<String, dynamic> snapshot = const {},
  List<Map<String, dynamic>> snapshotGaps = const [],
  List<Map<String, dynamic>> machineLines = const [],
  List<Map<String, dynamic>> abnormalAssets = const [],
  Map<String, List<Map<String, dynamic>>> changePoints = const {},
  List<Map<String, dynamic>> actions = const [],
  List<Map<String, dynamic>> openActions = const [],
}) =>
    {
      'id': id,
      'handoverNo': 'HO-$id',
      'orgUnitId': orgUnitId,
      'shiftInstanceId': shiftInstanceId,
      'productionDate': productionDate,
      'status': status,
      'version': 1,
      'late': late,
      'authorDisplayName': authorDisplayName,
      'submittedAt': status == 'draft' ? null : '2026-05-06T07:05:00Z',
      'acknowledgedAt': status == 'acknowledged' ? '2026-05-06T08:35:00Z' : null,
      'acknowledgementNote': null,
      'jointWalkDone': false,
      'criticalItems': null,
      'deviationReason': null,
      'changePointsNone': changePointsNone,
      'snapshot': {
        for (final field in const [
          'oee', 'availability', 'performance', 'quality', 'plannedProductionMinutes', 'runMinutes',
          'unplannedDowntimeMinutes', 'goodQuantity', 'rejectQuantity', 'reworkQuantity',
          'openStopCount', 'openQualityIssueCount', 'safetyEventCount',
        ])
          field: snapshot[field],
      },
      'snapshotGaps': [...snapshotGaps],
      'section': {'id': orgUnitId, 'code': 'SC', 'name': sectionName},
      'shiftInstance': {
        'id': shiftInstanceId,
        'productionDate': productionDate,
        'startsAt': '2026-05-05T23:00:00Z',
        'endsAt': '2026-05-06T07:00:00Z',
        'status': 'closed',
      },
      'machineLines': [...machineLines],
      'abnormalAssets': [...abnormalAssets],
      'changePoints': {
        for (final dimension in const ['man', 'machine', 'material', 'method'])
          dimension: [...?changePoints[dimension]],
      },
      'actions': [...actions],
      'openActions': [...openActions],
    };

/// One Change point as a handover's `changePoints` group carries it.
Map<String, dynamic> changePointJson(
  String id, {
  required String dimension,
  required String description,
  required String watchNote,
}) =>
    {
      'id': id,
      'dimension': dimension,
      'description': description,
      'watchNote': watchNote,
      'employeeId': null,
      'employeeName': null,
      'watchResult': null,
      'watchResultNote': null,
      'watchAnsweredByAccountId': null,
      'watchAnsweredAt': null,
    };

/// One of a Section's open Actions, as a draft's `openActions` carries it.
Map<String, dynamic> handoverOpenActionJson(String id, String actionNo, String title) => {
      'id': id,
      'actionNo': actionNo,
      'title': title,
      'status': 'open',
      'type': 'measure',
      'ownerEmployeeId': null,
      'ownerName': null,
      'dueDate': null,
      'pdcaPhase': null,
      'lastCheckOutcome': null,
    };

/// One Asset a shift instance's own Downtime events flag, as
/// `getHandoverDetail`'s `abnormalAssets` sends it (ADR-0065).
Map<String, dynamic> abnormalAssetJson(String id, String code, String name, {String? downtimeEventId}) =>
    {'id': id, 'code': code, 'name': name, 'downtimeEventId': downtimeEventId};

/// One active Asset of a Section, as `GET .../sections/:id/assets` sends it.
Map<String, dynamic> sectionAssetJson(String id, String code, String name) =>
    {'id': id, 'code': code, 'name': name, 'orgUnitId': '30', 'orgUnitName': 'Cutting'};

/// One shift instance of a Section's day, as `getSectionDay` sends it.
Map<String, dynamic> sectionShiftJson(
  String shiftInstanceId, {
  String startsAt = '2026-05-05T23:00:00Z',
  String endsAt = '2026-05-06T07:00:00Z',
  Map<String, dynamic>? handover,
  bool? late,
  num? acknowledgementLatencyMinutes,
  List<String> exceptions = const [],
}) =>
    {
      'shiftInstanceId': shiftInstanceId,
      'startsAt': startsAt,
      'endsAt': endsAt,
      'status': 'closed',
      'handover': handover,
      'late': late,
      'acknowledgementLatencyMinutes': acknowledgementLatencyMinutes,
      'exceptions': [...exceptions],
    };

/// A Section's production day, as `GET .../sections/:id/handovers` sends it.
Map<String, dynamic> sectionDayJson(
  String orgUnitId, {
  String name = 'Self-Closing',
  String productionDate = '2026-05-05',
  required List<Map<String, dynamic>> shifts,
}) =>
    {
      'section': {'id': orgUnitId, 'code': 'SC', 'name': name},
      'productionDate': productionDate,
      'shifts': shifts,
    };

/// One shift's output declaration, as `GET .../shift-instances/:id/outputs`
/// sends it — the whole record, with the summary the server summed.
Map<String, dynamic> outputDeclarationJson({
  String orgUnitId = '30',
  String shiftInstanceId = '500',
  String productionDate = '2026-05-05',
  List<Map<String, dynamic>> cartons = const <Map<String, dynamic>>[],
}) {
  var expected = 0;
  var scanned = 0;
  var complete = 0;
  num declared = 0;
  for (final carton in cartons) {
    expected += carton['expectedBags'] as int;
    scanned += carton['scannedBags'] as int;
    declared += carton['declaredQuantity'] as num;
    if (carton['status'] == 'complete') complete += 1;
  }
  return {
    'shift': {
      'orgUnitId': orgUnitId,
      'shiftInstanceId': shiftInstanceId,
      'productionDate': productionDate,
      'startsAt': '2026-05-05T06:00:00Z',
      'endsAt': '2026-05-05T14:00:00Z',
      'status': 'active',
    },
    'cartons': cartons,
    'summary': {
      'cartons': cartons.length,
      'completeCartons': complete,
      'expectedBags': expected,
      'scannedBags': scanned,
      'declaredQuantity': declared,
    },
  };
}

/// One shift instance as the per-person reads name it.
Map<String, dynamic> outputShiftJson(
  String shiftInstanceId, {
  String orgUnitId = '30',
  String productionDate = '2026-05-05',
  String shiftName = 'Ca 1',
  String startsAt = '2026-05-05T06:00:00Z',
  String endsAt = '2026-05-05T14:00:00Z',
  String status = 'active',
}) =>
    {
      'orgUnitId': orgUnitId,
      'shiftInstanceId': shiftInstanceId,
      'siteId': '1',
      'productionDate': productionDate,
      'startsAt': startsAt,
      'endsAt': endsAt,
      'status': status,
      'shiftName': shiftName,
    };

/// One tile of the carton QC matrix, as `listMatrix` sends it (issue #673).
/// An open carton with nothing confirmed by default.
Map<String, dynamic> cartonQcTileJson(
  String id, {
  String productCode = 'PLAS8NN005TU120',
  String batch = '095L-32824',
  int scannedBags = 4,
  int expectedBags = 18,
  String status = 'open',
  String? qc,
  bool hasMeasurement = false,
  String shiftId = '1',
  String shiftName = 'Ca sáng',
  String shiftStart = '06:00',
  String productionDate = '2026-06-08',
  String sectionId = '30',
  String sectionName = 'Self-Closing',
}) =>
    {
      'id': id,
      'productCode': productCode,
      'batch': batch,
      'scannedBags': scannedBags,
      'expectedBags': expectedBags,
      'status': status,
      'openedAt': '2026-06-08T01:15:00.000Z',
      'productionDate': productionDate,
      'shiftInstanceId': '500',
      'shift': {'id': shiftId, 'name': shiftName, 'startTime': shiftStart},
      'sectionId': sectionId,
      'sectionName': sectionName,
      'qc': qc,
      'hasMeasurement': hasMeasurement,
    };

/// The carton QC matrix, as `GET /carton-qc/cartons` sends it: [carryOver] tiles
/// then [shifts] groups (each `{shift: {id, name, startTime}, cartons: [tile]}`).
Map<String, dynamic> cartonQcMatrixJson({
  String date = '2026-06-08',
  List<Map<String, dynamic>> carryOver = const [],
  List<Map<String, dynamic>> shifts = const [],
}) =>
    {'date': date, 'carryOver': carryOver, 'shifts': shifts};

/// One shift group of the matrix.
Map<String, dynamic> cartonQcShiftGroupJson(
  List<Map<String, dynamic>> cartons, {
  String id = '1',
  String name = 'Ca sáng',
  String startTime = '06:00',
}) =>
    {
      'shift': {'id': id, 'name': name, 'startTime': startTime},
      'cartons': cartons,
    };

/// One QC check, as `toCheck` sends it.
Map<String, dynamic> cartonQcCheckJson(
  String id, {
  String cartonId = '1',
  String result = 'pass',
  String? note,
  String status = 'live',
  String? cancelReason,
}) =>
    {
      'id': id,
      'cartonId': cartonId,
      'result': result,
      'note': note,
      'checkedAt': '2026-06-08T03:00:00.000Z',
      'checkedByAccountId': '9',
      'checkedByName': 'Quynh Inspector',
      'status': status,
      'cancelledAt': status == 'cancelled' ? '2026-06-08T04:00:00.000Z' : null,
      'cancelledByAccountId': status == 'cancelled' ? '9' : null,
      'cancelledByName': status == 'cancelled' ? 'Quynh Inspector' : null,
      'cancelReason': cancelReason,
    };

/// One bag measurement, as `toMeasurement` sends it: 2 overlap and 8 length
/// readings with each group's stats.
Map<String, dynamic> cartonQcMeasurementJson(
  String id, {
  String bagId = '10',
  String cartonId = '2',
  String result = 'pass',
  String? note,
  String status = 'live',
  String? cancelReason,
  String measuredAt = '2026-06-08T03:00:00.000Z',
  List<num> overlapMm = const [20.5, 21.5],
  List<num> lengthMm = const [100, 101, 102, 103, 104, 105, 106, 107],
}) =>
    {
      'id': id,
      'bagId': bagId,
      'cartonId': cartonId,
      'overlapMm': overlapMm,
      'lengthMm': lengthMm,
      'overlapStats': {'min': 20.5, 'max': 21.5, 'avg': 21},
      'lengthStats': {'min': 100, 'max': 107, 'avg': 103.5},
      'result': result,
      'note': note,
      'measuredAt': measuredAt,
      'measuredByAccountId': '9',
      'measuredByName': 'Quynh Inspector',
      'status': status,
      'cancelledAt': status == 'cancelled' ? '2026-06-08T04:00:00.000Z' : null,
      'cancelledByAccountId': status == 'cancelled' ? '9' : null,
      'cancelledByName': status == 'cancelled' ? 'Quynh Inspector' : null,
      'cancelReason': cancelReason,
    };

/// One row of the measurement list, as `GET /carton-qc/measurements` sends it:
/// a measurement with its carton, bag, product and batch.
Map<String, dynamic> cartonQcMeasurementRowJson(
  String id, {
  String cartonSerial = 'C-0001',
  String bagSerial = 'B-0001',
  String productCode = 'PE-01',
  String batch = 'L240601',
  String result = 'pass',
  String status = 'live',
  String? cancelReason,
}) =>
    {
      ...cartonQcMeasurementJson(id, result: result, status: status, cancelReason: cancelReason),
      'cartonSerial': cartonSerial,
      'bagSerial': bagSerial,
      'productCode': productCode,
      'batch': batch,
    };

/// One bag of a carton's detail, as `getCartonDetail` sends it. [cancelledAt]
/// is not sent by the server today (it lists live bags only); it is here to
/// prove the Screen would draw one as cancelled.
Map<String, dynamic> cartonQcBagJson(
  String id, {
  String serial = 'BAG-0001',
  num quantity = 100,
  String? scannedByName = 'Ann Operator',
  String? employeeName,
  String? cancelledAt,
}) =>
    {
      'id': id,
      'serial': serial,
      'quantity': quantity,
      'uom': 'PC',
      'scannedAt': '2026-06-08T02:00:00.000Z',
      'scannedByAccountId': '7',
      'scannedByName': scannedByName,
      'employeeId': employeeName == null ? null : '70',
      'employeeName': employeeName,
      'cancelledAt': ?cancelledAt,
    };

/// A carton's detail, as `getCartonDetail` (and the lookup) sends it.
Map<String, dynamic> cartonQcDetailJson(
  String id, {
  String productCode = 'PLAS8NN005TU120',
  String batch = '095L-32824',
  int scannedBags = 4,
  int expectedBags = 18,
  String status = 'open',
  List<Map<String, dynamic>> bags = const [],
  List<Map<String, dynamic>> checks = const [],
  List<Map<String, dynamic>> measurements = const [],
  String? scannedBag,
}) =>
    {
      'carton': {
        'id': id,
        'orgUnitId': '30',
        'shiftInstanceId': '500',
        'productCode': productCode,
        'batch': batch,
        'declaredQuantity': 1800,
        'uom': 'PC',
        'expectedBags': expectedBags,
        'scannedBags': scannedBags,
        'status': status,
        'openedAt': '2026-06-08T01:15:00.000Z',
        'completedAt': null,
        'openedByAccountId': '7',
        'openedByName': 'Ann Operator',
      },
      'bags': bags,
      // Growable: the fake's record and cancel writes edit it in place.
      'checks': [...checks],
      // Growable: the fake's measurement cancel edits it in place.
      'measurements': [...measurements],
      'scannedBag': ?scannedBag,
    };

/// `GET /api/production/outputs/mine`, as `output-routes.js` sends it: the
/// person's cartons and totals, the shift running now (null when none is) and
/// the day's shifts.
Map<String, dynamic> outputsMineJson({
  String date = '2026-05-05',
  String orgUnitId = '30',
  String employeeId = '7',
  String employeeName = 'Nguyễn Văn An',
  Map<String, dynamic>? shift,
  List<Map<String, dynamic>>? shifts,
  List<Map<String, dynamic>> cartons = const <Map<String, dynamic>>[],
  Map<String, num>? totals,
  bool canCancelCartons = true,
}) =>
    {
      'date': date,
      'section': {'id': orgUnitId, 'code': 'SC', 'name': 'Self-Closing'},
      'employee': {'id': employeeId, 'displayName': employeeName},
      'shift': shift,
      'shifts': shifts ?? [?shift],
      'cartons': cartons,
      'totals': totals ?? {'cartons': cartons.length, 'bags': 0, 'pcs': 0},
      // The server's answer to "may this Account cancel a carton here" (#651).
      'canCancelCartons': canCancelCartons,
    };

/// `GET /api/production/outputs/summary`, as `output-routes.js` sends it.
Map<String, dynamic> outputsSummaryJson({
  String date = '2026-05-05',
  String orgUnitId = '30',
  List<Map<String, dynamic>> rows = const <Map<String, dynamic>>[],
  Map<String, num>? unattributed = const {'cartons': 0, 'bags': 0, 'pcs': 0},
  Map<String, dynamic>? scope,
}) =>
    {
      'date': date,
      'section': {'id': orgUnitId, 'code': 'SC', 'name': 'Self-Closing'},
      'shift': null,
      'rows': rows,
      'unattributed': unattributed,
      'scope': ?scope,
    };

/// One Employee's row of the per-person summary.
Map<String, dynamic> outputsSummaryRowJson(
  String employeeId,
  String employeeName, {
  int cartons = 0,
  int bags = 0,
  num pcs = 0,
}) =>
    {'employeeId': employeeId, 'employeeName': employeeName, 'cartons': cartons, 'bags': bags, 'pcs': pcs};

/// One carton of an output declaration, as `outputs.js`'s `toCarton` sends it.
Map<String, dynamic> outputCartonJson(
  String id, {
  String productCode = 'PLAS8NN005TU120',
  String batch = '095L-32824',
  num declaredQuantity = 1800,
  String uom = 'PC',
  num bagSize = 100,
  String bagType = 'standard',
  int expectedBags = 18,
  int scannedBags = 0,
  String status = 'open',
  String labelId = '15987259',
  String? warehouseCode,
  String? openedByDisplayName,
  String openedAt = '2026-05-05T01:12:00.000Z',
  String? completedAt,
  String? cancelledAt,
  String? cancelledByDisplayName,
  String? cancelReason,
  List<Map<String, dynamic>> bags = const <Map<String, dynamic>>[],
}) =>
    {
      'id': id,
      'productCode': productCode,
      'batch': batch,
      'declaredQuantity': declaredQuantity,
      'uom': uom,
      'bagSize': bagSize,
      'bagType': bagType,
      'expectedBags': expectedBags,
      'scannedBags': scannedBags,
      'status': status,
      'labelId': labelId,
      'warehouseCode': warehouseCode,
      'openedAt': openedAt,
      'completedAt': completedAt,
      'openedByDisplayName': openedByDisplayName,
      'cancelledAt': cancelledAt,
      'cancelledByDisplayName': cancelledByDisplayName,
      'cancelReason': cancelReason,
      'bags': bags,
    };

/// One bag of an output declaration, as `outputs.js`'s `toBag` sends it.
Map<String, dynamic> outputBagJson(
  String id, {
  String cartonId = 'c1',
  num quantity = 100,
  String uom = 'PC',
  String labelId = '15987001',
  String scannedAt = '2026-05-05T01:20:00.000Z',
}) =>
    {
      'id': id,
      'cartonId': cartonId,
      'productCode': 'PLAS8NN005TU120',
      'batch': '095L-32824',
      'quantity': quantity,
      'uom': uom,
      'labelId': labelId,
      'scannedAt': scannedAt,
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

/// A [SignatureFilePicker] that answers with whatever the test says the person
/// chose (null: they chose nothing), and counts how often it was asked.
class FakeSignatureFilePicker implements SignatureFilePicker {
  FakeSignatureFilePicker({this.chosen});

  Uint8List? chosen;
  int asked = 0;

  @override
  Future<Uint8List?> pickSignatureImage() async {
    asked += 1;
    return chosen;
  }
}

/// A [QualityPhotoPicker] that answers with whatever the test says the person
/// chose (null: they chose nothing, a thrown exception: the file was not a
/// picture), and counts how often it was asked (issue #419).
class FakeQualityPhotoPicker implements QualityPhotoPicker {
  FakeQualityPhotoPicker({this.chosen, this.refusal});

  PickedPhoto? chosen;

  /// Thrown instead of answering, when a test is about a refused file.
  QualityPhotoException? refusal;

  int asked = 0;

  @override
  Future<PickedPhoto?> pickPhoto() async {
    asked += 1;
    if (refusal != null) throw refusal!;
    return chosen;
  }
}

/// A [DocumentChrome] that records what the app told the browser's document to
/// say (issue #399), in order — the tab's title per navigation, and the colour
/// each palette handed over. There is no document on the Dart VM a widget test
/// runs on, so this stands in for the browser's own.
class RecordingDocumentChrome implements DocumentChrome {
  /// Every title written, oldest first. `.last` is what the tab says now.
  final List<String> titles = <String>[];

  /// Every theme colour written, oldest first.
  final List<Color> themeColors = <Color>[];

  String get title => titles.isEmpty ? '' : titles.last;
  Color? get themeColor => themeColors.isEmpty ? null : themeColors.last;

  @override
  void setTitle(String title) => titles.add(title);

  @override
  void setThemeColor(Color color) => themeColors.add(color);
}

/// A picture the fake picker can hand back: the harness's real 1×1 PNG, so a
/// thumbnail built from it actually decodes.
PickedPhoto fakePickedPhoto({String contentType = 'image/png', Uint8List? bytes}) =>
    PickedPhoto(
      bytes: bytes ?? onePixelPng,
      contentType: contentType,
      width: 1,
      height: 1,
    );

class FakeAuthGateway implements AuthGateway {
  FakeAuthGateway({String? accessToken}) : _token = accessToken;

  String? _token;
  final StreamController<String?> _controller = StreamController<String?>.broadcast();

  @override
  String? get currentAccessToken => _token;

  /// Honours [AuthGateway]'s contract: the current token first, then every
  /// change after it.
  @override
  Stream<String?> get accessTokenChanges async* {
    yield _token;
    yield* _controller.stream;
  }

  void emitToken(String? token) {
    _token = token;
    _controller.add(token);
  }

  @override
  Future<void> signInWithPassword({required String email, required String password}) async =>
      emitToken('token-for-$email');

  @override
  Future<void> signUp({required String email, required String password}) async =>
      emitToken('token-for-$email');

  @override
  Future<void> signInWithGoogle() async => emitToken('token-for-google');

  @override
  Future<void> signOut() async => emitToken(null);
}

/// A floor device provisioned with [deviceCredential] (issue #77). Pass
/// `null` to prove the not-registered state a build without a credential
/// shows.
class FakeFloorDeviceGateway implements FloorDeviceGateway {
  FakeFloorDeviceGateway([this.deviceCredential = 'device-credential']);

  @override
  final String? deviceCredential;
}

/// The API's own sign-in endpoints (issue #269), faked at the wire, layered
/// over a [FakeWire] that answers everything else. Records what the app sent:
/// every request as `METHOD path` in [requests], the `authorization` header
/// each non-auth request carried in [bearers], and the logout's in
/// [logoutBearers].
class FakeAuthApi {
  FakeAuthApi({
    this.mode = 'local',
    this.loginStatus = 200,
    this.loginMessage = 'Email or password is not recognised.',
    this.token = 'opaque-token',
    this.logoutStatus = 204,
    FakeWire? wire,
  }) : wire = wire ?? FakeWire();

  final FakeWire wire;
  String mode;
  int loginStatus;
  String loginMessage;
  String token;
  int logoutStatus;

  final List<String> requests = [];
  final List<String?> bearers = [];
  final List<String?> logoutBearers = [];

  http.Client get client {
    final inner = wire.client;
    return MockClient((request) async {
      final path = request.url.path;
      requests.add('${request.method} $path');
      if (path == '/api/auth/mode') {
        return http.Response(jsonEncode({'password': mode}), 200);
      }
      if (path == '/api/auth/login') {
        if (loginStatus != 200) {
          return http.Response(jsonEncode({'message': loginMessage}), loginStatus);
        }
        return http.Response(
          jsonEncode({
            'token': token,
            'expiresAt': DateTime.now().add(const Duration(hours: 8)).toUtc().toIso8601String(),
            'account': {'email': (jsonDecode(request.body) as Map)['email']},
          }),
          200,
        );
      }
      if (path == '/api/auth/logout') {
        logoutBearers.add(request.headers['authorization']);
        return http.Response('', logoutStatus);
      }
      bearers.add(request.headers['authorization']);
      // MockClient hands over an already-finalized request, so the pass-through
      // sends a fresh copy of it.
      final forwarded = http.Request(request.method, request.url)
        ..headers.addAll(request.headers)
        ..bodyBytes = request.bodyBytes;
      return http.Response.fromStream(await inner.send(forwarded));
    });
  }
}

http.Client meClient(Map<String, dynamic> Function() body, {int status = 200}) {
  return MockClient((request) async => http.Response(jsonEncode(body()), status));
}

/// [settle] is false for a test that needs to observe a Screen mid-load — a
/// gated response never settles, so `pumpAndSettle` would time out. The caller
/// then drives frames itself with `tester.pump()`.
Future<void> pumpApp(
  WidgetTester tester, {
  required AuthGateway gateway,
  required http.Client client,
  FloorDeviceGateway? floorDeviceGateway,
  SignatureFilePicker? signatureFilePicker,
  QualityPhotoPicker? qualityPhotoPicker,
  DocumentChrome? documentChrome,
  String? initialLocation,
  bool settle = true,
}) async {
  await tester.pumpWidget(
    PlatformApp(
      authGateway: gateway,
      peopleApi: PeopleApi(client: client),
      // One faked wire behind both Modules' API clients, so a test scripts the
      // whole app's network in one place.
      maintenanceApi: MaintenanceApi(client: client),
      // The Actions Module's own client over the same faked wire.
      actionsApi: ActionsApi(client: client),
      // The Quality Module's own client over the same faked wire (issue #203).
      qualityApi: QualityApi(client: client),
      // The Safety Module's own client over the same faked wire (issue #226).
      safetyApi: SafetyApi(client: client),
      // The Production Module's own client over the same faked wire (issue #339).
      productionApi: ProductionApi(client: client),
      // The KPI Module's own client over the same faked wire (ADR-0055).
      kpiApi: KpiApi(client: client),
      // The floor surface's device credential, faked at the same seam.
      floorDeviceGateway: floorDeviceGateway ?? FakeFloorDeviceGateway(),
      // The file input a browser would show, faked: a test says what was chosen.
      signatureFilePicker: signatureFilePicker ?? FakeSignatureFilePicker(),
      // Issue #419's own file input, faked at the same seam.
      qualityPhotoPicker: qualityPhotoPicker ?? FakeQualityPhotoPicker(),
      // The document around the app: a recorder, so a test can read what the
      // tab was told after each navigation (issue #399).
      documentChrome: documentChrome ?? RecordingDocumentChrome(),
      initialLocation: initialLocation,
    ),
  );
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    // Enough frames for /me and the router to resolve, but not so many that a
    // deliberately-hanging request is waited on.
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
  }
}

/// Taps something that may be scrolled out of view — the Screens under test
/// are taller than the 800x600 test surface, so a bare `tap` silently misses
/// a widget that is present but off screen.
Future<void> tapIn(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

/// The address the router is currently sitting on (issue #104) — resolved
/// off whichever pumped Screen's own element is given, the same shape the
/// advisor's own prototype for this ticket verified: a dialog opened by
/// address must move the location forward, and dismissing it must move the
/// location back to the Screen underneath, and a test proves both by
/// reading this rather than by inspecting a Bloc's own state.
String locationOf(WidgetTester tester, Finder screenFinder) =>
    GoRouter.of(tester.element(screenFinder)).routerDelegate.currentConfiguration.uri.toString();

/// Types [term] into an `AppSearchField` (ADR-0023) and waits out the field's
/// own ~300ms debounce (plus a frame for the fetch's future to land), leaving
/// whatever the field now shows — suggestions, the no-match state, or nothing
/// at all below its two-character minimum — on screen for the caller to assert
/// on. No request is issued by any caller whose `fetchSuggestions` filters a
/// list it already holds, which is the point of the test that uses this.
Future<void> typeInSearchField(WidgetTester tester, Key fieldKey, String term) async {
  await tester.enterText(find.byKey(fieldKey), term);
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

/// Picks one record out of an `AppSearchField` the way a person does: type a
/// term, wait out the debounce, then tap the suggestion row the field offers.
///
/// A test that wants to assert what the field *displays* after the pick reads
/// the `TextField`'s own controller — the field writes the chosen record's
/// display string there and renders it as nothing else.
Future<void> pickSuggestion(
  WidgetTester tester, {
  required Key fieldKey,
  required String term,
  required Key suggestionKey,
}) async {
  await typeInSearchField(tester, fieldKey, term);
  await tapIn(tester, find.byKey(suggestionKey));
}

/// What an `AppSearchField` at [fieldKey] is currently displaying, read off
/// the `TextField`'s own controller.
String searchFieldText(WidgetTester tester, Key fieldKey) =>
    tester.widget<TextField>(find.byKey(fieldKey)).controller!.text;

/// Picks [date] through the real `showDatePicker` dialog an `AppDateField`
/// opens (issue #126) — taps [fieldKey] to open it, then switches the
/// picker into its own keyboard-entry mode (the picker's `InputDatePicker
/// FormField`, a widget entirely separate from the read-only `AppDateField`
/// beneath it) rather than walking the calendar month by month, so a test
/// can land on an arbitrary date deterministically. `MM/DD/YYYY` is the
/// picker's own default (US) format — `MaterialLocalizations.
/// formatCompactDate`, unrelated to the `YYYY-MM-DD` `AppDateField` itself
/// displays and sends.
Future<void> pickDate(WidgetTester tester, Key fieldKey, DateTime date) async {
  await tapIn(tester, find.byKey(fieldKey));
  await tester.tap(find.byTooltip('Switch to input'));
  await tester.pumpAndSettle();
  String twoDigits(int n) => n.toString().padLeft(2, '0');
  await tester.enterText(
    find.byType(TextFormField),
    '${twoDigits(date.month)}/${twoDigits(date.day)}/${date.year}',
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('OK'));
  await tester.pumpAndSettle();
}

/// One KPI of the catalogue as `GET /api/kpi/catalogue` sends it (ADR-0055) —
/// mirrors `listCatalogue` (backend/src/modules/kpi/catalogue.js) key for key.
/// [daily], [weekly] and [monthly] are [kpiTargetEntryJson]s, or null where no
/// Target is in force (which is also how "no target" is sent); [review] is a
/// [kpiReviewStateJson] or null for "not reviewed".
Map<String, dynamic> kpiCatalogueRowJson(
  int kpiId,
  String kpi,
  String title, {
  String unit = '',
  String direction = '>=',
  int decimals = 0,
  String? valueMeasure,
  Map<String, dynamic>? daily,
  Map<String, dynamic>? weekly,
  Map<String, dynamic>? monthly,
  Map<String, dynamic>? review,
}) =>
    {
      'kpi_id': kpiId,
      'kpi': kpi,
      'title': title,
      'unit': unit,
      'direction': direction,
      'decimals': decimals,
      'value_measure': valueMeasure,
      'targets': {'Daily': daily, 'Weekly': weekly, 'Monthly': monthly},
      'review': review,
    };

/// A Target in force as the catalogue's `targets.<grain>` sends it — mirrors
/// `targetOrNull` (catalogue.js): `{valid_from, target, note}`.
Map<String, dynamic> kpiTargetEntryJson({
  String validFrom = '2026-01-01',
  required num target,
  String? note,
}) =>
    {'valid_from': validFrom, 'target': target, 'note': note};

/// The catalogue row's `review` object — mirrors `listCatalogue`:
/// `{status, observed, note, app_user, entered_at}`.
Map<String, dynamic> kpiReviewStateJson(
  String status, {
  num? observed,
  String? note,
  String appUser = 'A B',
  String enteredAt = '2026-10-30T08:12:00.000Z',
}) =>
    {'status': status, 'observed': observed, 'note': note, 'app_user': appUser, 'entered_at': enteredAt};

/// One entry of `GET /api/kpi/targets`' `current` — mirrors `listTargets`
/// (catalogue.js): `{grain, valid_from, target}`. A grain with no Target is
/// sent with a null [target] and a null [validFrom].
Map<String, dynamic> kpiCurrentTargetJson(String grain, num? target, {String? validFrom = '2026-01-01'}) =>
    {'grain': grain, 'valid_from': validFrom, 'target': target};

/// One entry of `GET /api/kpi/targets`' `history` — mirrors `listTargets`
/// (catalogue.js) key for key. [target] null is a "no target from that date
/// on" entry.
Map<String, dynamic> kpiHistoryEntryJson(
  int targetId,
  String grain,
  String validFrom,
  num? target, {
  String? note,
  String appUser = 'A B',
  String enteredAt = '2026-10-30T08:12:00.000Z',
  String enteredBy = 'lean_app',
  bool isEffective = true,
}) =>
    {
      'target_id': targetId,
      'grain': grain,
      'valid_from': validFrom,
      'target': target,
      'note': note,
      'app_user': appUser,
      'entered_at': enteredAt,
      'entered_by': enteredBy,
      'is_effective': isEffective,
    };

/// `GET /api/kpi/targets` as the route sends it (ADR-0055): the KPI (the
/// seven fields of a catalogue row, without its Targets and review), what is in
/// force today and the history. Build [kpi] with [kpiCatalogueRowJson]; its
/// `targets` and `review` keys are dropped here, as the route does not send them.
Map<String, dynamic> kpiTargetsJson(
  Map<String, dynamic> kpi, {
  List<Map<String, dynamic>> current = const [],
  List<Map<String, dynamic>> history = const [],
}) =>
    {
      'kpi': {
        for (final key in ['kpi_id', 'kpi', 'title', 'unit', 'direction', 'decimals', 'value_measure'])
          key: kpi[key],
      },
      'current': current,
      'history': history,
    };

/// One row of `GET /api/kpi/review` — mirrors `listReview`
/// (backend/src/modules/kpi/review.js) key for key. [target] is the Daily
/// Target in force on the day (null when there was none); [status] is null,
/// `met`, `missed` or `not_measured`.
Map<String, dynamic> kpiReviewRowJson(
  int kpiId,
  String title, {
  String unit = '',
  String direction = '>=',
  num? target,
  String? status,
  num? observed,
  String? note,
  String? appUser,
  String? enteredAt,
}) =>
    {
      'kpi_id': kpiId,
      'title': title,
      'unit': unit,
      'direction': direction,
      'target': target,
      'status': status,
      'observed': observed,
      'note': note,
      'app_user': appUser,
      'entered_at': enteredAt,
    };
