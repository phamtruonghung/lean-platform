/// The bag measurement list, at `/production/carton-qc/measurements` (issue
/// #674, spec `docs/specs/carton-qc-check.md` Q6): every bag measurement in a
/// window of days, narrowed by product code and batch, and the same list as a
/// CSV file.
///
/// **The window opens on the server's today** (see [CartonQcMeasurementsBloc]);
/// both ends are always set, because the server refuses a list with neither.
///
/// **A cancelled measurement stays in the list**, struck through and marked with
/// its status word, who cancelled it, when and why, so the record is complete.
/// The words are the vocabulary's (ADR-0062); a row never prints a wire value.
///
/// **The CSV button is the list's own**: disabled while there is nothing to
/// export, and it saves what the current filters ask for.
library;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../l10n/app_localizations.dart';
import '../l10n/vocabulary.dart';
import '../platform/router.dart';
import '../status_tone.dart';
import '../theme.dart';
import '../widgets/app_banner.dart';
import '../widgets/app_date_field.dart';
import '../widgets/app_page_frame.dart';
import '../widgets/app_page_header.dart';
import '../widgets/app_table.dart';
import '../widgets/app_toolbar.dart';
import '../widgets/empty_state.dart';
import '../widgets/failure_state.dart';
import '../widgets/skeleton_list.dart';
import '../widgets/status_chip.dart';
import 'carton_qc.dart';
import 'carton_qc_measurements_bloc.dart';

class CartonQcMeasurementsScreen extends StatefulWidget {
  const CartonQcMeasurementsScreen({super.key});

  static const double maxWidth = 1100;

  /// The table's own width at a text scale of 1; a narrower box scrolls it.
  static const double tableWidth = 1000;

  static const ValueKey<String> loadedKey = ValueKey<String>('carton-qc-measurements-loaded');
  static const ValueKey<String> failedKey = ValueKey<String>('carton-qc-measurements-failed');
  static const ValueKey<String> retryKey = ValueKey<String>('carton-qc-measurements-retry');
  static const ValueKey<String> emptyKey = ValueKey<String>('carton-qc-measurements-empty');
  static const ValueKey<String> tableKey = ValueKey<String>('carton-qc-measurements-table');
  static const ValueKey<String> backKey = ValueKey<String>('carton-qc-measurements-back');
  static const ValueKey<String> productFieldKey = ValueKey<String>('carton-qc-measurements-product');
  static const ValueKey<String> batchFieldKey = ValueKey<String>('carton-qc-measurements-batch');
  static const ValueKey<String> exportCsvKey = ValueKey<String>('carton-qc-measurements-export-csv');
  static const ValueKey<String> exportedKey = ValueKey<String>('carton-qc-measurements-exported');
  static const ValueKey<String> listErrorKey = ValueKey<String>('carton-qc-measurements-list-error');

  static const String fromFieldName = 'carton-qc-measurements-from';
  static const String toFieldName = 'carton-qc-measurements-to';
  static ValueKey<String> get fromFieldKey => AppDateField.fieldKey(fromFieldName);
  static ValueKey<String> get toFieldKey => AppDateField.fieldKey(toFieldName);

  static ValueKey<String> rowKey(String measurementId) =>
      ValueKey<String>('carton-qc-measurements-row-$measurementId');
  static ValueKey<String> rowStatusKey(String measurementId) =>
      ValueKey<String>('carton-qc-measurements-row-$measurementId-status');
  static ValueKey<String> rowCancelledKey(String measurementId) =>
      ValueKey<String>('carton-qc-measurements-row-$measurementId-cancelled');

  @override
  State<CartonQcMeasurementsScreen> createState() => _CartonQcMeasurementsScreenState();
}

class _CartonQcMeasurementsScreenState extends State<CartonQcMeasurementsScreen> {
  // The text fields keep what was typed; the Bloc is told as it changes.
  final TextEditingController _product = TextEditingController();
  final TextEditingController _batch = TextEditingController();

  @override
  void dispose() {
    _product.dispose();
    _batch.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<CartonQcMeasurementsBloc, CartonQcMeasurementsState>(
      builder: (context, state) => switch (state) {
        CartonQcMeasurementsLoading() => const Center(child: SkeletonList()),
        CartonQcMeasurementsUnavailable(message: final message) => PlatformFailureState(
            key: CartonQcMeasurementsScreen.failedKey,
            title: AppLocalizations.of(context).cartonQcMeasurementListUnavailable,
            message: message,
            retryKey: CartonQcMeasurementsScreen.retryKey,
            onRetry: () => context.read<CartonQcMeasurementsBloc>().add(const CartonQcMeasurementsReloaded()),
          ),
        CartonQcMeasurementsLoaded loaded => _loaded(context, loaded),
      },
    );
  }

  Widget _loaded(BuildContext context, CartonQcMeasurementsLoaded state) {
    final l10n = AppLocalizations.of(context);
    final bloc = context.read<CartonQcMeasurementsBloc>();
    return KeyedSubtree(
      key: CartonQcMeasurementsScreen.loadedKey,
      child: Center(
        child: AppPageFrame(
          maxWidth: CartonQcMeasurementsScreen.maxWidth,
          child: ListView(
            padding: const EdgeInsets.all(Spacing.lg),
            children: [
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: CartonQcMeasurementsScreen.backKey,
                  onPressed: () => context.canPop() ? context.pop() : context.go(Routes.cartonQc),
                  icon: const Icon(Icons.arrow_back),
                  label: Text(l10n.cartonQcDetailBack),
                ),
              ),
              AppPageHeader(
                title: l10n.titleCartonQcMeasurementList,
                below: AppToolbar(
                  filters: [
                    SizedBox(
                      width: AppLayout.atTextScale(context, 180),
                      child: AppDateField(
                        name: CartonQcMeasurementsScreen.fromFieldName,
                        label: l10n.cartonQcMeasurementListFrom,
                        value: state.from,
                        onChanged: (date) => bloc.add(CartonQcMeasurementsFromChanged(date)),
                      ),
                    ),
                    SizedBox(
                      width: AppLayout.atTextScale(context, 180),
                      child: AppDateField(
                        name: CartonQcMeasurementsScreen.toFieldName,
                        label: l10n.cartonQcMeasurementListTo,
                        value: state.to,
                        onChanged: (date) => bloc.add(CartonQcMeasurementsToChanged(date)),
                      ),
                    ),
                    SizedBox(
                      width: AppLayout.atTextScale(context, 200),
                      child: TextField(
                        key: CartonQcMeasurementsScreen.productFieldKey,
                        controller: _product,
                        decoration: InputDecoration(
                          labelText: l10n.cartonQcHeaderProduct,
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                        onChanged: (value) => bloc.add(CartonQcMeasurementsProductChanged(value)),
                      ),
                    ),
                    SizedBox(
                      width: AppLayout.atTextScale(context, 200),
                      child: TextField(
                        key: CartonQcMeasurementsScreen.batchFieldKey,
                        controller: _batch,
                        decoration: InputDecoration(
                          labelText: l10n.cartonQcHeaderBatch,
                          border: const OutlineInputBorder(),
                          isDense: true,
                        ),
                        onChanged: (value) => bloc.add(CartonQcMeasurementsBatchChanged(value)),
                      ),
                    ),
                  ],
                  actions: [
                    OutlinedButton.icon(
                      key: CartonQcMeasurementsScreen.exportCsvKey,
                      onPressed: state.csvBusy || state.rows.isEmpty
                          ? null
                          : () => bloc.add(const CartonQcMeasurementsCsvRequested()),
                      icon: const Icon(Icons.download_outlined),
                      label: Text(l10n.cartonQcMeasurementListExportCsv),
                    ),
                  ],
                ),
              ),
              if (state.csvFilename != null) ...[
                const SizedBox(height: Spacing.md),
                AppBanner(
                  key: CartonQcMeasurementsScreen.exportedKey,
                  tone: StatusTone.success,
                  message: l10n.cartonQcMeasurementListExported(state.csvFilename!),
                ),
              ],
              if (state.csvError != null) ...[
                const SizedBox(height: Spacing.md),
                AppBanner(tone: StatusTone.danger, message: state.csvError!),
              ],
              if (state.listError != null) ...[
                const SizedBox(height: Spacing.md),
                AppBanner(
                  key: CartonQcMeasurementsScreen.listErrorKey,
                  tone: StatusTone.danger,
                  message: state.listError!,
                ),
              ],
              const SizedBox(height: Spacing.lg),
              if (state.rows.isEmpty)
                PlatformEmptyState.noneExist(
                  key: CartonQcMeasurementsScreen.emptyKey,
                  title: l10n.cartonQcMeasurementListEmptyTitle,
                  message: l10n.cartonQcMeasurementListEmptyBody,
                )
              else
                _Table(rows: state.rows),
            ],
          ),
        ),
      ),
    );
  }
}

/// The date and time a measurement was taken, in the reader's own zone.
String _when(String? iso) {
  if (iso == null) return '—';
  final parsed = DateTime.tryParse(iso);
  if (parsed == null) return iso;
  final local = parsed.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${local.year}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
}

class _Table extends StatelessWidget {
  const _Table({required this.rows});

  final List<CartonQcMeasurementRow> rows;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final columns = [
      AppTableColumn(l10n.cartonQcMeasurementListColWhen, width: 140),
      AppTableColumn(l10n.cartonQcMeasurementListColCarton, flex: 2),
      AppTableColumn(l10n.cartonQcMeasurementListColBag, flex: 2),
      AppTableColumn(l10n.cartonQcHeaderProduct, flex: 2),
      AppTableColumn(l10n.cartonQcHeaderBatch, flex: 2),
      AppTableColumn(l10n.cartonQcMeasurementListColResult, width: 96),
      AppTableColumn(l10n.cartonQcHeaderStatus, flex: 3),
      AppTableColumn(l10n.cartonQcMeasurementListColOverlapAvg, width: 96, align: AppColumnAlign.end),
      AppTableColumn(l10n.cartonQcMeasurementListColLengthAvg, width: 96, align: AppColumnAlign.end),
      AppTableColumn(l10n.cartonQcMeasurementListColBy, flex: 2),
    ];
    final width = AppLayout.atTextScale(context, CartonQcMeasurementsScreen.tableWidth);
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            key: CartonQcMeasurementsScreen.tableKey,
            width: constraints.maxWidth < width ? width : constraints.maxWidth,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppTableHeader(columns: columns),
                for (final row in rows) _Row(row: row, columns: columns),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.row, required this.columns});

  final CartonQcMeasurementRow row;
  final List<AppTableColumn> columns;

  static String _mm(num value) => value.toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: AppColors.of(context).textMuted);
    final measurement = row.measurement;
    final id = measurement.id;
    final live = measurement.isLive;
    final struck = live ? null : const TextStyle(decoration: TextDecoration.lineThrough);
    return KeyedSubtree(
      key: CartonQcMeasurementsScreen.rowKey(id),
      child: AppTableRow(
        columns: columns,
        cells: [
          Text(_when(measurement.measuredAt), style: struck),
          Text(row.cartonSerial, overflow: TextOverflow.ellipsis, style: struck),
          Text(row.bagSerial, overflow: TextOverflow.ellipsis, style: struck),
          Text(row.productCode, overflow: TextOverflow.ellipsis, style: struck),
          Text(row.batch, overflow: TextOverflow.ellipsis, style: struck),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: StatusChip(
              label: cartonQcResultLabel(l10n, measurement.result),
              tone: measurement.isPass ? StatusTone.info : StatusTone.warning,
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                StatusChip(
                  key: CartonQcMeasurementsScreen.rowStatusKey(id),
                  label: cartonQcCheckStatusLabel(l10n, measurement.status),
                  tone: live ? StatusTone.success : StatusTone.neutral,
                ),
                if (!live)
                  Text(
                    l10n.cartonQcCheckCancelledBy(
                      measurement.cancelledByName ?? '—',
                      _when(measurement.cancelledAt),
                      measurement.cancelReason ?? '—',
                    ),
                    key: CartonQcMeasurementsScreen.rowCancelledKey(id),
                    style: muted,
                  ),
              ],
            ),
          ),
          Text(_mm(measurement.overlapStats.avg), style: AppTableRow.numberStyle(context)),
          Text(_mm(measurement.lengthStats.avg), style: AppTableRow.numberStyle(context)),
          Text(measurement.measuredByName ?? '—', overflow: TextOverflow.ellipsis),
        ],
      ),
    );
  }
}
