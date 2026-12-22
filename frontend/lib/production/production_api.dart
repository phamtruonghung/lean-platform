/// The Production Module's HTTP surface, from the Flutter app's side — the
/// client half of `backend/src/modules/production/` (ADR-0012's mirror of
/// ADR-0006), mounted by the server under `/api/production`.
///
/// Today it carries the Shift handover (issue #339, spec #332): the Section's
/// day and its Assets, opening and reading one handover, writing its lines and
/// header while it is a draft, submitting it, and acknowledging it. Every write
/// answers with the whole handover, so the Screen re-renders from what the
/// server now holds rather than patching its own copy.
///
/// Its own exception type, for the reason `QualityApiException` is its own: a
/// caller can tell which Module's address failed without reading the message.
/// Submit's completeness refusal carries more than a sentence — the Assets,
/// lines, blocks and Actions it is missing — so the exception carries it as a
/// [HandoverRefusal] beside the message.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'carton_qc.dart';
import 'handover.dart';
import 'output_declaration.dart';
import 'sap_output.dart';

class ProductionApiException implements Exception {
  ProductionApiException(this.message, {this.statusCode, this.code, this.refusal});

  final String message;
  final int? statusCode;

  /// The API's own machine-readable code, when it sent one
  /// (`HANDOVER_EXISTS`, `INCOMPLETE_HANDOVER`, ...).
  final String? code;

  /// Submit's named gaps, when the refusal was `INCOMPLETE_HANDOVER`.
  final HandoverRefusal? refusal;

  @override
  String toString() => message;
}

class ProductionApi {
  ProductionApi({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;

  static const String _base = '/api/production';

  /// A Section's production day (`GET /sections/:orgUnitId/handovers`): every
  /// shift instance with its live handover or none, its late flag, its
  /// acknowledgement latency and its exceptions. Without [date] the server
  /// answers the Site's own today.
  Future<SectionDay> fetchSectionDay(String accessToken, String orgUnitId, {String? date}) async {
    final path = '$_base/sections/$orgUnitId/handovers';
    final uri = Uri.parse(path).replace(queryParameters: date == null ? null : {'date': date});
    final response = await _send(() => _client.get(uri, headers: _headers(accessToken)), path);
    return _read(response, (body) => SectionDay.fromJson(body));
  }

  /// Opens a draft for a Section and one of its shift instances
  /// (`POST /handovers`). Refused 409 `HANDOVER_EXISTS` when the pair already
  /// has a live handover.
  Future<ShiftHandover> openHandover(
    String accessToken, {
    required String orgUnitId,
    required String shiftInstanceId,
  }) =>
      _write('POST', '$_base/handovers', accessToken, {
        'orgUnitId': orgUnitId,
        'shiftInstanceId': shiftInstanceId,
      });

  /// One handover with its lines (`GET /handovers/:id`).
  Future<ShiftHandover> fetchHandover(String accessToken, String id) async {
    final path = '$_base/handovers/$id';
    final response = await _send(() => _client.get(Uri.parse(path), headers: _headers(accessToken)), path);
    return _read(response, (body) => ShiftHandover.fromJson(body['handover'] as Map<String, dynamic>));
  }

  /// Writes one Asset's Machine status line whole
  /// (`PUT /handovers/:id/machine-lines/:assetId`); a field left out is
  /// cleared, which is why [line] carries the line's references through.
  Future<ShiftHandover> putMachineLine(
    String accessToken,
    String id, {
    required String assetId,
    required Map<String, Object?> line,
  }) =>
      _write('PUT', '$_base/handovers/$id/machine-lines/$assetId', accessToken, line);

  /// A draft's header fields (`PATCH /handovers/:id`): `changePointsNone`,
  /// `jointWalkDone`, `criticalItems`, `deviationReason`. Only what is sent
  /// changes.
  Future<ShiftHandover> updateHandover(String accessToken, String id, Map<String, Object?> fields) =>
      _write('PATCH', '$_base/handovers/$id', accessToken, fields);

  /// Adds one Change point (`POST /handovers/:id/change-points`).
  Future<ShiftHandover> addChangePoint(
    String accessToken,
    String id, {
    required String dimension,
    required String description,
    required String watchNote,
  }) =>
      _write('POST', '$_base/handovers/$id/change-points', accessToken, {
        'dimension': dimension,
        'description': description,
        'watchNote': watchNote,
      });

  /// Removes one Change point (`DELETE /handovers/:id/change-points/:cpId`).
  Future<ShiftHandover> deleteChangePoint(String accessToken, String id, String changePointId) =>
      _write('DELETE', '$_base/handovers/$id/change-points/$changePointId', accessToken, null);

  /// Links one of the Section's open Actions with its disposition
  /// (`POST /handovers/:id/actions`). A reassignment names its new owner and a
  /// closure says what closed it; the server refuses either without.
  Future<ShiftHandover> linkAction(
    String accessToken,
    String id, {
    required String actionId,
    required String disposition,
    String? ownerEmployeeId,
    String? closureNote,
  }) =>
      _write('POST', '$_base/handovers/$id/actions', accessToken, {
        'actionId': actionId,
        'disposition': disposition,
        'ownerEmployeeId': ?ownerEmployeeId,
        'closureNote': ?closureNote,
      });

  /// Removes one Action's link (`DELETE /handovers/:id/actions/:linkId`).
  Future<ShiftHandover> unlinkAction(String accessToken, String id, String linkId) =>
      _write('DELETE', '$_base/handovers/$id/actions/$linkId', accessToken, null);

  /// Submits a draft (`POST /handovers/:id/submit`). A 409
  /// `INCOMPLETE_HANDOVER` leaves here with its named gaps on
  /// [ProductionApiException.refusal].
  Future<ShiftHandover> submitHandover(String accessToken, String id) =>
      _write('POST', '$_base/handovers/$id/submit', accessToken, null);

  /// The incoming Team Leader's acknowledgement
  /// (`POST /handovers/:id/acknowledge`): an optional note and, for each
  /// watched Change point answered, its result.
  Future<ShiftHandover> acknowledgeHandover(
    String accessToken,
    String id, {
    String? note,
    required List<Map<String, Object?>> changePointResults,
  }) =>
      _write('POST', '$_base/handovers/$id/acknowledge', accessToken, {
        'note': ?note,
        'changePointResults': changePointResults,
      });

  /// One person's output for a day (`GET /outputs/mine`, ADR-0071): their
  /// cartons, their totals, the shift running now and the day's shifts. Every
  /// argument is optional on the server — without [date] it is the running
  /// shift's day (else the Site's today), without [orgUnitId] the Employee's own
  /// Section. On this read any Account may name [employeeId] to read a
  /// colleague's day; the server refuses one outside the caller's granted Org
  /// Units with 403 `OUTSIDE_GRANTED_ORG_UNITS`. (On a write, the scan, only an
  /// Account with no Employee link names one: a linked Account's own link wins.)
  Future<MyOutputs> fetchMyOutputs(
    String accessToken, {
    String? date,
    String? orgUnitId,
    String? employeeId,
  }) async {
    const path = '$_base/outputs/mine';
    final query = <String, String>{'date': ?date, 'orgUnitId': ?orgUnitId, 'employeeId': ?employeeId};
    final uri = Uri.parse(path).replace(queryParameters: query.isEmpty ? null : query);
    final response = await _send(() => _client.get(uri, headers: _headers(accessToken)), path);
    return _read(response, MyOutputs.fromJson);
  }

  /// A Section's day per person (`GET /outputs/summary`), for the whole day or
  /// one shift instance.
  Future<OutputByPerson> fetchOutputSummary(
    String accessToken, {
    required String orgUnitId,
    required String date,
    String? shiftInstanceId,
  }) async {
    const path = '$_base/outputs/summary';
    final response = await _send(
      () => _client.get(
        _summaryUri(path, orgUnitId, date, shiftInstanceId, csv: false),
        headers: _headers(accessToken),
      ),
      path,
    );
    return _read(response, OutputByPerson.fromJson);
  }

  /// The same summary as a payroll file (`format=csv`): the bytes the server
  /// sent, untouched — they open with a UTF-8 byte-order mark, which a spreadsheet
  /// needs and a string round-trip could lose.
  Future<List<int>> fetchOutputSummaryCsv(
    String accessToken, {
    required String orgUnitId,
    required String date,
    String? shiftInstanceId,
  }) async {
    const path = '$_base/outputs/summary';
    final response = await _send(
      () => _client.get(
        _summaryUri(path, orgUnitId, date, shiftInstanceId, csv: true),
        headers: _headers(accessToken),
      ),
      path,
    );
    return response.bodyBytes;
  }

  Uri _summaryUri(String path, String orgUnitId, String date, String? shiftInstanceId, {required bool csv}) =>
      Uri.parse(path).replace(queryParameters: {
        'orgUnitId': orgUnitId,
        'date': date,
        'shiftInstanceId': ?shiftInstanceId,
        if (csv) 'format': 'csv',
      });

  /// Opens a carton from its tem's scan (`POST …/outputs`): both symbols the
  /// scan produced, and an optional bag size when a bag holds something other
  /// than 100 pcs. [bagType] is `standard` or `big_box` (one bag holds the whole
  /// carton); the server treats a missing one as `standard`. [employeeId] names
  /// whose output it is when the Account has no Employee link of its own; a
  /// linked Account's own link wins.
  Future<OutputScanAnswer> openOutputCarton(
    String accessToken,
    String orgUnitId,
    String shiftInstanceId, {
    required List<String> codes,
    num? bagSize,
    String? bagType,
    String? employeeId,
  }) =>
      _writeOutput(
        '$_base/sections/$orgUnitId/shift-instances/$shiftInstanceId/outputs',
        accessToken,
        {
          'codes': codes,
          'bagSize': ?bagSize,
          'bagType': ?bagType,
          'employeeId': ?employeeId,
        },
      );

  /// Fills one bag of a carton from its tem's scan
  /// (`POST …/outputs/bags`). Without [cartonId] the server matches the bag's
  /// mã and lô to the oldest open carton of the same Employee.
  Future<OutputScanAnswer> scanOutputBag(
    String accessToken,
    String orgUnitId,
    String shiftInstanceId, {
    required List<String> codes,
    String? cartonId,
    String? employeeId,
  }) =>
      _writeOutput(
        '$_base/sections/$orgUnitId/shift-instances/$shiftInstanceId/outputs/bags',
        accessToken,
        {
          'codes': codes,
          'cartonId': ?cartonId,
          'employeeId': ?employeeId,
        },
      );

  /// Cancels a carton scanned by mistake (`POST …/outputs/cartons/:id/cancel`):
  /// it and its bags stay on record, marked, and drop out of the totals.
  /// Answers the shift's whole declaration.
  Future<OutputDeclaration> cancelOutputCarton(
    String accessToken,
    String orgUnitId,
    String shiftInstanceId,
    String cartonId,
    String reason,
  ) async {
    final path = '$_base/sections/$orgUnitId/shift-instances/$shiftInstanceId/outputs/cartons/$cartonId/cancel';
    final response = await _send(
      () => _client.post(
        Uri.parse(path),
        headers: _headers(accessToken, json: true),
        body: jsonEncode({'reason': reason}),
      ),
      path,
    );
    return _read(response, OutputDeclaration.fromJson);
  }

  Future<OutputScanAnswer> _writeOutput(
    String path,
    String accessToken,
    Map<String, Object?> body,
  ) async {
    final uri = Uri.parse(path);
    final response = await _send(
      () => _client.post(uri, headers: _headers(accessToken, json: true), body: jsonEncode(body)),
      path,
    );
    return _read(response, OutputScanAnswer.fromJson);
  }

  // ---------------------------------------------------------------------
  // The carton QC check (issue #673, `docs/specs/carton-qc-check.md`).
  // Every refusal leaves as a [ProductionApiException] whose `statusCode` and
  // `code` a caller reads: 404 `SERIAL_NOT_FOUND` / `CARTON_NOT_FOUND` /
  // `CHECK_NOT_FOUND`, 409 `CARTON_CANCELLED` / `CARTON_NOT_COMPLETE` /
  // `CHECK_ALREADY_LIVE` / `CHECK_ALREADY_CANCELLED`, 400 `NOTE_REQUIRED` /
  // `REASON_INVALID`, 403 for a missing permission.
  // ---------------------------------------------------------------------

  /// The matrix of one production day (`GET /carton-qc/cartons`). Without
  /// [date] the server answers the plant's own today and says which day that is
  /// in [CartonQcMatrix.date]. [shiftId] is a shift definition's id and
  /// [sectionId] an Org Unit's; both only narrow the answer.
  Future<CartonQcMatrix> fetchCartonQcMatrix(
    String accessToken, {
    String? date,
    String? shiftId,
    String? sectionId,
  }) async {
    const path = '$_base/carton-qc/cartons';
    final query = <String, String>{'date': ?date, 'shiftId': ?shiftId, 'sectionId': ?sectionId};
    final uri = Uri.parse(path).replace(queryParameters: query.isEmpty ? null : query);
    final response = await _send(() => _client.get(uri, headers: _headers(accessToken)), path);
    return _read(response, CartonQcMatrix.fromJson);
  }

  /// One scanned identity code, a carton's or any of its bags', to that
  /// carton's detail (`GET /carton-qc/lookup?serial=`). 404 `SERIAL_NOT_FOUND`
  /// when nothing carries the serial; 409 `CARTON_CANCELLED` for a cancelled
  /// carton or bag.
  Future<CartonQcDetail> lookupCartonQc(String accessToken, String serial) async {
    const path = '$_base/carton-qc/lookup';
    final uri = Uri.parse(path).replace(queryParameters: {'serial': serial});
    final response = await _send(() => _client.get(uri, headers: _headers(accessToken)), path);
    return _read(response, CartonQcDetail.fromJson);
  }

  /// One carton's detail (`GET /carton-qc/cartons/:id`).
  Future<CartonQcDetail> fetchCartonQcDetail(String accessToken, String cartonId) async {
    final path = '$_base/carton-qc/cartons/$cartonId';
    final response = await _send(() => _client.get(Uri.parse(path), headers: _headers(accessToken)), path);
    return _read(response, CartonQcDetail.fromJson);
  }

  /// Confirms a carton Đạt or Không đạt (`POST /carton-qc/cartons/:id/checks`).
  /// [result] is `pass` or `fail`; a `fail` needs a [note]. Đạt is refused 409
  /// `CARTON_NOT_COMPLETE` while the carton is not full, and any second live
  /// check 409 `CHECK_ALREADY_LIVE`. Answers the new check only; the Screen
  /// reads the detail again.
  Future<CartonQcCheck> recordCartonQcCheck(
    String accessToken,
    String cartonId, {
    required String result,
    String? note,
  }) async {
    final path = '$_base/carton-qc/cartons/$cartonId/checks';
    final response = await _send(
      () => _client.post(
        Uri.parse(path),
        headers: _headers(accessToken, json: true),
        body: jsonEncode({'result': result, 'note': ?note}),
      ),
      path,
    );
    return _read(response, CartonQcCheck.fromJson);
  }

  /// Cancels a confirmation with a reason of 3 to 200 characters
  /// (`POST /carton-qc/checks/:id/cancel`). The row stays, marked cancelled. A
  /// second cancel is 409 `CHECK_ALREADY_CANCELLED`.
  Future<CartonQcCheck> cancelCartonQcCheck(String accessToken, String checkId, {required String reason}) async {
    final path = '$_base/carton-qc/checks/$checkId/cancel';
    final response = await _send(
      () => _client.post(
        Uri.parse(path),
        headers: _headers(accessToken, json: true),
        body: jsonEncode({'reason': reason}),
      ),
      path,
    );
    return _read(response, CartonQcCheck.fromJson);
  }

  // ---------------------------------------------------------------------
  // The bag measurement (issue #674): 2 overlap and 8 length readings in mm.
  // 400 `OVERLAP_INVALID` / `LENGTH_INVALID` / `RESULT_INVALID` /
  // `NOTE_REQUIRED` for a bad body, 404 when the serial is not a live bag tem,
  // 409 on a second cancel.
  // ---------------------------------------------------------------------

  /// Records a measurement of the bag whose tem carries [serial]
  /// (`POST /carton-qc/measurements`). [result] is `pass` or `fail`; a `fail`
  /// needs a [note]. Answers the new measurement only; the Screen reads the
  /// detail again.
  Future<CartonQcMeasurement> recordBagMeasurement(
    String accessToken, {
    required String serial,
    required List<num> overlapMm,
    required List<num> lengthMm,
    required String result,
    String? note,
  }) async {
    const path = '$_base/carton-qc/measurements';
    final response = await _send(
      () => _client.post(
        Uri.parse(path),
        headers: _headers(accessToken, json: true),
        body: jsonEncode({
          'serial': serial,
          'overlapMm': overlapMm,
          'lengthMm': lengthMm,
          'result': result,
          'note': ?note,
        }),
      ),
      path,
    );
    return _read(response, CartonQcMeasurement.fromJson);
  }

  /// Cancels a measurement with a reason of 3 to 200 characters
  /// (`POST /carton-qc/measurements/:id/cancel`). The row stays, marked
  /// cancelled.
  Future<CartonQcMeasurement> cancelBagMeasurement(
    String accessToken,
    String measurementId, {
    required String reason,
  }) async {
    final path = '$_base/carton-qc/measurements/$measurementId/cancel';
    final response = await _send(
      () => _client.post(
        Uri.parse(path),
        headers: _headers(accessToken, json: true),
        body: jsonEncode({'reason': reason}),
      ),
      path,
    );
    return _read(response, CartonQcMeasurement.fromJson);
  }

  /// The measurements in a window (`GET /carton-qc/measurements`). An empty
  /// filter is left out of the query.
  Future<List<CartonQcMeasurementRow>> fetchBagMeasurements(
    String accessToken, {
    String? from,
    String? to,
    String? productCode,
    String? batch,
  }) async {
    const path = '$_base/carton-qc/measurements';
    final response = await _send(
      () => _client.get(
        _measurementsUri(path, from, to, productCode, batch, csv: false),
        headers: _headers(accessToken),
      ),
      path,
    );
    return _read(
      response,
      (body) => [
        for (final row in body['rows'] as List<dynamic>? ?? const [])
          CartonQcMeasurementRow.fromJson(row as Map<String, dynamic>),
      ],
    );
  }

  /// The same list as a file (`format=csv`): the bytes the server sent,
  /// untouched, as [fetchOutputSummaryCsv] keeps them.
  Future<List<int>> fetchBagMeasurementsCsv(
    String accessToken, {
    String? from,
    String? to,
    String? productCode,
    String? batch,
  }) async {
    const path = '$_base/carton-qc/measurements';
    final response = await _send(
      () => _client.get(
        _measurementsUri(path, from, to, productCode, batch, csv: true),
        headers: _headers(accessToken),
      ),
      path,
    );
    return response.bodyBytes;
  }

  Uri _measurementsUri(String path, String? from, String? to, String? productCode, String? batch, {required bool csv}) {
    String? present(String? value) => value == null || value.trim().isEmpty ? null : value.trim();
    final query = <String, String>{
      'from': ?present(from),
      'to': ?present(to),
      'productCode': ?present(productCode),
      'batch': ?present(batch),
      if (csv) 'format': 'csv',
    };
    return Uri.parse(path).replace(queryParameters: query.isEmpty ? null : query);
  }

  // ---- SAP output claims (issue #715, ADR-0077) ------------------------------

  static const String _sap = '$_base/sap-output';

  Future<List<SapPoolRow>> fetchSapPool(String token, {String? date, String? shiftInstanceId, String? workCentre}) async {
    final body = await _sapJson('GET', '$_sap/pool', token, query: {
      'date': ?date,
      'shiftInstanceId': ?shiftInstanceId,
      'workCentre': ?workCentre,
    });
    return [for (final r in body['rows'] as List) SapPoolRow.fromJson(r as Map<String, dynamic>)];
  }

  Future<List<SapPoolRow>> fetchSapExpired(String token, {required String from, required String to}) async {
    final body = await _sapJson('GET', '$_sap/expired', token, query: {'from': from, 'to': to});
    return [for (final r in body['rows'] as List) SapPoolRow.fromJson(r as Map<String, dynamic>)];
  }

  Future<List<SapClaim>> fetchSapVoid(String token) async {
    final body = await _sapJson('GET', '$_sap/void', token);
    return [for (final c in body['claims'] as List) SapClaim.fromJson(c as Map<String, dynamic>)];
  }

  Future<SapMine> fetchSapMine(String token, {required String from, required String to}) async =>
      SapMine.fromJson(await _sapJson('GET', '$_sap/mine', token, query: {'from': from, 'to': to}));

  Future<SapClaim> claimSapRow(String token, {required String confirmation, required String counter}) async =>
      SapClaim.fromJson(await _sapJson('POST', '$_sap/claims', token,
          body: {'confirmation': confirmation, 'counter': counter}));

  Future<SapBatchResult> claimSapBatch(String token, {required String batch, required String date}) async =>
      SapBatchResult.fromJson(await _sapJson('POST', '$_sap/claims/batch', token, body: {'batch': batch, 'date': date}));

  Future<SapClaim> assignSapRow(
    String token, {
    required String confirmation,
    required String counter,
    required String employeeId,
  }) async =>
      SapClaim.fromJson(await _sapJson('POST', '$_sap/claims/assign', token,
          body: {'confirmation': confirmation, 'counter': counter, 'employeeId': employeeId}));

  Future<void> removeSapClaim(String token, String claimId) async {
    await _sapJson('POST', '$_sap/claims/$claimId/remove', token);
  }

  Future<SapClaim> reassignSapClaim(String token, String claimId, {required String employeeId}) async =>
      SapClaim.fromJson(await _sapJson('POST', '$_sap/claims/$claimId/reassign', token, body: {'employeeId': employeeId}));

  Future<List<SapPool>> fetchSapPools(String token) async {
    final body = await _sapJson('GET', '$_sap/pools', token);
    return [for (final p in body['pools'] as List) SapPool.fromJson(p as Map<String, dynamic>)];
  }

  /// Creates a pool, or updates [id] when given.
  Future<SapPool> saveSapPool(String token, {String? id, required Map<String, Object?> fields}) async =>
      SapPool.fromJson(await _sapJson(id == null ? 'POST' : 'PUT', id == null ? '$_sap/pools' : '$_sap/pools/$id', token,
          body: fields));

  Future<Map<String, dynamic>> _sapJson(
    String method,
    String path,
    String token, {
    Map<String, String>? query,
    Map<String, Object?>? body,
  }) async {
    final uri = Uri.parse(path).replace(queryParameters: query == null || query.isEmpty ? null : query);
    final headers = _headers(token, json: body != null);
    final encoded = body == null ? null : jsonEncode(body);
    final response = await _send(
      () => method == 'GET'
          ? _client.get(uri, headers: headers)
          : method == 'PUT'
              ? _client.put(uri, headers: headers, body: encoded)
              : _client.post(uri, headers: headers, body: encoded),
      path,
    );
    return _read(response, (answer) => answer);
  }

  Map<String, String> _headers(String accessToken, {bool json = false}) => {
        'authorization': 'Bearer $accessToken',
        if (json) 'content-type': 'application/json',
      };

  Future<ShiftHandover> _write(String method, String path, String accessToken, Map<String, Object?>? body) async {
    final uri = Uri.parse(path);
    final headers = _headers(accessToken, json: body != null);
    final encoded = body == null ? null : jsonEncode(body);
    final response = await _send(
      () => switch (method) {
        'POST' => _client.post(uri, headers: headers, body: encoded),
        'PUT' => _client.put(uri, headers: headers, body: encoded),
        'PATCH' => _client.patch(uri, headers: headers, body: encoded),
        _ => _client.delete(uri, headers: headers, body: encoded),
      },
      path,
    );
    return _read(response, (answer) => ShiftHandover.fromJson(answer['handover'] as Map<String, dynamic>));
  }

  T _read<T>(http.Response response, T Function(Map<String, dynamic> body) parse) {
    try {
      return parse(jsonDecode(response.body) as Map<String, dynamic>);
    } catch (error) {
      throw ProductionApiException('The API answered with something this app could not read: $error');
    }
  }

  // Mirrors QualityApi._send: a transport failure and a non-2xx answer both
  // leave here as the Module's own exception, carrying the API's own message
  // and code when it sent them.
  static const Duration _requestTimeout = Duration(seconds: 30);

  Future<http.Response> _send(Future<http.Response> Function() send, String path) async {
    final http.Response response;
    try {
      response = await send().timeout(_requestTimeout);
    } on TimeoutException {
      throw ProductionApiException('The API did not answer within ${_requestTimeout.inSeconds} seconds.');
    } catch (error) {
      throw ProductionApiException('Could not reach the API: $error');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      Map<String, dynamic>? body;
      try {
        final decoded = jsonDecode(response.body);
        if (decoded is Map<String, dynamic>) body = decoded;
      } catch (_) {
        body = null;
      }
      final code = (body?['code'] ?? body?['error']) as String?;
      throw ProductionApiException(
        body?['message'] as String? ?? 'The API answered ${response.statusCode} for $path.',
        statusCode: response.statusCode,
        code: code,
        refusal: code == 'INCOMPLETE_HANDOVER' && body != null ? HandoverRefusal.fromJson(body) : null,
      );
    }
    return response;
  }
}
