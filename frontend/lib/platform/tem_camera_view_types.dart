/// The platform-view types the web camera registers with
/// `ui_web.platformViewRegistry`, handed out from a pool a closed camera gives
/// its type back to.
///
/// The registry has no unregister: a view type, its factory and the host
/// element the factory returns live for the life of the page. #686 minted a
/// fresh type per opened camera (`'lean-tem-camera-${_opened++}'`) so no
/// session reused another's element, which leaks one factory and one detached
/// host div per scan session — and the plant's tablets are kiosks that stay
/// open for weeks. This hands the same type back out once its camera has
/// closed, so the page registers at most as many types as it has cameras open
/// at once: the scan dialogs are modal and never overlap, so that is one,
/// however many sessions a shift opens.
///
/// Deliberately free of web imports so the bound is testable on the Dart VM
/// (`test/tem_camera_view_types_test.dart`); `tem_camera_web.dart` is the only
/// caller.
library;

class TemCameraViewTypes {
  TemCameraViewTypes({this.prefix = 'lean-tem-camera'});

  /// The name a type is minted under; the number that follows is this pool's.
  final String prefix;

  /// Types a closed camera has given back, ready to be handed out again.
  final List<String> _free = <String>[];

  /// Types currently held by an open camera. A released type is not in here.
  final Set<String> _leased = <String>{};

  /// How many types this page has asked the registry for and never released to
  /// it. Only grows when every existing type is held by an open camera — so it
  /// is the high-water mark of simultaneously open cameras, never the number of
  /// sessions opened.
  int get registered => _minted;
  int _minted = 0;

  /// A type for one open camera, plus whether the caller still has to register
  /// it with `ui_web.platformViewRegistry`. `mustRegister` is `true` only the
  /// first time this pool ever hands the type out.
  ({String viewType, bool mustRegister}) acquire() {
    if (_free.isNotEmpty) {
      final viewType = _free.removeLast();
      _leased.add(viewType);
      return (viewType: viewType, mustRegister: false);
    }
    final viewType = '$prefix-${_minted++}';
    _leased.add(viewType);
    return (viewType: viewType, mustRegister: true);
  }

  /// Gives [viewType] back once its camera has closed, so the next session can
  /// reuse it. A type that is not held (a second close, a failed open that was
  /// already released) is ignored rather than double-counted.
  void release(String viewType) {
    if (_leased.remove(viewType)) _free.add(viewType);
  }
}
