/// One Section's output declaration for one shift instance, at
/// `/production/sections/:orgUnitId/shift-instances/:shiftInstanceId/outputs`.
///
/// **What the person does here.** Two scans: the carton's tem opens a carton,
/// and each bag's tem fills one bag of it. Every scan is one tem — the camera
/// dialog reads *both* of the tem's DataMatrix symbols before it hands anything
/// back (`widgets/app_camera_scan.dart`), because the fields payload says how
/// much the tem holds while only the identity payload says which tem it is, and
/// the serial is what stops the same physical bag being counted twice.
///
/// **Nothing here counts.** `expectedBags`, `scannedBags`, a carton's `status`
/// and every timestamp are the server's, rendered as sent: the quantity printed
/// on a carton decides how many bags it holds, and that division happens once, on
/// the side that stores the answer (`outputs.js`). What the Screen does with
/// them is show progress and let the two scan buttons send what the camera read.
///
/// **A refused scan keeps the declaration on screen.** A duplicate tem, a bag of
/// another batch, a carton already full: each is refused with the record's own
/// sentence, shown above the cartons rather than replacing them — the box the
/// person is holding is still the one they are working on.
library;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../l10n/app_localizations.dart';
import '../status_tone.dart';
import '../theme.dart';
import '../widgets/app_banner.dart';
import '../widgets/app_camera_scan.dart';
import '../widgets/app_detail_section.dart';
import '../widgets/app_page_frame.dart';
import '../widgets/app_page_header.dart';
import '../widgets/app_stat_tile.dart';
import '../widgets/empty_state.dart';
import '../widgets/failure_state.dart';
import '../widgets/skeleton_list.dart';
import '../widgets/status_chip.dart';
import 'handover_format.dart';
import 'output_declaration.dart';
import 'output_declaration_bloc.dart';

class OutputDeclarationScreen extends StatelessWidget {
  const OutputDeclarationScreen({
    super.key,
    required this.orgUnitId,
    required this.shiftInstanceId,
    this.date,
  });

  final String orgUnitId;
  final String shiftInstanceId;

  /// The production day the board was showing, carried so Back returns to the
  /// same day.
  final String? date;

  static const double maxWidth = 1100;

  static const ValueKey<String> loadedKey = ValueKey<String>('output-declaration-loaded');
  static const ValueKey<String> failedKey = ValueKey<String>('output-declaration-failed');
  static const ValueKey<String> retryKey = ValueKey<String>('output-declaration-retry');
  static const ValueKey<String> refusalKey = ValueKey<String>('output-declaration-refusal');
  static const ValueKey<String> completedKey = ValueKey<String>('output-declaration-completed');
  static const ValueKey<String> scanCartonKey = ValueKey<String>('output-declaration-scan-carton');
  static const ValueKey<String> scanBagKey = ValueKey<String>('output-declaration-scan-bag');
  static const ValueKey<String> emptyKey = ValueKey<String>('output-declaration-empty');
  static const ValueKey<String> summaryKey = ValueKey<String>('output-declaration-summary');

  static ValueKey<String> cartonKey(String id) => ValueKey<String>('output-declaration-carton-$id');
  static ValueKey<String> cartonProgressKey(String id) =>
      ValueKey<String>('output-declaration-carton-$id-progress');
  static ValueKey<String> cartonStatusKey(String id) => ValueKey<String>('output-declaration-carton-$id-status');
  static ValueKey<String> bagKey(String id) => ValueKey<String>('output-declaration-bag-$id');

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<OutputDeclarationBloc, OutputDeclarationState>(
      builder: (context, state) => switch (state) {
        OutputDeclarationLoading() => const Center(child: SkeletonList()),
        OutputDeclarationUnavailable(message: final message) => PlatformFailureState(
            key: failedKey,
            title: AppLocalizations.of(context).outputDeclarationUnavailable,
            message: message,
            retryKey: retryKey,
            onRetry: () => context.read<OutputDeclarationBloc>().add(
                  OutputDeclarationStarted(orgUnitId: orgUnitId, shiftInstanceId: shiftInstanceId),
                ),
          ),
        OutputDeclarationLoaded loaded => _loaded(context, loaded),
      },
    );
  }

  Widget _loaded(BuildContext context, OutputDeclarationLoaded state) {
    final l10n = AppLocalizations.of(context);
    final declaration = state.declaration;
    final shift = declaration.shift;
    return KeyedSubtree(
      key: loadedKey,
      child: Center(
        child: AppPageFrame(
          maxWidth: maxWidth,
          child: ListView(
            padding: const EdgeInsets.all(Spacing.lg),
            children: [
              AppPageHeader(
                title: l10n.outputDeclarationTitle,
                description: [
                  if (shift.productionDate.isNotEmpty) shift.productionDate,
                  '${formatClock(shift.startsAt)}–${formatClock(shift.endsAt)}',
                ].join(' · '),
              ),
              const SizedBox(height: Spacing.lg),
              _ScanButtons(state: state),
              if (state.refusal != null) ...[
                const SizedBox(height: Spacing.md),
                AppBanner(
                  key: refusalKey,
                  tone: StatusTone.danger,
                  message: state.refusal!,
                ),
              ],
              if (state.completedCartonId != null) ...[
                const SizedBox(height: Spacing.md),
                AppBanner(
                  key: completedKey,
                  tone: StatusTone.success,
                  message: l10n.outputDeclarationCartonComplete,
                ),
              ],
              const SizedBox(height: Spacing.lg),
              _Summary(state: state),
              const SizedBox(height: Spacing.lg),
              AppDetailSection(
                title: l10n.outputDeclarationCartons,
                children: [
                  if (declaration.cartons.isEmpty)
                    PlatformEmptyState.noneExist(
                      key: emptyKey,
                      title: l10n.outputDeclarationNothingDeclared,
                      message: l10n.outputDeclarationNothingDeclaredBody,
                    )
                  else
                    for (final carton in declaration.cartons) _CartonCard(carton: carton),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The two acts, and what they mean.
class _ScanButtons extends StatelessWidget {
  const _ScanButtons({required this.state});

  final OutputDeclarationLoaded state;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final busy = state.isMutating;
    return Wrap(
      spacing: Spacing.sm,
      runSpacing: Spacing.xs,
      children: [
        FilledButton.icon(
          key: OutputDeclarationScreen.scanCartonKey,
          onPressed: busy ? null : () => _scanCarton(context),
          icon: const Icon(Icons.inventory_2_outlined),
          label: Text(l10n.outputDeclarationScanCarton),
        ),
        OutlinedButton.icon(
          key: OutputDeclarationScreen.scanBagKey,
          onPressed: busy ? null : () => _scanBag(context),
          icon: const Icon(Icons.qr_code_scanner),
          label: Text(l10n.outputDeclarationScanBag),
        ),
      ],
    );
  }

  Future<void> _scanCarton(BuildContext context) async {
    final codes = await AppCameraScan.readPair(context);
    if (codes == null || codes.isEmpty || !context.mounted) return;
    context.read<OutputDeclarationBloc>().add(CartonScanSubmitted(codes: codes));
  }

  Future<void> _scanBag(BuildContext context) async {
    final codes = await AppCameraScan.readPair(context);
    if (codes == null || codes.isEmpty || !context.mounted) return;
    // The carton is not named: the server matches the bag's mã and lô to the
    // oldest open carton of the shift, which is the same rule the floor follows.
    context.read<OutputDeclarationBloc>().add(BagScanSubmitted(codes: codes));
  }
}

/// The totals across the shift's declaration, as the server summed them.
class _Summary extends StatelessWidget {
  const _Summary({required this.state});

  final OutputDeclarationLoaded state;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final summary = state.declaration.summary;
    return Wrap(
      key: OutputDeclarationScreen.summaryKey,
      spacing: Spacing.sm,
      runSpacing: Spacing.sm,
      children: [
        AppStatTile(
          label: l10n.outputDeclarationCartons,
          figure: '${summary.completeCartons} / ${summary.cartons}',
          caption: l10n.outputDeclarationCompleteCartons,
        ),
        AppStatTile(
          label: l10n.outputDeclarationBags,
          figure: '${summary.scannedBags} / ${summary.expectedBags}',
          caption: l10n.outputDeclarationBagsScanned,
        ),
        AppStatTile(
          label: l10n.outputDeclarationDeclaredQuantity,
          figure: summary.declaredQuantity.toStringAsFixed(0),
          caption: l10n.outputDeclarationPieces,
        ),
      ],
    );
  }
}

/// One carton: what its tem said, how far it is filled, and the bags inside it.
class _CartonCard extends StatelessWidget {
  const _CartonCard({required this.carton});

  final OutputCarton carton;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final palette = AppColors.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: palette.textMuted);
    return Card(
      key: OutputDeclarationScreen.cartonKey(carton.id),
      margin: const EdgeInsets.only(bottom: Spacing.sm),
      child: Padding(
        padding: const EdgeInsets.all(Spacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: Spacing.sm,
              runSpacing: Spacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  '${carton.productCode} · ${carton.batch}',
                  style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600),
                ),
                StatusChip(
                  key: OutputDeclarationScreen.cartonStatusKey(carton.id),
                  label: carton.isComplete
                      ? l10n.outputDeclarationCartonStatusComplete
                      : l10n.outputDeclarationCartonStatusOpen,
                  tone: carton.isComplete ? StatusTone.success : StatusTone.info,
                ),
                Text(
                  l10n.outputDeclarationProgress(carton.scannedBags, carton.expectedBags),
                  key: OutputDeclarationScreen.cartonProgressKey(carton.id),
                  style: theme.textTheme.labelMedium,
                ),
              ],
            ),
            const SizedBox(height: Spacing.xs),
            Text(
              [
                '${_quantity(carton.declaredQuantity)} ${carton.uom}',
                if (carton.warehouseCode != null) l10n.outputDeclarationWarehouse(carton.warehouseCode!),
                if (carton.openedByDisplayName != null)
                  l10n.outputDeclarationOpenedBy(carton.openedByDisplayName!),
                l10n.outputDeclarationOpenedAt(formatClock(carton.openedAt)),
              ].join(' · '),
              style: muted,
            ),
            if (carton.isComplete && carton.completedAt != null)
              Text(l10n.outputDeclarationCompletedAt(formatClock(carton.completedAt)), style: muted),
            const SizedBox(height: Spacing.sm),
            ClipRRect(
              borderRadius: BorderRadius.circular(Spacing.xxs),
              child: LinearProgressIndicator(
                value: carton.progress,
                minHeight: Spacing.xs,
                color: palette.actionPrimary,
                backgroundColor: palette.surfaceMuted,
              ),
            ),
            if (carton.bags.isNotEmpty) ...[
              const SizedBox(height: Spacing.sm),
              for (final bag in carton.bags)
                Padding(
                  key: OutputDeclarationScreen.bagKey(bag.id),
                  padding: const EdgeInsets.only(bottom: Spacing.xxs),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text('${bag.labelId} · ${_quantity(bag.quantity)} ${bag.uom}', style: muted),
                      ),
                      Text(formatClock(bag.scannedAt), style: muted),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  /// A quantity as a whole number when it is one (`1800`, not `1800.0`), and as
  /// the label wrote it otherwise.
  static String _quantity(num? value) {
    if (value == null) return '—';
    return value == value.roundToDouble() ? value.toStringAsFixed(0) : '$value';
  }
}
