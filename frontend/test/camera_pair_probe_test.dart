/// `CameraPairScanDialog` in the three situations a page can be in.
///
/// This is the **shift-declaration Screen's** scanner — the one the plant uses
/// to read a tem's cartons and bags — and it was the last camera in the app
/// without the pre-check `CameraScanDialog` got. On plain `http` the browser
/// removes `navigator.mediaDevices`, both cameras report that as `unsupported`,
/// and the dialog said "this browser is too old" about a page served from
/// `http://192.168.15.164`. The address is the fault, and the address is what
/// the person can change.
///
/// So these tests hand the dialog the probe (`platform/camera_availability.dart`)
/// and assert **what a person reads on screen** in both languages, plus the one
/// structural fact that matters: no preview box and no `MobileScanner` is built
/// at all on a page that cannot use a camera. The pair's own two-scan state
/// machine is `camera_pair_test.dart`'s subject and is not re-tested here.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'package:lean_platform/l10n/app_localizations.dart';
import 'package:lean_platform/platform/camera_availability.dart';
import 'package:lean_platform/theme.dart';
import 'package:lean_platform/widgets/app_camera_scan.dart';
import 'package:lean_platform/widgets/app_dialog.dart';

const _invokerKey = ValueKey<String>('test-open-pair-scan-probe');

/// A probe with fixed answers — what a test has instead of a browser.
class _FixedCameraAvailability implements CameraAvailability {
  const _FixedCameraAvailability({required this.isSecureContext, required this.hasCameraApi});

  @override
  final bool isSecureContext;

  @override
  final bool hasCameraApi;
}

/// A button that opens the pair dialog exactly as the shift-declaration Screen
/// does — no `frames` seam, so the dialog asks the page and then the camera.
Widget _app(Locale locale) => MaterialApp(
      theme: buildAppTheme(),
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Builder(
          builder: (context) => FilledButton(
            key: _invokerKey,
            onPressed: () => showDialog<List<String>>(
              context: context,
              builder: (_) => const CameraPairScanDialog(),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );

/// Taps the button and waits for the dialog to be fully up.
///
/// `settle: false` is for the case where a `MobileScanner` *is* built: it holds
/// streams a widget test cannot settle, so that one drives the frame clock by
/// hand instead of asking `pumpAndSettle` to find a quiet tree.
Future<void> _open(WidgetTester tester, Locale locale, {bool settle = true}) async {
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = const Size(1000, 1100);
  addTearDown(tester.view.reset);

  await tester.pumpWidget(_app(locale));
  await tester.tap(find.byKey(_invokerKey));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
}

void main() {
  /// The probe is a live top-level: put it back once each test is done, so no
  /// refusal leaks into the next file's tests.
  void stub(CameraAvailability availability) {
    cameraAvailability = availability;
    addTearDown(() => cameraAvailability = createCameraAvailability());
  }

  group('plain http — an insecure context', () {
    for (final (locale, title, body) in const [
      (
        Locale('en'),
        'This page is not HTTPS, so the camera cannot open',
        'The camera only works on an https:// address. Open '
            'https://192.168.15.164 (on the company network) or '
            'https://relats-lean-platform.digitalciapp.com, type the code, or '
            'use the shop-floor reader.',
      ),
      (
        Locale('vi'),
        'Trang này không dùng HTTPS nên camera không mở được',
        'Camera chỉ hoạt động trên địa chỉ https://. Hãy mở '
            'https://192.168.15.164 (trong mạng công ty) hoặc '
            'https://relats-lean-platform.digitalciapp.com, hoặc nhập mã bằng '
            'tay, hoặc dùng đầu đọc ở xưởng.',
      ),
    ]) {
      testWidgets('the pair dialog says so, and builds no preview — ${locale.languageCode}',
          (WidgetTester tester) async {
        stub(const _FixedCameraAvailability(isSecureContext: false, hasCameraApi: false));

        await _open(tester, locale);

        // What the person reads: the cause that holds, and the address that works.
        expect(find.text(title), findsOneWidget);
        expect(find.text(body), findsOneWidget);
        expect(find.textContaining('https://192.168.15.164'), findsOneWidget);
        expect(find.textContaining('https://relats-lean-platform.digitalciapp.com'), findsOneWidget);

        // The dialog's own heading is gone — this is not a scan any more.
        expect(find.text('Scan a tem'), findsNothing);

        // And what is *not* built: no preview box, no scanner, so no permission
        // prompt and no black rectangle on a page that can never open a camera.
        expect(find.byKey(CameraPairScanDialog.previewKey), findsNothing);
        expect(find.byType(MobileScanner), findsNothing);

        // The way out is still there, unchanged.
        expect(find.byKey(AppDialog.actionKey(CameraPairScanDialog.closeId)), findsOneWidget);
      });
    }

    testWidgets('Close leaves the dialog with no answer', (WidgetTester tester) async {
      stub(const _FixedCameraAvailability(isSecureContext: false, hasCameraApi: false));

      await _open(tester, const Locale('en'));
      await tester.tap(find.byKey(AppDialog.actionKey(CameraPairScanDialog.closeId)));
      await tester.pumpAndSettle();

      expect(find.byType(CameraPairScanDialog), findsNothing);
    });
  });

  group('a secure page and a browser with no media capture', () {
    for (final (locale, title, body) in const [
      (
        Locale('en'),
        'This browser cannot read a code with the camera',
        'This browser is too old to give a page the camera. Type the code '
            'instead, or use the shop-floor reader.',
      ),
      (
        Locale('vi'),
        'Trình duyệt này không đọc được mã bằng camera',
        'Trình duyệt này quá cũ nên không cấp được camera cho trang. Hãy nhập '
            'mã bằng tay, hoặc dùng đầu đọc ở xưởng.',
      ),
    ]) {
      testWidgets('the pair dialog blames the browser, not the address — ${locale.languageCode}',
          (WidgetTester tester) async {
        stub(const _FixedCameraAvailability(isSecureContext: true, hasCameraApi: false));

        await _open(tester, locale);

        expect(find.text(title), findsOneWidget);
        expect(find.text(body), findsOneWidget);
        // The address is not the cause on a secure page, so it is not offered.
        expect(find.textContaining('https://192.168.15.164'), findsNothing);
        expect(find.byKey(CameraPairScanDialog.previewKey), findsNothing);
        expect(find.byType(MobileScanner), findsNothing);
      });
    }
  });

  group('a page that can use the camera', () {
    // Both answers true: the path every real phone and every existing pair test
    // takes — the dialog builds the scanner and shows the pair's progress.
    testWidgets('the pair dialog builds the preview', (WidgetTester tester) async {
      stub(const _FixedCameraAvailability(isSecureContext: true, hasCameraApi: true));

      await _open(tester, const Locale('en'), settle: false);

      expect(find.byKey(CameraPairScanDialog.previewKey), findsOneWidget);
      expect(find.byType(MobileScanner), findsOneWidget);
      expect(find.text('Scan a tem'), findsOneWidget);
      expect(find.byKey(CameraPairScanDialog.progressKey), findsOneWidget);
      // None of the refusals is on screen.
      expect(find.textContaining('is not HTTPS'), findsNothing);
      expect(find.textContaining('too old'), findsNothing);
    });
  });
}
