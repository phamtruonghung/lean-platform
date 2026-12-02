/// The browser's own download (`package:web`, no plugin and no native code): a
/// blob behind an anchor the page clicks. Only compiled where
/// `dart.library.js_interop` exists; see `file_download.dart`.
library;

import 'dart:js_interop';
import 'dart:typed_data';

import 'package:web/web.dart' as web;

import 'file_download.dart';

Future<void> _download(String filename, Uint8List bytes, String mimeType) async {
  final blob = web.Blob([bytes.toJS].toJS, web.BlobPropertyBag(type: mimeType));
  final url = web.URL.createObjectURL(blob);
  final anchor = web.document.createElement('a') as web.HTMLAnchorElement
    ..href = url
    ..download = filename;
  web.document.body?.append(anchor);
  anchor.click();
  anchor.remove();
  web.URL.revokeObjectURL(url);
}

FileDownloader createFileDownloader() => _download;
