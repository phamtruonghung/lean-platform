/// Hands a file the app built to the person, as a download.
///
/// A seam for the same reason `cameraAvailability` is one: the app must be able
/// to say "save these bytes as `output-by-person-2026-12-02.csv`" without
/// knowing it is running in a browser. The browser's own anchor-and-blob lives
/// behind a conditional import ([createFileDownloader]) and uses `package:web`;
/// on the Dart VM a widget test runs on, the stub does nothing, and a test
/// replaces [fileDownloader] with a recorder to read what was saved.
library;

import 'dart:typed_data';

import 'file_download_stub.dart' if (dart.library.js_interop) 'file_download_web.dart' as impl;

/// Saves [bytes] under [filename], typed as [mimeType].
typedef FileDownloader = Future<void> Function(String filename, Uint8List bytes, String mimeType);

/// The download this platform can do. See this library's doc comment.
FileDownloader createFileDownloader() => impl.createFileDownloader();

/// What the app calls to save a file. Nothing in the app assigns to it; a widget
/// test does.
FileDownloader fileDownloader = createFileDownloader();
