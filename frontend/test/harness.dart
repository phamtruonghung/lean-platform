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
import 'package:lean_platform/quality/quality_photo_picker.dart';
import 'package:lean_platform/kpi/kpi_api.dart';
import 'package:lean_platform/production/production_api.dart';
import 'package:lean_platform/safety/safety_api.dart';
import 'package:lean_platform/widgets/signature_file_picker.dart';

import 'fakes/people_wire.dart';
import 'fakes/maintenance_wire.dart';
import 'fakes/production_wire.dart';
import 'fakes/quality_wire.dart';
import 'fakes/safety_wire.dart';
import 'fakes/kpi_wire.dart';
import 'fakes/actions_wire.dart';

export 'fakes/people_wire.dart';
export 'fakes/maintenance_wire.dart';
export 'fakes/production_wire.dart';
export 'fakes/quality_wire.dart';
export 'fakes/safety_wire.dart';
export 'fakes/kpi_wire.dart';
export 'fakes/actions_wire.dart';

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

/// A JSON answer declared UTF-8. `http.Response` decodes a bare string body as
/// Latin-1, which cannot hold the Vietnamese a Question is written in, so the
/// bank's routes answer through this.
http.Response utf8Json(Object body, int status) => http.Response(
      jsonEncode(body),
      status,
      headers: const {'content-type': 'application/json; charset=utf-8'},
    );

/// One Module's slice of the fake wire: answers the requests of the paths it owns and returns null for
/// any it does not claim, so `FakeWire` can fall through to the next dispatch entry.
abstract interface class ModuleWire {
  Future<http.Response?> handle(http.Request request);
}

class FakeWire {
  FakeWire({
    this.role = Roles.admin,
    this.selfId = '1',
    this.selfEmployeeId,
    // The roles editor (issue #492, ADR-0061). `/me`'s own permission codes are
    // the two `me…` fields, because what a caller may reach is answered there
    // rather than by a second request.
    this.mePermissions = const <String>[],
    this.meRoleCodes = const <String>[],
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
    PeopleWire? people,
    MaintenanceWire? maintenance,
    ProductionWire? production,
    QualityWire? quality,
    SafetyWire? safety,
    KpiWire? kpi,
    ActionsWire? actionsWire,
  })  : sites = sites ?? [],
        orgUnits = orgUnits ?? {},
        timezones = timezones ?? [],
        orgUnitSearchResults = orgUnitSearchResults ?? [],
        importOrgUnitsErrors = importOrgUnitsErrors ?? [],
        people = people ?? PeopleWire(),
        maintenance = maintenance ?? MaintenanceWire(),
        production = production ?? ProductionWire(),
        quality = quality ?? QualityWire(),
        safety = safety ?? SafetyWire(),
        kpi = kpi ?? KpiWire(),
        actionsWire = actionsWire ?? ActionsWire() {
    this.people.wire = this;
    this.maintenance.wire = this;
    this.production.wire = this;
    this.quality.wire = this;
    this.safety.wire = this;
    this.kpi.wire = this;
    this.actionsWire.wire = this;
  }

  /// The People Module's fake wire ([PeopleWire]).
  final PeopleWire people;

  /// The Maintenance Module's fake wire ([MaintenanceWire]).
  final MaintenanceWire maintenance;

  /// The Production Module's fake wire ([ProductionWire]).
  final ProductionWire production;

  /// The Quality Module's fake wire ([QualityWire]).
  final QualityWire quality;

  /// The Safety Module's fake wire ([SafetyWire]).
  final SafetyWire safety;

  /// The KPI Module's fake wire ([KpiWire]).
  final KpiWire kpi;

  /// The Actions Module's fake wire ([ActionsWire]).
  final ActionsWire actionsWire;


  final String role;

  /// What `/me` reports as this caller's own Org Unit scope (issue #43).
  final Map<String, dynamic>? orgUnitScope;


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

  final List<String> requests = [];


  // ---------------------------------------------------------------------
  // The roles editor (issue #492, ADR-0061): the permission catalogue, the
  // groups that carry it, and one Account's view of them.
  // ---------------------------------------------------------------------

  /// `/me`'s `permissions` — the caller's effective codes. Empty means "the
  /// server sent none", which is what makes `destinationsFor` fall back to the
  /// role sets, so every test written before this field existed keeps passing.
  List<String> mePermissions;
  List<String> meRoleCodes;


  // ---------------------------------------------------------------------
  // The assessment Question bank (issue #588). One flat list of Questions, each
  // carrying its own `orgUnitId`; the list route filters by the `orgUnitId`,
  // `q`, `includeInactive`, `limit` and `offset` it was asked for, as the
  // server does, and withholds `correctOption` and `explanation` (null, never
  // absent) when [assessmentRevealKey] is false.
  // ---------------------------------------------------------------------


  // ---------------------------------------------------------------------
  // Assessments and their Attempts (issue #588, slice 3). The register's rows,
  // the caller's own Attempts, the paper the sitting Screen draws, and the four
  // writes. Scripted rather than derived: a test states what the server would
  // answer and asserts what the Screen did with it.
  // ---------------------------------------------------------------------


  // ---------------------------------------------------------------------
  // The two cost catalogues (issue #252). Both are versioned, so beside the
  // ordinary create and correct there is a *revision*, which closes the row it
  // names and opens a new one — this wire does the same, so a test can assert
  // on what the list looks like afterwards rather than only on the request.
  // ---------------------------------------------------------------------


  int _nextSiteId = 90;
  int _nextOrgUnitId = 990;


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


  /// Dispatch table: the Module fakes by the path prefix they answer, longest prefix first. A fake that
  /// returns null for a request it does not claim lets the next matching entry have it.
  late final List<(String, ModuleWire)> _routes = () {
    final routes = <(String, ModuleWire)>[
      ('/api/maintenance/floor/assessments', people),
      ('/api/maintenance/floor/signature', people),
      ('/api/maintenance/floor/training/', people),
      ('/api/maintenance/', maintenance),
      ('/api/production/', production),
      ('/api/actions/', actionsWire),
      ('/api/quality/', quality),
      ('/api/people/', people),
      ('/api/safety/', safety),
      ('/api/kpi/', kpi),
    ];
    assert(() {
      for (var i = 1; i < routes.length; i++) {
        if (routes[i - 1].$1.length < routes[i].$1.length) return false;
      }
      return true;
    }(), '_routes must be sorted longest prefix first');
    return routes;
  }();

  http.Client get client => MockClient((request) async {
        final path = request.url.path;
        requests.add('${request.method} $path');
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
        for (final (prefix, fake) in _routes) {
          if (!path.startsWith(prefix)) continue;
          final answer = await fake.handle(request);
          if (answer != null) return answer;
        }
        return http.Response('{}', 404);
      });
}

/// One active Asset of a Section, as `GET .../sections/:id/assets` sends it.
Map<String, dynamic> sectionAssetJson(String id, String code, String name) =>
    {'id': id, 'code': code, 'name': name, 'orgUnitId': '30', 'orgUnitName': 'Cutting'};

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

