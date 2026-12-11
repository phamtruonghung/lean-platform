/// The People Module's HTTP surface, from the Flutter app's side.
///
/// One call: "who does this session's token belong to, and is that Account
/// admitted yet?" — `GET /api/people/me`, the one endpoint an Account may
/// call before Approval (see `backend/src/modules/people/routes.js`).
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'people/assignee_candidate.dart';
import 'people/app_role.dart';
import 'people/attendance.dart';
import 'people/assessment.dart';
import 'people/assessment_question.dart';
import 'people/leave_request.dart';
import 'people/worked_hours.dart';
import 'people/cost_rate.dart';
import 'people/crew.dart';
import 'people/employee.dart';
import 'people/employee_ref.dart';
import 'people/employee_signature.dart';
import 'people/job_role.dart';
import 'people/managed_account.dart';
import 'people/org_unit.dart';
import 'people/org_unit_scope.dart';
import 'people/pending_account.dart';
import 'people/privacy_notice.dart';
import 'people/product_cost.dart';
import 'people/skill.dart';
import 'people/training_record.dart';

/// What the API answered for the caller's own Account: either it is still
/// waiting on Approval, or it is active and may use the rest of the API.
sealed class AccountStatus {
  const AccountStatus({required this.email});

  final String email;
}

class AccountPendingApproval extends AccountStatus {
  const AccountPendingApproval({required super.email});
}

class AccountActive extends AccountStatus {
  const AccountActive({
    required this.id,
    required super.email,
    required this.displayName,
    required this.role,
    this.employeeId,
    this.orgUnitScope = const OrgUnitScope.nowhere(),
    this.mustChangePassword = false,
    this.permissions = const <String>[],
    this.roles = const <String>[],
  });

  /// The caller's own Account id — what the Accounts Screen compares each row
  /// against, so it never offers an action on the caller's own Account that
  /// the server will refuse (issue #53).
  final String id;
  final String displayName;
  final String role;

  /// Every permission code this Account holds right now (issue #492,
  /// ADR-0061) — `/me`'s own `permissions`, computed server-side from the
  /// default role, the role the Account's own [role] earns, and whatever an
  /// administrator assigned. The Shell filters its sidebar on these rather
  /// than on [role], which is what makes an administrator's edit to a role
  /// visible without a release.
  ///
  /// Empty is the truthful default for a response that predates this field
  /// (a cached client outliving a deploy): the sidebar then falls back to its
  /// own `roles` sets, exactly as it did before.
  final List<String> permissions;

  /// The role codes that got this Account its permissions — `ROLE_STANDARD`,
  /// `ROLE_SUPERVISOR`, and any assigned role. Shown, not decided on.
  final List<String> roles;

  /// The Employee this Account is linked to, when it is linked to one
  /// (issue #210). `app_users.employee_id` has been on the row since the
  /// baseline and `/me` has always answered with it; the CAPA's chains are the
  /// first thing on the client to need it, because "may this caller write this
  /// investigation's root causes" is answered by edit access at its Org Unit
  /// **or a place on its team** — and a place on a team is an Employee.
  ///
  /// Null is the ordinary case for an administrator, who need not be an
  /// Employee at all (CONTEXT.md's Account entry says so, and the server's own
  /// `canAct` answers for them by role instead).
  final String? employeeId;

  /// Where this Account may work (issue #43) — "nowhere" by default so a
  /// cached client that predates this field, or a response the API sent with
  /// no `orgUnitScope` at all, still constructs a valid [AccountActive].
  final OrgUnitScope orgUnitScope;

  /// An administrator reset this Account's password, so the one it holds is
  /// temporary: the router sends it to the change-password Screen until it
  /// has chosen its own. Absent from an older server's answer, which means
  /// false.
  final bool mustChangePassword;
}

/// The request could not be answered at all — unreachable API, a malformed
/// response, an unexpected status code. Deliberately a different type from
/// [AccountPendingApproval]: per issue #6, "awaiting Approval" is not a
/// failure, and the app must be able to tell the two apart.
class PeopleApiException implements Exception {
  PeopleApiException(this.message, {this.statusCode, this.code, this.line});

  final String message;

  /// The HTTP status, when the request reached the API at all.
  final int? statusCode;

  /// The refusal's machine-readable tag, when the server sent one alongside
  /// [message] (issue #119, `errors.js`'s `httpError`/`handleError`) — null
  /// for a refusal that carries no code, or when the request never reached
  /// the API at all. A caller that needs to distinguish two refusals that
  /// share a status code should match on this, not on [message]'s own
  /// wording, which is free to reword without anything failing loudly.
  final String? code;

  /// The 1-based line of a pasted block the refusal names (issue #588), when
  /// the body carried one: a malformed block, a repeat inside the paste, or a
  /// Question already in the bank. Null for every other refusal.
  final int? line;

  @override
  String toString() => message;
}

/// One row's own reason a bulk import (issue #90, ADR-0011) refused it —
/// `{row, code, field, message}` exactly as `org-unit-import.js`'s
/// `addError` builds it: `row` is the 0-based index into the submitted
/// array, `code` is that row's own `code` value (not an error code — the
/// wire's own field name, kept as-is), `field` names which key was wrong.
class OrgUnitImportRowError {
  const OrgUnitImportRowError({required this.row, this.code, this.field, required this.message});

  final int row;
  final String? code;
  final String? field;
  final String message;
}

/// A bulk import's own `422`: distinct from every other refusal in this
/// Module (org-unit-import.js's own header), carrying one entry per
/// offending row rather than [PeopleApiException]'s bare [message]. A
/// subclass, not a wholly separate type, so a caller that only wants the
/// summary message can still catch it as a [PeopleApiException].
class OrgUnitImportException extends PeopleApiException {
  OrgUnitImportException(super.message, {required this.errors}) : super(statusCode: 422);

  final List<OrgUnitImportRowError> errors;
}

/// `GET .../attendance-sheet`'s own response shape (issue #249) — the sheet
/// and its rows together, exactly as the API answers them in one call.
/// [started] is false only when this caller lacks the edit Grant that would
/// have started the sheet, and no sheet exists yet — [sheet] and [records]
/// are then null/empty because nothing was created. See
/// [PeopleApi.fetchAttendanceSheet]'s own header for the full rule.
class AttendanceSheetPage {
  const AttendanceSheetPage({required this.started, required this.sheet, required this.records});

  final bool started;
  final AttendanceSheet? sheet;
  final List<AttendanceRecord> records;
}

class PeopleApi {
  PeopleApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  /// The URL is relative on purpose, for the same reason main.dart's health
  /// check is: the reverse proxy serves the app and the API from one
  /// hostname, so nothing here knows the API's address.
  Future<AccountStatus> fetchMe(String accessToken) async {
    final http.Response response;
    try {
      response = await _client.get(
        Uri.parse('/api/people/me'),
        headers: {'authorization': 'Bearer $accessToken'},
      );
    } catch (error) {
      throw PeopleApiException('Could not reach the API: $error');
    }

    if (response.statusCode != 200) {
      throw PeopleApiException(
        'The API answered ${response.statusCode} for /api/people/me.',
        statusCode: response.statusCode,
      );
    }

    final Map<String, dynamic> body;
    final Map<String, dynamic> account;
    try {
      body = jsonDecode(response.body) as Map<String, dynamic>;
      account = body['account'] as Map<String, dynamic>;
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }

    final email = account['email'] as String;

    if (body['status'] == 'pending_approval') {
      return AccountPendingApproval(email: email);
    }

    final id = account['id'];
    if (id == null) {
      throw PeopleApiException('The API answered /api/people/me with no Account id.');
    }

    return AccountActive(
      id: id.toString(),
      email: email,
      displayName: account['displayName'] as String,
      role: account['role'] as String,
      employeeId: account['employeeId']?.toString(),
      orgUnitScope: _orgUnitScopeFrom(body['orgUnitScope']),
      mustChangePassword: account['mustChangePassword'] == true,
      permissions: [
        for (final permission in (body['permissions'] as List<dynamic>? ?? const []))
          permission.toString(),
      ],
      roles: [
        for (final role in (body['roles'] as List<dynamic>? ?? const [])) role.toString(),
      ],
    );
  }

  /// The caller's own Org Unit scope, when the API sent one. Tolerant of its
  /// absence rather than fatal: a cached client can outlive a deploy, and an
  /// Account that cannot yet be told where it may work is still an Account
  /// that can sign in and see the Shell.
  static OrgUnitScope _orgUnitScopeFrom(Object? raw) {
    if (raw is! Map<String, dynamic>) return const OrgUnitScope.nowhere();
    final grants = raw['grants'];
    return OrgUnitScope(
      everywhere: raw['everywhere'] == true,
      grants: [
        if (grants is List<dynamic>)
          for (final grant in grants.whereType<Map<String, dynamic>>())
            OrgUnitGrant(
              orgUnitId: grant['orgUnitId'].toString(),
              siteId: grant['siteId'].toString(),
              canWrite: grant['canWrite'] == true,
              // Quality authority (issue #204, ADR-0035) — a Grant sent
              // without the key holds none, the same "the server did not say
              // so" default `canWrite` already gets.
              qualityAuthority: grant['qualityAuthority'] == true,
              // Safety authority (issue #225, ADR-0035 applied a second
              // time) — the same default reasoning as qualityAuthority above.
              safetyAuthority: grant['safetyAuthority'] == true,
              // The Org Units this Grant reaches, granted unit included
              // (issue #110). Absent means an older server, so it falls back
              // to "this Grant's own unit" rather than an empty reach.
              orgUnitIds: _orgUnitIdsFrom(grant['orgUnitIds']),
            ),
      ],
    );
  }

  /// A Grant's `orgUnitIds`, when the server sent one: every entry stringified
  /// (the ids cross the wire as strings, the same as `orgUnitId`), null when
  /// the field is absent so [OrgUnitGrant.reachedOrgUnitIds] falls back to the
  /// granted unit alone.
  static List<String>? _orgUnitIdsFrom(Object? raw) {
    if (raw is! List<dynamic>) return null;
    return [for (final id in raw) id.toString()];
  }

  /// The Approval queue: every Account nobody has decided about yet
  /// (`GET /api/people/accounts/pending`, administrator only).
  Future<List<PendingAccount>> fetchPendingAccounts(String accessToken) async {
    final response = await _send(
      () => _client.get(
        Uri.parse('/api/people/accounts/pending'),
        headers: {'authorization': 'Bearer $accessToken'},
      ),
      '/api/people/accounts/pending',
    );

    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final account in body['accounts'] as List<dynamic>)
          PendingAccount(
            id: (account as Map<String, dynamic>)['id'].toString(),
            email: account['email'] as String,
            waitingSince: DateTime.parse(account['createdAt'] as String),
            suggestedEmployee: _employeeRefFrom(account['suggestedEmployee']),
          ),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// The minimal Employee reference (issue #116, ADR-0022) both
  /// `suggestedEmployee` (`GET /accounts/pending`) and the departure route's
  /// own `linkedAccount` shape are not — this one is `{id, employeeNo,
  /// displayName}`, read tolerantly: null in, null out.
  static EmployeeRef? _employeeRefFrom(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    return EmployeeRef(
      id: raw['id'].toString(),
      employeeNo: raw['employeeNo'] as String,
      displayName: raw['displayName'] as String,
    );
  }

  /// Rejects an Account still waiting in the queue.
  ///
  /// `expectedApprovalStatus` is a precondition, not decoration: it is what
  /// makes the API refuse (409) rather than silently overwrite a decision
  /// another administrator made while this queue was on screen.
  Future<void> rejectPendingAccount(String accessToken, {required String accountId}) async {
    await _send(
      () => _client.post(
        Uri.parse('/api/people/accounts/$accountId/rejection'),
        headers: {
          'authorization': 'Bearer $accessToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({'expectedApprovalStatus': 'pending'}),
      ),
      '/api/people/accounts/$accountId/rejection',
    );
  }

  /// Every Site this Account can see (`GET /api/people/sites`). The API
  /// filters the list itself — an administrator sees every Site, anyone else
  /// only the Sites they hold a Grant within.
  Future<List<Site>> fetchSites(String accessToken) async {
    final response = await _send(
      () => _client.get(
        Uri.parse('/api/people/sites'),
        headers: {'authorization': 'Bearer $accessToken'},
      ),
      '/api/people/sites',
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final site in body['sites'] as List<dynamic>)
          Site(
            id: (site as Map<String, dynamic>)['id'].toString(),
            code: site['code'] as String,
            name: site['name'] as String,
            timezone: site['timezone'] == null ? '' : site['timezone'].toString(),
            countryCode: site['countryCode']?.toString(),
          ),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// The timezone list a Site's `timezone` is chosen from (`GET
  /// /api/people/timezones`, issue #123, ADR-0023) — any authenticated,
  /// active Account, not administrator-only. `SiteFormDialog` (issue #127)
  /// fetches this once when it opens and filters the ~1,200 rows in memory
  /// from there; nothing here paginates or searches server-side.
  Future<List<String>> fetchTimezones(String accessToken) async {
    const path = '/api/people/timezones';
    final response = await _send(
      () => _client.get(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken'},
      ),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return (body['timezones'] as List<dynamic>).cast<String>();
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// One level of a Site's Org Unit tree
  /// (`GET /api/people/sites/:siteId/org-units[?parentId=]`).
  ///
  /// With no [parentId] this is the root level, and what comes back depends on
  /// the *caller*: an administrator gets the Site's own root Org Units; anyone
  /// else gets their own entry points, which can sit several levels deep and
  /// carry a real, non-null `parentId` (ADR-0008). Either way these rows are
  /// the top of what this caller can browse, so nothing here or above reads
  /// `parentId` to decide that.
  Future<List<OrgUnitNode>> fetchOrgUnits(
    String accessToken, {
    required String siteId,
    String? parentId,
  }) async {
    final path = '/api/people/sites/$siteId/org-units';
    final uri = Uri.parse(path).replace(
      queryParameters: parentId == null ? null : {'parentId': parentId},
    );
    final response = await _send(
      () => _client.get(uri, headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final orgUnit in body['orgUnits'] as List<dynamic>)
          _orgUnitNodeFrom(orgUnit as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  static OrgUnitNode _orgUnitNodeFrom(Map<String, dynamic> orgUnit) => OrgUnitNode(
        id: orgUnit['id'].toString(),
        parentId: orgUnit['parentId']?.toString(),
        code: orgUnit['code'] as String,
        name: orgUnit['name'] as String,
        unitType: orgUnit['unitType'] as String,
        isActive: orgUnit['isActive'] == null ? true : orgUnit['isActive'] == true,
        path: orgUnit['path'] == null ? '' : orgUnit['path'].toString(),
        // `ancestors` is sent only by the search route (issue #145, ADR-0024);
        // every other Org Unit response omits it, so an absent list is empty
        // rather than an error.
        ancestorNames: [
          for (final ancestor in orgUnit['ancestors'] as List<dynamic>? ?? const [])
            (ancestor as Map<String, dynamic>)['name'] as String,
        ],
      );

  /// Creates a Site (`POST /api/people/sites`, administrator only, issue
  /// #90). [timezone] must be a real IANA zone — `sites_validate_timezone`
  /// (the baseline's own trigger) is what actually enforces that, surfaced
  /// here as an ordinary [PeopleApiException] carrying its message.
  /// [countryCode] is the only optional field (`plant.createSite`'s own
  /// contract).
  Future<void> createSite(
    String accessToken, {
    required String code,
    required String name,
    required String timezone,
    String? countryCode,
  }) async {
    const path = '/api/people/sites';
    await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({
          'code': code,
          'name': name,
          'timezone': timezone,
          'countryCode': ?countryCode,
        }),
      ),
      path,
    );
  }

  /// Corrects a Site (`PATCH /api/people/sites/:siteId`, administrator only,
  /// issue #137). [code], [name] and [timezone] are required, exactly as on
  /// create; [countryCode] is the only optional field. The server refuses a
  /// timezone change once the Site has a shift calendar (`409`, ADR-0025) or an
  /// unknown zone (`400`) — both surface here as an ordinary
  /// [PeopleApiException] carrying the server's own message.
  Future<void> updateSite(
    String accessToken,
    String siteId, {
    required String code,
    required String name,
    required String timezone,
    String? countryCode,
  }) async {
    final path = '/api/people/sites/$siteId';
    await _send(
      () => _client.patch(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({
          'code': code,
          'name': name,
          'timezone': timezone,
          'countryCode': ?countryCode,
        }),
      ),
      path,
    );
  }

  /// Adds an Org Unit beneath [parentId], or starts a new root branch when
  /// [parentId] is left null (`POST /api/people/sites/:siteId/org-units`,
  /// issue #90). Gated by `requireOrgUnitCreateScope` server-side (ADR-0008):
  /// a root row is administrator-only, a row under a parent needs write scope
  /// on it — this method sends whatever the caller gives it and lets the
  /// server's own 403 (`OUTSIDE_GRANTED_ORG_UNITS`) be the real gate, the same
  /// division every other write in this Module keeps. [unitType] must be one
  /// of `plant.js`'s own `UNIT_TYPES`; [sortOrder] left null defers to the
  /// server's own default of 0.
  Future<void> createOrgUnit(
    String accessToken, {
    required String siteId,
    String? parentId,
    required String code,
    required String name,
    required String unitType,
    int? sortOrder,
  }) async {
    final path = '/api/people/sites/$siteId/org-units';
    await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({
          'parentId': ?parentId,
          'code': code,
          'name': name,
          'unitType': unitType,
          'sortOrder': ?sortOrder,
        }),
      ),
      path,
    );
  }

  /// Retires, or reinstates, an Org Unit (`PATCH /api/people/org-units/:id`,
  /// issue #90) — a flag, never a deletion (CONTEXT.md's own Org Unit entry).
  /// Write scope on the named Org Unit or an ancestor of it
  /// (`authorization.requireOrgUnitScope({ write: true })`); this is the only
  /// field the route accepts, and the server 400s if `isActive` is missing or
  /// not a boolean (plant-routes.js's own check), so this method always sends
  /// exactly that one key.
  Future<void> setOrgUnitActive(
    String accessToken,
    String orgUnitId, {
    required bool isActive,
  }) async {
    final path = '/api/people/org-units/$orgUnitId';
    await _send(
      () => _client.patch(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({'isActive': isActive}),
      ),
      path,
    );
  }

  /// Searches a Site's Org Units by partial, case-insensitive name, at any
  /// depth in one call (`GET /api/people/sites/:siteId/org-units/search`,
  /// issue #90/#35) — the gap `fetchOrgUnits`'s one-level-at-a-time browsing
  /// leaves, and the reason issue #24 was raised in the first place: an
  /// Account with a deep Grant should not have to walk down to it. [truncated]
  /// on the result names whether the server's own limit
  /// (`ORG_UNIT_SEARCH_LIMIT`, plant.js) cut the match list short — carried
  /// through rather than dropped, since acting on a silently incomplete list
  /// is exactly the failure this exists to avoid.
  Future<OrgUnitSearchResult> searchOrgUnits(
    String accessToken, {
    required String siteId,
    required String search,
  }) async {
    final path = '/api/people/sites/$siteId/org-units/search';
    final uri = Uri.parse(path).replace(queryParameters: {'search': search});
    final response = await _send(
      () => _client.get(uri, headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return OrgUnitSearchResult(
        orgUnits: [
          for (final orgUnit in body['orgUnits'] as List<dynamic>)
            _orgUnitNodeFrom(orgUnit as Map<String, dynamic>),
        ],
        truncated: body['truncated'] == true,
      );
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// Searches a Site's active Crews by partial name or code
  /// (`GET /api/people/sites/:siteId/crews?search=`) — what the assign pickers
  /// suggest from. Each Crew carries its [Crew.employeeCount], so the picker can
  /// show how many Employees choosing it reaches.
  Future<List<Crew>> searchCrews(
    String accessToken, {
    required String siteId,
    required String search,
  }) async {
    final path = '/api/people/sites/$siteId/crews';
    final uri = Uri.parse(path).replace(queryParameters: {'search': search});
    final response = await _send(
      () => _client.get(uri, headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final raw in body['crews'] as List<dynamic>)
          Crew(
            id: '${(raw as Map<String, dynamic>)['id']}',
            siteId: '${raw['siteId']}',
            code: raw['code'] as String,
            name: raw['name'] as String,
            isActive: raw['isActive'] != false,
            employeeCount: (raw['employeeCount'] as num).toInt(),
          ),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// Imports a whole branch (or several) of a Site's Org Unit hierarchy in
  /// one call (`POST /api/people/sites/:siteId/org-units/import`, ADR-0011,
  /// issue #90). [orgUnits] is the raw row set — each row is
  /// `{code, name, unitType, parentCode, sortOrder}`, rows naming their own
  /// parent by `code` rather than by id, since most of a fresh branch has no
  /// id yet (`org-unit-import.js`'s own header). Validated whole before
  /// anything is applied; a `422` never lands here as an ordinary
  /// [PeopleApiException], because that type carries only a bare message and
  /// this failure is one entry per offending row — [OrgUnitImportException]
  /// is what this method throws instead, so the caller can render every row's
  /// own reason rather than a single flattened string.
  Future<void> importOrgUnits(
    String accessToken, {
    required String siteId,
    required List<Map<String, Object?>> orgUnits,
  }) async {
    final path = '/api/people/sites/$siteId/org-units/import';
    final http.Response response;
    try {
      response = await _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({'orgUnits': orgUnits}),
      );
    } catch (error) {
      throw PeopleApiException('Could not reach the API: $error');
    }
    if (response.statusCode == 422) {
      throw _importFailureFrom(response);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw PeopleApiException(
        _messageFrom(response) ?? 'The API answered ${response.statusCode} for $path.',
        statusCode: response.statusCode,
      );
    }
  }

  static OrgUnitImportException _importFailureFrom(http.Response response) {
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final message = body['message'] as String? ?? 'The import contains invalid rows';
      return OrgUnitImportException(
        message,
        errors: [
          for (final error in body['errors'] as List<dynamic>? ?? const [])
            _importRowErrorFrom(error as Map<String, dynamic>),
        ],
      );
    } catch (error) {
      return OrgUnitImportException(
        'The API answered with something this app could not read: $error',
        errors: const [],
      );
    }
  }

  static OrgUnitImportRowError _importRowErrorFrom(Map<String, dynamic> error) => OrgUnitImportRowError(
        row: (error['row'] as num).toInt(),
        code: error['code'] as String?,
        field: error['field'] as String?,
        message: error['message'] as String,
      );

  /// Who a Work order could be given to, and what each currently holds
  /// (`GET /api/people/employees/assignee-candidates`, issue #62). Active
  /// Employees only — the server excludes Departed ones (AC8), so nothing
  /// filters here either. [orgUnitId] narrows to that Org Unit and everything
  /// beneath it; the assign dialog does not send one (#62's own decision — a
  /// central technician sits outside the Asset's own Org Unit).
  Future<List<AssigneeCandidate>> fetchAssigneeCandidates(
    String accessToken, {
    String? orgUnitId,
  }) async {
    const path = '/api/people/employees/assignee-candidates';
    final uri = Uri.parse(path).replace(
      queryParameters: orgUnitId == null ? null : {'orgUnitId': orgUnitId},
    );
    final response = await _send(
      () => _client.get(uri, headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final candidate in body['candidates'] as List<dynamic>)
          _assigneeCandidateFrom(candidate as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  static AssigneeCandidate _assigneeCandidateFrom(Map<String, dynamic> candidate) {
    final skills = candidate['skills'];
    return AssigneeCandidate(
      id: candidate['id'].toString(),
      employeeNo: candidate['employeeNo'] as String,
      displayName: candidate['displayName'] as String,
      skills: [
        if (skills is List<dynamic>)
          for (final skill in skills.whereType<Map<String, dynamic>>()) _heldSkillFrom(skill),
      ],
    );
  }

  static HeldSkill _heldSkillFrom(Map<String, dynamic> skill) {
    final nested = skill['skill'] as Map<String, dynamic>;
    return HeldSkill(
      id: skill['id'].toString(),
      skillId: nested['id'].toString(),
      code: nested['code'] as String,
      name: nested['name'] as String,
      proficiencyLevel: (skill['proficiencyLevel'] as num).toInt(),
      expiresOn: skill['expiresOn'] as String?,
      isLapsed: skill['isLapsed'] == true,
    );
  }

  /// The Directory list (`GET /api/people/employees`, issue #86) — Active
  /// Employees by default, `includeDeparted: true` widens it. [search]
  /// narrows by name, [orgUnitId] and [jobRoleId] each narrow further; the
  /// server combines every filter given by AND (directory.js's own header).
  /// No Grant filtering at all — the whole Directory is readable by any
  /// approved Account regardless of their own Org Unit scope (ADR-0009), so
  /// nothing here narrows it either.
  ///
  /// Each row now names the Employee's current Org Unit and current job role
  /// (issue #91) — `listEmployees` (directory.js) resolves both in the same
  /// one query the list was always built from, never a query per Employee.
  /// See [Employee]'s own header.
  ///
  /// [limit] bounds how many rows come back (issue #123) — `AppSearchField`
  /// is the caller that sends it, from the Directory's own suggestions
  /// (issue #128) and the Employee link picker's (issue #129), so a
  /// two-character suggestion term does not pull the whole plant. The
  /// Directory's full-listing reads (`DirectoryBloc._readList`) leave it
  /// null, exactly as before #123 landed. Absent, zero or non-numeric is the
  /// server's own business to reject or ignore (`normalizeLimit`,
  /// directory.js), not something re-validated here.
  Future<List<Employee>> fetchEmployees(
    String accessToken, {
    String? search,
    String? orgUnitId,
    String? jobRoleId,
    bool includeDeparted = false,
    int? limit,
  }) async {
    const path = '/api/people/employees';
    final queryParameters = <String, String>{
      if (search != null && search.isNotEmpty) 'search': search,
      'orgUnitId': ?orgUnitId,
      'jobRoleId': ?jobRoleId,
      // Exact string 'true' only, mirroring the server's own narrow check
      // (directory-routes.js) — never sent at all otherwise, so a stray
      // `includeDeparted=false` is never constructed here either.
      if (includeDeparted) 'includeDeparted': 'true',
      if (limit != null) 'limit': limit.toString(),
    };
    final uri = Uri.parse(path)
        .replace(queryParameters: queryParameters.isEmpty ? null : queryParameters);
    final response = await _send(
      () => _client.get(uri, headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final employee in body['employees'] as List<dynamic>)
          _employeeFrom(employee as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  static Employee _employeeFrom(Map<String, dynamic> employee) {
    final orgUnit = employee['orgUnit'] as Map<String, dynamic>?;
    final jobRole = employee['jobRole'] as Map<String, dynamic>?;
    return Employee(
      id: employee['id'].toString(),
      employeeNo: employee['employeeNo'] as String,
      displayName: employee['displayName'] as String,
      employmentType: employee['employmentType'] as String,
      isActive: employee['isActive'] == true,
      orgUnitName: orgUnit?['name'] as String?,
      jobRoleName: jobRole?['name'] as String?,
    );
  }

  /// One Employee's full record (`GET /api/people/employees/:id`, issue #86)
  /// — job role, Assignment history and skills, alongside the Employee
  /// record itself. No Grant filtering, the same as [fetchEmployees]
  /// (ADR-0009): any approved Account may open any Employee's detail view.
  Future<EmployeeDetail> fetchEmployeeDetail(String accessToken, String employeeId) async {
    final path = '/api/people/employees/$employeeId';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    return _employeeDetailFromResponse(response, path);
  }

  /// The caller's own Employee record (`GET /api/people/employees/me`), when
  /// this Account has one linked — what lets a Member reach their own record
  /// (AC7) without searching the Directory for themselves. The server 404s
  /// with its own message when this Account carries no `employeeId` at all
  /// (directory-routes.js's own comment); that 404 surfaces as an ordinary
  /// [PeopleApiException] here, ready for the Screen to show.
  Future<EmployeeDetail> fetchMyEmployeeRecord(String accessToken) async {
    const path = '/api/people/employees/me';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    return _employeeDetailFromResponse(response, path);
  }

  EmployeeDetail _employeeDetailFromResponse(http.Response response, String path) {
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return _employeeDetailFrom(body['employee'] as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  static EmployeeDetail _employeeDetailFrom(Map<String, dynamic> employee) {
    final jobRole = employee['jobRole'] as Map<String, dynamic>?;
    final assignments = employee['assignments'] as List<dynamic>? ?? const [];
    final skills = employee['skills'] as List<dynamic>? ?? const [];
    return EmployeeDetail(
      id: employee['id'].toString(),
      employeeNo: employee['employeeNo'] as String,
      firstName: employee['firstName'] as String,
      lastName: employee['lastName'] as String,
      displayName: employee['displayName'] as String,
      isActive: employee['isActive'] == true,
      hiredOn: employee['hiredOn'] as String?,
      terminatedOn: employee['terminatedOn'] as String?,
      employmentType: employee['employmentType'] as String,
      workEmail: employee['workEmail'] as String?,
      anonymisedAt: employee['anonymisedAt'] as String?,
      jobRoleName: jobRole?['name'] as String?,
      assignments: [
        for (final assignment in assignments.whereType<Map<String, dynamic>>())
          _assignmentFrom(assignment),
      ],
      qualifications: [
        for (final skill in skills.whereType<Map<String, dynamic>>()) _qualificationFrom(skill),
      ],
    );
  }

  static EmployeeAssignment _assignmentFrom(Map<String, dynamic> assignment) {
    final orgUnit = assignment['orgUnit'] as Map<String, dynamic>?;
    final jobRole = assignment['jobRole'] as Map<String, dynamic>?;
    return EmployeeAssignment(
      id: assignment['id'].toString(),
      effectiveFrom: assignment['effectiveFrom'] as String,
      effectiveTo: assignment['effectiveTo'] as String?,
      isCurrent: assignment['isCurrent'] == true,
      orgUnitName: orgUnit?['name'] as String? ?? '—',
      jobRoleName: jobRole?['name'] as String?,
    );
  }

  /// A held qualification off the detail view, reusing [HeldSkill] — the same
  /// model `fetchAssigneeCandidates` already builds — rather than a second
  /// type of the same shape.
  ///
  /// [isLapsed] is read straight off the wire (issue #91): `getEmployeeDetail`
  /// (directory.js) now derives it from `QUALIFICATION_IS_CURRENT_SQL`
  /// (`backend/src/modules/people/sql.js`), the Module's own single
  /// definition of a current qualification, the same way
  /// `listAssigneeCandidates` already does — so this client never re-derives
  /// the date rule against the device clock.
  static HeldSkill _qualificationFrom(Map<String, dynamic> skill) {
    final nested = skill['skill'] as Map<String, dynamic>;
    return HeldSkill(
      id: skill['id'].toString(),
      skillId: nested['id'].toString(),
      code: nested['code'] as String,
      name: nested['name'] as String,
      proficiencyLevel: (skill['proficiencyLevel'] as num).toInt(),
      expiresOn: skill['expiresOn'] as String?,
      isLapsed: skill['isLapsed'] == true,
    );
  }

  /// Adds a new Employee (`POST /api/people/employees`, administrator only,
  /// issue #87). Required: [employeeNo], [firstName], [lastName]. Optional:
  /// [employmentType] (the server defaults it to `'permanent'`) and
  /// [workEmail].
  ///
  /// Returns nothing: `createEmployee`'s own RETURNING clause
  /// (`directory.js`) answers the bare `toEmployee` shape — no `orgUnit`, no
  /// `jobRole`, since those are resolved only by `listEmployees`'s own joins.
  /// Splicing this response straight into the Directory list would render the
  /// new row with neither until something else reloaded it, so the caller
  /// re-reads the list instead (`DirectoryBloc._onAddConfirmed`).
  Future<void> createEmployee(
    String accessToken, {
    required String employeeNo,
    required String firstName,
    required String lastName,
    String? employmentType,
    String? workEmail,
  }) async {
    const path = '/api/people/employees';
    await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({
          'employeeNo': employeeNo,
          'firstName': firstName,
          'lastName': lastName,
          'employmentType': ?employmentType,
          'workEmail': ?workEmail,
        }),
      ),
      path,
    );
  }

  /// Corrects an existing Employee's record
  /// (`PATCH /api/people/employees/:id`, administrator only, issue #87).
  /// [changes] is sent exactly as given — only the keys actually present are
  /// touched, mirroring the server's own `hasOwnProperty` rule
  /// (`updateEmployee`, directory.js): a one-field correction carries one
  /// field, never the whole record re-sent. Building that diff is
  /// `EmployeeCorrectionDialog`'s job, not this method's — it sends whatever
  /// it is given.
  ///
  /// `isActive` and `terminatedOn` are unreachable through this call: the
  /// server's own `EMPLOYEE_WRITABLE_COLUMNS` has no entry for either, by
  /// design (directory.js's own comment) — [setEmployeeDeparted] and
  /// [reinstateEmployee] are the only two routes into them.
  Future<void> updateEmployee(String accessToken, String id, Map<String, Object?> changes) async {
    final path = '/api/people/employees/$id';
    await _send(
      () => _client.patch(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode(changes),
      ),
      path,
    );
  }

  /// Records that an Employee has departed
  /// (`POST /api/people/employees/:id/departure`, administrator only, issue
  /// #87) — a flag and a date, never a deletion (CONTEXT.md's own Departed
  /// entry). [terminatedOn] is `YYYY-MM-DD`, the day it took effect; left
  /// null, the server defaults it to today.
  ///
  /// Returns the Account this Employee was still linked to, if any (issue
  /// #116, ADR-0022) — `setEmployeeDeparted`'s own `linkedAccount`, which
  /// rides along on this one response only. Null means nothing is linked, and
  /// the departure dialog shows no warning at all in that case.
  Future<LinkedAccountSummary?> setEmployeeDeparted(
    String accessToken,
    String id, {
    String? terminatedOn,
  }) async {
    final path = '/api/people/employees/$id/departure';
    final response = await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({'terminatedOn': ?terminatedOn}),
      ),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final employee = body['employee'] as Map<String, dynamic>;
      final linkedAccount = employee['linkedAccount'];
      if (linkedAccount is! Map<String, dynamic>) return null;
      return LinkedAccountSummary(
        id: linkedAccount['id'].toString(),
        email: linkedAccount['email'] as String,
        isActive: linkedAccount['isActive'] == true,
      );
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// Undoes a departure
  /// (`POST /api/people/employees/:id/reinstatement`, administrator only,
  /// issue #87) — the other half of [setEmployeeDeparted]. No body: reinstating
  /// asks for nothing.
  Future<void> reinstateEmployee(String accessToken, String id) async {
    final path = '/api/people/employees/$id/reinstatement';
    await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode(const {}),
      ),
      path,
    );
  }

  /// Anonymises a Departed Employee (`POST /api/people/employees/:id/anonymise`,
  /// `ADM_ACCOUNTS_CHANGE`, ADR-0075) — irreversible, idempotent. 403 for the
  /// caller's own record, 409 while the Employee is still active; both surface
  /// as a [PeopleApiException] carrying the server's message.
  Future<void> anonymiseEmployee(String accessToken, String id) async {
    final path = '/api/people/employees/$id/anonymise';
    await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode(const {}),
      ),
      path,
    );
  }

  /// Assigns an Employee to an Org Unit, as a given job role, from a given
  /// date (`POST /api/people/employees/:id/assignments`, issue #88). Unlike
  /// every write above, this is not administrator-only — ADR-0010 gates it on
  /// write scope over the *destination* [orgUnitId] instead, so any caller
  /// holding a write Grant reaching that Org Unit may call it. A 403 here
  /// carries `OUTSIDE_GRANTED_ORG_UNITS`, surfaced like any other
  /// [PeopleApiException].
  ///
  /// [jobRoleId] is optional, matching `createAssignment`'s own contract
  /// (directory.js). [crewId] is never sent: crews have no client surface yet
  /// (issue #88's own out-of-scope note).
  ///
  /// Already holding an open Assignment turns this into a transfer, entirely
  /// server-side (directory.js's own header on `createAssignment`): the open
  /// one is closed with an end date and this one is opened. Returns nothing —
  /// the response is one Assignment, not the recomputed history with
  /// `isCurrent` resolved, so the caller re-reads the Employee's record
  /// instead (the same reason [updateEmployee]'s own callers do).
  Future<void> createAssignment(
    String accessToken,
    String employeeId, {
    required String orgUnitId,
    String? jobRoleId,
    required String effectiveFrom,
  }) async {
    final path = '/api/people/employees/$employeeId/assignments';
    await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({
          'orgUnitId': orgUnitId,
          'jobRoleId': ?jobRoleId,
          'effectiveFrom': effectiveFrom,
        }),
      ),
      path,
    );
  }

  /// The job role catalogue (`GET /api/people/job-roles`), for the
  /// Directory's own job role filter, an Assignment's own job role choice,
  /// and the job role catalogue Screen (issue #88) — active roles only by
  /// default, no Site needed (ADR-0005's shared catalogue). See
  /// job-roles.js's own header for why this needs no Grant either.
  ///
  /// [includeInactive] mirrors the server's own narrow `'true'`-exact check
  /// (job-role-routes.js) — only the catalogue Screen's administrator sends
  /// it, to reach a deactivated row worth reactivating; every other caller
  /// leaves it false and reads active roles only, exactly as before issue #88.
  Future<List<JobRole>> fetchJobRoles(String accessToken, {bool includeInactive = false}) async {
    const path = '/api/people/job-roles';
    final uri = Uri.parse(path).replace(
      queryParameters: includeInactive ? {'includeInactive': 'true'} : null,
    );
    final response = await _send(
      () => _client.get(uri, headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final jobRole in body['jobRoles'] as List<dynamic>) _jobRoleFrom(jobRole as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  static JobRole _jobRoleFrom(Map<String, dynamic> jobRole) => JobRole(
        id: jobRole['id'].toString(),
        code: jobRole['code'] as String,
        name: jobRole['name'] as String,
        isActive: jobRole['isActive'] == true,
      );

  /// Adds a job role to the shared catalogue
  /// (`POST /api/people/job-roles`, administrator only, issue #88).
  Future<void> createJobRole(String accessToken, {required String code, required String name}) async {
    const path = '/api/people/job-roles';
    await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({'code': code, 'name': name}),
      ),
      path,
    );
  }

  /// Corrects a job role, or deactivates/reactivates one
  /// (`PATCH /api/people/job-roles/:id`, administrator only, issue #88).
  /// [changes] is sent exactly as given — only the keys actually present are
  /// touched, mirroring `updateJobRole`'s (job-roles.js) own `hasOwnProperty`
  /// contract, the same discipline [updateEmployee] already keeps for the
  /// Employee record. There is no delete: `isActive: false` is the only way
  /// this reaches retirement (job-roles.js's own header).
  Future<void> updateJobRole(String accessToken, String id, Map<String, Object?> changes) async {
    final path = '/api/people/job-roles/$id';
    await _send(
      () => _client.patch(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode(changes),
      ),
      path,
    );
  }

  /// The permission catalogue (`GET /api/people/permissions`, issue #492,
  /// ADR-0061): every code this Platform can grant, in the sidebar's own
  /// group order. Read-only — a code is born in
  /// `backend/src/modules/people/permissions.js`, never here.
  Future<List<Permission>> fetchPermissions(String accessToken) async {
    const path = '/api/people/permissions';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final permission in body['permissions'] as List<dynamic>)
          _permissionFrom(permission as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  static Permission _permissionFrom(Map<String, dynamic> permission) => Permission(
        code: permission['code'] as String,
        module: permission['module'] as String,
        label: permission['label'] as String,
        description: permission['description'] as String,
      );

  static AppRole _roleFrom(Map<String, dynamic> role) => AppRole(
        id: role['id'].toString(),
        code: role['code'] as String,
        name: role['name'] as String,
        description: role['description'] as String? ?? '',
        isDefault: role['isDefault'] == true,
        legacyRole: role['legacyRole'] as String?,
        isActive: role['isActive'] == true,
        permissionCodes: {
          for (final code in (role['permissionCodes'] as List<dynamic>? ?? const []))
            code.toString(),
        },
        holderCount: (role['holderCount'] as num?)?.toInt() ?? 0,
        isAutomatic: role['isAutomatic'] == true,
        isAssigned: role['isAssigned'] == true,
        isAssignable: role['isAssignable'] == true,
      );

  /// Every role and what it carries (`GET /api/people/roles`), retired ones
  /// included — this is the editor's own list, so it must be able to reach a
  /// retired role to bring it back.
  Future<List<AppRole>> fetchRoles(String accessToken, {bool includeInactive = true}) async {
    const path = '/api/people/roles';
    final uri = Uri.parse(path).replace(
      queryParameters: includeInactive ? {'includeInactive': 'true'} : null,
    );
    final response = await _send(
      () => _client.get(uri, headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final role in body['roles'] as List<dynamic>) _roleFrom(role as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// Create a role (`POST /api/people/roles`). The server normalises the code
  /// to upper case and drops a code this image does not know; the created role
  /// it answers with is what was actually stored.
  Future<AppRole> createRole(
    String accessToken, {
    required String code,
    required String name,
    String description = '',
    List<String> permissions = const [],
  }) async {
    const path = '/api/people/roles';
    final response = await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({
          'code': code,
          'name': name,
          'description': description,
          'permissions': permissions,
        }),
      ),
      path,
    );
    return _roleFrom(jsonDecode(response.body)['role'] as Map<String, dynamic>);
  }

  /// Correct a role's name, description, or whether it is still in use
  /// (`PATCH /api/people/roles/:id`). Only the keys present are sent, the same
  /// `hasOwnProperty` contract [updateJobRole] keeps. There is no delete.
  Future<AppRole> updateRole(String accessToken, String id, Map<String, Object?> changes) async {
    final path = '/api/people/roles/$id';
    final response = await _send(
      () => _client.patch(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode(changes),
      ),
      path,
    );
    return _roleFrom(jsonDecode(response.body)['role'] as Map<String, dynamic>);
  }

  /// Replace a role's permission set whole (`PUT /roles/:id/permissions`) —
  /// what the administrator just ticked, not a patch of additions.
  Future<AppRole> setRolePermissions(
    String accessToken,
    String id,
    List<String> permissions,
  ) async {
    final path = '/api/people/roles/$id/permissions';
    final response = await _send(
      () => _client.put(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({'permissions': permissions}),
      ),
      path,
    );
    return _roleFrom(jsonDecode(response.body)['role'] as Map<String, dynamic>);
  }

  /// One Account's roles and the permissions they carry
  /// (`GET /api/people/accounts/:id/roles`) — what the Assign dialog draws.
  Future<AccountRoles> fetchAccountRoles(String accessToken, String accountId) async {
    final path = '/api/people/accounts/$accountId/roles';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    return AccountRoles(
      accountId: body['accountId'].toString(),
      accountRole: body['accountRole'] as String,
      roles: [
        for (final role in body['roles'] as List<dynamic>) _roleFrom(role as Map<String, dynamic>),
      ],
    );
  }

  /// The Assign button (`PUT /accounts/:id/roles`): the complete set of roles
  /// an administrator wants this Account to hold, replacing what it held. A
  /// role the Account already holds automatically is refused by the server
  /// with a sentence naming it, which is what the dialog shows.
  Future<AccountRoles> assignAccountRoles(
    String accessToken,
    String accountId,
    List<String> roleIds,
  ) async {
    final path = '/api/people/accounts/$accountId/roles';
    final response = await _send(
      () => _client.put(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({'roleIds': roleIds}),
      ),
      path,
    );
    final body = jsonDecode(response.body) as Map<String, dynamic>;
    return AccountRoles(
      accountId: body['accountId'].toString(),
      accountRole: body['accountRole'] as String,
      roles: [
        for (final role in body['roles'] as List<dynamic>) _roleFrom(role as Map<String, dynamic>),
      ],
    );
  }

  /// The skill catalogue (`GET /api/people/skills`, issue #89) — active
  /// skills only by default, no Site needed (ADR-0005's shared catalogue
  /// applies to `skills` the same way it does to `job_roles` — skills.js's
  /// own header). See `Skill`'s own header for why this needs no Grant
  /// either (skill-routes.js's own reasoning for `GET /skills`).
  ///
  /// [includeInactive] mirrors the server's own narrow `'true'`-exact check
  /// (skill-routes.js) — only the catalogue Screen's administrator sends it,
  /// to reach a deactivated row worth reactivating, the same shape
  /// [fetchJobRoles] already follows. [skillCategory] narrows to one of
  /// [skillCategories]; left null, every category is read.
  Future<List<Skill>> fetchSkills(
    String accessToken, {
    bool includeInactive = false,
    String? skillCategory,
  }) async {
    const path = '/api/people/skills';
    final uri = Uri.parse(path).replace(
      queryParameters: {
        if (includeInactive) 'includeInactive': 'true',
        'skillCategory': ?skillCategory,
      },
    );
    final response = await _send(
      () => _client.get(uri, headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final skill in body['skills'] as List<dynamic>) _skillFrom(skill as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  static Skill _skillFrom(Map<String, dynamic> skill) => Skill(
        id: skill['id'].toString(),
        code: skill['code'] as String,
        name: skill['name'] as String,
        skillCategory: skill['skillCategory'] as String,
        requiresCertification: skill['requiresCertification'] == true,
        revalidationMonths: (skill['revalidationMonths'] as num?)?.toInt(),
        isActive: skill['isActive'] == true,
      );

  /// Adds a skill to the shared catalogue (`POST /api/people/skills`,
  /// administrator only, issue #89). [skillCategory] left null defers to the
  /// server's own default (`'operation'`, skills.js).
  Future<void> createSkill(
    String accessToken, {
    required String code,
    required String name,
    String? skillCategory,
    bool? requiresCertification,
    int? revalidationMonths,
  }) async {
    const path = '/api/people/skills';
    await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({
          'code': code,
          'name': name,
          'skillCategory': ?skillCategory,
          'requiresCertification': ?requiresCertification,
          'revalidationMonths': ?revalidationMonths,
        }),
      ),
      path,
    );
  }

  /// Corrects a skill, or deactivates/reactivates one
  /// (`PATCH /api/people/skills/:id`, administrator only, issue #89).
  /// [changes] is sent exactly as given — only the keys actually present are
  /// touched, the same `hasOwnProperty` contract [updateJobRole] already
  /// keeps, on `updateSkill`'s (skills.js) own end. There is no delete:
  /// `isActive: false` is the only way this reaches deactivation
  /// (skills.js's own header).
  Future<void> updateSkill(String accessToken, String id, Map<String, Object?> changes) async {
    final path = '/api/people/skills/$id';
    await _send(
      () => _client.patch(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode(changes),
      ),
      path,
    );
  }

  /// Records, or re-assesses, an Employee holding a skill
  /// (`PUT /api/people/employees/:id/skills/:skillId`, administrator only,
  /// issue #89) — an upsert, always answering 200 whether this is the first
  /// assessment or the fifth (skill-routes.js's own header), so this one
  /// method covers both; the caller never needs to know which it is.
  /// [proficiencyLevel] is 0–4 on the ILUO scale; [assessedOn] left null
  /// defers to the server's own default of today. Returns nothing — the
  /// response is the bare `employee_skills` row, not the recomputed
  /// `EmployeeDetail` with `isLapsed` resolved, so the caller re-reads the
  /// Employee's record instead, the same reason [createAssignment]'s own
  /// callers do.
  Future<void> recordEmployeeSkill(
    String accessToken,
    String employeeId,
    String skillId, {
    required int proficiencyLevel,
    String? assessedOn,
    String? expiresOn,
    String? evidenceRef,
    String? note,
  }) async {
    final path = '/api/people/employees/$employeeId/skills/$skillId';
    await _send(
      () => _client.put(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({
          'proficiencyLevel': proficiencyLevel,
          'assessedOn': ?assessedOn,
          'expiresOn': ?expiresOn,
          'evidenceRef': ?evidenceRef,
          'note': ?note,
        }),
      ),
      path,
    );
  }

  /// Who holds a skill, scoped to an Org Unit and filtered by a minimum
  /// proficiency level (`GET /api/people/skills/:id/qualified-employees`,
  /// issue #89). [orgUnitId] is required here, not optional — the route
  /// itself 400s without it (skill-routes.js's own header: "the criterion is
  /// explicitly scoped to an Org Unit"), so this method carries that same
  /// requirement rather than letting a caller construct a request the server
  /// would refuse. [minimumLevel] left null defers to the server's own
  /// default of 1 (skills.js's own `validateMinimumLevel`) — 0 is never a
  /// real minimum on the ILUO scale.
  Future<List<QualifiedEmployee>> fetchQualifiedEmployees(
    String accessToken,
    String skillId, {
    required String orgUnitId,
    int? minimumLevel,
  }) async {
    final path = '/api/people/skills/$skillId/qualified-employees';
    final uri = Uri.parse(path).replace(
      queryParameters: {
        'orgUnitId': orgUnitId,
        if (minimumLevel != null) 'minimumLevel': minimumLevel.toString(),
      },
    );
    final response = await _send(
      () => _client.get(uri, headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final employee in body['employees'] as List<dynamic>)
          _qualifiedEmployeeFrom(employee as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  static QualifiedEmployee _qualifiedEmployeeFrom(Map<String, dynamic> employee) => QualifiedEmployee(
        id: employee['id'].toString(),
        employeeNo: employee['employeeNo'] as String,
        displayName: employee['displayName'] as String,
        proficiencyLevel: (employee['proficiencyLevel'] as num).toInt(),
        expiresOn: employee['expiresOn'] as String?,
      );

  /// A Site's skill coverage — where it is short
  /// (`GET /api/people/sites/:siteId/skill-coverage`, administrator only,
  /// issue #89). Deliberately narrower than every other Site-shaped read
  /// this client makes (skill-routes.js's own header compares it to
  /// `GET /accounts`) — "how the plant is being run", not "who works here".
  /// Already filtered to a real shortfall server-side; see
  /// `SkillCoverageEntry`'s own header.
  Future<List<SkillCoverageEntry>> fetchSiteSkillCoverage(String accessToken, String siteId) async {
    final path = '/api/people/sites/$siteId/skill-coverage';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final entry in body['coverage'] as List<dynamic>)
          _skillCoverageEntryFrom(entry as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  static SkillCoverageEntry _skillCoverageEntryFrom(Map<String, dynamic> entry) => SkillCoverageEntry(
        orgUnitId: entry['orgUnitId'].toString(),
        orgUnitCode: entry['orgUnitCode'] as String,
        orgUnitName: entry['orgUnitName'] as String,
        skillId: entry['skillId'].toString(),
        skillCode: entry['skillCode'] as String,
        skillName: entry['skillName'] as String,
        minimumLevel: (entry['minimumLevel'] as num).toInt(),
        minimumQualifiedHeadcount: (entry['minimumQualifiedHeadcount'] as num).toInt(),
        qualifiedHeadcount: (entry['qualifiedHeadcount'] as num).toInt(),
        expiredHeadcount: (entry['expiredHeadcount'] as num).toInt(),
        shortfall: (entry['shortfall'] as num).toInt(),
      );

  /// Opens the attendance sheet for a shift instance (issue #249,
  /// `GET /api/people/shift-instances/:id/attendance-sheet`). Pre-fills it
  /// from the roster the first time it is opened **by a caller who holds an
  /// edit Grant reaching the shift's Org Unit** (or is an administrator);
  /// every later call reads the same rows back, exactly as `attendance.js`'s
  /// own `getAttendanceSheet` documents. A caller with only a read Grant (or
  /// none) opening a shift instance with no sheet yet gets back
  /// `started: false`, `sheet: null`, `records: []` — the read succeeds, but
  /// nothing is created: starting a sheet is recording, and recording needs
  /// an edit Grant (ADR-0040). Once a sheet has been started by someone who
  /// could, any caller who can see the Site reads it back in full
  /// (`started: true`) regardless of their own write scope.
  Future<AttendanceSheetPage> fetchAttendanceSheet(String accessToken, String shiftInstanceId) async {
    final path = '/api/people/shift-instances/$shiftInstanceId/attendance-sheet';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      final sheetJson = body['sheet'] as Map<String, dynamic>?;
      return AttendanceSheetPage(
        started: body['started'] == true,
        sheet: sheetJson == null ? null : AttendanceSheet.fromJson(sheetJson),
        records: [
          for (final record in body['records'] as List<dynamic>)
            AttendanceRecord.fromJson(record as Map<String, dynamic>),
        ],
      );
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// Confirms the sheet (issue #249, ADR-0040,
  /// `POST .../attendance-sheet/confirm`) — sets `confirmedAt` and the
  /// confirming Account. Needs an edit Grant reaching the shift instance's
  /// Org Unit, or the administrator role.
  Future<AttendanceSheet> confirmAttendanceSheet(String accessToken, String shiftInstanceId) async {
    final path = '/api/people/shift-instances/$shiftInstanceId/attendance-sheet/confirm';
    final response = await _send(
      () => _client.post(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return AttendanceSheet.fromJson(body['sheet'] as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// Marks a row's exception, changes its minutes, or corrects it after
  /// confirmation (issue #249, ADR-0040,
  /// `PATCH .../attendance-records/:recordId`). [changes] is sent exactly as
  /// given — only the keys actually present are touched, the same
  /// `hasOwnProperty` contract [updateSkill] documents.
  Future<AttendanceRecord> updateAttendanceRecord(
    String accessToken,
    String shiftInstanceId,
    String recordId,
    Map<String, Object?> changes,
  ) async {
    final path = '/api/people/shift-instances/$shiftInstanceId/attendance-records/$recordId';
    final response = await _send(
      () => _client.patch(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode(changes),
      ),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return AttendanceRecord.fromJson(body['record'] as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// Adds a stand-in from the Directory (issue #249, ADR-0040,
  /// `POST .../attendance-records`) — any active Employee not already on the
  /// sheet. A departed Employee is refused (400); an Employee already on the
  /// sheet is refused (409, `attendance_records_unique`).
  Future<AttendanceRecord> addAttendanceStandIn(
    String accessToken,
    String shiftInstanceId, {
    required String employeeId,
  }) async {
    final path = '/api/people/shift-instances/$shiftInstanceId/attendance-records';
    final response = await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({'employeeId': employeeId}),
      ),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return AttendanceRecord.fromJson(body['record'] as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// Removes a row from the sheet (issue #249, ADR-0040,
  /// `DELETE .../attendance-records/:recordId`) — someone who was never
  /// actually rostered. Returns nothing: the real route answers 204.
  Future<void> removeAttendanceRecord(
    String accessToken,
    String shiftInstanceId,
    String recordId,
  ) async {
    final path = '/api/people/shift-instances/$shiftInstanceId/attendance-records/$recordId';
    await _send(
      () => _client.delete(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
  }

  /// The absence reason catalogue (issue #249,
  /// `GET /api/people/absence-reasons`) — an open read, mirroring
  /// [fetchSkills]/[fetchJobRoles] exactly: shared reference data every Site
  /// draws from.
  ///
  /// [requestable] narrows to the leave types an Employee may ask for (issue
  /// #265, `?requestable=true`).
  Future<List<AbsenceReason>> fetchAbsenceReasons(String accessToken, {bool requestable = false}) async {
    const path = '/api/people/absence-reasons';
    final uri = Uri.parse(path).replace(queryParameters: requestable ? {'requestable': 'true'} : null);
    final response = await _send(
      () => _client.get(uri, headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final reason in body['absenceReasons'] as List<dynamic>)
          AbsenceReason.fromJson(reason as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// A production day's shift instances at one Org Unit (issue #249,
  /// `GET /api/people/org-units/:id/shift-instances?date=...`) — the
  /// Attendance picker's own listing, so a supervisor can find the sheet
  /// they mean to open (there being no shift calendar Screen to link from
  /// yet — #250 is the worklist that will do that job properly).
  Future<List<ShiftInstanceSummary>> fetchShiftInstances(
    String accessToken,
    String orgUnitId, {
    required String date,
  }) async {
    final path = '/api/people/org-units/$orgUnitId/shift-instances';
    final uri = Uri.parse(path).replace(queryParameters: {'date': date});
    final response = await _send(
      () => _client.get(uri, headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final shiftInstance in body['shiftInstances'] as List<dynamic>)
          ShiftInstanceSummary.fromJson(shiftInstance as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// The attendance-to-confirm worklist (issue #250,
  /// `GET /api/people/attendance-to-confirm`) — past shift instances whose
  /// sheet is missing or unconfirmed, oldest first, restricted server-side to
  /// the Org Units this caller's own edit Grants reach (or, for an
  /// administrator, every Site's list — `attendance-routes.js`'s own header).
  /// [orgUnitId] narrows further to one Org Unit and everything beneath it;
  /// [from]/[to] narrow by production day. All three are optional filters on
  /// top of that server-side scope, not a replacement for it.
  Future<List<AttendanceToConfirmEntry>> fetchAttendanceToConfirm(
    String accessToken, {
    String? orgUnitId,
    String? from,
    String? to,
  }) async {
    const path = '/api/people/attendance-to-confirm';
    final queryParameters = <String, String>{
      'orgUnitId': ?orgUnitId,
      'from': ?from,
      'to': ?to,
    };
    final uri = Uri.parse(path).replace(queryParameters: queryParameters.isEmpty ? null : queryParameters);
    final response = await _send(
      () => _client.get(uri, headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final entry in body['entries'] as List<dynamic>)
          AttendanceToConfirmEntry.fromJson(entry as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// An Employee's confirmed worked hours across a date window (issue #263,
  /// `GET /api/people/employees/:employeeId/work-hours`) — day by day plus
  /// totals, built server-side only from *confirmed* attendance sheets. An
  /// open read, the same deliberate openness as the rest of the Employee
  /// directory (ADR-0009). [from]/[to] are optional `YYYY-MM-DD` bounds; with
  /// neither, the server returns every confirmed day it knows.
  Future<EmployeeWorkedHours> fetchEmployeeWorkedHours(
    String accessToken,
    String employeeId, {
    String? from,
    String? to,
  }) async {
    const path = '/api/people/employees';
    final queryParameters = <String, String>{
      'from': ?from,
      'to': ?to,
    };
    final uri = Uri.parse('$path/$employeeId/work-hours').replace(
      queryParameters: queryParameters.isEmpty ? null : queryParameters,
    );
    final response = await _send(
      () => _client.get(uri, headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      return EmployeeWorkedHours.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// The Training record register (issue #287,
  /// `GET /api/people/training`), newest first. [orgUnitId] narrows to that
  /// Org Unit and everything beneath it (the server does the "beneath");
  /// [from]/[to] narrow by the day the training was given. The server shows a
  /// draft only to a caller who could send it, and caps the list (ADR-0026):
  /// [TrainingRegister.truncated] says so.
  Future<TrainingRegister> fetchTrainingRecords(
    String accessToken, {
    String? orgUnitId,
    String? from,
    String? to,
  }) async {
    const path = '/api/people/training';
    final queryParameters = <String, String>{
      'orgUnitId': ?orgUnitId,
      'from': ?from,
      'to': ?to,
    };
    final uri = Uri.parse(path).replace(queryParameters: queryParameters.isEmpty ? null : queryParameters);
    final response = await _send(
      () => _client.get(uri, headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return TrainingRegister(
        records: [
          for (final record in body['trainingRecords'] as List<dynamic>)
            TrainingRecord.fromJson(record as Map<String, dynamic>),
        ],
        truncated: body['truncated'] == true,
      );
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// One Training record (`GET /api/people/training/:id`). A 404 reads
  /// `Training record not found` — also what a draft the caller could not
  /// send answers.
  Future<TrainingRecord> fetchTrainingRecord(String accessToken, String id) async {
    final path = '/api/people/training/$id';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return TrainingRecord.fromJson(body['trainingRecord'] as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// Raises a Training record (`POST /api/people/training`). It starts as a
  /// draft. A refusal (400/403/404) carries the server's `message`.
  Future<TrainingRecord> raiseTrainingRecord(
    String accessToken, {
    required String orgUnitId,
    required String title,
    required String trainedOn,
    required double durationHours,
    String? trainerEmployeeId,
    String? objective,
  }) async {
    const path = '/api/people/training';
    final body = <String, Object?>{
      'orgUnitId': orgUnitId,
      'title': title,
      'trainedOn': trainedOn,
      'durationHours': durationHours,
    };
    if (trainerEmployeeId != null) body['trainerEmployeeId'] = trainerEmployeeId;
    if (objective != null) body['objective'] = objective;
    final response = await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode(body),
      ),
      path,
    );
    try {
      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      return TrainingRecord.fromJson(decoded['trainingRecord'] as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// Corrects a Training record's own facts
  /// (`PATCH /api/people/training/:id`, issue #291): a full restatement, so
  /// every fact is sent and a trainer or objective left null is cleared. Allowed
  /// on a draft and a sent record alike. Answers the whole record. A refusal
  /// (400/403/404) carries the server's `message`.
  Future<TrainingRecord> correctTrainingRecord(
    String accessToken,
    String recordId, {
    required String title,
    required String trainedOn,
    required double durationHours,
    String? trainerEmployeeId,
    String? objective,
  }) async {
    final path = '/api/people/training/$recordId';
    final response = await _send(
      () => _client.patch(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({
          'title': title,
          'trainedOn': trainedOn,
          'durationHours': durationHours,
          'trainerEmployeeId': trainerEmployeeId,
          'objective': objective,
        }),
      ),
      path,
    );
    return _trainingRecordFrom(response.body);
  }

  /// Discards a draft Training record (`DELETE /api/people/training/:id`,
  /// issue #291), its Trainees with it. Answers 204. A sent record is a 409
  /// whose `message` says why.
  Future<void> discardTrainingRecord(String accessToken, String recordId) async {
    final path = '/api/people/training/$recordId';
    await _send(
      () => _client.delete(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
  }

  /// Adds one Employee to a Training record's Trainees, draft or sent
  /// (`POST /api/people/training/:id/trainees`). Answers the whole record,
  /// Trainees included. A refusal (403/404/409) carries the server's `message`.
  Future<TrainingRecord> addTrainee(String accessToken, String recordId, String employeeId) async {
    final path = '/api/people/training/$recordId/trainees';
    final response = await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({'employeeId': employeeId}),
      ),
      path,
    );
    return _trainingRecordFrom(response.body);
  }

  /// Takes one Trainee off a Training record, draft or sent, answered or not
  /// (`DELETE /api/people/training/:id/trainees/:traineeId`). Answers the
  /// whole record, Trainees included.
  Future<TrainingRecord> removeTrainee(String accessToken, String recordId, String traineeId) async {
    final path = '/api/people/training/$recordId/trainees/$traineeId';
    final response = await _send(
      () => _client.delete(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    return _trainingRecordFrom(response.body);
  }

  /// Sets or clears how the trainer evaluated one Trainee
  /// (`PATCH /api/people/training/:id/trainees/:traineeId`, issue #290):
  /// [evaluation] is `paper`, `job_training` or null to clear it. Allowed on a
  /// sent record too. Answers the whole record.
  Future<TrainingRecord> setTraineeEvaluation(
    String accessToken,
    String recordId,
    String traineeId,
    String? evaluation,
  ) async {
    final path = '/api/people/training/$recordId/trainees/$traineeId';
    final response = await _send(
      () => _client.patch(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({'evaluation': evaluation}),
      ),
      path,
    );
    return _trainingRecordFrom(response.body);
  }

  /// Sends a draft Training record (`POST /api/people/training/:id/send`),
  /// asking every Trainee on it at once. Answers the whole record. An
  /// incomplete record is a 409 whose `message` says what it still lacks, in
  /// the server's own words; a second send is a 409 too.
  Future<TrainingRecord> sendTrainingRecord(String accessToken, String recordId) async {
    final path = '/api/people/training/$recordId/send';
    final response = await _send(
      () => _client.post(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    return _trainingRecordFrom(response.body);
  }

  /// The caller's own outstanding answers
  /// (`GET /api/people/training/to-confirm`), oldest sent first. An Account
  /// linked to no Employee gets an empty list.
  Future<List<TrainingToConfirm>> fetchTrainingToConfirm(String accessToken) async {
    const path = '/api/people/training/to-confirm';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final row in body['trainingToConfirm'] as List<dynamic>)
          TrainingToConfirm.fromJson(row as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// A Trainee's own answer (`POST /api/people/training/trainees/:traineeId/answer`),
  /// `confirmed` or `declined`. [traineeId] is the Trainee row's id. Answers
  /// the whole record. Answering for anybody else is a 403 with the server's
  /// `message`. [signature] (issue #318) is what the answer is signed with:
  /// the Signature the Trainee keeps, a stroke drawn now, or none (the
  /// default). A decline never carries one.
  Future<TrainingRecord> answerTrainee(
    String accessToken,
    String traineeId,
    String answer, {
    TrainingAnswerSignature signature = const NoAnswerSignature(),
  }) async {
    final path = '/api/people/training/trainees/$traineeId/answer';
    final response = await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({'answer': answer, 'signature': ?signature.toJson()}),
      ),
      path,
    );
    return _trainingRecordFrom(response.body);
  }

  /// The image applied to a Trainee's answer
  /// (`GET /api/people/training/trainees/:traineeId/signature`, issue #318) as
  /// PNG bytes, or null where none was applied (404).
  Future<Uint8List?> fetchTraineeSignature(String accessToken, String traineeId) async {
    final path = '/api/people/training/trainees/$traineeId/signature';
    try {
      final response = await _send(
        () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
        path,
      );
      return response.bodyBytes;
    } on PeopleApiException catch (error) {
      if (error.statusCode == 404) return null;
      rethrow;
    }
  }

  /// The privacy notice's facts without signing in
  /// (`GET /api/auth/privacy-notice`): the sign-in Screen links to it, so it
  /// carries no token.
  Future<PrivacyNotice> fetchPublicPrivacyNotice() => _fetchPrivacyNotice('/api/auth/privacy-notice', null);

  /// The same facts for a signed-in caller (`GET /api/people/privacy-notice`).
  Future<PrivacyNotice> fetchPrivacyNotice(String accessToken) =>
      _fetchPrivacyNotice('/api/people/privacy-notice', accessToken);

  /// Whether the caller has acknowledged the current notice version
  /// (`GET /api/people/privacy-notice/acknowledgement`). A failed read throws;
  /// the caller decides what that means.
  Future<bool> fetchPrivacyNoticeAcknowledged(String accessToken) async {
    const path = '/api/people/privacy-notice/acknowledgement';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return body['acknowledged'] == true;
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// Acknowledges [version] of the notice (`POST .../acknowledgement`): 200 when
  /// done (idempotent), a [PeopleApiException] with status 409 when [version] is
  /// no longer the current one.
  Future<void> acknowledgePrivacyNotice(String accessToken, int version) async {
    const path = '/api/people/privacy-notice/acknowledgement';
    await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({'version': version}),
      ),
      path,
    );
  }

  /// Saves the notice's facts (`PUT /api/people/privacy-notice`, needs
  /// `ADM_ACCOUNTS_CHANGE`) and returns the notice as stored. [body] is the
  /// partial body the API accepts; a refusal (400) throws with its message.
  Future<PrivacyNotice> updatePrivacyNotice(String accessToken, Map<String, Object?> body) async {
    const path = '/api/people/privacy-notice';
    final response = await _send(
      () => _client.put(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode(body),
      ),
      path,
    );
    try {
      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      return PrivacyNotice.fromJson(decoded['notice'] as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  Future<PrivacyNotice> _fetchPrivacyNotice(String path, String? accessToken) async {
    final response = await _send(
      () => _client.get(
        Uri.parse(path),
        headers: accessToken == null ? const <String, String>{} : {'authorization': 'Bearer $accessToken'},
      ),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return PrivacyNotice.fromJson(body['notice'] as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// The caller's own current Signature image (`GET /api/people/me/signature`,
  /// issue #317) as PNG bytes, or null when none is kept — or when the Account
  /// is linked to no Employee, which the server answers the same way (404).
  Future<Uint8List?> fetchMySignature(String accessToken) async {
    const path = '/api/people/me/signature';
    try {
      final response = await _send(
        () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
        path,
      );
      return response.bodyBytes;
    } on PeopleApiException catch (error) {
      if (error.statusCode == 404) return null;
      rethrow;
    }
  }

  /// Keeps [png] as the caller's own Signature (`PUT /api/people/me/signature`),
  /// superseding the one kept before it. [origin] is `upload` for a picture
  /// the person chose and `on_screen` for one drawn on the pad.
  Future<void> keepMySignature(String accessToken, Uint8List png, {String origin = 'upload'}) async {
    const path = '/api/people/me/signature';
    await _send(
      () => _client.put(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({'image': base64Encode(png), 'origin': origin}),
      ),
      path,
    );
  }

  /// Removes the caller's own Signature (`DELETE /api/people/me/signature`):
  /// the server supersedes it and keeps the row.
  Future<void> removeMySignature(String accessToken) async {
    const path = '/api/people/me/signature';
    await _send(
      () => _client.delete(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
  }

  /// An Employee's current Signature as an administrator sees it
  /// (`GET /api/people/employees/:id/signature/details`, then the image at
  /// `/signature`, issue #320), or null when none is kept (404).
  Future<EmployeeSignature?> fetchEmployeeSignature(String accessToken, String employeeId) async {
    final path = '/api/people/employees/$employeeId/signature';
    final headers = {'authorization': 'Bearer $accessToken'};
    try {
      final details = await _send(() => _client.get(Uri.parse('$path/details'), headers: headers), '$path/details');
      final image = await _send(() => _client.get(Uri.parse(path), headers: headers), path);
      final body = jsonDecode(details.body) as Map<String, dynamic>;
      return EmployeeSignature.fromDetailsJson(body['signature'] as Map<String, dynamic>, image.bodyBytes);
    } on PeopleApiException catch (error) {
      if (error.statusCode == 404) return null;
      rethrow;
    }
  }

  /// Keeps [png] as the Signature of an Employee who holds no Account
  /// (`PUT /api/people/employees/:id/signature`, issue #320). The server
  /// answers 409 once the Employee holds an Account of their own.
  Future<void> keepEmployeeSignature(
    String accessToken,
    String employeeId,
    Uint8List png, {
    String origin = 'upload',
  }) async {
    final path = '/api/people/employees/$employeeId/signature';
    await _send(
      () => _client.put(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({'image': base64Encode(png), 'origin': origin}),
      ),
      path,
    );
  }

  /// Removes an Employee's Signature (`DELETE /api/people/employees/:id/signature`).
  Future<void> removeEmployeeSignature(String accessToken, String employeeId) async {
    final path = '/api/people/employees/$employeeId/signature';
    await _send(
      () => _client.delete(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
  }

  /// The identified Employee's own outstanding answers at the shared floor
  /// device (`GET /api/maintenance/floor/training/to-confirm`, issue #293):
  /// only the records whose Org Unit the device reaches. The device credential
  /// and the individual identification stand where an Account's bearer token
  /// stands on [fetchTrainingToConfirm].
  Future<List<TrainingToConfirm>> fetchFloorTrainingToConfirm(
    String deviceCredential,
    String identification,
  ) async {
    const path = '/api/maintenance/floor/training/to-confirm';
    final response = await _send(
      () => _client.get(
        Uri.parse(path),
        headers: {'x-floor-device': deviceCredential, 'x-technician-identification': identification},
      ),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final row in body['trainingToConfirm'] as List<dynamic>)
          TrainingToConfirm.fromJson(row as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// The identified Employee's own current Signature image at the shared floor
  /// device (`GET /api/maintenance/floor/signature`, issue #319) as PNG bytes,
  /// or null when none is kept (404). Read-only: a device never keeps one.
  Future<Uint8List?> fetchFloorSignature(String deviceCredential, String identification) async {
    const path = '/api/maintenance/floor/signature';
    try {
      final response = await _send(
        () => _client.get(
          Uri.parse(path),
          headers: {'x-floor-device': deviceCredential, 'x-technician-identification': identification},
        ),
        path,
      );
      return response.bodyBytes;
    } on PeopleApiException catch (error) {
      if (error.statusCode == 404) return null;
      rethrow;
    }
  }

  /// A Trainee's own answer given at the shared floor device (`POST
  /// /api/maintenance/floor/training/trainees/:traineeId/answer`, issue #293):
  /// the same write as [answerTrainee] through the other door, with the same
  /// optional [signature] (issue #319).
  Future<TrainingRecord> answerFloorTrainee(
    String deviceCredential,
    String identification,
    String traineeId,
    String answer, {
    TrainingAnswerSignature signature = const NoAnswerSignature(),
  }) async {
    final path = '/api/maintenance/floor/training/trainees/$traineeId/answer';
    final response = await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {
          'x-floor-device': deviceCredential,
          'x-technician-identification': identification,
          'content-type': 'application/json',
        },
        body: jsonEncode({'answer': answer, 'signature': ?signature.toJson()}),
      ),
      path,
    );
    return _trainingRecordFrom(response.body);
  }

  // -------------------------------------------------------------------------
  // The floor door onto an Assessment (issue #588, ADR-0068, slice 5). Two
  // credentials, and which one goes where is the point: the 120-second
  // identification lists and starts; the sitting token minted by the start
  // carries every later request, because a paper runs longer than that window.
  // -------------------------------------------------------------------------

  static const String _floorAssessments = '/api/maintenance/floor/assessments';

  /// The identified Employee's open Attempts the device reaches
  /// (`GET /api/maintenance/floor/assessments/mine`).
  Future<List<AssessmentAttempt>> fetchFloorAssessments(
    String deviceCredential,
    String identification,
  ) async {
    const path = '$_floorAssessments/mine';
    final response = await _send(
      () => _client.get(
        Uri.parse(path),
        headers: {'x-floor-device': deviceCredential, 'x-technician-identification': identification},
      ),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final attempt in (body['attempts'] as List<dynamic>? ?? const []))
          AssessmentAttempt.fromJson(attempt as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// Starts, or resumes, the Attempt (`POST .../:attemptId/start`) behind a live
  /// identification. Idempotent: a repeat returns the same paper and deadline
  /// with a new sitting token, and the old one stops working.
  Future<FloorAssessmentStart> startFloorAssessment(
    String deviceCredential,
    String identification,
    String attemptId,
  ) async {
    final path = '$_floorAssessments/$attemptId/start';
    final response = await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'x-floor-device': deviceCredential, 'x-technician-identification': identification},
      ),
      path,
    );
    try {
      return FloorAssessmentStart.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  Map<String, String> _sittingHeaders(String deviceCredential, String sittingToken) => {
        'x-floor-device': deviceCredential,
        'x-assessment-sitting': sittingToken,
      };

  /// The same paper on a refresh (`GET .../:attemptId`), under the sitting token.
  Future<AssessmentPaper> fetchFloorAssessmentPaper(
    String deviceCredential,
    String sittingToken,
    String attemptId,
  ) async {
    final path = '$_floorAssessments/$attemptId';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: _sittingHeaders(deviceCredential, sittingToken)),
      path,
    );
    return _assessmentPaperFrom(response);
  }

  /// Saves one Answer (`PATCH .../:attemptId/answers/:position`): an Option, an
  /// Other answer, or neither for a blank. An emptied Other field is a blank body,
  /// never `otherText: ''`.
  Future<AssessmentPaper> saveFloorAssessmentAnswer(
    String deviceCredential,
    String sittingToken,
    String attemptId,
    int position, {
    String? chosenOption,
    String? otherText,
  }) async {
    final path = '$_floorAssessments/$attemptId/answers/$position';
    final response = await _send(
      () => _client.patch(
        Uri.parse(path),
        headers: {..._sittingHeaders(deviceCredential, sittingToken), 'content-type': 'application/json'},
        body: jsonEncode({
          'chosenOption': ?chosenOption,
          'otherText': ?otherText,
        }),
      ),
      path,
    );
    return _assessmentPaperFrom(response);
  }

  /// Submits the Attempt (`POST .../:attemptId/submit`).
  Future<AssessmentPaper> submitFloorAssessment(
    String deviceCredential,
    String sittingToken,
    String attemptId,
  ) async {
    final path = '$_floorAssessments/$attemptId/submit';
    final response = await _send(
      () => _client.post(Uri.parse(path), headers: _sittingHeaders(deviceCredential, sittingToken)),
      path,
    );
    return _assessmentPaperFrom(response);
  }

  /// The result (`GET .../:attemptId/result`): 409 until the Attempt is marked.
  Future<AssessmentResult> fetchFloorAssessmentResult(
    String deviceCredential,
    String sittingToken,
    String attemptId,
  ) async {
    final path = '$_floorAssessments/$attemptId/result';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: _sittingHeaders(deviceCredential, sittingToken)),
      path,
    );
    try {
      return AssessmentResult.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  static TrainingRecord _trainingRecordFrom(String responseBody) {
    try {
      final decoded = jsonDecode(responseBody) as Map<String, dynamic>;
      return TrainingRecord.fromJson(decoded['trainingRecord'] as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// The leave requests the caller may see (issue #265,
  /// `GET /api/people/leave-requests?view=mine|to-decide`), newest first.
  Future<List<LeaveRequest>> fetchLeaveRequests(
    String accessToken, {
    required LeaveRequestView view,
    String? status,
  }) async {
    const path = '/api/people/leave-requests';
    final uri = Uri.parse(path).replace(queryParameters: {'view': view.wire, 'status': ?status});
    final response = await _send(
      () => _client.get(uri, headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final request in body['leaveRequests'] as List<dynamic>)
          LeaveRequest.fromJson(request as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// Asks for leave (issue #265, `POST /api/people/leave-requests`) for the
  /// caller's own Employee. A refusal (400/403/409) carries the server's
  /// `message`, which the exception exposes.
  Future<LeaveRequest> submitLeaveRequest(
    String accessToken, {
    required String absenceReasonId,
    required String startsOn,
    required String endsOn,
    String? note,
  }) =>
      _leaveRequestWrite(
        accessToken,
        '/api/people/leave-requests',
        {'absenceReasonId': absenceReasonId, 'startsOn': startsOn, 'endsOn': endsOn, 'note': ?note},
      );

  /// Approves a pending leave request, with an optional note.
  Future<LeaveRequest> approveLeaveRequest(String accessToken, String id, {String? note}) =>
      _leaveRequestWrite(accessToken, '/api/people/leave-requests/$id/approve', {'note': ?note});

  /// Rejects a pending leave request, with an optional note.
  Future<LeaveRequest> rejectLeaveRequest(String accessToken, String id, {String? note}) =>
      _leaveRequestWrite(accessToken, '/api/people/leave-requests/$id/reject', {'note': ?note});

  /// Cancels a leave request.
  Future<LeaveRequest> cancelLeaveRequest(String accessToken, String id) =>
      _leaveRequestWrite(accessToken, '/api/people/leave-requests/$id/cancel', const {});

  Future<LeaveRequest> _leaveRequestWrite(
    String accessToken,
    String path,
    Map<String, Object?> body,
  ) async {
    final response = await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode(body),
      ),
      path,
    );
    try {
      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      return LeaveRequest.fromJson(decoded['leaveRequest'] as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// Admits an Account: sets its role and its Grants in one act
  /// (`POST /api/people/accounts/:id/approval`, administrator only). The
  /// server writes both in one transaction, so no Account is observably left
  /// with a new role and the old Grants, or the reverse.
  ///
  /// [grants] is the *whole* Grant set the Account will hold, not an addition
  /// to one: `approveAccount` deletes every existing row and re-inserts this
  /// list (`backend/src/modules/people/service.js`), so an empty list means
  /// "no Grants at all", which is exactly right for an administrator. Each
  /// entry is `{'orgUnitId': <id>, 'canWrite': <bool>}`; the id is sent as the
  /// string the API answered with, which is what `parseId` accepts and what
  /// BIGINT columns come back as over JSON.
  ///
  /// `expectedApprovalStatus` is the same precondition [rejectPendingAccount]
  /// sends, for the same reason: a 409 rather than a silent overwrite of a
  /// decision another administrator made while this queue was on screen.
  ///
  /// [expectedApprovalStatus] is required, not defaulted to `'pending'`, so
  /// this one method can serve both admitting a pending Account and
  /// correcting an already-admitted one (issue #36): the precondition is
  /// whichever standing the caller actually read the Account at.
  ///
  /// [employeeId] confirms the Approval queue's own suggestion, or names a
  /// different Employee outright (issue #116, ADR-0022) — left null, no
  /// `employeeId` key is sent at all, which `approveAccount` (service.js)
  /// treats as "leave whatever link this Account already holds untouched",
  /// not as "clear it": a plain Approval with no Employee chosen (the
  /// head-office Account, the integration Account) is ordinary, not an
  /// error, and never overwrites a link a correction set earlier.
  Future<void> admitAccount(
    String accessToken, {
    required String accountId,
    required String role,
    required String expectedApprovalStatus,
    List<Map<String, Object?>> grants = const [],
    String? employeeId,
  }) async {
    await _send(
      () => _client.post(
        Uri.parse('/api/people/accounts/$accountId/approval'),
        headers: {
          'authorization': 'Bearer $accessToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({
          'role': role,
          'grants': grants,
          'expectedApprovalStatus': expectedApprovalStatus,
          'employeeId': ?employeeId,
        }),
      ),
      '/api/people/accounts/$accountId/approval',
    );
  }

  /// Corrects, or clears, an Account's Employee link afterwards
  /// (`PUT /api/people/accounts/:id/employee`, administrator only, issue
  /// #116, ADR-0022) — the route [admitAccount]'s optional `employeeId` is
  /// not: that one leaves an untouched link alone when omitted, this one
  /// always carries the key, since `setAccountEmployee` (service.js) 400s
  /// without it. [employeeId] null clears the link; a value sets or moves it.
  /// Refuses an administrator acting on their own Account (403, ADR-0013),
  /// the same self-action refusal [admitAccount] and [setAccountActive]
  /// already carry for their own routes.
  Future<void> setAccountEmployee(
    String accessToken, {
    required String accountId,
    required String? employeeId,
  }) async {
    final path = '/api/people/accounts/$accountId/employee';
    await _send(
      () => _client.put(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({'employeeId': employeeId}),
      ),
      path,
    );
  }

  /// An administrator sets another Account's password (`POST
  /// /api/people/accounts/:id/password`, issue #270). Refuses an administrator
  /// acting on their own Account (403, ADR-0013), a password under
  /// [minimumPasswordLength] (400) and an unknown Account (404) — the
  /// server's `message` is what the caller shows.
  Future<void> resetAccountPassword(
    String accessToken, {
    required String accountId,
    required String password,
  }) async {
    final path = '/api/people/accounts/$accountId/password';
    await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({'password': password}),
      ),
      path,
    );
  }

  /// The signed-in person changes their own password (`PUT
  /// /api/people/me/password`, issue #270). A wrong current password is a 400,
  /// not a 401: the person stays signed in, and the server's `message` is
  /// what the caller shows.
  Future<void> changeOwnPassword(
    String accessToken, {
    required String currentPassword,
    required String newPassword,
  }) async {
    const path = '/api/people/me/password';
    await _send(
      () => _client.put(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({'currentPassword': currentPassword, 'newPassword': newPassword}),
      ),
      path,
    );
  }

  /// The shortest password the server accepts (issue #270) — only used to
  /// pre-check, the server's own refusal stays authoritative.
  static const int minimumPasswordLength = 8;

  /// Every Account the server knows about (`GET /api/people/accounts`,
  /// administrator only), each carrying the decision made about it and the
  /// whole Grant set it currently holds. Nothing is filtered here: which of
  /// these rows a Screen shows is the Screen's business.
  Future<List<ManagedAccount>> fetchAccounts(String accessToken) async {
    final response = await _send(
      () => _client.get(
        Uri.parse('/api/people/accounts'),
        headers: {'authorization': 'Bearer $accessToken'},
      ),
      '/api/people/accounts',
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final account in body['accounts'] as List<dynamic>)
          _managedAccountFrom(account as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  static ManagedAccount _managedAccountFrom(Map<String, dynamic> account) {
    final grants = account['grants'];
    return ManagedAccount(
      id: account['id'].toString(),
      email: account['email'] as String,
      displayName: account['displayName'] as String? ?? account['email'] as String,
      role: account['role'] as String,
      isActive: account['isActive'] == true,
      approvalStatus: account['approvalStatus'] as String,
      createdAt: DateTime.parse(account['createdAt'] as String),
      // The bare id only (issue #116) — `listAccounts` (service.js) answers
      // `toAccount`'s own shape, which carries no Employee number or display
      // name alongside it. `AccountsBloc` resolves [linkedEmployee] itself,
      // against the Directory it reads alongside this list.
      employeeId: account['employeeId']?.toString(),
      grants: [
        if (grants is List<dynamic>)
          for (final grant in grants.whereType<Map<String, dynamic>>())
            AccountGrant(
              orgUnitId: grant['orgUnitId'].toString(),
              parentId: grant['parentId']?.toString(),
              code: grant['code'] as String,
              name: grant['name'] as String,
              unitType: grant['unitType'] as String,
              siteId: grant['siteId'].toString(),
              siteName: grant['siteName'] as String,
              canWrite: grant['canWrite'] == true,
              // Quality authority (issue #204, ADR-0035): the Accounts Screen
              // shows it per Grant, and the correction dialog seeds the
              // picker's checkbox from it.
              qualityAuthority: grant['qualityAuthority'] == true,
              // Safety authority (issue #225, ADR-0035 applied a second
              // time) — the same shape as qualityAuthority above.
              safetyAuthority: grant['safetyAuthority'] == true,
            ),
      ],
    );
  }

  /// Deactivates or reactivates an admitted Account
  /// (`PATCH /api/people/accounts/:id`, administrator only). Not a deletion:
  /// the Account, its role and its Grants all stay exactly as they were, and
  /// the same call puts it back. The server refuses this for an Account that
  /// is not `approved` — a pending or rejected one is admitted through
  /// [admitAccount] instead.
  Future<void> setAccountActive(
    String accessToken, {
    required String accountId,
    required bool isActive,
  }) async {
    await _send(
      () => _client.patch(
        Uri.parse('/api/people/accounts/$accountId'),
        headers: {
          'authorization': 'Bearer $accessToken',
          'content-type': 'application/json',
        },
        body: jsonEncode({'isActive': isActive}),
      ),
      '/api/people/accounts/$accountId',
    );
  }

  // -------------------------------------------------------------------------
  // The cost catalogues (issue #252) — the prices the baseline's cost views
  // already resolve through `resolve_cost_rate` and `product_standard_cost`.
  // Both are administrator-only to write and readable by any active Account,
  // the shape [fetchJobRoles]/[createJobRole] above already keep; what is
  // different is that both are versioned, so a new amount for a new period is
  // its own call ([reviseCostRate]/[reviseProductCost]) rather than a PATCH.
  // -------------------------------------------------------------------------

  /// The cost rate catalogue (`GET /api/people/cost-rates`), history included
  /// — a closed period is what makes a historical cost reproducible, so the
  /// server sends every row and the Screen shows each with its effective dates.
  Future<List<CostRate>> fetchCostRates(String accessToken) async {
    const path = '/api/people/cost-rates';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final rate in body['costRates'] as List<dynamic>)
          CostRate.fromJson(rate as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// Everything a rate may be scoped to (`GET /api/people/cost-rates/scopes`) —
  /// Sites, Org Units, Assets and cost centres in one list, each carrying its
  /// own scope type, so the form picks a scope rather than typing an id
  /// (ADR-0023).
  Future<List<CostRateScope>> fetchCostRateScopes(String accessToken) async {
    const path = '/api/people/cost-rates/scopes';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final scope in body['scopes'] as List<dynamic>)
          CostRateScope.fromJson(scope as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// Adds a cost rate (`POST /api/people/cost-rates`, administrator only).
  /// [body] is sent as given — the form assembles it, so an optional
  /// `effectiveTo` or `note` is simply absent rather than sent as null.
  Future<void> createCostRate(String accessToken, Map<String, Object?> body) async {
    const path = '/api/people/cost-rates';
    await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode(body),
      ),
      path,
    );
  }

  /// Corrects a cost rate in place, or closes one by setting `effectiveTo`
  /// (`PATCH /api/people/cost-rates/:id`, administrator only). [changes] is
  /// sent exactly as given — only the keys actually present are touched,
  /// mirroring `updateCostRate`'s (cost-rates.js) own `hasOwnProperty`
  /// contract, the same discipline [updateJobRole] keeps.
  Future<void> updateCostRate(
    String accessToken,
    String id,
    Map<String, Object?> changes,
  ) async {
    final path = '/api/people/cost-rates/$id';
    await _send(
      () => _client.patch(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode(changes),
      ),
      path,
    );
  }

  /// A new amount from a date (`POST /api/people/cost-rates/:id/revision`,
  /// administrator only): closes the old row and opens a new one in one
  /// transaction, so the earlier period stays readable and still resolves.
  Future<void> reviseCostRate(String accessToken, String id, Map<String, Object?> body) async {
    final path = '/api/people/cost-rates/$id/revision';
    await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode(body),
      ),
      path,
    );
  }

  /// The product standard cost catalogue (`GET /api/people/product-costs`),
  /// history included — see [fetchCostRates].
  Future<List<ProductCost>> fetchProductCosts(String accessToken) async {
    const path = '/api/people/product-costs';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final cost in body['productCosts'] as List<dynamic>)
          ProductCost.fromJson(cost as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// The Products a standard cost may be recorded against
  /// (`GET /api/people/product-costs/products`) — the known set the form picks
  /// from (ADR-0023), the counterpart of [fetchCostRateScopes].
  Future<List<CostableProduct>> fetchCostableProducts(String accessToken) async {
    const path = '/api/people/product-costs/products';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final product in body['products'] as List<dynamic>)
          CostableProduct.fromJson(product as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// Adds a product standard cost (`POST /api/people/product-costs`,
  /// administrator only).
  Future<void> createProductCost(String accessToken, Map<String, Object?> body) async {
    const path = '/api/people/product-costs';
    await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode(body),
      ),
      path,
    );
  }

  /// Corrects a standard cost in place, or closes one
  /// (`PATCH /api/people/product-costs/:id`, administrator only).
  Future<void> updateProductCost(
    String accessToken,
    String id,
    Map<String, Object?> changes,
  ) async {
    final path = '/api/people/product-costs/$id';
    await _send(
      () => _client.patch(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode(changes),
      ),
      path,
    );
  }

  /// A new cost from a date
  /// (`POST /api/people/product-costs/:id/revision`, administrator only) — see
  /// [reviseCostRate].
  Future<void> reviseProductCost(String accessToken, String id, Map<String, Object?> body) async {
    final path = '/api/people/product-costs/$id/revision';
    await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode(body),
      ),
      path,
    );
  }

  /// One process's Question bank (`GET /api/people/assessment-questions`,
  /// issue #588): a page, the number of rows the filter matches and the number
  /// of active Questions in the process. The key and explanation come back
  /// null unless the caller may change this bank.
  Future<AssessmentQuestionPage> fetchAssessmentQuestions(
    String accessToken, {
    required String orgUnitId,
    String? q,
    bool includeInactive = false,
    int limit = 50,
    int offset = 0,
  }) async {
    const path = '/api/people/assessment-questions';
    final uri = Uri.parse(path).replace(queryParameters: {
      'orgUnitId': orgUnitId,
      if (q != null && q.isNotEmpty) 'q': q,
      if (includeInactive) 'includeInactive': 'true',
      'limit': '$limit',
      'offset': '$offset',
    });
    final response = await _send(
      () => _client.get(uri, headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      return AssessmentQuestionPage.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// Raises one Question (`POST /api/people/assessment-questions`). [body] is
  /// `orgUnitId`, `questionText`, `optionA/B/C`, `correctOption` and an
  /// optional `explanation`.
  Future<AssessmentQuestion> createAssessmentQuestion(
    String accessToken,
    Map<String, Object?> body,
  ) async {
    const path = '/api/people/assessment-questions';
    final response = await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode(body),
      ),
      path,
    );
    return _assessmentQuestionFrom(response);
  }

  /// Corrects one Question (`PATCH /api/people/assessment-questions/:id`): a
  /// full restatement of its own fields, never a partial change.
  Future<AssessmentQuestion> correctAssessmentQuestion(
    String accessToken,
    String id,
    Map<String, Object?> body,
  ) async {
    final path = '/api/people/assessment-questions/$id';
    final response = await _send(
      () => _client.patch(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode(body),
      ),
      path,
    );
    return _assessmentQuestionFrom(response);
  }

  /// Retires one Question (`DELETE /api/people/assessment-questions/:id`, 204).
  /// A Question is never removed from the bank, only taken out of future draws.
  Future<void> retireAssessmentQuestion(String accessToken, String id) async {
    final path = '/api/people/assessment-questions/$id';
    await _send(
      () => _client.delete(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
  }

  /// Files a whole paste (`POST /api/people/assessment-questions/bulk`),
  /// all-or-nothing: the number of Questions created. A refusal is a
  /// [PeopleApiException] whose [PeopleApiException.line] names the pasted
  /// line, and nothing was written.
  Future<int> bulkAssessmentQuestions(
    String accessToken, {
    required String orgUnitId,
    required String text,
  }) async {
    const path = '/api/people/assessment-questions/bulk';
    final response = await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({'orgUnitId': orgUnitId, 'text': text}),
      ),
      path,
    );
    try {
      return ((jsonDecode(response.body) as Map<String, dynamic>)['created'] as num).toInt();
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// The register (`GET /api/people/assessments`): number, title, process, paper
  /// size, due date, status and the four sitting counts, newest first. `mine`
  /// narrows to the Assessments the caller created.
  Future<AssessmentPage> fetchAssessments(
    String accessToken, {
    String? orgUnitId,
    String? status,
    bool mine = false,
    String? from,
    String? to,
    bool failed = false,
  }) async {
    const path = '/api/people/assessments';
    final uri = Uri.parse(path).replace(queryParameters: {
      'orgUnitId': ?orgUnitId,
      'status': ?status,
      if (mine) 'mine': 'true',
      'from': ?from,
      'to': ?to,
      if (failed) 'failed': 'true',
    });
    final response = await _send(
      () => _client.get(uri, headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    return _assessmentPageFrom(response);
  }

  /// One Assessment and every Attempt on it (`GET /api/people/assessments/:id`).
  Future<Assessment> fetchAssessment(String accessToken, String id) async {
    final path = '/api/people/assessments/$id';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    return _assessmentFrom(response);
  }

  /// Creates a draft (`POST /api/people/assessments`). [body] is `orgUnitId`,
  /// `title`, `questionCount` and optionally `minutes`, `passMark`,
  /// `attemptsAllowed`, `dueOn`.
  Future<Assessment> createAssessment(String accessToken, Map<String, Object?> body) async {
    const path = '/api/people/assessments';
    final response = await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode(body),
      ),
      path,
    );
    return _assessmentFrom(response);
  }

  /// Corrects a draft (`PATCH /api/people/assessments/:id`) — a full restatement
  /// of the six facts, refused once assigned.
  Future<Assessment> correctAssessment(
    String accessToken,
    String id,
    Map<String, Object?> body,
  ) async {
    final path = '/api/people/assessments/$id';
    final response = await _send(
      () => _client.patch(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode(body),
      ),
      path,
    );
    return _assessmentFrom(response);
  }

  /// Discards a draft (`DELETE /api/people/assessments/:id`, 204).
  Future<void> discardAssessment(String accessToken, String id) async {
    final path = '/api/people/assessments/$id';
    await _send(
      () => _client.delete(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
  }

  /// Assigns an Assessment (`POST /api/people/assessments/:id/assign`): one
  /// Attempt per Employee the group reaches, all-or-nothing. Answers the
  /// Assessment as it now stands, Attempts included.
  Future<Assessment> assignAssessment(
    String accessToken,
    String id, {
    List<String> orgUnitIds = const [],
    List<String> crewIds = const [],
    List<String> employeeIds = const [],
  }) async {
    final path = '/api/people/assessments/$id/assign';
    final response = await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({
          'orgUnitIds': orgUnitIds,
          'crewIds': crewIds,
          'employeeIds': employeeIds,
        }),
      ),
      path,
    );
    return _assessmentFrom(response);
  }

  /// Closes an Assessment (`POST /api/people/assessments/:id/close`): no new
  /// starts, no more people, no retakes.
  Future<Assessment> closeAssessment(String accessToken, String id) async {
    final path = '/api/people/assessments/$id/close';
    final response = await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken'},
      ),
      path,
    );
    return _assessmentFrom(response);
  }

  /// Cancels one Attempt that has not been started
  /// (`POST /api/people/assessment-attempts/:id/cancel`). [reason] is 3 to 2000
  /// characters, trimmed; the server refuses anything else.
  Future<void> cancelAssessmentAttempt(String accessToken, String id, String reason) async {
    final path = '/api/people/assessment-attempts/$id/cancel';
    await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({'reason': reason}),
      ),
      path,
    );
  }

  /// Allows one more sitting after a finished Attempt
  /// (`POST /api/people/assessment-attempts/:id/retake`, 201). Same [reason]
  /// rule as a cancellation.
  Future<void> retakeAssessmentAttempt(String accessToken, String id, String reason) async {
    final path = '/api/people/assessment-attempts/$id/retake';
    await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({'reason': reason}),
      ),
      path,
    );
  }

  /// Ends a running Attempt's sitting at its device
  /// (`POST /api/people/assessment-attempts/:id/end-sitting`).
  Future<void> endAssessmentSitting(String accessToken, String id) async {
    final path = '/api/people/assessment-attempts/$id/end-sitting';
    await _send(
      () => _client.post(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
  }

  /// How many Employees a group would reach, and how many of them have no Org
  /// Unit to answer to (`GET /api/people/assessments/assign-preview`).
  Future<AssignPreview> previewAssessmentAssignment(
    String accessToken, {
    List<String> orgUnitIds = const [],
    List<String> crewIds = const [],
    List<String> employeeIds = const [],
  }) async {
    const path = '/api/people/assessments/assign-preview';
    final uri = Uri.parse(path).replace(queryParameters: {
      'orgUnitIds': ?(orgUnitIds.isEmpty ? null : orgUnitIds.join(',')),
      'crewIds': ?(crewIds.isEmpty ? null : crewIds.join(',')),
      'employeeIds': ?(employeeIds.isEmpty ? null : employeeIds.join(',')),
    });
    final response = await _send(
      () => _client.get(uri, headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      return AssignPreview.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// The caller's own Attempts (`GET /api/people/assessment-attempts/mine`),
  /// every attempt number, open and done.
  Future<List<AssessmentAttempt>> fetchMyAssessmentAttempts(String accessToken) async {
    const path = '/api/people/assessment-attempts/mine';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return [
        for (final attempt in (body['attempts'] as List<dynamic>? ?? const []))
          AssessmentAttempt.fromJson(attempt as Map<String, dynamic>),
      ];
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// Get-or-create the paper (`POST /api/people/assessment-attempts/:id/start`).
  /// Idempotent: a repeat returns the same paper and the same deadline.
  Future<AssessmentPaper> startAssessmentAttempt(String accessToken, String id) async {
    final path = '/api/people/assessment-attempts/$id/start';
    final response = await _send(
      () => _client.post(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    return _assessmentPaperFrom(response);
  }

  /// The same paper on a refresh (`GET /api/people/assessment-attempts/:id`).
  Future<AssessmentPaper> fetchAssessmentPaper(String accessToken, String id) async {
    final path = '/api/people/assessment-attempts/$id';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    return _assessmentPaperFrom(response);
  }

  /// Saves one Answer (`PATCH .../answers/:position`): an Option, an Other
  /// answer, or neither for a blank. Idempotent; refused past the deadline.
  Future<AssessmentPaper> saveAssessmentAnswer(
    String accessToken,
    String attemptId,
    int position, {
    String? chosenOption,
    String? otherText,
  }) async {
    final path = '/api/people/assessment-attempts/$attemptId/answers/$position';
    final response = await _send(
      () => _client.patch(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({
          'chosenOption': ?chosenOption,
          'otherText': ?otherText,
        }),
      ),
      path,
    );
    return _assessmentPaperFrom(response);
  }

  /// Submits the Attempt (`POST .../submit`): the server scores what is saved
  /// and finalises it. Idempotent while the candidate's own submit stands.
  Future<AssessmentPaper> submitAssessmentAttempt(String accessToken, String id) async {
    final path = '/api/people/assessment-attempts/$id/submit';
    final response = await _send(
      () => _client.post(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    return _assessmentPaperFrom(response);
  }

  /// The marking queue (`GET /api/people/assessment-marking`): the `submitted`
  /// Attempts in the caller's write reach, oldest first. [orgUnitId] narrows to
  /// one node; the server bounds the list and says whether it did.
  Future<AssessmentMarkingQueue> fetchAssessmentMarkingQueue(
    String accessToken, {
    String? orgUnitId,
  }) async {
    var path = '/api/people/assessment-marking';
    if (orgUnitId != null) path = '$path?orgUnitId=$orgUnitId';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      return AssessmentMarkingQueue.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// One Attempt's marking paper (`GET .../:id/marking`): every Question with
  /// its key and its point, and the two scores at the top.
  Future<AssessmentMarkingPaper> fetchAssessmentMarkingPaper(
    String accessToken,
    String attemptId,
  ) async {
    final path = '/api/people/assessment-attempts/$attemptId/marking';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    return _assessmentMarkingPaperFrom(response);
  }

  /// The award (`POST .../:id/mark`): the points the Marker set, the note, and
  /// the Attempt marked. The server answers the paper as it now stands, so the
  /// Screen shows the two scores it wrote rather than a guess.
  Future<AssessmentMarkingPaper> markAssessmentAttempt(
    String accessToken,
    String attemptId, {
    required Map<int, int> points,
    String? note,
    Map<int, String> notes = const {},
  }) async {
    final path = '/api/people/assessment-attempts/$attemptId/mark';
    final answers = [
      for (final entry in points.entries)
        {
          'position': entry.key,
          'points': entry.value,
          'note': ?notes[entry.key],
        },
    ];
    final response = await _send(
      () => _client.post(
        Uri.parse(path),
        headers: {'authorization': 'Bearer $accessToken', 'content-type': 'application/json'},
        body: jsonEncode({'answers': answers, 'note': ?note}),
      ),
      path,
    );
    return _assessmentMarkingPaperFrom(response);
  }

  /// One marked Attempt's result (`GET .../:id/result`). A 409 is the Attempt
  /// not being marked yet — a state, not a failure — and the caller reads
  /// `statusCode` to tell the two apart.
  Future<AssessmentResult> fetchAssessmentResult(String accessToken, String attemptId) async {
    final path = '/api/people/assessment-attempts/$attemptId/result';
    final response = await _send(
      () => _client.get(Uri.parse(path), headers: {'authorization': 'Bearer $accessToken'}),
      path,
    );
    try {
      return AssessmentResult.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  static AssessmentMarkingPaper _assessmentMarkingPaperFrom(http.Response response) {
    try {
      return AssessmentMarkingPaper.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  static AssessmentPage _assessmentPageFrom(http.Response response) {
    try {
      return AssessmentPage.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  static Assessment _assessmentFrom(http.Response response) {
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return Assessment.fromJson(body['assessment'] as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  static AssessmentPaper _assessmentPaperFrom(http.Response response) {
    try {
      return AssessmentPaper.fromJson(jsonDecode(response.body) as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  static AssessmentQuestion _assessmentQuestionFrom(http.Response response) {
    try {
      final body = jsonDecode(response.body) as Map<String, dynamic>;
      return AssessmentQuestion.fromJson(body['question'] as Map<String, dynamic>);
    } catch (error) {
      throw PeopleApiException('The API answered with something this app could not read: $error');
    }
  }

  /// The one place a request's transport failure and its non-2xx status turn
  /// into a [PeopleApiException] — `fetchMe` predates this and keeps its own
  /// copy so its messages stay byte-identical. Accepts any 2xx, not only 200
  /// (issue #87): `createEmployee` answers 201, the same reason
  /// `MaintenanceApi._send` already accepts any 2xx rather than one exact code.
  static const Duration _requestTimeout = Duration(seconds: 30);

  Future<http.Response> _send(Future<http.Response> Function() send, String path) async {
    final http.Response response;
    try {
      response = await send().timeout(_requestTimeout);
    } on TimeoutException {
      throw PeopleApiException('The API did not answer within ${_requestTimeout.inSeconds} seconds.');
    } catch (error) {
      throw PeopleApiException('Could not reach the API: $error');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw PeopleApiException(
        _messageFrom(response) ?? 'The API answered ${response.statusCode} for $path.',
        statusCode: response.statusCode,
        code: _codeFrom(response),
        line: _lineFrom(response),
      );
    }
    return response;
  }

  /// The API's own `{ "message": ... }`, when it sent one — the backend's
  /// `errors.js handleError` answers every refusal in that shape.
  static String? _messageFrom(http.Response response) {
    try {
      final body = jsonDecode(response.body);
      if (body is Map<String, dynamic> && body['message'] is String) {
        return body['message'] as String;
      }
    } catch (_) {
      // Not JSON, or not that shape: the caller's generic message stands.
    }
    return null;
  }

  /// The API's own `{ "line": n }` (issue #588): the pasted line a bulk refusal
  /// names. Null for any body that carries none.
  static int? _lineFrom(http.Response response) {
    try {
      final body = jsonDecode(response.body);
      if (body is Map<String, dynamic> && body['line'] is num) {
        return (body['line'] as num).toInt();
      }
    } catch (_) {
      // Not JSON, or not that shape: no line to report.
    }
    return null;
  }

  /// The API's own `{ "code": ... }` (issue #119), when the refusal carried
  /// one alongside its `message` — `errors.js`'s `httpError` takes `code` as
  /// an optional third argument, so most refusals still send none of this and
  /// this returns null for them, exactly as `_messageFrom` returns null for a
  /// body that is not that shape at all.
  static String? _codeFrom(http.Response response) {
    try {
      final body = jsonDecode(response.body);
      if (body is Map<String, dynamic> && body['code'] is String) {
        return body['code'] as String;
      }
    } catch (_) {
      // Not JSON, or not that shape: no code to report.
    }
    return null;
  }
}
