/// The web camera's view-type pool stops growing.
///
/// `ui_web.platformViewRegistry.registerViewFactory` has no counterpart, so a
/// type a page registers is registered until the page reloads. The bound #686
/// left open was one registration per opened camera: a kiosk tablet that opens
/// a scan session every few minutes keeps every factory and every detached host
/// div it ever made. The pool in `platform/tem_camera_view_types.dart` reuses a
/// type once its camera has closed, and what is pinned here is the bound that
/// gives — **one registered type for any number of sequential sessions, and as
/// many as are open at once when sessions overlap** — plus the one signature the
/// web caller relies on: `mustRegister` is true exactly once per type, because a
/// re-registered type would throw.
library;

import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/platform/tem_camera_view_types.dart';

void main() {
  test('fifty sequential sessions register one view type, not fifty', () {
    final types = TemCameraViewTypes();

    for (var session = 0; session < 50; session++) {
      final lease = types.acquire();
      expect(lease.mustRegister, session == 0, reason: 'registration happens once per type');
      types.release(lease.viewType);
    }

    expect(types.registered, 1);
  });

  test('two sessions open at once register two types, and the third reuses one', () {
    final types = TemCameraViewTypes();

    final first = types.acquire();
    final second = types.acquire();
    expect(types.registered, 2);
    expect({first.viewType, second.viewType}, hasLength(2));

    types.release(first.viewType);
    final third = types.acquire();
    expect(third.viewType, first.viewType);
    expect(third.mustRegister, isFalse);
    expect(types.registered, 2);
  });

  test('a type is registered by the first holder only, however it is reused', () {
    final types = TemCameraViewTypes();

    final first = types.acquire();
    types.release(first.viewType);
    for (var session = 0; session < 10; session++) {
      final lease = types.acquire();
      expect(lease.viewType, first.viewType);
      expect(lease.mustRegister, isFalse);
      types.release(lease.viewType);
    }
  });

  test('releasing a type twice, or one never leased, changes nothing', () {
    final types = TemCameraViewTypes();
    final lease = types.acquire();
    types.release(lease.viewType);
    types.release(lease.viewType);
    types.release('not-this-pools');

    final next = types.acquire();
    expect(next.viewType, lease.viewType);
    // One reuse, not two: the second release did not queue the type again.
    types.release(next.viewType);
    expect(types.acquire().viewType, lease.viewType);
    expect(types.registered, 1);
  });

  test('a failed open releases its type: the next session is the same one', () {
    final types = TemCameraViewTypes();
    final failed = types.acquire();
    types.release(failed.viewType);

    final retry = types.acquire();
    expect(retry.viewType, failed.viewType);
    expect(retry.mustRegister, isFalse);
    expect(types.registered, 1);
  });
}
