/// Goldens for the Carton QC matrix and the carton detail, in both languages
/// (the carton QC check, issue #673, spec `docs/specs/carton-qc-check.md`).
///
/// **Why these Screens get goldens.** `GOLDENS.md` keeps the golden list short.
/// The matrix is the exception because its whole message is colour: a red tile
/// is an open carton, green a complete one, blue with a check a live pass, and
/// an amber outline with a cross a live fail, with a ruler where a bag has been
/// measured. `carton_qc_test.dart` proves each colour by comparing a `Material`'s
/// `color`, which cannot say whether the four read as four different things next
/// to each other, or whether a Vietnamese status word ("Đủ bao", "Đang mở") still
/// fits a tile. The detail is the other half: the bag list, the confirmation
/// controls and the Phiếu đo sheet stacked in one column, where only pixels show
/// that the sections do not collide.
///
/// **One matrix window, one detail window.** The matrix is drawn at 1200x800,
/// the desktop window with the expanded 260px sidebar: the tiles sit in a wrap
/// and the five fixtures below fit in a single shift, so every state is on screen
/// at once. A narrow matrix would only re-wrap the same tiles into more rows
/// (the tile is the same width in both), so it would add no information. The
/// detail is drawn at 1000x1300 — wide enough for the sidebar plus the sheet's
/// two-column rows, tall enough that the `ListView` builds the bags, the
/// controls and the sheet together (as `carton_qc_detail_test.dart` also needs
/// a tall surface for the measurement sheet).
///
/// **The matrix fixture.** Five tiles in one shift, plus one carry-over tile:
///
/// * `1` — `status: 'open'`, `qc: null`: red, "4/18 bags".
/// * `2` — `status: 'complete'`, `qc: null`: green.
/// * `3` — `status: 'complete'`, `qc: 'pass'`: blue with a check.
/// * `4` — `status: 'complete'`, `qc: 'fail'`: an amber outline with a cross.
/// * `5` — `status: 'complete'`, `qc: 'pass'`, `hasMeasurement: true`: blue with
///   a check and the ruler.
/// * `9` — in the carry-over group (an open carton from an earlier day), with
///   `hasMeasurement: true`: red with the ruler.
///
/// **Determinism.** Nothing here reads the clock. Every timestamp in the fixtures
/// is a fixed ISO string from `harness.dart`'s builders (`2026-06-08T…Z`), and
/// the matrix's day is the server's (`'2026-06-08'`), never `DateTime.now()`;
/// `lib/production/carton_qc*.dart` calls `DateTime.now()` nowhere. The detail
/// draws times as `HH:mm` of the instant converted to local time, so the PNG
/// depends on the TZ of the pinned container image (UTC there), not on the
/// moment the test runs. The matrix re-reads every 30 seconds
/// (`cartonQcRefreshInterval`); the test never advances time past the golden, and
/// ends by replacing the tree with an empty `SizedBox` so the Bloc is closed and
/// its periodic timer cancelled before the test ends — no timer is left pending
/// and no `pumpAndSettle` runs against it.
///
/// A real font is loaded (`harness.dart`'s `loadAppFonts`), as in every other
/// golden here, so the Vietnamese diacritics are drawn by the bundled Roboto.
/// Unlike the others, the Material icon font is loaded too
/// (`loadMaterialIconsFont`), because the matrix's check and cross marks are
/// its message: as placeholder boxes they read as the same hollow square.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lean_platform/platform/locale_cubit.dart';
import 'package:lean_platform/platform/router.dart';
import 'package:lean_platform/production/carton_qc_detail_screen.dart';
import 'package:lean_platform/production/carton_qc_screen.dart';

import 'harness.dart';

const _display = 'PRD_CARTON_QC_DISPLAY';
const _record = 'PRD_CARTON_QC_RECORD';

/// The matrix with every tile state in one shift (see the library comment).
FakeWire _matrixWire() => FakeWire(
      mePermissions: const [_display, _record],
      production: ProductionWire(
        cartonQcMatrix: cartonQcMatrixJson(
          carryOver: [
            cartonQcTileJson('9', productionDate: '2026-06-07', batch: '094L-32790', hasMeasurement: true),
          ],
          shifts: [
            cartonQcShiftGroupJson([
              cartonQcTileJson('1'),
              cartonQcTileJson('2', status: 'complete', scannedBags: 18),
              cartonQcTileJson('3', status: 'complete', scannedBags: 18, qc: 'pass'),
              cartonQcTileJson('4', status: 'complete', scannedBags: 18, qc: 'fail'),
              cartonQcTileJson('5', status: 'complete', scannedBags: 18, qc: 'pass', hasMeasurement: true),
            ]),
          ],
        ),
      ),
    );

/// A complete carton with three bags, a cancelled check (so Đạt and Không đạt
/// are enabled), a live measurement and a cancelled one.
FakeWire _detailWire() => FakeWire(
      mePermissions: const [_display, _record],
      production: ProductionWire(
        cartonQcMatrix: cartonQcMatrixJson(
          shifts: [
            cartonQcShiftGroupJson([cartonQcTileJson('2', status: 'complete', scannedBags: 18)]),
          ],
        ),
        cartonQcDetails: {
          '2': cartonQcDetailJson(
            '2',
            status: 'complete',
            scannedBags: 18,
            bags: [
              cartonQcBagJson('10', serial: 'BAG-0001', employeeName: 'Lan Worker'),
              cartonQcBagJson('11', serial: 'BAG-0002'),
              cartonQcBagJson('12', serial: 'BAG-0003', employeeName: 'Minh Worker'),
            ],
            checks: [
              cartonQcCheckJson('5', cartonId: '2', status: 'cancelled', cancelReason: 'wrong carton'),
            ],
            measurements: [
              cartonQcMeasurementJson('7', status: 'cancelled', cancelReason: 'wrong bag'),
              cartonQcMeasurementJson('8', bagId: '11', measuredAt: '2026-06-08T05:00:00.000Z', note: 'seam is even'),
            ],
          ),
        },
      ),
    );

Future<void> _pump(
  WidgetTester tester,
  FakeWire wire, {
  required String languageCode,
  required Size size,
  required String location,
}) async {
  // The mock is static: every test seeds it, English ones with the empty map,
  // so a Vietnamese seed cannot leak into the next test.
  SharedPreferences.setMockInitialValues(
    languageCode == 'vi' ? {LocaleCubit.storageKey: 'vi'} : <String, Object>{},
  );
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(tester.view.reset);

  await pumpApp(
    tester,
    gateway: FakeAuthGateway(accessToken: 'a-token'),
    client: wire.client,
    initialLocation: location,
  );
}

/// Drops the whole tree so the matrix Bloc closes and its 30-second timer is
/// cancelled, then lets the frame run: nothing is left pending.
Future<void> _dispose(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump(const Duration(seconds: 1));
}

void main() {
  setUpAll(() async {
    await loadAppFonts();
    await loadMaterialIconsFont();
  });

  const matrixWindow = Size(1200, 800);
  const detailWindow = Size(1000, 1300);

  for (final code in ['en', 'vi']) {
    final vi = code == 'vi';

    testWidgets('the Carton QC matrix, $code, with every tile state', (tester) async {
      await _pump(tester, _matrixWire(), languageCode: code, size: matrixWindow, location: Routes.cartonQc);

      expect(find.byKey(CartonQcMatrixScreen.loadedKey), findsOneWidget);
      // Red and green carry no mark; blue carries a check, amber a cross; the
      // ruler is drawn where a measurement exists.
      expect(find.byKey(CartonQcMatrixScreen.tileKey('1')), findsOneWidget);
      expect(find.byKey(CartonQcMatrixScreen.tileKey('2')), findsOneWidget);
      expect(find.byKey(CartonQcMatrixScreen.tileCheckKey('3')), findsOneWidget);
      expect(find.byKey(CartonQcMatrixScreen.tileCrossKey('4')), findsOneWidget);
      expect(find.byKey(CartonQcMatrixScreen.tileCheckKey('5')), findsOneWidget);
      expect(find.byKey(CartonQcMatrixScreen.tileRulerKey('5')), findsOneWidget);
      expect(find.byKey(CartonQcMatrixScreen.tileRulerKey('9')), findsOneWidget);
      expect(find.byKey(CartonQcMatrixScreen.tileCheckKey('1')), findsNothing);
      expect(find.byKey(CartonQcMatrixScreen.tileCrossKey('3')), findsNothing);

      // The render really is in this language (`cartonQcCarryOver`,
      // app_en.arb / app_vi.arb:4716).
      expect(find.text('Còn mở từ các ngày trước'), vi ? findsOneWidget : findsNothing);
      expect(find.text('Still open from earlier days'), vi ? findsNothing : findsOneWidget);

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/carton_qc_matrix_$code.png'),
      );
      await _dispose(tester);
    });

    testWidgets('the Carton QC detail, $code, with bags, controls and Phiếu đo', (tester) async {
      await _pump(tester, _detailWire(), languageCode: code, size: detailWindow, location: Routes.cartonQcCarton('2'));

      expect(find.byKey(CartonQcDetailScreen.loadedKey), findsOneWidget);
      expect(find.byKey(CartonQcDetailScreen.bagKey('10')), findsOneWidget);
      expect(find.byKey(CartonQcDetailScreen.bagKey('12')), findsOneWidget);
      expect(find.byKey(CartonQcDetailScreen.passKey), findsOneWidget);
      expect(find.byKey(CartonQcDetailScreen.failKey), findsOneWidget);
      expect(find.byKey(CartonQcDetailScreen.measurementListKey), findsOneWidget);
      expect(find.byKey(CartonQcDetailScreen.measurementKey('7')), findsOneWidget);
      expect(find.byKey(CartonQcDetailScreen.measurementKey('8')), findsOneWidget);

      // `cartonQcMeasurementsTitle` (app_vi.arb:4777) is "Phiếu đo".
      expect(find.text('Phiếu đo'), vi ? findsOneWidget : findsNothing);
      expect(find.text('Measurements'), vi ? findsNothing : findsOneWidget);

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/carton_qc_detail_$code.png'),
      );
      await _dispose(tester);
    });
  }
}
