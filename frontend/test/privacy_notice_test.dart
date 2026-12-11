/// The personal data notice Screen (Law 91/2025): reachable from the sign-in
/// Screen and from the Shell's account menu, shows the administrator's facts
/// where they are set and a marked placeholder where they are not.
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/auth/sign_in_screen.dart';
import 'package:lean_platform/people/privacy_notice_screen.dart';
import 'package:lean_platform/platform/router.dart';
import 'package:lean_platform/platform/shell.dart';
import 'harness.dart' show FakeAuthGateway, FakeWire, PeopleWireMembers, pumpApp;

const String _placeholder = 'Not configured — an administrator needs to enter this';

Future<void> openNotice(WidgetTester tester, FakeWire wire, {String? token = 'a-token'}) => pumpApp(
      tester,
      gateway: FakeAuthGateway(accessToken: token),
      client: wire.client,
      initialLocation: Routes.privacyNotice,
    );

void main() {
  testWidgets('the sign-in link opens the privacy notice', (tester) async {
    final wire = FakeWire();
    await pumpApp(tester, gateway: FakeAuthGateway(), client: wire.client);

    expect(find.byType(SignInScreen), findsOneWidget);
    await tester.ensureVisible(find.byKey(SignInScreen.privacyNoticeLinkKey));
    await tester.tap(find.byKey(SignInScreen.privacyNoticeLinkKey));
    await tester.pumpAndSettle();

    expect(find.byType(PrivacyNoticeScreen), findsOneWidget);
    expect(wire.requests, contains('GET /api/auth/privacy-notice'));
  });

  testWidgets('unset company identity, contact and retention show the not-configured placeholder',
      (tester) async {
    await openNotice(tester, FakeWire());

    // Company name, address, contact name, email, phone and retention.
    expect(find.byKey(PrivacyNoticeBody.placeholderKey), findsNWidgets(6));
    expect(find.text(_placeholder), findsAtLeastNWidgets(6));
    expect(find.byKey(PrivacyNoticeBody.versionKey), findsOneWidget);
  });

  testWidgets('configured values are shown', (tester) async {
    final wire = FakeWire()
      ..privacyNotice = {
        'version': 3,
        'companyLegalName': 'Cong ty TNHH Mau',
        'companyAddress': '1 Duong Mau, Ha Noi',
        'dataProtectionContact': {'name': 'Nguyen Van A', 'email': 'dpo@example.test', 'phone': '0900 000 000'},
        'retention': [
          {'category': 'Attendance records', 'period': '5 years'},
        ],
      };
    await openNotice(tester, wire);

    expect(find.byKey(PrivacyNoticeBody.placeholderKey), findsNothing);
    expect(find.text('Cong ty TNHH Mau'), findsOneWidget);
    expect(find.text('1 Duong Mau, Ha Noi'), findsOneWidget);
    expect(find.text('Nguyen Van A'), findsOneWidget);
    expect(find.text('dpo@example.test'), findsOneWidget);
    expect(find.text('0900 000 000'), findsOneWidget);
    expect(find.text('Attendance records: 5 years'), findsOneWidget);
    expect(find.text('Notice version 3'), findsOneWidget);
  });

  testWidgets('a signed-in user reaches the notice from the Shell menu', (tester) async {
    final wire = FakeWire();
    await pumpApp(tester, gateway: FakeAuthGateway(accessToken: 'a-token'), client: wire.client);

    await tester.tap(find.byKey(PlatformShell.accountMenuKey));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(PlatformShell.privacyNoticeKey));
    await tester.pumpAndSettle();

    expect(find.byType(PrivacyNoticeScreen), findsOneWidget);
    expect(wire.requests, contains('GET /api/people/privacy-notice'));
  });
}
