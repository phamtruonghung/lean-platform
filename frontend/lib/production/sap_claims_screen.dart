/// "Nhận sản lượng SAP" (issue #715, ADR-0077): the operator's pool of rows a
/// Team Leader declared in SAP, with Nhận / Nhận cả lô per row or batch; for a
/// Team Leader (`PRD_OUTPUT_CLAIM_MANAGE`) also Gỡ, Chuyển cho… and the
/// "Hết hạn chưa nhận" tab with Gán cho…. Driven by [SapClaimsBloc]; the Screen
/// holds no claim state of its own.
library;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../l10n/app_localizations.dart';
import '../l10n/notices.dart';
import '../people/people.dart' show EmployeeLinkPicker, EmployeeRef;
import '../status_tone.dart';
import '../theme.dart';
import '../widgets/app_banner.dart';
import '../widgets/app_date_field.dart';
import '../widgets/app_page_frame.dart';
import '../widgets/app_page_header.dart';
import '../widgets/empty_state.dart';
import '../widgets/status_chip.dart';
import 'sap_claims_bloc.dart';
import 'sap_output.dart';

/// The server's refusal `code`, in words.
String sapErrorText(AppLocalizations l10n, String? code, String? message) =>
    switch (code) {
      'EMPLOYEE_REQUIRED' => l10n.sapErrEMPLOYEE_REQUIRED,
      'NOT_IN_POOL' => l10n.sapErrNOT_IN_POOL,
      'ALREADY_CLAIMED' => l10n.sapErrALREADY_CLAIMED,
      'CLAIM_WINDOW_CLOSED' => l10n.sapErrCLAIM_WINDOW_CLOSED,
      'SHIFT_NOT_FILED' => l10n.sapErrSHIFT_NOT_FILED,
      'OUTSIDE_GRANTED_ORG_UNITS' => l10n.sapErrOUTSIDE_GRANTED_ORG_UNITS,
      'CLAIM_NOT_FOUND' => l10n.sapErrCLAIM_NOT_FOUND,
      'CLAIM_NOT_LIVE' => l10n.sapErrCLAIM_NOT_LIVE,
      'EMPLOYEE_INVALID' => l10n.sapErrEMPLOYEE_INVALID,
      'sap_unavailable' => l10n.sapUnavailable,
      BlocNotice.sessionEnded => l10n.noticeSessionEnded,
      _ => l10n.sapErrGeneric,
    };

/// A declared time as plant time (Asia/Ho_Chi_Minh is UTC+7 all year).
String sapPlantTime(String? iso) {
  final parsed = iso == null ? null : DateTime.tryParse(iso);
  if (parsed == null) return '—';
  final t = parsed.toUtc().add(const Duration(hours: 7));
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(t.day)}/${two(t.month)} ${two(t.hour)}:${two(t.minute)}';
}

/// Asks who, using the Section's Employee picker; null when dismissed.
Future<EmployeeRef?> pickSapEmployee(BuildContext context) {
  final l10n = AppLocalizations.of(context);
  EmployeeRef? chosen;
  return showDialog<EmployeeRef>(
    context: context,
    builder: (dialogContext) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(l10n.sapPickEmployee),
        content: SizedBox(
          width: 420,
          child: EmployeeLinkPicker(
            initial: null,
            onChanged: (ref) => setState(() => chosen = ref),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(l10n.sapCancel),
          ),
          FilledButton(
            key: SapClaimsScreen.pickConfirmKey,
            onPressed: chosen == null
                ? null
                : () => Navigator.of(dialogContext).pop(chosen),
            child: Text(l10n.sapConfirm),
          ),
        ],
      ),
    ),
  );
}

class SapClaimsScreen extends StatelessWidget {
  const SapClaimsScreen({super.key, required this.mayManage});

  /// Whether the Team Leader's tools are offered (`PRD_OUTPUT_CLAIM_MANAGE`).
  final bool mayManage;

  static const ValueKey<String> voidBannerKey = ValueKey<String>(
    'sap-void-banner',
  );
  static const ValueKey<String> unavailableKey = ValueKey<String>(
    'sap-unavailable',
  );
  static const ValueKey<String> errorKey = ValueKey<String>('sap-error');
  static const ValueKey<String> batchResultKey = ValueKey<String>(
    'sap-batch-result',
  );
  static const ValueKey<String> tabPoolKey = ValueKey<String>('sap-tab-pool');
  static const ValueKey<String> tabExpiredKey = ValueKey<String>(
    'sap-tab-expired',
  );
  static const ValueKey<String> pickConfirmKey = ValueKey<String>(
    'sap-pick-confirm',
  );
  static const ValueKey<String> batchConfirmKey = ValueKey<String>(
    'sap-batch-confirm',
  );
  static ValueKey<String> claimKey(String rowKey) =>
      ValueKey<String>('sap-claim-$rowKey');
  static ValueKey<String> batchKey(String batch) =>
      ValueKey<String>('sap-claim-batch-$batch');
  static ValueKey<String> removeKey(String rowKey) =>
      ValueKey<String>('sap-remove-$rowKey');
  static ValueKey<String> reassignKey(String rowKey) =>
      ValueKey<String>('sap-reassign-$rowKey');
  static ValueKey<String> assignKey(String rowKey) =>
      ValueKey<String>('sap-assign-$rowKey');
  static ValueKey<String> statusKey(String rowKey) =>
      ValueKey<String>('sap-status-$rowKey');

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      body: AppPageFrame(
        child: BlocConsumer<SapClaimsBloc, SapClaimsState>(
          listenWhen: (a, b) =>
              b.batchResult != null && a.batchResult != b.batchResult,
          listener: (context, state) {},
          builder: (context, state) => ListView(
            padding: const EdgeInsets.all(Spacing.lg),
            children: [
              AppPageHeader(
                title: l10n.navSapClaims,
                description: l10n.sapClaimsDescription,
              ),
              const SizedBox(height: Spacing.md),
              if (state.status == SapClaimsStatus.unavailable)
                AppBanner(
                  key: unavailableKey,
                  tone: StatusTone.warning,
                  message: l10n.sapUnavailable,
                )
              else ...[
                if (state.voidClaims.isNotEmpty) ...[
                  AppBanner(
                    key: voidBannerKey,
                    tone: StatusTone.warning,
                    title: l10n.sapVoidBanner,
                    message: [
                      for (final c in state.voidClaims)
                        l10n.sapVoidItem(
                          c.workCentre,
                          c.productCode,
                          c.batch,
                          '${c.quantity}',
                        ),
                    ].join('\n'),
                  ),
                  const SizedBox(height: Spacing.md),
                ],
                if (state.errorCode != null) ...[
                  AppBanner(
                    key: errorKey,
                    tone: StatusTone.danger,
                    message: sapErrorText(
                      l10n,
                      state.errorCode,
                      state.errorMessage,
                    ),
                    onDismiss: () => context.read<SapClaimsBloc>().add(
                      const SapNoticeDismissed(),
                    ),
                  ),
                  const SizedBox(height: Spacing.md),
                ],
                if (state.batchResult != null) ...[
                  AppBanner(
                    key: batchResultKey,
                    tone: StatusTone.success,
                    message: l10n.sapBatchResult(
                      '${state.batchResult!.claimed.length}',
                      '${state.batchResult!.skipped.length}',
                    ),
                    onDismiss: () => context.read<SapClaimsBloc>().add(
                      const SapNoticeDismissed(),
                    ),
                  ),
                  const SizedBox(height: Spacing.md),
                ],
                if (mayManage) _Tabs(state: state),
                if (!state.expiredTab) _Filters(state: state),
                const SizedBox(height: Spacing.md),
                if (state.status == SapClaimsStatus.loading)
                  const Center(child: CircularProgressIndicator())
                else if (state.status == SapClaimsStatus.failure &&
                    state.errorCode == null)
                  Text(l10n.sapErrGeneric)
                else
                  _Rows(state: state, mayManage: mayManage),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Tabs extends StatelessWidget {
  const _Tabs({required this.state});

  final SapClaimsState state;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final bloc = context.read<SapClaimsBloc>();
    return Wrap(
      spacing: Spacing.sm,
      children: [
        ChoiceChip(
          key: SapClaimsScreen.tabPoolKey,
          label: Text(l10n.sapTabPool),
          selected: !state.expiredTab,
          onSelected: (_) => bloc.add(const SapExpiredTabChanged(false)),
        ),
        ChoiceChip(
          key: SapClaimsScreen.tabExpiredKey,
          label: Text(l10n.sapTabExpired),
          selected: state.expiredTab,
          onSelected: (_) => bloc.add(const SapExpiredTabChanged(true)),
        ),
      ],
    );
  }
}

class _Filters extends StatelessWidget {
  const _Filters({required this.state});

  final SapClaimsState state;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final bloc = context.read<SapClaimsBloc>();
    Widget dropdown(
      String label,
      String? value,
      List<String> options,
      String Function(String) text,
      ValueChanged<String?> onChanged,
      Key key,
    ) {
      return SizedBox(
        width: 200,
        child: DropdownButtonFormField<String?>(
          key: key,
          initialValue: options.contains(value) ? value : null,
          decoration: InputDecoration(labelText: label),
          items: [
            DropdownMenuItem<String?>(value: null, child: Text(l10n.sapAll)),
            for (final o in options)
              DropdownMenuItem<String?>(value: o, child: Text(text(o))),
          ],
          onChanged: onChanged,
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.only(top: Spacing.md),
      child: Wrap(
        spacing: Spacing.md,
        runSpacing: Spacing.md,
        crossAxisAlignment: WrapCrossAlignment.end,
        children: [
          SizedBox(
            width: 200,
            child: AppDateField(
              name: 'sap-date',
              label: l10n.sapDate,
              value: state.shownDate,
              onChanged: (d) => bloc.add(SapDateChanged(d)),
            ),
          ),
          dropdown(
            l10n.sapShift,
            state.shiftInstanceId,
            state.shiftOptions,
            (o) => state.shiftNames[o] ?? l10n.sapShiftOption(o),
            (v) => bloc.add(SapShiftChanged(v)),
            const ValueKey<String>('sap-shift'),
          ),
          dropdown(
            l10n.sapMachine,
            state.workCentre,
            state.machineOptions,
            (o) => o,
            (v) => bloc.add(SapMachineChanged(v)),
            const ValueKey<String>('sap-machine'),
          ),
        ],
      ),
    );
  }
}

class _Rows extends StatelessWidget {
  const _Rows({required this.state, required this.mayManage});

  final SapClaimsState state;
  final bool mayManage;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final rows = state.expiredTab ? state.expiredRows : state.rows;
    if (rows.isEmpty) {
      return PlatformEmptyState.noneExist(
        title: l10n.sapEmpty,
        message: l10n.sapClaimsDescription,
      );
    }
    final byBatch = <String, List<SapPoolRow>>{};
    for (final r in rows) {
      byBatch.putIfAbsent(r.batch, () => []).add(r);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final entry in byBatch.entries) ...[
          Row(
            children: [
              Expanded(
                child: Text(
                  '${l10n.sapColBatch} ${entry.key}',
                  style: Theme.of(context).textTheme.titleSmall,
                ),
              ),
              if (!state.expiredTab)
                OutlinedButton(
                  key: SapClaimsScreen.batchKey(entry.key),
                  onPressed:
                      state.busy ||
                          !entry.value.any((r) => !r.isClaimed && r.windowOpen)
                      ? null
                      : () => _confirmBatch(context, entry.key),
                  child: Text(l10n.sapClaimBatch),
                ),
            ],
          ),
          for (final row in entry.value)
            _RowTile(
              row: row,
              expired: state.expiredTab,
              busy: state.busy,
              mayManage: mayManage,
            ),
          const SizedBox(height: Spacing.md),
        ],
      ],
    );
  }

  Future<void> _confirmBatch(BuildContext context, String batch) async {
    final l10n = AppLocalizations.of(context);
    final bloc = context.read<SapClaimsBloc>();
    final yes = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.sapBatchConfirmTitle(batch)),
        content: Text(l10n.sapBatchConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(l10n.sapCancel),
          ),
          FilledButton(
            key: SapClaimsScreen.batchConfirmKey,
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(l10n.sapConfirm),
          ),
        ],
      ),
    );
    if (yes == true) bloc.add(SapBatchClaimRequested(batch));
  }
}

class _RowTile extends StatelessWidget {
  const _RowTile({
    required this.row,
    required this.expired,
    required this.busy,
    required this.mayManage,
  });

  final SapPoolRow row;
  final bool expired;
  final bool busy;
  final bool mayManage;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final bloc = context.read<SapClaimsBloc>();
    final claim = row.claim;
    final (label, tone) = claim != null
        ? (l10n.sapStatusClaimedBy(claim.employeeName), StatusTone.info)
        : (!row.windowOpen
              ? (l10n.sapStatusExpired, StatusTone.neutral)
              : (l10n.sapStatusFree, StatusTone.success));
    return Card(
      margin: const EdgeInsets.only(bottom: Spacing.xs),
      child: Padding(
        padding: const EdgeInsets.all(Spacing.sm),
        child: Wrap(
          spacing: Spacing.md,
          runSpacing: Spacing.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('${l10n.sapColMachine}: ${row.workCentre}'),
            if (row.shiftInstanceId != null)
              Text(
                '${l10n.sapShift}: ${row.shiftName ?? l10n.sapShiftOption(row.shiftInstanceId!)}',
              ),
            Text('${l10n.sapColDeclared}: ${sapPlantTime(row.declaredAt)}'),
            Text('${l10n.sapColCode}: ${row.productCode}'),
            Text('${l10n.sapColBatch}: ${row.batch}'),
            Text('${l10n.sapColQty}: ${row.quantity}'),
            StatusChip(
              key: SapClaimsScreen.statusKey(row.key),
              label: label,
              tone: tone,
            ),
            if (expired && mayManage)
              OutlinedButton(
                key: SapClaimsScreen.assignKey(row.key),
                onPressed: busy
                    ? null
                    : () async {
                        final who = await pickSapEmployee(context);
                        if (who != null) {
                          bloc.add(
                            SapRowAssigned(
                              confirmation: row.confirmation,
                              counter: row.counter,
                              employeeId: who.id,
                            ),
                          );
                        }
                      },
                child: Text(l10n.sapAssign),
              ),
            if (!expired)
              FilledButton(
                key: SapClaimsScreen.claimKey(row.key),
                onPressed: busy || row.isClaimed || !row.windowOpen
                    ? null
                    : () => bloc.add(
                        SapClaimRequested(
                          confirmation: row.confirmation,
                          counter: row.counter,
                        ),
                      ),
                child: Text(l10n.sapClaim),
              ),
            if (!expired && mayManage && claim != null) ...[
              TextButton(
                key: SapClaimsScreen.removeKey(row.key),
                onPressed: busy
                    ? null
                    : () => bloc.add(SapClaimRemoved(claim.id)),
                child: Text(l10n.sapRemove),
              ),
              TextButton(
                key: SapClaimsScreen.reassignKey(row.key),
                onPressed: busy
                    ? null
                    : () async {
                        final who = await pickSapEmployee(context);
                        if (who != null) {
                          bloc.add(
                            SapClaimReassigned(
                              claimId: claim.id,
                              employeeId: who.id,
                            ),
                          );
                        }
                      },
                child: Text(l10n.sapReassign),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
