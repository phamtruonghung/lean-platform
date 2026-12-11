import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:lean_platform/auth/awaiting_approval_screen.dart';
import 'package:lean_platform/auth/sign_in_screen.dart';
import 'package:lean_platform/home_screen.dart';
import 'package:lean_platform/actions/actions_api.dart';
import 'package:lean_platform/kpi/kpi_api.dart';
import 'package:lean_platform/maintenance/maintenance_api.dart';
import 'package:lean_platform/people_api.dart';
import 'package:lean_platform/platform/change_password_screen.dart';
import 'package:lean_platform/platform/not_found_screen.dart';
import 'package:lean_platform/platform/platform_app.dart';
import 'package:lean_platform/quality/quality_api.dart';
import 'package:lean_platform/production/production_api.dart';
import 'package:lean_platform/safety/safety_api.dart';

import 'harness.dart' show FakeAuthGateway, meClient, pumpApp;

Map<String, dynamic> activeBody = {
  'status': 'active',
  'account': {'id': '1', 'email': 'a@b.c', 'displayName': 'A B', 'role': 'administrator'},
};

Map<String, dynamic> pendingBody = {
  'status': 'pending_approval',
  'account': {'email': 'a@b.c'},
};

void main() {
  testWidgets('a signed-out caller reaching a protected address arrives at sign-in',
      (tester) async {
    await pumpApp(
      tester,
      gateway: FakeAuthGateway(),
      client: meClient(() => activeBody),
      initialLocation: '/',
    );

    expect(find.byType(SignInScreen), findsOneWidget);
  });

  testWidgets('after signing in the caller is delivered to the address they asked for',
      (tester) async {
    final gateway = FakeAuthGateway();
    await pumpApp(
      tester,
      gateway: gateway,
      client: meClient(() => activeBody),
      initialLocation: '/deep/link',
    );

    expect(find.byType(SignInScreen), findsOneWidget);

    await tester.enterText(find.byType(TextFormField).first, 'a@b.c');
    await tester.enterText(find.byType(TextFormField).last, 'password');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();

    // /deep/link matches no route, so the caller is delivered there and gets
    // the not-found Screen — which is the point: they were delivered, not
    // dumped on the home Screen.
    expect(find.byType(NotFoundScreen), findsOneWidget);
  });

  testWidgets('an Account awaiting Approval is sent to the awaiting-Approval Screen '
      'from every address', (tester) async {
    for (final location in ['/', '/some/deep/link']) {
      await pumpApp(
        tester,
        gateway: FakeAuthGateway(accessToken: 'a-token'),
        client: meClient(() => pendingBody),
        initialLocation: location,
      );

      expect(find.byType(AwaitingApprovalScreen), findsOneWidget);
      expect(find.text('Awaiting approval'), findsOneWidget);
    }
  });

  testWidgets('an admitted Account reaching a protected address is not redirected',
      (tester) async {
    await pumpApp(
      tester,
      gateway: FakeAuthGateway(accessToken: 'a-token'),
      client: meClient(() => activeBody),
      initialLocation: '/',
    );

    expect(find.byType(HomeScreen), findsOneWidget);
    expect(find.text('Welcome, A B'), findsOneWidget);
  });

  testWidgets('an address matching no Screen renders the not-found Screen', (tester) async {
    await pumpApp(
      tester,
      gateway: FakeAuthGateway(accessToken: 'a-token'),
      client: meClient(() => activeBody),
      initialLocation: '/nowhere',
    );

    expect(find.byType(NotFoundScreen), findsOneWidget);
  });

  testWidgets('a reload with an existing session restores the Screen with no sign-in flash',
      (tester) async {
    final gateway = FakeAuthGateway(accessToken: 'a-token');
    await tester.pumpWidget(
      PlatformApp(
        authGateway: gateway,
        peopleApi: PeopleApi(client: meClient(() => activeBody)),
        maintenanceApi: MaintenanceApi(client: meClient(() => activeBody)),
        actionsApi: ActionsApi(client: meClient(() => activeBody)),
        // The Quality Module's own client over the same stub wire (issue
        // #203) — this test never leaves Home, so nothing here answers a
        // quality address, but `PlatformApp` requires the client all the same.
        qualityApi: QualityApi(client: meClient(() => activeBody)),
        // The Safety Module's own client (issue #226) — same reasoning as
        // qualityApi above.
        safetyApi: SafetyApi(client: meClient(() => activeBody)),
        // The Production Module's own client (issue #339) — same reasoning.
        productionApi: ProductionApi(client: meClient(() => activeBody)),
        // The KPI Module's own client (ADR-0055) — same reasoning.
        kpiApi: KpiApi(client: meClient(() => activeBody)),
        initialLocation: '/',
      ),
    );
    // First frame only, before /me has resolved. AccountBloc computes its
    // initial state from the gateway's current token directly, so a caller
    // reloading with a live session never passes through AccountSignedOut —
    // if it had, this frame would show SignInScreen.
    expect(find.byType(SignInScreen), findsNothing);

    await tester.pumpAndSettle();
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('signing out clears the Account and returns to sign-in', (tester) async {
    final gateway = FakeAuthGateway(accessToken: 'a-token');
    await pumpApp(
      tester,
      gateway: gateway,
      client: meClient(() => activeBody),
      initialLocation: '/',
    );
    expect(find.byType(HomeScreen), findsOneWidget);

    await tester.tap(find.byTooltip('Sign out'));
    await tester.pumpAndSettle();

    expect(find.byType(SignInScreen), findsOneWidget);
  });

  testWidgets('a rejected session returns to sign-in rather than an error', (tester) async {
    var callCount = 0;
    final client = MockClient((request) async {
      callCount++;
      return http.Response(jsonEncode(<String, dynamic>{}), 401);
    });

    await pumpApp(
      tester,
      gateway: FakeAuthGateway(accessToken: 'a-stale-token'),
      client: client,
      initialLocation: '/',
    );

    expect(find.byType(SignInScreen), findsOneWidget);
    // Not a retry loop: exactly one call for the one token this session ever
    // had.
    expect(callCount, 1);
  });

  testWidgets('a role changed on the server takes effect on the next token', (tester) async {
    var body = pendingBody;
    final gateway = FakeAuthGateway(accessToken: 'token-1');
    await pumpApp(
      tester,
      gateway: gateway,
      client: meClient(() => body),
      initialLocation: '/',
    );
    expect(find.byType(AwaitingApprovalScreen), findsOneWidget);

    body = activeBody;
    gateway.emitToken('token-2');
    await tester.pumpAndSettle();

    expect(find.byType(HomeScreen), findsOneWidget);
  });

  group('an Account whose password an administrator reset', () {
    Map<String, dynamic> mustChangeBody(bool must) => {
          'status': 'active',
          'account': {
            'id': '1',
            'email': 'a@b.c',
            'displayName': 'A B',
            'role': 'administrator',
            'mustChangePassword': must,
          },
        };

    testWidgets('is sent to the change-password Screen from every address', (tester) async {
      for (final location in ['/', '/some/deep/link']) {
        await pumpApp(
          tester,
          gateway: FakeAuthGateway(accessToken: 'a-token'),
          client: meClient(() => mustChangeBody(true)),
          initialLocation: location,
        );

        expect(find.byType(ChangePasswordScreen), findsOneWidget);
        expect(find.byType(HomeScreen), findsNothing);
      }
    });

    testWidgets('is released once a change clears the flag', (tester) async {
      var must = true;
      final requests = <String>[];
      final client = MockClient((request) async {
        requests.add('${request.method} ${request.url.path}');
        if (request.method == 'PUT' && request.url.path == '/api/people/me/password') {
          must = false;
          return http.Response(jsonEncode({'account': {'id': '1'}}), 200);
        }
        if (request.url.path == '/api/people/privacy-notice/acknowledgement') {
          return http.Response(jsonEncode({'currentVersion': 1, 'acknowledged': true}), 200);
        }
        return http.Response(jsonEncode(mustChangeBody(must)), 200);
      });
      await pumpApp(
        tester,
        gateway: FakeAuthGateway(accessToken: 'a-token'),
        client: client,
        initialLocation: '/',
      );
      expect(find.byType(ChangePasswordScreen), findsOneWidget);

      await tester.enterText(find.byKey(ChangePasswordScreen.currentFieldKey), 'temporary pass');
      await tester.enterText(find.byKey(ChangePasswordScreen.newFieldKey), 'a brand new passphrase');
      await tester.tap(find.byKey(ChangePasswordScreen.submitKey));
      await tester.pumpAndSettle();

      expect(requests, contains('PUT /api/people/me/password'));
      expect(find.byType(ChangePasswordScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
    });

    testWidgets('an Account with the flag clear cannot linger on the Screen', (tester) async {
      await pumpApp(
        tester,
        gateway: FakeAuthGateway(accessToken: 'a-token'),
        client: meClient(() => mustChangeBody(false)),
        initialLocation: '/change-password',
      );

      expect(find.byType(ChangePasswordScreen), findsNothing);
      expect(find.byType(HomeScreen), findsOneWidget);
    });
  });
}
