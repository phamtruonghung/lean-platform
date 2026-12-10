import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../widgets/app_camera_scan.dart';

/// Which reader the Output screen's scan doors open: the camera, or a hardware
/// scanner typing into the session like a keyboard.
///
/// **A `Cubit`, deliberately.** `AGENTS.md` §7 asks for a `Bloc` with an
/// explicit event type for every Screen-driving state machine. This is not one:
/// it drives no Screen state machine, it holds one two-valued setting that the
/// two scan doors read when they open a session, and an event type here would be
/// ceremony around a single assignment. It is the same exception
/// `ThemeModeCubit` takes, not a new convention for Screens.
///
/// **The choice is remembered per browser.** The key holds `camera` or
/// `scanner`; an absent or unrecognised value reads as `camera` and never
/// throws.
///
/// **The first frame never waits on storage.** The cubit starts at
/// [TemReader.camera] and emits the stored value when the read lands. That read
/// can fail, can land after [close], and can land after the person has already
/// chosen — none of those is allowed to throw or to overwrite a newer choice.
class OutputReaderCubit extends Cubit<TemReader> {
  OutputReaderCubit() : super(TemReader.camera) {
    _restore();
  }

  /// The `shared_preferences` key.
  static const String storageKey = 'output.reader';

  /// Set once the person picks a reader in this session, so a slower stored
  /// read cannot overwrite it.
  bool _chosen = false;

  Future<void> _restore() async {
    TemReader stored;
    try {
      final prefs = await SharedPreferences.getInstance();
      stored = _decode(prefs.getString(storageKey));
    } catch (_) {
      // No storage to read: the default is the camera.
      return;
    }
    if (isClosed || _chosen) return;
    emit(stored);
  }

  /// Chooses [reader], applies it, and remembers it.
  ///
  /// Applied first, before the store is awaited: a door pressed right after the
  /// choice must open the reader just chosen. Applied even if remembering it
  /// fails — a store that will not write must not make the choice do nothing.
  Future<void> choose(TemReader reader) async {
    _chosen = true;
    if (!isClosed) emit(reader);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(storageKey, _encode(reader));
    } catch (_) {
      // Not remembered across a reload; already applied above.
    }
  }

  static TemReader _decode(String? value) => switch (value) {
        'scanner' => TemReader.scanner,
        _ => TemReader.camera,
      };

  static String _encode(TemReader reader) => switch (reader) {
        TemReader.camera => 'camera',
        TemReader.scanner => 'scanner',
      };
}
