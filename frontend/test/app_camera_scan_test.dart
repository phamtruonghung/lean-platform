/// `AppCameraScan` in the three situations a page can be in.
///
/// The card this file answers was a real report: an operator on the shop-floor
/// machine, at `http://192.168.15.164`, pressed a field's camera button and read
/// "This browser cannot read a code with the camera". The browser was not the
/// problem — the address was. A plain-`http` page is an insecure context, and
/// Chromium removes `navigator.mediaDevices` from one; `mobile_scanner` reports
/// that as `unsupported`, the same code it uses for a browser too old to have
/// media capture at all. One sentence, two causes, the wrong one said first.
///
/// So these tests do not mock the scanner: they hand the dialog a probe (the
/// seam in `platform/camera_availability.dart`) and assert **what a person reads
/// on screen** — heading and body — in both languages the app ships, plus the
/// one structural fact that matters: no `MobileScanner` is built at all when the
/// page cannot use a camera. A preview is a permission prompt and a black box;
/// the pre-check is what stops both, and this is where that is measured.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/l10n/app_localizations.dart';
import 'package:lean_platform/platform/camera_availability.dart';
import 'package:lean_platform/theme.dart';
import 'package:lean_platform/widgets/app_camera_scan.dart';
import 'package:lean_platform/widgets/app_dialog.dart';

const _buttonName = 'probe';

/// A probe with fixed answers — what a test has instead of a browser.
class _FixedCameraAvailability implements CameraAvailability {
  const _FixedCameraAvailability({required this.isSecureContext, required this.hasCameraApi});

  @override
  final bool isSecureContext;

  @override
  final bool hasCameraApi;
}

/// The button under a real `MaterialApp` carrying the Platform's own catalogue,
/// so the words on screen are the ones the app ships in [locale].
Widget _app(Locale locale) => MaterialApp(
      theme: buildAppTheme(),
      locale: locale,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: Center(
          child: AppCameraScanButton(name: _buttonName, onScanned: (_) {}),
        ),
      ),
    );

/// Taps the button and waits for the dialog to be fully up.
///
/// `settle: false` is for the case where a `MobileScanner` *is* built: it holds
/// streams a widget test cannot settle, so that one drives the frame clock by
/// hand instead of asking `pumpAndSettle` to find a quiet tree.
Future<void> _open(WidgetTester tester, Locale locale, {bool settle = true}) async {
  await tester.pumpWidget(_app(locale));
  await tester.tap(find.byKey(AppCameraScanButton.keyOf(_buttonName)));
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
    // The reported case: `http://192.168.15.164`, Chrome 97 on Windows 7. The
    // probe answers what the browser would: no secure context, and (because
    // Chromium removes it) no `mediaDevices` either.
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
      testWidgets('the dialog says so, and builds no scanner — ${locale.languageCode}',
          (WidgetTester tester) async {
        stub(const _FixedCameraAvailability(isSecureContext: false, hasCameraApi: false));

        await _open(tester, locale);

        // What the person reads: the cause that actually holds, and the address
        // that works.
        expect(find.text(title), findsOneWidget);
        expect(find.text(body), findsOneWidget);
        // And what the person is told to do: the address a plant tablet on the
        // LAN actually uses, named before the public one.
        expect(
          find.textContaining('https://192.168.15.164'),
          findsOneWidget,
        );
        expect(
          find.textContaining('https://relats-lean-platform.digitalciapp.com'),
          findsOneWidget,
        );

        // And what is *not* built: no preview, so no permission prompt and no
        // black box. This is the fix — not only a nicer sentence.
        expect(find.byKey(CameraScanDialog.previewKey), findsNothing);

        // The way out is still there, unchanged.
        expect(
          find.byKey(AppDialog.actionKey(CameraScanDialog.closeId)),
          findsOneWidget,
        );
      });
    }

    testWidgets('Close leaves the field untouched', (WidgetTester tester) async {
      stub(const _FixedCameraAvailability(isSecureContext: false, hasCameraApi: false));
      var scanned = false;

      await tester.pumpWidget(MaterialApp(
        theme: buildAppTheme(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Center(
            child: AppCameraScanButton(name: _buttonName, onScanned: (_) => scanned = true),
          ),
        ),
      ));
      await tester.tap(find.byKey(AppCameraScanButton.keyOf(_buttonName)));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(AppDialog.actionKey(CameraScanDialog.closeId)));
      await tester.pumpAndSettle();

      expect(find.byType(AppDialog), findsNothing);
      expect(scanned, isFalse);
    });
  });

  group('a secure page and a browser with no media capture', () {
    // A secure context rules out the address; `mediaDevices` missing rules in
    // the browser — the Chrome-97-on-Windows-7 half of the report, had the page
    // been served over https.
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
      testWidgets('the dialog blames the browser, not the address — ${locale.languageCode}',
          (WidgetTester tester) async {
        stub(const _FixedCameraAvailability(isSecureContext: true, hasCameraApi: false));

        await _open(tester, locale);

        expect(find.text(title), findsOneWidget);
        expect(find.text(body), findsOneWidget);
        // The sentence that used to be said here — that the *page* is at fault —
        // is gone: no address in it, no https:// advice.
        expect(find.textContaining('https://relats-lean-platform'), findsNothing);
        expect(find.byKey(CameraScanDialog.previewKey), findsNothing);
      });
    }
  });

  group('a page that can use the camera', () {
    // Both answers true: the path every existing test and every real phone took
    // before this change, unchanged — the dialog builds the scanner.
    testWidgets('the dialog builds the preview, and says what to do with it',
        (WidgetTester tester) async {
      stub(const _FixedCameraAvailability(isSecureContext: true, hasCameraApi: true));

      await _open(tester, const Locale('en'), settle: false);

      expect(find.byKey(CameraScanDialog.previewKey), findsOneWidget);
      expect(find.text('Scan a code'), findsOneWidget);
      expect(
        find.text('Point the camera at the code — it is read as soon as it is recognised.'),
        findsOneWidget,
      );
      // None of the refusals is on screen.
      expect(find.textContaining('is not HTTPS'), findsNothing);
      expect(find.textContaining('too old'), findsNothing);
    });
  });
}
