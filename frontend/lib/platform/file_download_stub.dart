/// The download everywhere `package:web` is unavailable — a phone's own native
/// build, and the Dart VM a widget test runs on: there is no browser to hand a
/// file to, so nothing happens. A test that wants to see the file replaces
/// `fileDownloader`. See `file_download.dart`.
library;

import 'dart:typed_data';

import 'file_download.dart';

FileDownloader createFileDownloader() =>
    (String filename, Uint8List bytes, String mimeType) async {};
