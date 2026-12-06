/// The Production Module's slice of the fake wire (issue #692): its scripted endpoints, state and
/// recorders, mirroring `lib/production/production_routes.dart`. `FakeWire` mounts it and asks it for its prefixes.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../harness.dart';

/// The Production Module's scripted endpoints, state and recorders, moved out of `FakeWire`.
class ProductionWire implements ModuleWire {
  ProductionWire({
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
  })  : sectionDays = sectionDays ?? {},
        sectionAssets = sectionAssets ?? {},
        sectionAbnormalAssets = sectionAbnormalAssets ?? {},
        handovers = handovers ?? {},
        outputDeclarations = outputDeclarations ?? {},
        cartonQcDetails = cartonQcDetails ?? {},
        cartonQcLookups = cartonQcLookups ?? {},
        outputsMineOutsideReach = outputsMineOutsideReach ?? <String>{};

  /// The `FakeWire` that mounted this fake; shared state and other Modules' fakes are read through it.
  late final FakeWire wire;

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
        if (wire.selfEmployeeId == null && request.url.queryParameters['employeeId'] == null) {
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

  @override
  Future<http.Response?> handle(http.Request request) async {
    final production = _production(request);
    if (production != null) return production;
    return null;
  }
}

/// Forwarders so tests keep reading and writing `wire.x` for the members that now live on
/// [ProductionWire] (only the ones a test or helper actually touches).
extension ProductionWireMembers on FakeWire {
  int get submitHandoverStatus => production.submitHandoverStatus;
  set submitHandoverStatus(int value) => production.submitHandoverStatus = value;
  Map<String, dynamic>? get submitHandoverRefusal => production.submitHandoverRefusal;
  set submitHandoverRefusal(Map<String, dynamic>? value) => production.submitHandoverRefusal = value;
  Map<String, Map<String, dynamic>> get outputDeclarations => production.outputDeclarations;
  Map<String, dynamic>? get outputsMine => production.outputsMine;
  set outputsMine(Map<String, dynamic>? value) => production.outputsMine = value;
  int get outputScanStatus => production.outputScanStatus;
  set outputScanStatus(int value) => production.outputScanStatus = value;
  String get outputScanMessage => production.outputScanMessage;
  set outputScanMessage(String value) => production.outputScanMessage = value;
  int get outputOpenedExpectedBags => production.outputOpenedExpectedBags;
  set outputOpenedExpectedBags(int value) => production.outputOpenedExpectedBags = value;
  Map<String, dynamic>? get cartonQcMatrix => production.cartonQcMatrix;
  set cartonQcMatrix(Map<String, dynamic>? value) => production.cartonQcMatrix = value;
  Map<String, Map<String, dynamic>> get cartonQcDetails => production.cartonQcDetails;
  Map<String, Map<String, dynamic>> get cartonQcLookups => production.cartonQcLookups;
  Set<String> get cartonQcCancelledSerials => production.cartonQcCancelledSerials;
  List<Map<String, dynamic>> get cartonQcMeasurementRows => production.cartonQcMeasurementRows;
  String get cartonQcMeasurementsCsv => production.cartonQcMeasurementsCsv;
  set cartonQcMeasurementsCsv(String value) => production.cartonQcMeasurementsCsv = value;
  (int, String, String)? get cartonQcWriteRefusal => production.cartonQcWriteRefusal;
  set cartonQcWriteRefusal((int, String, String)? value) => production.cartonQcWriteRefusal = value;
  List<Uri> get productionReads => production.productionReads;
  List<(String, String, Map<String, dynamic>?)> get productionWrites => production.productionWrites;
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
