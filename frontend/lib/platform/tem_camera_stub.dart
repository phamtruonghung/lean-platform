/// The camera a production tem is read with, where there is no web runtime.
///
/// The native builds read a tem with `mobile_scanner` (ML Kit on Android, Apple
/// Vision on iOS), so this build has no camera of its own; see `tem_camera.dart`.
library;

import 'tem_camera.dart';

bool get temCameraSupported => false;

Future<TemCamera?> openTemCamera({
  required TemCodesListener onRead,
  required TemCameraFailure onFailure,
}) {
  onFailure('unsupported');
  return Future<TemCamera?>.value();
}
