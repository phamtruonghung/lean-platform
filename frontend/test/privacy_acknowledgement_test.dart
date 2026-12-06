/// The privacy notice acknowledgement gate (Law 91/2025): an approved Account
/// that has not acknowledged the current notice version is held on the
/// acknowledgement Screen, after any temporary password is changed.
library;

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:lean_platform/home_screen.dart';
import 'package:lean_platform/people/privacy_acknowledgement_screen.dart';
import 'package:lean_platform/platform/change_password_screen.dart';

import 'harness.dart' show FakeAuthGateway, FakeWire, PeopleWire, PeopleWireMembers, pumpApp;

Future<void> open(WidgetTester tester, FakeWire wire, {String? location}) => pumpApp(
      tester,
      gateway: FakeAuthGateway(accessToken: 'a-token'),
      client: wire.client,
      initialLocation: location ?? '/',
    );

Future<void> checkBox(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(PrivacyAcknowledgementScreen.checkboxKey));
  await tester.tap(find.byKey(PrivacyAcknowledgementScreen.checkboxKey));
  await tester.pumpAndSettle();
}

FilledButton continueButton(WidgetTester tester) =>
    tester.widget<FilledButton>(find.byKey(PrivacyAcknowledgementScreen.continueKey));

void main() {
  testWidgets(
      'an Account that has not acknowledged the current notice is redirected to the acknowledgement Screen after signing in',
      (tester) async {
    final wire = FakeWire(people: PeopleWire(privacyNoticeAcknowledged: false));
    final gateway = FakeAuthGateway();
    await pumpApp(tester, gateway: gateway, client: wire.client);
    gateway.emitToken('a-token');
    await tester.pumpAndSettle();

    expect(find.byType(PrivacyAcknowledgementScreen), findsOneWidget);
    expect(find.byType(HomeScreen), findsNothing);
  });

  testWidgets('Continue is disabled until the box is checked', (tester) async {
    await open(tester, FakeWire(people: PeopleWire(privacyNoticeAcknowledged: false)));

    final box = tester.widget<CheckboxListTile>(find.byKey(PrivacyAcknowledgementScreen.checkboxKey));
    expect(box.value, isFalse);
    expect(continueButton(tester).onPressed, isNull);

    await checkBox(tester);
    expect(continueButton(tester).onPressed, isNotNull);
  });

  testWidgets('Continue sends the notice\'s version and then moves on to the Shell', (tester) async {
    final wire = FakeWire(people: PeopleWire(privacyNoticeAcknowledged: false))..privacyNotice['version'] = 4;
    await open(tester, wire);

    await checkBox(tester);
    await tester.ensureVisible(find.byKey(PrivacyAcknowledgementScreen.continueKey));
    await tester.tap(find.byKey(PrivacyAcknowledgementScreen.continueKey));
    await tester.pumpAndSettle();

    expect(wire.privacyNoticeAcknowledgements, [
      {'version': 4},
    ]);
    expect(find.byType(PrivacyAcknowledgementScreen), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
  });

  testWidgets('a 409 reloads the notice and unchecks the box', (tester) async {
    final wire = FakeWire(people: PeopleWire(privacyNoticeAcknowledged: false))..privacyNoticeAcknowledgeStatus = 409;
    await open(tester, wire);

    await checkBox(tester);
    wire.privacyNotice['version'] = 2;
    await tester.ensureVisible(find.byKey(PrivacyAcknowledgementScreen.continueKey));
    await tester.tap(find.byKey(PrivacyAcknowledgementScreen.continueKey));
    await tester.pumpAndSettle();

    expect(find.byType(PrivacyAcknowledgementScreen), findsOneWidget);
    expect(find.byKey(PrivacyAcknowledgementScreen.changedKey), findsOneWidget);
    expect(tester.widget<CheckboxListTile>(find.byKey(PrivacyAcknowledgementScreen.checkboxKey)).value, isFalse);
    expect(continueButton(tester).onPressed, isNull);
    expect(wire.requests.where((r) => r == 'GET /api/people/privacy-notice').length, 2);
  });

  testWidgets('a temporary password is changed before the notice is acknowledged', (tester) async {
    var must = true;
    var acknowledged = false;
    final requests = <String>[];
    final client = MockClient((request) async {
      final path = request.url.path;
      requests.add('${request.method} $path');
      if (request.method == 'PUT' && path == '/api/people/me/password') {
        must = false;
        return http.Response(jsonEncode({'account': {'id': '1'}}), 200);
      }
      if (path == '/api/people/privacy-notice/acknowledgement') {
        return http.Response(jsonEncode({'currentVersion': 1, 'acknowledged': acknowledged}), 200);
      }
      if (path == '/api/people/privacy-notice') {
        return http.Response(
          jsonEncode({
            'notice': {
              'version': 1,
              'companyLegalName': null,
              'companyAddress': null,
              'dataProtectionContact': {'name': null, 'email': null, 'phone': null},
              'retention': <Map<String, dynamic>>[],
            },
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'status': 'active',
          'account': {
            'id': '1',
            'email': 'a@b.c',
            'displayName': 'A B',
            'role': 'administrator',
            'mustChangePassword': must,
          },
        }),
        200,
      );
    });
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: client, initialLocation: '/');

    expect(find.byType(ChangePasswordScreen), findsOneWidget);
    expect(find.byType(PrivacyAcknowledgementScreen), findsNothing);

    await tester.enterText(find.byKey(ChangePasswordScreen.currentFieldKey), 'temporary pass');
    await tester.enterText(find.byKey(ChangePasswordScreen.newFieldKey), 'a brand new passphrase');
    await tester.tap(find.byKey(ChangePasswordScreen.submitKey));
    await tester.pumpAndSettle();

    expect(find.byType(ChangePasswordScreen), findsNothing);
    expect(find.byType(PrivacyAcknowledgementScreen), findsOneWidget);
  });

  testWidgets('an Account that has acknowledged is not redirected', (tester) async {
    final wire = FakeWire();
    await open(tester, wire);

    expect(find.byType(PrivacyAcknowledgementScreen), findsNothing);
    expect(find.byType(HomeScreen), findsOneWidget);
    expect(wire.requests, contains('GET /api/people/privacy-notice/acknowledgement'));
  });
}
