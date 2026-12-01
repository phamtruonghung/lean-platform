/// What this page's own context allows the camera to do, asked *before* a
/// camera is built.
///
/// Two very different situations used to arrive at the same sentence. A page
/// served over plain `http` (the plant's own `http://192.168.15.164`) is an
/// **insecure context**: Chromium removes `navigator.mediaDevices` from it
/// entirely, so `mobile_scanner` reports `unsupported` and the dialog said "this
/// browser cannot read a code with the camera". A browser old enough to have no
/// media-capture API at all — Chrome 97 on the shop-floor machine, for one —
/// reports the same `unsupported`, and the same sentence. One of those the
/// operator can fix in ten seconds by opening the `https://` address; the other
/// they cannot fix at all. Saying "this browser cannot read a code" for both is
/// the app lying about the cause.
///
/// So the cause is asked here, from the document itself, and the dialog picks
/// its words from the answer. A seam for the same reason
/// [createDocumentChrome] is one: the app must be able to ask "can this page use
/// a camera?" without knowing it is running in a browser. The document lives
/// behind a conditional import ([createCameraAvailability]) and uses
/// `package:web`; on the Dart VM a widget test runs on, the stub answers
/// `true`/`true`, so every existing path is unchanged, and a test replaces
/// [cameraAvailability] with its own answer.
library;

import 'camera_availability_stub.dart'
    if (dart.library.js_interop) 'camera_availability_web.dart' as impl;

/// The two facts that decide whether a camera can open on this page.
///
/// Deliberately not one boolean: they name *different* causes, and the dialog
/// has different words — and a different promise about what would fix it — for
/// each.
abstract interface class CameraAvailability {
  /// True when the page is a **secure context** — `https://`, `localhost`, or a
  /// `file://` document. Chromium grants media capture only in one of these.
  bool get isSecureContext;

  /// True when the browser exposes `navigator.mediaDevices` at all. False both
  /// on a browser too old to have media capture and on an insecure context,
  /// which is why [isSecureContext] is asked first.
  bool get hasCameraApi;
}

/// What this platform can say: the browser's own answers on the web, and "yes,
/// yes" where there is no browser to ask. See this library's doc comment.
CameraAvailability createCameraAvailability() => impl.createCameraAvailability();

/// The probe the camera dialog reads. Nothing in the app assigns to it; a widget
/// test does, to put the dialog in one of the three situations (see
/// `test/app_camera_scan_test.dart`).
CameraAvailability cameraAvailability = createCameraAvailability();
