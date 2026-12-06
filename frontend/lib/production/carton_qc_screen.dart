/// The carton QC matrix, at `/production/carton-qc` (issue #673, spec
/// `docs/specs/carton-qc-check.md`): every carton the floor has opened or filled
/// as one tile, so an unfinished carton stands out at a glance.
///
/// **A tile is four colours and a glyph, never colour alone** (Q1). Red is a
/// carton not yet full, green a full one, blue with a tick a carton confirmed
/// Đạt, and an amber fill and outline with a cross one confirmed Không đạt, so it cannot
/// be mistaken for "not full". Each also prints its status word, and a ruler
/// marks a carton with a live bag measurement. The colours are the theme's
/// status tones, resolved through [AppColors]; no colour or radius is named here.
///
/// **Earlier days' open cartons come first**, under their own heading, then each
/// shift of the day. A cancelled carton is never drawn (the model drops it).
///
/// **The day shown is the server's.** The date field opens on whatever day the
/// first, date-less read answered; picking another sends it, and the clear button
/// goes back to the server's today. See [CartonQcMatrixBloc] for the 30-second
/// re-read and why it only runs while this Screen is the route on top.
///
/// **One scan, one carton** (Q2): the field takes a single identity code, from
/// a reader or the camera button, of the carton or of any bag in it, and opens
/// that carton's detail. A code that matches nothing, or that belongs to a
/// cancelled carton, says so here and stays on the matrix.
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../l10n/app_localizations.dart';
import '../l10n/notices.dart';
import '../l10n/vocabulary.dart';
import '../platform/routes.dart';
import '../status_tone.dart';
import '../theme.dart';
import '../widgets/app_banner.dart';
import '../widgets/app_date_field.dart';
import '../widgets/app_page_frame.dart';
import '../widgets/app_page_header.dart';
import '../widgets/app_scan_field.dart';
import '../widgets/app_toolbar.dart';
import '../widgets/empty_state.dart';
import '../widgets/failure_state.dart';
import '../widgets/skeleton_list.dart';
import 'carton_qc.dart';
import 'carton_qc_bloc.dart';
import 'carton_qc_vocabulary.dart';

class CartonQcMatrixScreen extends StatefulWidget {
  const CartonQcMatrixScreen({super.key});

  static const double maxWidth = 1100;

  /// A tile's width at a text scale of 1.
  static const double tileWidth = 200;

  static const ValueKey<String> loadedKey = ValueKey<String>('carton-qc-loaded');
  static const ValueKey<String> failedKey = ValueKey<String>('carton-qc-failed');
  static const ValueKey<String> retryKey = ValueKey<String>('carton-qc-retry');
  static const ValueKey<String> emptyKey = ValueKey<String>('carton-qc-empty');
  static const ValueKey<String> carryOverKey = ValueKey<String>('carton-qc-carry-over');
  static const ValueKey<String> shiftFilterKey = ValueKey<String>('carton-qc-shift-filter');
  static const ValueKey<String> sectionFilterKey = ValueKey<String>('carton-qc-section-filter');
  static const ValueKey<String> scanFieldKey = ValueKey<String>('carton-qc-scan');
  static const ValueKey<String> measurementsKey = ValueKey<String>('carton-qc-measurements-open');
  static const ValueKey<String> lookupRefusalKey = ValueKey<String>('carton-qc-lookup-refusal');

  static const String dateFieldName = 'carton-qc-day';
  static ValueKey<String> get dateFieldKey => AppDateField.fieldKey(dateFieldName);

  static ValueKey<String> shiftGroupKey(String shiftId) => ValueKey<String>('carton-qc-shift-$shiftId');

  /// One tile; the `Material` that carries its fill and outline.
  static ValueKey<String> tileKey(String cartonId) => ValueKey<String>('carton-qc-tile-$cartonId');
  static ValueKey<String> tileCheckKey(String cartonId) => ValueKey<String>('carton-qc-tile-$cartonId-check');
  static ValueKey<String> tileCrossKey(String cartonId) => ValueKey<String>('carton-qc-tile-$cartonId-cross');
  static ValueKey<String> tileRulerKey(String cartonId) => ValueKey<String>('carton-qc-tile-$cartonId-ruler');
  static ValueKey<String> tileBagsKey(String cartonId) => ValueKey<String>('carton-qc-tile-$cartonId-bags');

  @override
  State<CartonQcMatrixScreen> createState() => _CartonQcMatrixScreenState();
}

class _CartonQcMatrixScreenState extends State<CartonQcMatrixScreen> {
  final TextEditingController _scan = TextEditingController();
  bool? _visible;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Covered by the detail (or anything else pushed over it): the Bloc pauses
    // its timer. `ModalRoute.of` rebuilds this when the route stops being the
    // one on top.
    final visible = ModalRoute.of(context)?.isCurrent ?? true;
    if (visible != _visible) {
      final first = _visible == null;
      _visible = visible;
      if (!first) context.read<CartonQcMatrixBloc>().add(CartonQcMatrixVisibilityChanged(visible: visible));
    }
  }

  @override
  void dispose() {
    _scan.dispose();
    super.dispose();
  }

  Future<void> _lookup(String serial) async {
    final done = Completer<String?>();
    context.read<CartonQcMatrixBloc>().add(CartonQcLookupRequested(serial: serial, done: done));
    final cartonId = await done.future;
    if (!mounted) return;
    _scan.clear();
    if (cartonId != null) context.push(Routes.cartonQcCarton(cartonId));
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<CartonQcMatrixBloc, CartonQcMatrixState>(
      builder: (context, state) => switch (state) {
        CartonQcMatrixLoading() => const Center(child: SkeletonList()),
        CartonQcMatrixUnavailable(message: final message) => PlatformFailureState(
            key: CartonQcMatrixScreen.failedKey,
            title: AppLocalizations.of(context).cartonQcUnavailable,
            message: message,
            retryKey: CartonQcMatrixScreen.retryKey,
            onRetry: () => context.read<CartonQcMatrixBloc>().add(const CartonQcMatrixReloaded()),
          ),
        CartonQcMatrixLoaded loaded => _loaded(context, loaded),
      },
    );
  }

  Widget _loaded(BuildContext context, CartonQcMatrixLoaded state) {
    final l10n = AppLocalizations.of(context);
    final bloc = context.read<CartonQcMatrixBloc>();
    final matrix = state.matrix;
    final empty = matrix.carryOver.isEmpty && matrix.shifts.every((group) => group.cartons.isEmpty);
    return KeyedSubtree(
      key: CartonQcMatrixScreen.loadedKey,
      child: Center(
        child: AppPageFrame(
          maxWidth: CartonQcMatrixScreen.maxWidth,
          child: ListView(
            padding: const EdgeInsets.all(Spacing.lg),
            children: [
              AppPageHeader(
                title: l10n.cartonQcTitle,
                actions: [
                  OutlinedButton.icon(
                    key: CartonQcMatrixScreen.measurementsKey,
                    onPressed: () => context.push(Routes.cartonQcMeasurements),
                    icon: const Icon(Icons.straighten),
                    label: Text(l10n.cartonQcMeasurementListOpen),
                  ),
                ],
                below: AppToolbar(
                  filters: [
                    SizedBox(
                      width: AppLayout.atTextScale(context, 200),
                      child: AppDateField(
                        name: CartonQcMatrixScreen.dateFieldName,
                        label: l10n.cartonQcDay,
                        value: matrix.date,
                        optional: true,
                        onChanged: (date) => bloc.add(CartonQcMatrixDateChanged(date)),
                      ),
                    ),
                    SizedBox(
                      width: AppLayout.atTextScale(context, 220),
                      child: DropdownButtonFormField<String?>(
                        key: ValueKey<String>('${CartonQcMatrixScreen.shiftFilterKey.value}|${state.shiftId ?? ''}'),
                        initialValue: state.shiftId,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: l10n.cartonQcShift,
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: [
                          DropdownMenuItem<String?>(value: null, child: Text(l10n.cartonQcAllShifts)),
                          for (final shift in state.shiftOptions)
                            DropdownMenuItem<String?>(
                              value: shift.id,
                              child: Text('${shift.name} · ${shift.startTime}', overflow: TextOverflow.ellipsis),
                            ),
                        ],
                        onChanged: (id) => bloc.add(CartonQcMatrixShiftChosen(id)),
                      ),
                    ),
                    SizedBox(
                      width: AppLayout.atTextScale(context, 220),
                      child: DropdownButtonFormField<String?>(
                        key: ValueKey<String>(
                            '${CartonQcMatrixScreen.sectionFilterKey.value}|${state.sectionId ?? ''}'),
                        initialValue: state.sectionId,
                        isExpanded: true,
                        decoration: InputDecoration(
                          labelText: l10n.cartonQcSection,
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: [
                          DropdownMenuItem<String?>(value: null, child: Text(l10n.cartonQcAllSections)),
                          for (final section in state.sectionOptions)
                            DropdownMenuItem<String?>(
                              value: section.id,
                              child: Text(section.name, overflow: TextOverflow.ellipsis),
                            ),
                        ],
                        onChanged: (id) => bloc.add(CartonQcMatrixSectionChosen(id)),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: Spacing.md),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 460),
                child: AppScanField(
                  key: CartonQcMatrixScreen.scanFieldKey,
                  controller: _scan,
                  label: l10n.cartonQcScanLabel,
                  enabled: !state.lookupBusy,
                  onScanned: _lookup,
                ),
              ),
              // Beside the field rather than as its helper text: a helper is one
              // clipped line, and this sentence has to wrap at a large text scale.
              const SizedBox(height: Spacing.xs),
              Text(
                l10n.cartonQcScanHelper,
                style: Theme.of(context)
                    .textTheme
                    .bodySmall
                    ?.copyWith(color: AppColors.of(context).textMuted),
              ),
              if (state.lookupRefusal != null) ...[
                const SizedBox(height: Spacing.md),
                AppBanner(
                  key: CartonQcMatrixScreen.lookupRefusalKey,
                  tone: StatusTone.danger,
                  message: _refusalText(l10n, state.lookupRefusalCode, state.lookupRefusal!),
                  onDismiss: () => bloc.add(const CartonQcLookupDismissed()),
                ),
              ],
              const SizedBox(height: Spacing.lg),
              if (empty)
                PlatformEmptyState.noneExist(
                  key: CartonQcMatrixScreen.emptyKey,
                  title: l10n.cartonQcEmptyTitle,
                  message: l10n.cartonQcEmptyBody,
                )
              else ...[
                if (matrix.carryOver.isNotEmpty)
                  _Group(
                    key: CartonQcMatrixScreen.carryOverKey,
                    heading: l10n.cartonQcCarryOver,
                    tiles: matrix.carryOver,
                  ),
                for (final group in matrix.shifts)
                  if (group.cartons.isNotEmpty)
                    _Group(
                      key: CartonQcMatrixScreen.shiftGroupKey(group.shift.id),
                      heading: l10n.cartonQcShiftHeading(group.shift.name, group.shift.startTime),
                      tiles: group.cartons,
                    ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A lookup refusal in the reader's language when the Screen knows the code,
/// and in the server's own words when it does not.
String _refusalText(AppLocalizations l10n, String? code, String message) => switch (code) {
      'SERIAL_NOT_FOUND' => l10n.cartonQcSerialNotFound,
      'CARTON_CANCELLED' => l10n.cartonQcCartonCancelled,
      _ => noticeText(l10n, message),
    };

class _Group extends StatelessWidget {
  const _Group({super.key, required this.heading, required this.tiles});

  final String heading;
  final List<CartonQcTile> tiles;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: Spacing.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            header: true,
            child: Text(heading, style: Theme.of(context).textTheme.titleSmall),
          ),
          const SizedBox(height: Spacing.sm),
          Wrap(
            spacing: Spacing.sm,
            runSpacing: Spacing.sm,
            children: [for (final tile in tiles) _Tile(tile: tile)],
          ),
        ],
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({required this.tile});

  final CartonQcTile tile;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final palette = AppColors.of(context);
    final theme = Theme.of(context);
    final kind = CartonQcVocabulary.kindOf(tile);
    final foreground = palette.statusForeground(kind.tone);
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppRadius.card),
      // The amber outline of a Không đạt tile, over its amber fill; every other
      // tile is a fill alone.
      side: kind.outlined ? BorderSide(color: foreground, width: 2) : BorderSide.none,
    );
    final status = switch (kind) {
      CartonQcTileKind.pass || CartonQcTileKind.fail => cartonQcResultLabel(l10n, kind.wire),
      _ => cartonQcStatusLabel(l10n, kind.wire),
    };
    final style = theme.textTheme.bodyMedium?.copyWith(color: foreground);
    return SizedBox(
      width: AppLayout.atTextScale(context, CartonQcMatrixScreen.tileWidth),
      child: Material(
        key: CartonQcMatrixScreen.tileKey(tile.id),
        color: palette.statusFill(kind.tone),
        shape: shape,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => context.push(Routes.cartonQcCarton(tile.id)),
          child: Padding(
            padding: const EdgeInsets.all(Spacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tile.productCode,
                        style: theme.textTheme.titleSmall?.copyWith(color: foreground, fontWeight: FontWeight.w600),
                      ),
                    ),
                    if (tile.hasMeasurement)
                      Tooltip(
                        message: l10n.cartonQcTileRuler,
                        child: Icon(
                          Icons.straighten,
                          key: CartonQcMatrixScreen.tileRulerKey(tile.id),
                          size: 18,
                          color: foreground,
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: Spacing.xs),
                Text(l10n.cartonQcTileBatch(tile.batch), style: style),
                Text(
                  l10n.cartonQcTileBags(tile.scannedBags, tile.expectedBags),
                  key: CartonQcMatrixScreen.tileBagsKey(tile.id),
                  style: style,
                ),
                const SizedBox(height: Spacing.xs),
                Row(
                  children: [
                    if (kind == CartonQcTileKind.pass) ...[
                      Icon(
                        Icons.check_circle,
                        key: CartonQcMatrixScreen.tileCheckKey(tile.id),
                        size: 18,
                        color: foreground,
                      ),
                      const SizedBox(width: Spacing.xs),
                    ],
                    if (kind == CartonQcTileKind.fail) ...[
                      Icon(
                        Icons.cancel,
                        key: CartonQcMatrixScreen.tileCrossKey(tile.id),
                        size: 18,
                        color: foreground,
                      ),
                      const SizedBox(width: Spacing.xs),
                    ],
                    Flexible(child: Text(status, style: style?.copyWith(fontWeight: FontWeight.w600))),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
