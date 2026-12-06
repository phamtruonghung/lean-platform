/// One carton's QC detail, at `/production/carton-qc/cartons/:cartonId` (issue
/// #673). A tapped tile and a scanned code both land here.
///
/// It reads the carton and shows its header (mã hàng, lô, declared quantity,
/// bags scanned of expected, who opened it and when), the controls that confirm
/// it Đạt or Không đạt or cancel the live check (each disabled with a named
/// reason where the API would refuse), the bag list and the check list.
/// [mayRecord] is whether the Account holds `PRD_CARTON_QC_RECORD`, passed in by
/// the router.
library;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../l10n/app_localizations.dart';
import '../l10n/vocabulary.dart';
import '../platform/routes.dart';
import '../status_tone.dart';
import '../theme.dart';
import '../widgets/app_banner.dart';
import '../widgets/app_detail_section.dart';
import '../widgets/app_dialog.dart';
import '../widgets/app_list_card.dart';
import '../widgets/app_page_frame.dart';
import '../widgets/app_page_header.dart';
import '../widgets/failure_state.dart';
import '../widgets/skeleton_list.dart';
import '../widgets/status_chip.dart';
import 'carton_qc.dart';
import 'carton_qc_detail_bloc.dart';
import 'carton_qc_measurement_dialog.dart';
import 'handover_format.dart';

class CartonQcDetailScreen extends StatelessWidget {
  const CartonQcDetailScreen({super.key, required this.cartonId, this.mayRecord = false});

  final String cartonId;

  /// Whether the Account holds `PRD_CARTON_QC_RECORD`.
  final bool mayRecord;

  static const double maxWidth = 900;

  static const ValueKey<String> loadedKey = ValueKey<String>('carton-qc-detail-loaded');
  static const ValueKey<String> failedKey = ValueKey<String>('carton-qc-detail-failed');
  static const ValueKey<String> retryKey = ValueKey<String>('carton-qc-detail-retry');
  static const ValueKey<String> backKey = ValueKey<String>('carton-qc-detail-back');
  static const ValueKey<String> headerKey = ValueKey<String>('carton-qc-detail-header');
  static const ValueKey<String> productCodeKey = ValueKey<String>('carton-qc-detail-product-code');
  static const ValueKey<String> batchKey = ValueKey<String>('carton-qc-detail-batch');
  static const ValueKey<String> quantityKey = ValueKey<String>('carton-qc-detail-quantity');
  static const ValueKey<String> bagsKey = ValueKey<String>('carton-qc-detail-bags');
  static const ValueKey<String> statusKey = ValueKey<String>('carton-qc-detail-status');
  static const ValueKey<String> openedByKey = ValueKey<String>('carton-qc-detail-opened-by');
  static const ValueKey<String> openedAtKey = ValueKey<String>('carton-qc-detail-opened-at');
  static const ValueKey<String> controlsKey = ValueKey<String>('carton-qc-detail-controls');
  static const ValueKey<String> passKey = ValueKey<String>('carton-qc-detail-pass');
  static const ValueKey<String> failKey = ValueKey<String>('carton-qc-detail-fail');
  static const ValueKey<String> cancelCheckKey = ValueKey<String>('carton-qc-detail-cancel-check');
  static const ValueKey<String> passReasonKey = ValueKey<String>('carton-qc-detail-pass-reason');
  static const ValueKey<String> failReasonKey = ValueKey<String>('carton-qc-detail-fail-reason');
  static const ValueKey<String> cancelReasonKey = ValueKey<String>('carton-qc-detail-cancel-reason');
  static const ValueKey<String> refusalKey = ValueKey<String>('carton-qc-detail-refusal');
  static const ValueKey<String> bagListKey = ValueKey<String>('carton-qc-detail-bag-list');
  static const ValueKey<String> checkListKey = ValueKey<String>('carton-qc-detail-check-list');
  static const ValueKey<String> noChecksKey = ValueKey<String>('carton-qc-detail-no-checks');
  static const ValueKey<String> measurementListKey = ValueKey<String>('carton-qc-detail-measurement-list');
  static const ValueKey<String> noMeasurementsKey = ValueKey<String>('carton-qc-detail-no-measurements');
  static const ValueKey<String> measureKey = ValueKey<String>('carton-qc-detail-measure');
  static const ValueKey<String> measureReasonKey = ValueKey<String>('carton-qc-detail-measure-reason');

  /// The dialogs' own fields and actions.
  static const ValueKey<String> failNoteFieldKey = ValueKey<String>('carton-qc-detail-fail-note');
  static const ValueKey<String> cancelReasonFieldKey = ValueKey<String>('carton-qc-detail-cancel-reason-field');
  static final ValueKey<String> passConfirmKey = AppDialog.actionKey('carton-qc-pass');
  static final ValueKey<String> failConfirmKey = AppDialog.actionKey('carton-qc-fail');
  static final ValueKey<String> cancelConfirmKey = AppDialog.actionKey('carton-qc-cancel');
  static final ValueKey<String> dialogDismissKey = AppDialog.actionKey('carton-qc-dismiss');

  static ValueKey<String> bagKey(String id) => ValueKey<String>('carton-qc-detail-bag-$id');
  static ValueKey<String> bagCancelledKey(String id) => ValueKey<String>('carton-qc-detail-bag-cancelled-$id');
  static ValueKey<String> measurementKey(String id) => ValueKey<String>('carton-qc-detail-measurement-$id');
  static ValueKey<String> measurementBagKey(String id) => ValueKey<String>('carton-qc-detail-measurement-bag-$id');
  static ValueKey<String> measurementResultKey(String id) =>
      ValueKey<String>('carton-qc-detail-measurement-result-$id');
  static ValueKey<String> measurementStatusKey(String id) =>
      ValueKey<String>('carton-qc-detail-measurement-status-$id');
  static ValueKey<String> measurementCancelKey(String id) =>
      ValueKey<String>('carton-qc-detail-measurement-cancel-$id');
  static ValueKey<String> measurementCancelledKey(String id) =>
      ValueKey<String>('carton-qc-detail-measurement-cancelled-$id');
  static ValueKey<String> checkKey(String id) => ValueKey<String>('carton-qc-detail-check-$id');
  static ValueKey<String> checkResultKey(String id) => ValueKey<String>('carton-qc-detail-check-result-$id');
  static ValueKey<String> checkStatusKey(String id) => ValueKey<String>('carton-qc-detail-check-status-$id');
  static ValueKey<String> checkCancelledKey(String id) => ValueKey<String>('carton-qc-detail-check-cancelled-$id');

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<CartonQcDetailBloc, CartonQcDetailState>(
      builder: (context, state) => switch (state) {
        CartonQcDetailLoading() => const Center(child: SkeletonList()),
        CartonQcDetailUnavailable(message: final message, code: final code) => PlatformFailureState(
            key: failedKey,
            title: AppLocalizations.of(context).cartonQcDetailUnavailable,
            message: code == 'CARTON_CANCELLED' ? AppLocalizations.of(context).cartonQcCartonCancelled : message,
            retryKey: retryKey,
            onRetry: () => context.read<CartonQcDetailBloc>().add(const CartonQcDetailReloaded()),
          ),
        CartonQcDetailLoaded() => _loaded(context, state),
      },
    );
  }

  Widget _loaded(BuildContext context, CartonQcDetailLoaded loaded) {
    final detail = loaded.detail;
    final l10n = AppLocalizations.of(context);
    final carton = detail.carton;
    final quantity = carton.declaredQuantity;
    return KeyedSubtree(
      key: loadedKey,
      child: Center(
        child: AppPageFrame(
          maxWidth: maxWidth,
          child: ListView(
            padding: const EdgeInsets.all(Spacing.lg),
            children: [
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: backKey,
                  onPressed: () => context.canPop() ? context.pop() : context.go(Routes.cartonQc),
                  icon: const Icon(Icons.arrow_back),
                  label: Text(l10n.cartonQcDetailBack),
                ),
              ),
              AppPageHeader(title: '${carton.productCode} · ${carton.batch}'),
              const SizedBox(height: Spacing.md),
              if (loaded.refusal != null) ...[
                AppBanner(
                  key: refusalKey,
                  tone: StatusTone.danger,
                  message: _refusalMessage(l10n, loaded.refusalCode, loaded.refusal!),
                  onDismiss: () => context.read<CartonQcDetailBloc>().add(const CartonQcRefusalDismissed()),
                ),
                const SizedBox(height: Spacing.md),
              ],
              AppDetailSection(
                key: headerKey,
                title: l10n.titleCartonQcDetail,
                children: [
                  _Line(key: productCodeKey, label: l10n.cartonQcHeaderProduct, value: carton.productCode),
                  _Line(key: batchKey, label: l10n.cartonQcHeaderBatch, value: carton.batch),
                  _Line(
                    key: quantityKey,
                    label: l10n.cartonQcHeaderQuantity,
                    value: quantity == null
                        ? '—'
                        : '${quantity == quantity.roundToDouble() ? quantity.toStringAsFixed(0) : quantity}'
                            '${carton.uom == null ? '' : ' ${carton.uom}'}',
                  ),
                  _Line(
                    key: bagsKey,
                    label: l10n.cartonQcHeaderBags,
                    value: '${carton.scannedBags}/${carton.expectedBags}',
                  ),
                  _Line(
                    key: statusKey,
                    label: l10n.cartonQcHeaderStatus,
                    value: cartonQcStatusLabel(l10n, carton.status),
                  ),
                  _Line(key: openedByKey, label: l10n.cartonQcHeaderOpenedBy, value: carton.openedByName ?? '—'),
                  _Line(
                    key: openedAtKey,
                    label: l10n.cartonQcHeaderOpenedAt,
                    value: carton.openedAt == null ? '—' : formatClock(carton.openedAt),
                  ),
                ],
              ),
              const SizedBox(height: Spacing.md),
              _Bags(detail: detail),
              const SizedBox(height: Spacing.md),
              _Checks(detail: detail, mayRecord: mayRecord, busy: loaded.busy),
              const SizedBox(height: Spacing.md),
              _Measurements(detail: detail, mayRecord: mayRecord, busy: loaded.busy),
            ],
          ),
        ),
      ),
    );
  }

  /// The refusals the API names, in the reader's language; anything else says
  /// what the server said.
  static String _refusalMessage(AppLocalizations l10n, String? code, String message) => switch (code) {
        'CARTON_NOT_COMPLETE' => l10n.cartonQcErrorNotComplete,
        'CHECK_ALREADY_LIVE' => l10n.cartonQcErrorCheckAlreadyLive,
        'CHECK_ALREADY_CANCELLED' => l10n.cartonQcErrorCheckAlreadyCancelled,
        'CARTON_CANCELLED' => l10n.cartonQcCartonCancelled,
        _ => message,
      };
}

/// Đạt, Không đạt and cancel-the-check, each with the named reason it is
/// disabled where the API would refuse it.
class _Controls extends StatelessWidget {
  const _Controls({required this.detail, required this.mayRecord, required this.busy});

  final CartonQcDetail detail;
  final bool mayRecord;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final live = detail.liveCheck;
    final noPermission = mayRecord ? null : l10n.cartonQcReasonNoPermission;
    final passReason = noPermission ??
        (!detail.carton.isComplete
            ? l10n.cartonQcReasonNotComplete
            : (live != null ? l10n.cartonQcReasonCancelFirst : null));
    final failReason = noPermission ?? (live != null ? l10n.cartonQcReasonCancelFirst : null);
    final bloc = context.read<CartonQcDetailBloc>();
    return Wrap(
      key: CartonQcDetailScreen.controlsKey,
      spacing: Spacing.lg,
          runSpacing: Spacing.md,
          children: [
            _Control(
              button: FilledButton(
                key: CartonQcDetailScreen.passKey,
                onPressed: busy || passReason != null
                    ? null
                    : () async {
                        final confirmed = await showDialog<bool>(
                          context: context,
                          builder: (_) => _PassDialog(carton: detail.carton),
                        );
                        if (confirmed == true) bloc.add(const CartonQcCheckRecorded(result: cartonQcPass));
                      },
                child: Text(l10n.cartonQcRecordPass),
              ),
              reason: passReason,
              reasonKey: CartonQcDetailScreen.passReasonKey,
            ),
            _Control(
              button: OutlinedButton(
                key: CartonQcDetailScreen.failKey,
                onPressed: busy || failReason != null
                    ? null
                    : () async {
                        final note = await showDialog<String>(
                          context: context,
                          builder: (_) => const _FailDialog(),
                        );
                        if (note != null) bloc.add(CartonQcCheckRecorded(result: cartonQcFail, note: note));
                      },
                child: Text(l10n.cartonQcRecordFail),
              ),
              reason: failReason,
              reasonKey: CartonQcDetailScreen.failReasonKey,
            ),
            if (live != null)
              _Control(
                button: OutlinedButton(
                  key: CartonQcDetailScreen.cancelCheckKey,
                  onPressed: busy || noPermission != null
                      ? null
                      : () async {
                          final reason = await showDialog<String>(
                            context: context,
                            builder: (_) => _CancelDialog(
                              title: l10n.cartonQcCancelDialogTitle,
                              description: l10n.cartonQcCancelDialogBody,
                              actionLabel: l10n.cartonQcCancelCheck,
                            ),
                          );
                          if (reason != null) {
                            bloc.add(CartonQcCheckCancelRequested(checkId: live.id, reason: reason));
                          }
                        },
                  child: Text(l10n.cartonQcCancelCheck),
                ),
                reason: noPermission,
                reasonKey: CartonQcDetailScreen.cancelReasonKey,
              ),
      ],
    );
  }
}

/// A button with its disabled reason under it.
class _Control extends StatelessWidget {
  const _Control({required this.button, required this.reason, required this.reasonKey});

  final Widget button;
  final String? reason;
  final ValueKey<String> reasonKey;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      width: AppLayout.atTextScale(context, 280),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          button,
          if (reason != null)
            Padding(
              padding: const EdgeInsets.only(top: Spacing.xs),
              child: Text(
                reason!,
                key: reasonKey,
                style: theme.textTheme.bodySmall?.copyWith(color: AppColors.of(context).textMuted),
              ),
            ),
        ],
      ),
    );
  }
}

class _PassDialog extends StatelessWidget {
  const _PassDialog({required this.carton});

  final CartonQcCarton carton;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppDialog(
      title: l10n.cartonQcPassDialogTitle,
      description: l10n.cartonQcPassDialogBody(carton.scannedBags, carton.expectedBags),
      size: AppDialogSize.decision,
      actions: [
        AppDialogAction(
          id: 'carton-qc-dismiss',
          label: l10n.commonCancel,
          kind: AppDialogActionKind.dismiss,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppDialogAction(
          id: 'carton-qc-pass',
          label: l10n.cartonQcConfirmAction,
          onPressed: () => Navigator.of(context).pop(true),
        ),
      ],
    );
  }
}

/// The Không đạt dialog: a note is required, so Confirm waits for one once
/// trimmed. Pops with the trimmed note.
class _FailDialog extends StatefulWidget {
  const _FailDialog();

  @override
  State<_FailDialog> createState() => _FailDialogState();
}

class _FailDialogState extends State<_FailDialog> {
  final TextEditingController _note = TextEditingController();

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final note = _note.text.trim();
    return AppDialog(
      title: l10n.cartonQcFailDialogTitle,
      size: AppDialogSize.form,
      actions: [
        AppDialogAction(
          id: 'carton-qc-dismiss',
          label: l10n.commonCancel,
          kind: AppDialogActionKind.dismiss,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppDialogAction(
          id: 'carton-qc-fail',
          label: l10n.cartonQcConfirmAction,
          onPressed: note.isEmpty ? null : () => Navigator.of(context).pop(note),
        ),
      ],
      child: TextField(
        key: CartonQcDetailScreen.failNoteFieldKey,
        controller: _note,
        autofocus: true,
        minLines: 1,
        maxLines: 4,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          labelText: l10n.cartonQcFailNoteLabel,
          helperText: note.isEmpty ? l10n.cartonQcFailNoteRequired : null,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }
}

/// The cancel dialog, for a check or a measurement: a reason of 3 to 200
/// characters once trimmed. Pops with the trimmed reason.
class _CancelDialog extends StatefulWidget {
  const _CancelDialog({required this.title, required this.description, required this.actionLabel});

  final String title;
  final String description;
  final String actionLabel;

  static const int minReason = 3;
  static const int maxReason = 200;

  @override
  State<_CancelDialog> createState() => _CancelDialogState();
}

class _CancelDialogState extends State<_CancelDialog> {
  final TextEditingController _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final reason = _reason.text.trim();
    final valid = reason.length >= _CancelDialog.minReason && reason.length <= _CancelDialog.maxReason;
    return AppDialog(
      title: widget.title,
      description: widget.description,
      size: AppDialogSize.form,
      actions: [
        AppDialogAction(
          id: 'carton-qc-dismiss',
          label: l10n.cartonQcKeepAction,
          kind: AppDialogActionKind.dismiss,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppDialogAction(
          id: 'carton-qc-cancel',
          label: widget.actionLabel,
          kind: AppDialogActionKind.destructive,
          onPressed: valid ? () => Navigator.of(context).pop(reason) : null,
        ),
      ],
      child: TextField(
        key: CartonQcDetailScreen.cancelReasonFieldKey,
        controller: _reason,
        autofocus: true,
        minLines: 1,
        maxLines: 3,
        maxLength: _CancelDialog.maxReason,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          labelText: l10n.cartonQcCancelReasonLabel,
          helperText: valid || reason.isEmpty ? null : l10n.cartonQcCancelReasonInvalid,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }
}

/// The carton's bags, a cancelled one drawn as cancelled (quieter, struck
/// through, with the vocabulary's word for it).
class _Bags extends StatelessWidget {
  const _Bags({required this.detail});

  final CartonQcDetail detail;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppDetailSection(
      key: CartonQcDetailScreen.bagListKey,
      title: l10n.cartonQcBagsTitle,
      children: [
        if (detail.bags.isEmpty)
          Text(l10n.cartonQcTileBags(0, detail.carton.expectedBags))
        else
          AppListCard(
            rows: [for (final bag in detail.bags) _BagRow(bag: bag, scanned: bag.id == detail.scannedBag)],
          ),
      ],
    );
  }
}

class _BagRow extends StatelessWidget {
  const _BagRow({required this.bag, required this.scanned});

  final CartonQcBag bag;
  final bool scanned;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: AppColors.of(context).textMuted);
    final cancelled = bag.isCancelled;
    final quantity = bag.quantity;
    final quantityText = quantity == null
        ? '—'
        : '${quantity == quantity.roundToDouble() ? quantity.toStringAsFixed(0) : quantity}'
            '${bag.uom == null ? '' : ' ${bag.uom}'}';
    return Opacity(
      key: CartonQcDetailScreen.bagKey(bag.id),
      opacity: cancelled ? 0.6 : 1,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
        child: Wrap(
          spacing: Spacing.md,
          runSpacing: Spacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              bag.serial,
              style: theme.textTheme.titleSmall?.copyWith(
                fontWeight: FontWeight.w600,
                decoration: cancelled ? TextDecoration.lineThrough : null,
              ),
            ),
            if (cancelled)
              StatusChip(
                key: CartonQcDetailScreen.bagCancelledKey(bag.id),
                label: cartonQcStatusLabel(l10n, cartonQcCancelled),
                tone: StatusTone.neutral,
              ),
            if (scanned) Text(l10n.cartonQcBagScannedMark, style: muted),
            Text('${l10n.cartonQcBagQuantity}: $quantityText', style: muted),
            Text(
              '${l10n.cartonQcBagScannedBy}: ${bag.scannedByName ?? '—'} · ${formatClock(bag.scannedAt)}',
              style: muted,
            ),
            if (bag.employeeName != null) Text('${l10n.cartonQcBagCredited}: ${bag.employeeName}', style: muted),
          ],
        ),
      ),
    );
  }
}

/// Every check, oldest first: the live one and the cancelled ones kept on the
/// record with who cancelled them, when and why.
class _Checks extends StatelessWidget {
  const _Checks({required this.detail, required this.mayRecord, required this.busy});

  final CartonQcDetail detail;
  final bool mayRecord;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppDetailSection(
      key: CartonQcDetailScreen.checkListKey,
      title: l10n.cartonQcChecksTitle,
      children: [
        _Controls(detail: detail, mayRecord: mayRecord, busy: busy),
        if (detail.checks.isEmpty)
          Text(l10n.cartonQcNoChecks, key: CartonQcDetailScreen.noChecksKey)
        else
          AppListCard(rows: [for (final check in detail.checks) _CheckRow(check: check)]),
      ],
    );
  }
}

class _CheckRow extends StatelessWidget {
  const _CheckRow({required this.check});

  final CartonQcCheck check;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: AppColors.of(context).textMuted);
    final live = check.isLive;
    return Opacity(
      key: CartonQcDetailScreen.checkKey(check.id),
      opacity: live ? 1 : 0.7,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: Spacing.sm,
              runSpacing: Spacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                StatusChip(
                  key: CartonQcDetailScreen.checkResultKey(check.id),
                  label: cartonQcResultLabel(l10n, check.result),
                  tone: check.isPass ? StatusTone.info : StatusTone.warning,
                ),
                StatusChip(
                  key: CartonQcDetailScreen.checkStatusKey(check.id),
                  label: cartonQcCheckStatusLabel(l10n, check.status),
                  tone: live ? StatusTone.success : StatusTone.neutral,
                ),
                Text(
                  l10n.cartonQcCheckBy(check.checkedByName ?? '—', formatClock(check.checkedAt)),
                  style: muted,
                ),
              ],
            ),
            if (check.note != null && check.note!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: Spacing.xs),
                child: Text(l10n.cartonQcCheckNote(check.note!), style: theme.textTheme.bodyMedium),
              ),
            if (!live)
              Padding(
                padding: const EdgeInsets.only(top: Spacing.xs),
                child: Text(
                  l10n.cartonQcCheckCancelledBy(
                    check.cancelledByName ?? '—',
                    formatClock(check.cancelledAt),
                    check.cancelReason ?? '—',
                  ),
                  key: CartonQcDetailScreen.checkCancelledKey(check.id),
                  style: muted,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// The measurement sheet (Phiếu đo): every bag measurement of the carton, oldest
/// first, the live ones and the cancelled ones kept on the record.
class _Measurements extends StatelessWidget {
  const _Measurements({required this.detail, required this.mayRecord, required this.busy});

  final CartonQcDetail detail;
  final bool mayRecord;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final ordered = [...detail.measurements]..sort((a, b) {
        final left = DateTime.tryParse(a.measuredAt ?? '');
        final right = DateTime.tryParse(b.measuredAt ?? '');
        if (left == null || right == null) return 0;
        return left.compareTo(right);
      });
    final serials = {for (final bag in detail.bags) bag.id: bag.serial};
    return AppDetailSection(
      key: CartonQcDetailScreen.measurementListKey,
      title: l10n.cartonQcMeasurementsTitle,
      children: [
        _MeasureControl(detail: detail, mayRecord: mayRecord, busy: busy),
        if (ordered.isEmpty)
          Text(l10n.cartonQcNoMeasurements, key: CartonQcDetailScreen.noMeasurementsKey)
        else
          AppListCard(
            rows: [
              for (final measurement in ordered)
                _MeasurementRow(
                  measurement: measurement,
                  bagSerial: serials[measurement.bagId] ?? measurement.bagId,
                  mayRecord: mayRecord,
                  busy: busy,
                ),
            ],
          ),
      ],
    );
  }
}

/// Đo bao: opens the measurement dialog, disabled with a named reason where the
/// API would refuse (no permission, a cancelled carton, no live bag to measure).
class _MeasureControl extends StatelessWidget {
  const _MeasureControl({required this.detail, required this.mayRecord, required this.busy});

  final CartonQcDetail detail;
  final bool mayRecord;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final reason = !mayRecord
        ? l10n.cartonQcReasonNoPermission
        : detail.carton.status == cartonQcCancelled
            ? l10n.cartonQcCartonCancelled
            : (detail.bags.every((bag) => bag.isCancelled) ? l10n.cartonQcMeasureReasonNoBags : null);
    final bloc = context.read<CartonQcDetailBloc>();
    return Align(
      alignment: AlignmentDirectional.centerStart,
      child: _Control(
        button: FilledButton(
          key: CartonQcDetailScreen.measureKey,
          onPressed: busy || reason != null
              ? null
              : () => showDialog<void>(
                    context: context,
                    builder: (_) => BlocProvider.value(
                      value: bloc,
                      child: CartonQcMeasurementDialog(detail: detail),
                    ),
                  ),
          child: Text(l10n.cartonQcMeasureBag),
        ),
        reason: reason,
        reasonKey: CartonQcDetailScreen.measureReasonKey,
      ),
    );
  }
}

class _MeasurementRow extends StatelessWidget {
  const _MeasurementRow({
    required this.measurement,
    required this.bagSerial,
    required this.mayRecord,
    required this.busy,
  });

  final CartonQcMeasurement measurement;
  final String bagSerial;
  final bool mayRecord;
  final bool busy;

  static String _mm(num value) => value.toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: AppColors.of(context).textMuted);
    final live = measurement.isLive;
    final id = measurement.id;
    String stats(CartonQcStats value) =>
        l10n.cartonQcMeasurementStats(_mm(value.min), _mm(value.max), _mm(value.avg));
    return Opacity(
      key: CartonQcDetailScreen.measurementKey(id),
      opacity: live ? 1 : 0.7,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: Spacing.sm,
              runSpacing: Spacing.xs,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  l10n.cartonQcMeasurementBag(bagSerial),
                  key: CartonQcDetailScreen.measurementBagKey(id),
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w600,
                    decoration: live ? null : TextDecoration.lineThrough,
                  ),
                ),
                StatusChip(
                  key: CartonQcDetailScreen.measurementResultKey(id),
                  label: cartonQcResultLabel(l10n, measurement.result),
                  tone: measurement.isPass ? StatusTone.info : StatusTone.warning,
                ),
                StatusChip(
                  key: CartonQcDetailScreen.measurementStatusKey(id),
                  label: cartonQcCheckStatusLabel(l10n, measurement.status),
                  tone: live ? StatusTone.success : StatusTone.neutral,
                ),
                Text(
                  l10n.cartonQcCheckBy(measurement.measuredByName ?? '—', formatClock(measurement.measuredAt)),
                  style: muted,
                ),
                if (live && mayRecord)
                  TextButton(
                    key: CartonQcDetailScreen.measurementCancelKey(id),
                    onPressed: busy
                        ? null
                        : () async {
                            final bloc = context.read<CartonQcDetailBloc>();
                            final reason = await showDialog<String>(
                              context: context,
                              builder: (_) => _CancelDialog(
                                title: l10n.cartonQcCancelMeasurementDialogTitle,
                                description: l10n.cartonQcCancelMeasurementDialogBody,
                                actionLabel: l10n.cartonQcCancelMeasurement,
                              ),
                            );
                            if (reason != null) {
                              bloc.add(CartonQcMeasurementCancelRequested(measurementId: id, reason: reason));
                            }
                          },
                    child: Text(l10n.cartonQcCancelMeasurement),
                  ),
              ],
            ),
            if (measurement.note != null && measurement.note!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: Spacing.xs),
                child: Text(l10n.cartonQcCheckNote(measurement.note!), style: theme.textTheme.bodyMedium),
              ),
            Padding(
              padding: const EdgeInsets.only(top: Spacing.xs),
              child: Text(
                '${l10n.cartonQcMeasurementOverlap}: ${measurement.overlapMm.map(_mm).join(' · ')}\n'
                '${stats(measurement.overlapStats)}',
                style: theme.textTheme.bodyMedium,
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(top: Spacing.xs),
              child: Text(
                '${l10n.cartonQcMeasurementLength}: ${measurement.lengthMm.map(_mm).join(' · ')}\n'
                '${stats(measurement.lengthStats)}',
                style: theme.textTheme.bodyMedium,
              ),
            ),
            if (!live)
              Padding(
                padding: const EdgeInsets.only(top: Spacing.xs),
                child: Text(
                  l10n.cartonQcCheckCancelledBy(
                    measurement.cancelledByName ?? '—',
                    formatClock(measurement.cancelledAt),
                    measurement.cancelReason ?? '—',
                  ),
                  key: CartonQcDetailScreen.measurementCancelledKey(id),
                  style: muted,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _Line extends StatelessWidget {
  const _Line({super.key, required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: AppLayout.atTextScale(context, 160),
          child: Text(label, style: theme.textTheme.bodyMedium?.copyWith(color: AppColors.of(context).textMuted)),
        ),
        Expanded(child: Text(value, style: theme.textTheme.bodyMedium)),
      ],
    );
  }
}
