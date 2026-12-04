/// The camera preview stays inside its box (the tablet bug where the web camera's
/// `<video>` painted over the footer).
///
/// A web camera is a platform view, and a platform view is not clipped by the
/// widgets around it, so the dialogs clip the preview themselves. A widget test
/// has no platform view, so the camera is a fake whose `view` is a keyed box
/// that fills whatever holds it (`AppCameraScan.cameraFactory`); what is pinned
/// is that the view fills exactly the preview box, sits under a `ClipRect` of
/// that same rectangle, and never reaches the bar or the footer.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/platform/tem_camera.dart';
import 'package:lean_platform/theme.dart';
import 'package:lean_platform/widgets/app_camera_scan.dart';
import 'package:lean_platform/widgets/app_dialog.dart';

import 'harness.dart' show loadAppFonts;
import 'tem_feedback_recorder.dart';

const _viewKey = ValueKey<String>('fake-camera-view');
const _cartonTem = ['*PLAS8NN005TU120*095L-32824*1800*PC*09*', '*CX-40 X 30 X26*15987259*'];

class _FakeCamera implements TemCamera {
  @override
  Widget get view => SizedBox.expand(key: _viewKey);

  @override
  Future<bool> get torchAvailable async => false;

  @override
  bool get torchOn => false;

  @override
  Future<void> toggleTorch() async {}

  @override
  Future<void> close() async {}
}

/// Installs the fake camera and returns the listener the dialog gave it, so a
/// test can feed it a tem.
TemCodesListener Function() _installCamera() {
  TemCodesListener? listener;
  AppCameraScan.cameraFactory = ({required onRead, required onFailure}) async {
    listener = onRead;
    return _FakeCamera();
  };
  AppCameraScan.feedbackFactory = RecordingFeedback.new;
  addTearDown(() {
    AppCameraScan.cameraFactory = null;
    AppCameraScan.feedbackFactory = null;
  });
  return () => listener!;
}

Future<void> _mount(WidgetTester tester, Size size, double textScale, Widget Function(BuildContext) dialog,
    {bool settle = true}) async {
  tester.view.devicePixelRatio = 1.5;
  tester.view.physicalSize = size * 1.5;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(() {
    tester.view.reset();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
  await tester.pumpWidget(
    MaterialApp(
      theme: buildAppTheme(Brightness.light),
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: Builder(
          builder: (context) => FilledButton(
            key: const ValueKey<String>('open'),
            onPressed: () => showDialog<void>(context: context, builder: dialog),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.byKey(const ValueKey<String>('open')));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    // A real `MobileScanner` holds streams a widget test cannot settle; drive
    // the clock by hand instead.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
  }
}

/// The view sits under a `ClipRect` that is exactly [preview] and nothing larger.
void _expectClippedTo(WidgetTester tester, Rect preview) {
  final clips = find.ancestor(of: find.byKey(_viewKey), matching: find.byType(ClipRect));
  expect(clips, findsWidgets);
  expect(
    [for (final clip in clips.evaluate()) tester.getRect(find.byElementPredicate((e) => e == clip))],
    contains(preview),
  );
}

/// A `ClipRect` inside the preview box [previewKey] that is exactly [preview]:
/// the video may paint edge to edge of that box and not one pixel beyond it.
void _expectPreviewClippedTo(WidgetTester tester, Key previewKey, Rect preview) {
  final clips = find.descendant(of: find.byKey(previewKey), matching: find.byType(ClipRect));
  expect(clips, findsWidgets);
  expect(
    [for (final clip in clips.evaluate()) tester.getRect(find.byElementPredicate((e) => e == clip))],
    contains(preview),
  );
}

void main() {
  setUpAll(loadAppFonts);

  for (final (name, size) in [('1280x800', const Size(1280, 800)), ('800x1280', const Size(800, 1280))]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('the tem session camera is clipped to its preview box and clear of the bar and footer: '
          '$name at text scale $scale', (tester) async {
        final listener = _installCamera();
        await _mount(
          tester,
          size,
          scale,
          (_) => CameraTemSessionDialog(
            startsWithCarton: true,
            submit: (codes, {required carton, cartonId}) async =>
                const TemSessionStep.refused('This bag tem was already scanned on 2026-05-05'),
          ),
        );
        listener()(_cartonTem);
        await tester.pumpAndSettle();

        expect(tester.takeException(), isNull);
        final view = tester.getRect(find.byKey(_viewKey));
        final preview = tester.getRect(find.byKey(CameraTemSessionDialog.previewKey));
        expect(view, preview);
        _expectClippedTo(tester, preview);
        final bar = tester.getRect(find.byKey(CameraTemSessionDialog.barKey));
        final message = tester.getRect(find.byKey(CameraTemSessionDialog.messageKey));
        expect(bar.overlaps(view), isFalse);
        expect(message.overlaps(view), isFalse);
      });
    }
  }

  testWidgets('the pair dialog camera is clipped to its preview box', (tester) async {
    _installCamera();
    await _mount(tester, const Size(1280, 800), 1.0, (_) => const CameraPairScanDialog());

    final view = tester.getRect(find.byKey(_viewKey));
    final preview = tester.getRect(find.byKey(CameraPairScanDialog.previewKey));
    expect(view, preview);
    _expectClippedTo(tester, preview);
  });

  // The generic "Scan a code" dialog every picker opens. Its preview is a
  // `MobileScanner` platform view too on the web, and it was the one surface
  // #686 did not clip. There is no fake view here (the dialog builds the
  // package's scanner, not `AppCameraScan.cameraFactory`), so what is pinned is
  // the container: a `ClipRect` that is exactly the preview box.
  for (final (name, size, scale) in [
    ('1280x800 at 1.0', const Size(1280, 800), 1.0),
    ('800x1280 at 2.0', const Size(800, 1280), 2.0),
  ]) {
    testWidgets('the scan dialog camera is clipped to its preview box: $name', (tester) async {
      await _mount(tester, size, scale, (_) => const CameraScanDialog(), settle: false);

      final preview = tester.getRect(find.byKey(CameraScanDialog.previewKey));
      expect(preview.height, 280);
      _expectPreviewClippedTo(tester, CameraScanDialog.previewKey, preview);
      // The clip is the preview's own rectangle, not the dialog's: the box the
      // person sees is the box the video may paint in, edge to edge.
      final dialog = tester.getRect(find.byType(AppDialog));
      expect(dialog.contains(preview.topLeft), isTrue);
      expect(dialog.contains(preview.bottomRight - const Offset(0.01, 0.01)), isTrue);
    });
  }
}
