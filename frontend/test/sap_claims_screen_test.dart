/// "Nhận sản lượng SAP" and its siblings (issue #715), driven through the router
/// against the fake wire; the SAP endpoints are answered by a thin interceptor
/// in front of `FakeWire`'s own client.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lean_platform/platform/locale_cubit.dart';
import 'package:lean_platform/production/sap_claims_screen.dart';
import 'package:lean_platform/production/sap_pools_screen.dart';

import 'fakes/production_wire.dart';
import 'harness.dart';

Map<String, dynamic> _row(
  String conf, {
  Map<String, dynamic>? claim,
  bool open = true,
}) => {
  'confirmation': conf,
  'counter': '1',
  'workCentre': 'MTU01',
  'productCode': 'P1',
  'batch': 'B$conf',
  'quantity': 10,
  'declaredAt': '2026-12-20T01:30:00Z',
  'shiftInstanceId': '5',
  'productionDate': '2026-12-20',
  'windowOpen': open,
  'claim': claim,
};

/// [sap] answers `/sap-output/*` as `(method, path)`; everything else is the fake wire's.
(http.Client, List<String>) _client(FakeWire wire, {bool unavailable = false}) {
  final seen = <String>[];
  final client = MockClient((request) async {
    final path = request.url.path;
    if (!path.startsWith('/api/production/sap-output')) {
      final copy = http.Request(request.method, request.url)
        ..headers.addAll(request.headers)
        ..bodyBytes = (request as http.Request).bodyBytes;
      return http.Response.fromStream(await wire.client.send(copy));
    }
    seen.add(
      '${request.method} ${path.substring('/api/production/sap-output'.length)}',
    );
    http.Response ok(Object body, [int status = 200]) => http.Response(
      jsonEncode(body),
      status,
      headers: {'content-type': 'application/json'},
    );
    if (unavailable)
      return ok({'error': 'sap_unavailable', 'message': 'down'}, 503);
    if (path.endsWith('/pool')) {
      return ok({
        'rows': [
          _row('1'),
          _row(
            '2',
            claim: {
              'id': 'k2',
              'employeeId': '8',
              'employeeName': 'Binh',
              'state': 'live',
            },
          ),
          _row('3', open: false),
        ],
      });
    }
    if (path.endsWith('/void')) {
      return ok({
        'claims': [
          {
            'id': 'v',
            'confirmation': '9',
            'counter': '1',
            'workCentre': 'MTU02',
            'productCode': 'P9',
            'batch': 'B9',
            'quantity': 5,
            'state': 'void',
          },
        ],
      });
    }
    if (path.endsWith('/claims'))
      return ok({
        'id': 'k1',
        'confirmation': '1',
        'counter': '1',
        'state': 'live',
      }, 201);
    if (path.endsWith('/claims/batch'))
      return ok({'claimed': [], 'skipped': []});
    if (path.endsWith('/mine'))
      return ok({'totalQuantity': 120, 'totalClaims': 4, 'items': []});
    if (path.endsWith('/pools')) {
      return ok({
        'pools': [
          {
            'id': '1',
            'orgUnitId': '2',
            'orgUnitName': 'Cutting',
            'teamLeaderEmployeeNos': ['900170'],
            'workCentrePrefix': 'MTU',
            'validFrom': '2026-10-01',
            'validTo': null,
          },
        ],
      });
    }
    return ok({});
  });
  return (client, seen);
}

Future<List<String>> _pump(
  WidgetTester tester,
  String location, {
  List<String> permissions = const ['PRD_OUTPUT_CLAIM'],
  bool unavailable = false,
}) async {
  SharedPreferences.setMockInitialValues(<String, Object>{
    LocaleCubit.storageKey: 'vi',
  });
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1200, 2400);
  addTearDown(tester.view.reset);
  final wire = FakeWire(
    sites: [siteJson('1', 'HCM', 'Ho Chi Minh')],
    selfEmployeeId: '7',
    production: ProductionWire(
      outputsMine: outputsMineJson(
        shift: outputShiftJson('500'),
        cartons: [outputCartonJson('c1', scannedBags: 12)],
        totals: {'cartons': 1, 'bags': 12, 'pcs': 1200},
      ),
    ),
    mePermissions: permissions,
  );
  final (client, seen) = _client(wire, unavailable: unavailable);
  await pumpApp(
    tester,
    gateway: FakeAuthGateway(accessToken: 'a-token'),
    client: client,
    initialLocation: location,
  );
  return seen;
}

void main() {
  testWidgets(
    'shows rows with status, plant time and the void banner; Nhận is disabled when claimed or expired',
    (tester) async {
      await _pump(tester, '/production/sap-claims');
      expect(find.byKey(SapClaimsScreen.voidBannerKey), findsOneWidget);
      expect(find.text('Dòng SAP đã bị sửa/hủy'), findsOneWidget);
      expect(find.text('Đã nhận bởi Binh'), findsOneWidget);
      expect(find.text('Hết hạn'), findsOneWidget);
      expect(
        find.textContaining('20/12 08:30'),
        findsWidgets,
      ); // 01:30Z is 08:30 plant time
      expect(
        tester
            .widget<FilledButton>(find.byKey(SapClaimsScreen.claimKey('1|1')))
            .onPressed,
        isNotNull,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(SapClaimsScreen.claimKey('2|1')))
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<FilledButton>(find.byKey(SapClaimsScreen.claimKey('3|1')))
            .onPressed,
        isNull,
      );
      // An operator without the manage code gets no Team Leader tools.
      expect(find.byKey(SapClaimsScreen.removeKey('2|1')), findsNothing);
      expect(find.byKey(SapClaimsScreen.tabExpiredKey), findsNothing);
    },
    skip: false,
  );

  testWidgets('Nhận posts the claim', (tester) async {
    final seen = await _pump(tester, '/production/sap-claims');
    await tester.tap(find.byKey(SapClaimsScreen.claimKey('1|1')));
    await tester.pumpAndSettle();
    expect(seen, contains('POST /claims'));
  });

  testWidgets('Nhận cả lô asks first, then posts the batch', (tester) async {
    final seen = await _pump(tester, '/production/sap-claims');
    await tester.tap(find.byKey(SapClaimsScreen.batchKey('B1')));
    await tester.pumpAndSettle();
    expect(seen, isNot(contains('POST /claims/batch')));
    await tester.tap(find.byKey(SapClaimsScreen.batchConfirmKey));
    await tester.pumpAndSettle();
    expect(seen, contains('POST /claims/batch'));
    expect(find.byKey(SapClaimsScreen.batchResultKey), findsOneWidget);
  });

  testWidgets('a Team Leader sees Gỡ, Chuyển cho… and the expired tab', (
    tester,
  ) async {
    await _pump(
      tester,
      '/production/sap-claims',
      permissions: ['PRD_OUTPUT_CLAIM', 'PRD_OUTPUT_CLAIM_MANAGE'],
    );
    expect(find.byKey(SapClaimsScreen.removeKey('2|1')), findsOneWidget);
    expect(find.byKey(SapClaimsScreen.reassignKey('2|1')), findsOneWidget);
    expect(find.byKey(SapClaimsScreen.tabExpiredKey), findsOneWidget);
  });

  testWidgets(
    'SAP unavailable shows the notice and the rest of the app works',
    (tester) async {
      await _pump(tester, '/production/sap-claims', unavailable: true);
      expect(find.byKey(SapClaimsScreen.unavailableKey), findsOneWidget);
      expect(find.text('Dữ liệu SAP tạm thời không có'), findsOneWidget);
    },
  );

  testWidgets('the pool setup lists pools for the manage permission only', (
    tester,
  ) async {
    await _pump(
      tester,
      '/production/sap-pools',
      permissions: ['PRD_OUTPUT_CLAIM', 'PRD_OUTPUT_CLAIM_MANAGE'],
    );
    expect(find.textContaining('Cutting'), findsOneWidget);
    expect(find.textContaining('900170'), findsOneWidget);
    expect(find.byKey(SapPoolsScreen.addKey), findsOneWidget);
  });

  testWidgets('the pool setup is closed to an operator', (tester) async {
    await _pump(tester, '/production/sap-pools');
    expect(find.byKey(SapPoolsScreen.addKey), findsNothing);
  });

  testWidgets(
    'the output view shows "Từ SAP (đã nhận)" apart from scanned totals',
    (tester) async {
      await _pump(
        tester,
        '/production/outputs',
        permissions: ['PRD_OUTPUT_DISPLAY', 'PRD_OUTPUT_CLAIM'],
      );
      expect(find.textContaining('Từ SAP (đã nhận)'), findsOneWidget);
      expect(find.textContaining('120 (4 dòng)'), findsOneWidget);
    },
  );
}
