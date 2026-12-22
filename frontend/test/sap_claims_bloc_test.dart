/// The SAP claim Bloc (issue #715, ADR-0077): reads the pool, claims a row or a
/// batch, and shows the server's refusal code rather than a guess.
library;

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:lean_platform/production/production_api.dart';
import 'package:lean_platform/production/sap_claims_bloc.dart';
import 'package:lean_platform/production/sap_output.dart';

import 'harness.dart';

Map<String, dynamic> row(
  String conf, {
  Map<String, dynamic>? claim,
  bool open = true,
}) => {
  'confirmation': conf,
  'counter': '1',
  'workCentre': 'MTU01',
  'productCode': 'P1',
  'batch': 'B1',
  'quantity': 10,
  'qtyKg': 1,
  'declaredAt': '2026-12-20T08:00:00+07:00',
  'shiftInstanceId': '5',
  'productionDate': '2026-12-20',
  'windowOpen': open,
  'poolId': '1',
  'orgUnitId': '2',
  'claim': claim,
};

Map<String, dynamic> claimJson(String conf) => {
  'id': 'c$conf',
  'confirmation': conf,
  'counter': '1',
  'employeeId': '7',
  'employeeName': 'An',
  'state': 'live',
  'workCentre': 'MTU01',
  'productCode': 'P1',
  'batch': 'B1',
  'quantity': 10,
};

SapClaimsBloc _bloc(
  List<String> log, {
  int claimStatus = 201,
  Map<String, Object?>? claimBody,
}) {
  final client = MockClient((request) async {
    log.add(
      '${request.method} ${request.url.path}${request.url.hasQuery ? '?${request.url.query}' : ''}',
    );
    final path = request.url.path;
    http.Response ok(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );
    if (path.endsWith('/pool')) {
      return ok({
        'rows': [
          row('100'),
          row(
            '101',
            claim: {
              'id': 'x',
              'employeeId': '8',
              'employeeName': 'Binh',
              'state': 'live',
            },
          ),
        ],
      });
    }
    if (path.endsWith('/void')) {
      return ok({
        'claims': [claimJson('9')],
      });
    }
    if (path.endsWith('/claims/batch')) {
      return ok({
        'claimed': [claimJson('100')],
        'skipped': [
          {'confirmation': '101', 'counter': '1', 'reason': 'ALREADY_CLAIMED'},
        ],
      });
    }
    if (path.endsWith('/claims')) {
      return ok(claimBody ?? claimJson('100'), claimStatus);
    }
    return ok({});
  });
  return SapClaimsBloc(
    productionApi: ProductionApi(client: client),
    authGateway: FakeAuthGateway(accessToken: 't'),
    mayManage: false,
  );
}

Future<SapClaimsState> _settled(SapClaimsBloc bloc) => bloc.stream
    .firstWhere((s) => s.status != SapClaimsStatus.loading && !s.busy)
    .timeout(const Duration(seconds: 2));

void main() {
  test('a pool row reads the optional shiftName, null when absent', () {
    expect(
      SapPoolRow.fromJson({...row('1'), 'shiftName': 'Ca sáng'}).shiftName,
      'Ca sáng',
    );
    expect(SapPoolRow.fromJson(row('1')).shiftName, isNull);
  });

  test('Started reads the pool and the void claims', () async {
    final log = <String>[];
    final bloc = _bloc(log)..add(const SapClaimsStarted());
    final state = await _settled(bloc);
    expect(state.rows.map((r) => r.confirmation), ['100', '101']);
    expect(state.rows[1].claim!.employeeName, 'Binh');
    expect(state.voidClaims, hasLength(1));
    expect(log, contains('GET /api/production/sap-output/void'));
    await bloc.close();
  });

  test(
    'claiming a row posts confirmation and counter, then re-reads the pool',
    () async {
      final log = <String>[];
      final bloc = _bloc(log)..add(const SapClaimsStarted());
      await _settled(bloc);
      log.clear();
      bloc.add(const SapClaimRequested(confirmation: '100', counter: '1'));
      await bloc.stream.firstWhere((s) => s.busy);
      await _settled(bloc);
      expect(log.first, 'POST /api/production/sap-output/claims');
      expect(log.where((l) => l.contains('/pool')), hasLength(1));
      await bloc.close();
    },
  );

  test('a refused claim keeps the server code', () async {
    final bloc = _bloc(
      [],
      claimStatus: 409,
      claimBody: {'message': 'x', 'code': 'ALREADY_CLAIMED'},
    )..add(const SapClaimsStarted());
    await _settled(bloc);
    bloc.add(const SapClaimRequested(confirmation: '100', counter: '1'));
    final state = await bloc.stream
        .firstWhere((s) => s.errorCode != null)
        .timeout(const Duration(seconds: 2));
    expect(state.errorCode, 'ALREADY_CLAIMED');
    await bloc.close();
  });

  test('claiming a batch reports claimed and skipped', () async {
    final bloc = _bloc([])..add(const SapClaimsStarted());
    await _settled(bloc);
    bloc.add(const SapBatchClaimRequested('B1'));
    final state = await bloc.stream
        .firstWhere((s) => s.batchResult != null)
        .timeout(const Duration(seconds: 2));
    expect(state.batchResult!.claimed, hasLength(1));
    expect(state.batchResult!.skipped.single.reason, 'ALREADY_CLAIMED');
    await bloc.close();
  });
}
