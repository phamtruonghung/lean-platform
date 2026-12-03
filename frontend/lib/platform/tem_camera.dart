/// The camera a production tem is read with.
///
/// A tem carries two DataMatrix symbols, and on the web the decoder that reads
/// them is the vendored zxing-wasm build — not the `mobile_scanner` widget, whose
/// web reader is a pure-JS ZXing port that reads neither symbol on the owner's
/// photographs (ADR-0070, `frontend/web/vendor/zxing-wasm/tem_scan.js`). This
/// file is the door: [openTemCamera] gives the dialog a preview widget and pushes
/// the payloads each frame produced, and [temCameraSupported] says whether this
/// build has that camera at all (only the web one does; the native builds use
/// `mobile_scanner`, whose ML Kit / Apple Vision readers handle DataMatrix).
library;

import 'package:flutter/widgets.dart';

import 'tem_camera_stub.dart' if (dart.library.js_interop) 'tem_camera_web.dart' as impl;

/// Called with every payload the camera read in one frame — a tem's fields
/// symbol, its identity symbol, or the linear codes printed beside them.
typedef TemCodesListener = void Function(List<String> payloads);

/// Called once when the camera cannot be used: `permission`, `unsupported` or
/// `failed`, the three answers the CameraScan dialog already gives.
typedef TemCameraFailure = void Function(String code);

/// A camera that is already reading: a preview to show and a way to stop it.
abstract interface class TemCamera {
  /// The preview, sized by whatever holds it.
  Widget get view;

  /// Whether the camera has a torch to switch. `false` on every device that
  /// cannot — the dialog then shows no torch button at all.
  Future<bool> get torchAvailable;

  /// Whether the torch is lit right now (after the last [toggleTorch]).
  bool get torchOn;

  /// Switches the torch on if it is off and off if it is on. A no-op where the
  /// camera has no torch.
  Future<void> toggleTorch();

  /// Stops the camera and releases the video element.
  Future<void> close();
}

/// Whether this build reads a tem with a camera of its own.
bool get temCameraSupported => impl.temCameraSupported;

/// Opens the camera and starts reading frames. `null` when it could not be
/// opened, in which case [onFailure] has already been called with the reason.
Future<TemCamera?> openTemCamera({
  required TemCodesListener onRead,
  required TemCameraFailure onFailure,
}) =>
    impl.openTemCamera(onRead: onRead, onFailure: onFailure);
