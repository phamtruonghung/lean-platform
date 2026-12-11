/// The administrator's edit of the personal data notice (Law 91/2025): the
/// Destination is offered to a holder of ADM_ACCOUNTS_CHANGE only, the form
/// saves with PUT, raising the version sends the next one, and a refusal shows
/// the API's own message.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/people/privacy_notice_settings_screen.dart';
import 'package:lean_platform/platform/access_denied_screen.dart';
import 'package:lean_platform/platform/destinations.dart';
import 'package:lean_platform/platform/router.dart';
import 'harness.dart' show FakeAuthGateway, FakeWire, PeopleWireMembers, pumpApp;

FakeWire _wire({List<String>? permissions}) => FakeWire(
      role: Roles.admin,
      mePermissions: permissions ??
          const ['PPL_DIRECTORY_DISPLAY', 'ADM_ACCOUNTS_DISPLAY', 'ADM_ACCOUNTS_CHANGE'],
    )..privacyNotice = {
        'version': 2,
        'companyLegalName': 'Old Name Ltd',
        'companyAddress': null,
        'dataProtectionContact': {'name': null, 'email': null, 'phone': null},
        'retention': [
          {'category': 'Payroll', 'period': '10 years'},
        ],
      };

Future<void> _open(WidgetTester tester, FakeWire wire) => pumpApp(
      tester,
      gateway: FakeAuthGateway(accessToken: 'a-token'),
      client: wire.client,
      initialLocation: Routes.privacyNoticeSettings,
    );

Future<void> _type(WidgetTester tester, Key key, String text) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.enterText(find.byKey(key), text);
}

Future<void> _tap(WidgetTester tester, Key key) async {
  await tester.ensureVisible(find.byKey(key));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(key));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('an administrator edits the company identity, contact and retention and saves with PUT',
      (tester) async {
    final wire = _wire();
    await _open(tester, wire);

    expect(find.byKey(PrivacyNoticeSettingsScreen.versionKey), findsOneWidget);
    // A holder is offered the Destination: its label is in the sidebar.
    expect(find.text('Personal data notice'), findsWidgets);
    expect(find.text('Old Name Ltd'), findsOneWidget);
    expect(find.text('Payroll'), findsOneWidget);

    await _type(tester, PrivacyNoticeSettingsScreen.companyNameKey, '  Mau Co., Ltd  ');
    await _type(tester, PrivacyNoticeSettingsScreen.companyAddressKey, '1 Mau Street');
    await _type(tester, PrivacyNoticeSettingsScreen.contactNameKey, 'Nguyen Van A');
    await _type(tester, PrivacyNoticeSettingsScreen.contactEmailKey, 'dpo@example.test');
    await _type(tester, PrivacyNoticeSettingsScreen.contactPhoneKey, '0900 000 000');
    await _type(tester, PrivacyNoticeSettingsScreen.periodKey(0), '5 years');
    await _tap(tester, PrivacyNoticeSettingsScreen.addRowKey);
    await _type(tester, PrivacyNoticeSettingsScreen.categoryKey(1), 'Attendance');
    await _type(tester, PrivacyNoticeSettingsScreen.periodKey(1), '2 years');
    await _tap(tester, PrivacyNoticeSettingsScreen.saveKey);

    expect(wire.requests, contains('PUT /api/people/privacy-notice'));
    expect(wire.privacyNoticeUpdates, [
      {
        'companyLegalName': 'Mau Co., Ltd',
        'companyAddress': '1 Mau Street',
        'dataProtectionContact': {
          'name': 'Nguyen Van A',
          'email': 'dpo@example.test',
          'phone': '0900 000 000',
        },
        'retention': [
          {'category': 'Payroll', 'period': '5 years'},
          {'category': 'Attendance', 'period': '2 years'},
        ],
      },
    ]);
    expect(find.byKey(PrivacyNoticeSettingsScreen.savedKey), findsOneWidget);
    expect(find.byKey(PrivacyNoticeSettingsScreen.failureKey), findsNothing);
  });

  testWidgets('raising the version sends the next version', (tester) async {
    final wire = _wire();
    await _open(tester, wire);

    await _tap(tester, PrivacyNoticeSettingsScreen.raiseVersionKey);
    await _tap(tester, PrivacyNoticeSettingsScreen.saveKey);

    expect(wire.privacyNoticeUpdates.single['version'], 3);
    expect(find.text('Current version: 3'), findsOneWidget);
    expect(tester.widget<CheckboxListTile>(find.byKey(PrivacyNoticeSettingsScreen.raiseVersionKey)).value,
        isFalse);

    // Saved again without the box: the version is left out of the body.
    await _tap(tester, PrivacyNoticeSettingsScreen.saveKey);
    expect(wire.privacyNoticeUpdates.last.containsKey('version'), isFalse);
  });

  testWidgets('an Account without ADM_ACCOUNTS_CHANGE is not offered the settings', (tester) async {
    final wire = _wire(permissions: const ['PPL_DIRECTORY_DISPLAY', 'ADM_ACCOUNTS_DISPLAY']);
    await _open(tester, wire);
    expect(find.byType(AccessDeniedScreen), findsOneWidget);
    expect(find.byKey(PrivacyNoticeSettingsScreen.saveKey), findsNothing);
    expect(wire.requests, isNot(contains('GET /api/people/privacy-notice')));

    expect(find.text('Directory'), findsWidgets);
    expect(find.text('Personal data notice'), findsNothing);
  });

  testWidgets("a refused save shows the API's message", (tester) async {
    final wire = _wire()..privacyNoticeUpdateStatus = 400;
    await _open(tester, wire);
    await _tap(tester, PrivacyNoticeSettingsScreen.saveKey);

    expect(wire.privacyNoticeUpdates, hasLength(1));
    expect(find.text('version cannot go below the current version 2'), findsOneWidget);
    expect(find.byKey(PrivacyNoticeSettingsScreen.savedKey), findsNothing);
    expect(wire.privacyNotice['companyLegalName'], 'Old Name Ltd');
  });
}
