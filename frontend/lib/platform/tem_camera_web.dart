/// The camera a production tem is read with, on the web.
///
/// A tem carries two DataMatrix symbols, and the pure-JS ZXing port the
/// `mobile_scanner` widget uses on the web reads neither of them on the owner's
/// photographs (ADR-0070). The Platform therefore drives its own camera on the
/// web — a `<video>` fed by `getUserMedia` and decoded by the vendored
/// zxing-wasm reader (`frontend/web/vendor/zxing-wasm/tem_scan.js`) — and keeps
/// `mobile_scanner` for the native builds, where ML Kit and Apple Vision read
/// DataMatrix in hardware.
///
/// [temCameraSupported] is `false` on every build but the web one; when it is
/// `false` the caller uses `mobile_scanner` instead, so no conditional import
/// leaks into the dialog. Only compiled where `dart.library.js_interop` exists:
/// `tem_camera.dart` chooses between this file and `tem_camera_stub.dart`.
library;

import 'dart:async';
import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import 'tem_camera.dart';
import 'tem_camera_view_types.dart';

/// `window.leanTemScan`, defined by `frontend/web/vendor/zxing-wasm/tem_scan.js`.
@JS('leanTemScan')
external _TemScanJs get _temScan;

extension type _TemScanJs(JSObject _) implements JSObject {
  /// Attaches the camera to [host] and starts decoding.
  external JSPromise<JSObject> open(web.HTMLElement host);

  /// One decode attempt on the camera's current frame: every payload it read,
  /// or an empty list.
  external JSPromise<JSArray<JSString>> decode();

  external void close();

  /// Whether the live video track reports a torch in its capabilities.
  external bool torchAvailable();

  /// Applies the torch constraint; resolves to the state afterwards.
  external JSPromise<JSBoolean> setTorch(bool on);
}

/// The value `open` resolves to: `{ok: true}` or `{ok: false, code}`.
extension type _OpenResult(JSObject _) implements JSObject {
  external bool get ok;
  external String? get code;
}

bool get temCameraSupported => true;

Future<TemCamera?> openTemCamera({
  required TemCodesListener onRead,
  required TemCameraFailure onFailure,
}) async {
  try {
    await _loadScript();
  } on Object {
    onFailure('unsupported');
    return null;
  }

  // A platform view is one view type and one host element per open camera, and
  // the registry keeps both until the page reloads (it has no unregister), so
  // the type comes from a pool a closed camera gives back: see
  // `tem_camera_view_types.dart`. The factory reads the host for its type at
  // build time, so a reused type returns the session that owns it now rather
  // than the detached div of a closed one. The host clips its own `<video>` too
  // — belt to the dialog's `ClipRect` braces.
  final lease = _viewTypes.acquire();
  final host = web.HTMLDivElement()
    ..style.position = 'relative'
    ..style.width = '100%'
    ..style.height = '100%'
    ..style.overflow = 'hidden'
    ..style.setProperty('contain', 'paint')
    ..style.backgroundColor = '#000';
  final viewType = lease.viewType;
  _hosts[viewType] = host;
  if (lease.mustRegister) {
    ui_web.platformViewRegistry.registerViewFactory(viewType, (int _) => _hosts[viewType]!);
  }

  final _OpenResult result;
  try {
    result = _OpenResult(await _temScan.open(host).toDart);
  } on Object {
    _viewTypes.release(viewType);
    onFailure('failed');
    return null;
  }
  if (!result.ok) {
    _viewTypes.release(viewType);
    onFailure(result.code ?? 'failed');
    return null;
  }

  final camera = _WebTemCamera(viewType);
  camera.start(onRead);
  return camera;
}

/// The view types this page has registered, and the bound on how many it ever
/// will be: one per camera open at once, not one per session opened.
final _viewTypes = TemCameraViewTypes();

/// The host element each registered view type's factory returns. One entry per
/// registered type — the map is bounded by [_viewTypes]'s pool, not by the
/// number of sessions — and its element is replaced on every acquire.
final _hosts = <String, web.HTMLDivElement>{};

Future<void>? _scriptLoading;

/// Loads `tem_scan.js` once per page. A failed load is not cached, so a second
/// attempt (a reload of the dialog) can still succeed.
Future<void> _loadScript() {
  final loading = _scriptLoading;
  if (loading != null) return loading;
  final future = _insertScript();
  _scriptLoading = future;
  future.catchError((Object _) {
    _scriptLoading = null;
  });
  return future;
}

Future<void> _insertScript() {
  if (globalContext.has('leanTemScan')) return Future<void>.value();
  final completer = Completer<void>();
  final script = web.document.createElement('script') as web.HTMLScriptElement
    ..src = 'vendor/zxing-wasm/tem_scan.js'
    ..async = true;
  script.addEventListener(
    'load',
    ((web.Event _) {
      if (!completer.isCompleted) completer.complete();
    }).toJS,
  );
  script.addEventListener(
    'error',
    ((web.Event _) {
      if (!completer.isCompleted) {
        completer.completeError(StateError('tem_scan.js did not load'));
      }
    }).toJS,
  );
  web.document.head!.appendChild(script);
  return completer.future;
}

class _WebTemCamera implements TemCamera {
  _WebTemCamera(this._viewType);

  final String _viewType;

  Timer? _timer;
  TemCodesListener? _onRead;
  bool _busy = false;
  bool _closed = false;
  bool _torchOn = false;

  @override
  Future<bool> get torchAvailable async {
    if (_closed) return false;
    try {
      return _temScan.torchAvailable();
    } on Object {
      return false;
    }
  }

  @override
  bool get torchOn => _torchOn;

  @override
  Future<void> toggleTorch() async {
    if (_closed) return;
    try {
      _torchOn = (await _temScan.setTorch(!_torchOn).toDart).toDart;
    } on Object {
      // A torch the track refuses stays as it was.
    }
  }

  @override
  Widget get view => HtmlElementView(viewType: _viewType);

  /// One attempt every 250 ms: the reader costs tens of milliseconds a frame,
  /// and a person holding a tem still does not need a video-rate decode.
  void start(TemCodesListener onRead) {
    _onRead = onRead;
    _timer = Timer.periodic(const Duration(milliseconds: 250), (_) => _attempt());
  }

  Future<void> _attempt() async {
    if (_busy || _closed) return;
    _busy = true;
    try {
      final decoded = await _temScan.decode().toDart;
      final payloads = <String>[
        for (final payload in decoded.toDart) payload.toDart,
      ];
      if (!_closed && payloads.isNotEmpty) _onRead?.call(payloads);
    } on Object {
      // A frame the reader cannot decode is the normal case; the next one may.
    } finally {
      _busy = false;
    }
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _timer?.cancel();
    _timer = null;
    _onRead = null;
    try {
      _temScan.close();
    } on Object {
      // The element is going away with the dialog either way.
    }
    // The registry keeps the type for the page's life; the pool is what keeps
    // that count at the cameras open at once rather than the sessions opened.
    _viewTypes.release(_viewType);
  }
}
