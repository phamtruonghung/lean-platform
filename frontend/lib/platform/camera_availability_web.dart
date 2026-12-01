/// The browser's own answer to "can this page use a camera?" (`package:web`, no
/// plugin and no native code). Only compiled where `dart.library.js_interop`
/// exists; see `camera_availability.dart`.
library;

import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'camera_availability.dart';

class _BrowserCameraAvailability implements CameraAvailability {
  const _BrowserCameraAvailability();

  /// `window.isSecureContext`. The browser computes it — an `https://` address,
  /// `localhost`, a `file://` document — so this is not a guess from the URL
  /// string, and it also covers the reverse proxies and tunnels the app is
  /// reached through in production.
  @override
  bool get isSecureContext => web.window.isSecureContext;

  /// `navigator.mediaDevices != null`, asked as a property test rather than by
  /// reading the property: in an insecure context Chromium does not leave it
  /// `null`, it *removes* it, and a non-nullable getter on a removed property
  /// throws instead of answering.
  @override
  bool get hasCameraApi => web.window.navigator.has('mediaDevices');
}

CameraAvailability createCameraAvailability() => const _BrowserCameraAvailability();
