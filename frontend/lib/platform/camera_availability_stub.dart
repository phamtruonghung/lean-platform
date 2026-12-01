/// The camera question everywhere `package:web` is unavailable — a phone's own
/// native build, and the Dart VM a widget test runs on.
///
/// Both answers are `true`: there is no document here to be insecure, and the
/// caller then takes the path it always took (build the camera, let the platform
/// answer for real). A widget test that wants the refusal path replaces
/// `cameraAvailability` with its own probe. See `camera_availability.dart`.
library;

import 'camera_availability.dart';

class _OpenCameraAvailability implements CameraAvailability {
  const _OpenCameraAvailability();

  @override
  bool get isSecureContext => true;

  @override
  bool get hasCameraApi => true;
}

CameraAvailability createCameraAvailability() => const _OpenCameraAvailability();
