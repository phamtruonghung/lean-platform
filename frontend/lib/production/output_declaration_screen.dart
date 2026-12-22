/// Output, at `/production/outputs`: what the signed-in person produced today,
/// and what their Section produced per person.
///
/// **What the person does here.** One session of scans: the carton's tem opens a
/// carton, and each bag's tem fills one bag of it, one after another, without the
/// camera closing, until the carton is full or the person presses `Hủy quét`
/// (#648). Every scan is one tem — the camera reads *both* of the tem's DataMatrix
/// symbols before it hands anything to the session (`widgets/app_camera_scan.dart`),
/// because the fields payload says how much the tem holds while only the identity
/// payload says which tem it is, and the serial is what stops the same physical
/// bag being counted twice.
///
/// **One primary action, one lesser.** `Bắt đầu quét thùng` starts on a carton's
/// tem; `Quét tiếp bao` goes straight to bags of the oldest open carton. They are
/// not two equal buttons side by side: at a tablet's width the picker used to sit
/// across them and read as a control inside itself, and the session is now a
/// full-screen surface of its own.
///
/// **Nothing to know first.** The Screen opens on today, the person's own
/// Section and the shift running now — all three worked out by the server
/// (`GET /outputs/mine`). A shift picker appears only when no shift is running.
/// An Account with no Employee link is asked who it is, once, because the output
/// is credited to a person (ADR-0071).
///
/// **Nothing here counts.** `expectedBags`, `scannedBags`, a carton's `status`,
/// the day's totals and every timestamp are the server's, rendered as sent. What
/// the Screen does with them is show progress and let the scan session send
/// what the camera read.
///
/// **A refused scan keeps the day on screen.** A duplicate tem, a bag of another
/// batch, a carton already full, a colleague's carton: each is refused with a
/// sentence shown inside the session, which stays open — the box the person is
/// holding is still the one they are working on.
///
/// The second tab is the supervisor's: the Section's day per person, and the
/// same table as a CSV for payroll.
library;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../l10n/app_localizations.dart';
import '../people/people.dart' show Employee;
import '../platform/label_scan.dart' show LabelPair;
import '../status_tone.dart';
import '../theme.dart';
import '../widgets/app_banner.dart';
import '../widgets/app_camera_scan.dart';
import '../widgets/app_date_field.dart';
import '../widgets/app_dialog.dart';
import '../widgets/app_detail_section.dart';
import '../widgets/app_filter_row.dart';
import '../widgets/app_page_frame.dart';
import '../widgets/app_page_header.dart';
import '../widgets/app_search_field.dart';
import '../widgets/app_stat_tile.dart';
import '../widgets/app_table.dart';
import '../widgets/empty_state.dart';
import '../widgets/failure_state.dart';
import '../widgets/skeleton_list.dart';
import '../widgets/status_chip.dart';
import 'handover_format.dart';
import 'output_declaration.dart';
import 'output_declaration_bloc.dart';
import 'output_reader_cubit.dart';
import 'sap_mine_cubit.dart';

class OutputDeclarationScreen extends StatefulWidget {
  const OutputDeclarationScreen({super.key});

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
  static const ValueKey<String> totalPiecesKey = ValueKey<String>('output-declaration-total-pieces');
  static const ValueKey<String> totalBagsKey = ValueKey<String>('output-declaration-total-bags');
  static const ValueKey<String> totalCartonsKey = ValueKey<String>('output-declaration-total-cartons');
  static const ValueKey<String> tabMineKey = ValueKey<String>('output-declaration-tab-mine');
  static const ValueKey<String> tabByPersonKey = ValueKey<String>('output-declaration-tab-by-person');
  static const ValueKey<String> shiftPickerKey = ValueKey<String>('output-declaration-shift-picker');
  static const ValueKey<String> bagTypeKey = ValueKey<String>('output-declaration-bag-type');

  /// The reader selector above the scan doors: camera or hardware scanner.
  static const ValueKey<String> readerSelectorKey = ValueKey<String>('output-reader-selector');
  static const ValueKey<String> changePersonKey = ValueKey<String>('output-declaration-change-person');
  static const ValueKey<String> viewSomeoneElseKey = ValueKey<String>('output-declaration-view-someone-else');
  static const ValueKey<String> showingDayOfKey = ValueKey<String>('output-declaration-showing-day-of');
  static const ValueKey<String> backToMyDayKey = ValueKey<String>('output-declaration-back-to-my-day');
  static const ValueKey<String> scopeKey = ValueKey<String>('output-declaration-scope');
  static const ValueKey<String> creditedToKey = ValueKey<String>('output-declaration-credited-to');
  static const ValueKey<String> byPersonKey = ValueKey<String>('output-declaration-by-person');
  static const ValueKey<String> byPersonEmptyKey = ValueKey<String>('output-declaration-by-person-empty');
  static const ValueKey<String> byPersonFailedKey = ValueKey<String>('output-declaration-by-person-failed');
  static const ValueKey<String> unattributedKey = ValueKey<String>('output-declaration-unattributed');
  static const ValueKey<String> exportCsvKey = ValueKey<String>('output-declaration-export-csv');
  static const ValueKey<String> exportedKey = ValueKey<String>('output-declaration-exported');

  static ValueKey<String> cartonKey(String id) => ValueKey<String>('output-declaration-carton-$id');
  static ValueKey<String> cartonProgressKey(String id) =>
      ValueKey<String>('output-declaration-carton-$id-progress');
  static ValueKey<String> cartonStatusKey(String id) => ValueKey<String>('output-declaration-carton-$id-status');
  static ValueKey<String> cartonBigBoxKey(String id) =>
      ValueKey<String>('output-declaration-carton-$id-big-box');
  static ValueKey<String> cartonCancelKey(String id) =>
      ValueKey<String>('output-declaration-carton-$id-cancel');
  static ValueKey<String> cartonCancelledKey(String id) =>
      ValueKey<String>('output-declaration-carton-$id-cancelled');
  static ValueKey<String> cartonCancelReasonKey(String id) =>
      ValueKey<String>('output-declaration-carton-$id-cancel-locked');
  static const ValueKey<String> cancelReasonKey = ValueKey<String>('output-declaration-cancel-reason');
  static final ValueKey<String> cancelConfirmKey = AppDialog.actionKey('cancel-carton');
  static final ValueKey<String> cancelKeepKey = AppDialog.actionKey('keep-carton');
  static ValueKey<String> bagKey(String id) => ValueKey<String>('output-declaration-bag-$id');
  static ValueKey<String> personRowKey(String employeeId) =>
      ValueKey<String>('output-declaration-person-$employeeId');

  @override
  State<OutputDeclarationScreen> createState() => _OutputDeclarationScreenState();
}

class _OutputDeclarationScreenState extends State<OutputDeclarationScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs = TabController(length: 2, vsync: this)..addListener(_onTab);

  void _onTab() {
    if (_tabs.indexIsChanging) return;
    setState(() {});
    if (_tabs.index == 1) {
      final state = context.read<OutputDeclarationBloc>().state;
      if (state is OutputDeclarationLoaded && state.summary == null && !state.summaryLoading) {
        context.read<OutputDeclarationBloc>().add(const OutputSummaryRequested());
      }
    }
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return BlocBuilder<OutputDeclarationBloc, OutputDeclarationState>(
      builder: (context, state) => switch (state) {
        OutputDeclarationLoading() => const Center(child: SkeletonList()),
        OutputDeclarationUnavailable(message: final message) => PlatformFailureState(
            key: OutputDeclarationScreen.failedKey,
            title: AppLocalizations.of(context).outputDeclarationUnavailable,
            message: message,
            retryKey: OutputDeclarationScreen.retryKey,
            onRetry: () => context.read<OutputDeclarationBloc>().add(const OutputDeclarationReloaded()),
          ),
        OutputDeclarationLoaded loaded => _loaded(context, loaded),
      },
    );
  }

  Widget _loaded(BuildContext context, OutputDeclarationLoaded state) {
    final l10n = AppLocalizations.of(context);
    final mine = state.mine;
    final description = [
      if (state.summaryDate != null) state.summaryDate!,
      if (mine?.section != null) mine!.section!.name,
    ].join(' · ');
    return KeyedSubtree(
      key: OutputDeclarationScreen.loadedKey,
      child: Center(
        child: AppPageFrame(
          maxWidth: OutputDeclarationScreen.maxWidth,
          child: ListView(
            padding: const EdgeInsets.all(Spacing.lg),
            children: [
              AppPageHeader(title: l10n.outputDeclarationTitle, description: description.isEmpty ? null : description),
              const SizedBox(height: Spacing.md),
              _Who(state: state),
              const SizedBox(height: Spacing.md),
              // One banner for both tabs: the picker above them is how a refusal
              // is caused, so it must be read wherever the picker was used.
              if (state.refusal != null) ...[
                AppBanner(
                  key: OutputDeclarationScreen.refusalKey,
                  tone: StatusTone.danger,
                  message: _refusalText(l10n, state),
                ),
                const SizedBox(height: Spacing.md),
              ],
              AppDateField(
                name: 'output-day',
                label: l10n.outputDay,
                value: state.summaryDate,
                onChanged: (date) => context.read<OutputDeclarationBloc>().add(OutputDateChanged(date)),
              ),
              const SizedBox(height: Spacing.md),
              TabBar(
                controller: _tabs,
                tabs: [
                  Tab(key: OutputDeclarationScreen.tabMineKey, text: l10n.outputTabMine),
                  Tab(key: OutputDeclarationScreen.tabByPersonKey, text: l10n.outputTabByPerson),
                ],
              ),
              const SizedBox(height: Spacing.lg),
              if (_tabs.index == 0) ..._mineTab(context, state) else ..._byPersonTab(context, state),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _mineTab(BuildContext context, OutputDeclarationLoaded state) {
    final l10n = AppLocalizations.of(context);
    final mine = state.mine;
    if (mine == null) return const [];
    final totals = mine.totals;
    return [
      _ShiftLine(state: state),
      // Claimed SAP output: its own line, never added to the scanned totals below (issue #715).
      if (state.summaryDate != null) SapMineLine(date: state.summaryDate!),
      const SizedBox(height: Spacing.md),
      // Looking at a colleague's day, a scan would be credited to the signed-in
      // person, not to the one on screen, so the doors are not offered.
      if (!(state.accountLinked && state.employee != null)) _ScanButtons(state: state),
      if (state.completedCartonId != null) ...[
        const SizedBox(height: Spacing.md),
        AppBanner(
          key: OutputDeclarationScreen.completedKey,
          tone: StatusTone.success,
          message: state.completedCartonLabel == null
              ? l10n.outputDeclarationCartonComplete
              : l10n.outputDeclarationCartonCompleteNamed(state.completedCartonLabel!),
        ),
      ],
      const SizedBox(height: Spacing.lg),
      Text(l10n.outputMyTotals, style: Theme.of(context).textTheme.titleSmall),
      const SizedBox(height: Spacing.sm),
      Wrap(
        key: OutputDeclarationScreen.summaryKey,
        spacing: Spacing.sm,
        runSpacing: Spacing.sm,
        children: [
          AppStatTile(
            key: OutputDeclarationScreen.totalPiecesKey,
            label: l10n.outputDeclarationPieces,
            figure: _quantity(totals.pcs),
          ),
          AppStatTile(
            key: OutputDeclarationScreen.totalBagsKey,
            label: l10n.outputDeclarationBags,
            figure: '${totals.bags}',
          ),
          AppStatTile(
            key: OutputDeclarationScreen.totalCartonsKey,
            label: l10n.outputDeclarationCartons,
            figure: '${totals.cartons}',
          ),
        ],
      ),
      const SizedBox(height: Spacing.lg),
      AppDetailSection(
        title: l10n.outputMyCartons,
        children: [
          if (mine.cartons.isEmpty)
            PlatformEmptyState.noneExist(
              key: OutputDeclarationScreen.emptyKey,
              title: l10n.outputDeclarationNothingDeclared,
              message: l10n.outputDeclarationNothingDeclaredBody,
            )
          else
            for (final carton in mine.cartons) _CartonCard(carton: carton, busy: state.isMutating, canCancel: mine.canCancelCartons),
        ],
      ),
    ];
  }

  List<Widget> _byPersonTab(BuildContext context, OutputDeclarationLoaded state) {
    final l10n = AppLocalizations.of(context);
    final shifts = state.mine?.shifts ?? const <OutputShift>[];
    final summary = state.summary;
    if (state.orgUnitId == null || state.summaryDate == null) {
      return [
        PlatformEmptyState.noneExist(
          key: OutputDeclarationScreen.byPersonEmptyKey,
          title: l10n.outputTabByPerson,
          message: l10n.outputSummaryNoSection,
        ),
      ];
    }
    return [
      AppFilterRow(
        children: [
          if (shifts.isNotEmpty)
            SizedBox(
              width: 280,
              child: DropdownButtonFormField<String?>(
                key: ValueKey<String>('output-summary-shift-${state.summaryShiftInstanceId ?? ''}'),
                initialValue: state.summaryShiftInstanceId,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: l10n.outputShift,
                  border: const OutlineInputBorder(),
                  isDense: true,
                ),
                items: [
                  DropdownMenuItem<String?>(value: null, child: Text(l10n.outputAllShifts)),
                  for (final shift in shifts)
                    DropdownMenuItem<String?>(
                      value: shift.shiftInstanceId,
                      child: Text(_shiftLabel(l10n, shift), overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (id) => context
                    .read<OutputDeclarationBloc>()
                    .add(OutputSummaryRequested(shiftInstanceId: id)),
              ),
            ),
          OutlinedButton.icon(
            key: OutputDeclarationScreen.exportCsvKey,
            onPressed: state.csvBusy || summary == null
                ? null
                : () => context.read<OutputDeclarationBloc>().add(const OutputCsvRequested()),
            icon: const Icon(Icons.download_outlined),
            label: Text(l10n.outputExportCsv),
          ),
        ],
      ),
      if (state.csvFilename != null) ...[
        const SizedBox(height: Spacing.md),
        AppBanner(
          key: OutputDeclarationScreen.exportedKey,
          tone: StatusTone.success,
          message: l10n.outputExported(state.csvFilename!),
        ),
      ],
      if (state.csvError != null) ...[
        const SizedBox(height: Spacing.md),
        AppBanner(tone: StatusTone.danger, message: state.csvError!),
      ],
      const SizedBox(height: Spacing.lg),
      if (state.summaryError != null)
        PlatformFailureState(
          key: OutputDeclarationScreen.byPersonFailedKey,
          title: l10n.outputSummaryUnavailable,
          message: state.summaryError!,
          onRetry: () => context
              .read<OutputDeclarationBloc>()
              .add(const OutputSummaryRequested(keepShift: true)),
        )
      else if (summary == null)
        const Center(child: SkeletonList())
      else ...[
        if (summary.scope.restricted) ...[
          Text(
            l10n.outputSummaryRestrictedTo(summary.scope.orgUnits.map((unit) => unit.name).join(', ')),
            key: OutputDeclarationScreen.scopeKey,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: Spacing.md),
        ],
        if (summary.rows.isEmpty)
          PlatformEmptyState.noneExist(
            key: OutputDeclarationScreen.byPersonEmptyKey,
            title: l10n.outputTabByPerson,
            message: l10n.outputSummaryEmpty,
          )
        else
          _SummaryTable(summary: summary),
        if (summary.unattributed case final unattributed?
            when unattributed.cartons > 0 || unattributed.bags > 0 || unattributed.pcs > 0) ...[
          const SizedBox(height: Spacing.lg),
          AppBanner(
            key: OutputDeclarationScreen.unattributedKey,
            tone: StatusTone.warning,
            title: l10n.outputUnattributedTitle,
            message: l10n.outputUnattributedBody(
              unattributed.cartons,
              unattributed.bags,
              _quantity(unattributed.pcs),
            ),
          ),
        ],
      ],
    ];
  }
}

/// A refusal in the reader's language when the Screen knows the code, and in the
/// server's own words when it does not.
String _refusalText(AppLocalizations l10n, OutputDeclarationLoaded state) =>
    _refusalSentence(l10n, state.refusalCode, state.refusal!);

/// [quantity] is what the refused tem printed, for the sentences that name it.
String _refusalSentence(AppLocalizations l10n, String? code, String message, {num? quantity}) => switch (code) {
      'NOT_A_CARTON' when quantity != null => l10n.outputErrorNotACarton(_quantity(quantity)),
      'BIG_BOX_BAG_MISMATCH' => l10n.outputErrorBigBoxBagMismatch,
      'EMPLOYEE_REQUIRED' => l10n.outputErrorEmployeeRequired,
      'EMPLOYEE_INVALID' => l10n.outputErrorEmployeeInvalid,
      'NO_OPEN_CARTON_FOR_EMPLOYEE' => l10n.outputErrorNoOpenCartonForEmployee,
      'CARTON_OF_ANOTHER_EMPLOYEE' => l10n.outputErrorCartonOfAnotherEmployee,
      'OUTSIDE_GRANTED_ORG_UNITS' => l10n.outputErrorOutsideReach,
      _ => message,
    };

String _shiftLabel(AppLocalizations l10n, OutputShift shift) => l10n.outputShiftLine(
      shift.shiftName ?? shift.productionDate,
      '${formatClock(shift.startsAt)}–${formatClock(shift.endsAt)}',
    );

/// A quantity as a whole number when it is one (`1800`, not `1800.0`), and as
/// the label wrote it otherwise.
String _quantity(num? value) {
  if (value == null) return '—';
  return value == value.roundToDouble() ? value.toStringAsFixed(0) : '$value';
}

/// Whose output this is. An Account with no Employee link picks who it is. A
/// linked Account sees nothing by default (its own day), and may reveal the same
/// picker to read a colleague's day: the server decides whether that person is
/// within reach, and says so when they are not.
class _Who extends StatefulWidget {
  const _Who({required this.state});

  final OutputDeclarationLoaded state;

  @override
  State<_Who> createState() => _WhoState();
}

class _WhoState extends State<_Who> {
  /// A linked Account asked to look at somebody else's day.
  bool _picking = false;

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final l10n = AppLocalizations.of(context);
    final bloc = context.read<OutputDeclarationBloc>();
    final employee = state.employee;
    if (state.accountLinked) {
      if (employee != null) {
        return Row(
          children: [
            Expanded(
              child: Text(
                l10n.outputShowingDayOf(employee.displayName),
                key: OutputDeclarationScreen.showingDayOfKey,
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            TextButton(
              key: OutputDeclarationScreen.backToMyDayKey,
              onPressed: () {
                // Closing the picker too: it re-opens unasked otherwise.
                setState(() => _picking = false);
                bloc.add(const OutputEmployeeCleared());
              },
              child: Text(l10n.outputBackToMyDay),
            ),
          ],
        );
      }
      if (!_picking) {
        return Align(
          alignment: AlignmentDirectional.centerStart,
          child: OutlinedButton(
            key: OutputDeclarationScreen.viewSomeoneElseKey,
            onPressed: () => setState(() => _picking = true),
            child: Text(l10n.outputViewSomeoneElse),
          ),
        );
      }
      return _EmployeePicker(label: l10n.outputViewSomeoneElse);
    }
    if (employee != null) {
      return Row(
        children: [
          Expanded(
            child: Text(
              l10n.outputCreditedTo(employee.displayName),
              key: OutputDeclarationScreen.creditedToKey,
              style: Theme.of(context).textTheme.titleSmall,
            ),
          ),
          TextButton(
            key: OutputDeclarationScreen.changePersonKey,
            onPressed: () => bloc.add(const OutputEmployeeCleared()),
            child: Text(l10n.outputChangePerson),
          ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.outputPickEmployeeBody),
        const SizedBox(height: Spacing.sm),
        _EmployeePicker(label: l10n.outputPickEmployeeTitle),
      ],
    );
  }
}

/// The search over Employees, shared by both ways of naming a person.
class _EmployeePicker extends StatelessWidget {
  const _EmployeePicker({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final bloc = context.read<OutputDeclarationBloc>();
    return AppSearchField<Employee>(
      name: 'output-employee',
      label: label,
      value: null,
      onChanged: (_) {},
      onSelected: (picked) => bloc.add(
        OutputEmployeePicked(OutputEmployee(id: picked.id, displayName: picked.displayName)),
      ),
      fetchSuggestions: bloc.searchEmployees,
      suggestionBuilder: (context, employee) => Padding(
        padding: const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
        child: Text('${employee.displayName} · ${employee.employeeNo}', overflow: TextOverflow.ellipsis),
      ),
      idOf: (employee) => employee.id,
      displayStringFor: (employee) => employee.displayName,
    );
  }
}

/// The shift a scan is written to — or, when none is running, the picker.
class _ShiftLine extends StatelessWidget {
  const _ShiftLine({required this.state});

  final OutputDeclarationLoaded state;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final mine = state.mine!;
    final running = mine.shift;
    if (state.pinnedShiftInstanceId != null || running != null) {
      final id = state.pinnedShiftInstanceId ?? running!.shiftInstanceId;
      OutputShift? shift = running?.shiftInstanceId == id ? running : null;
      for (final candidate in mine.shifts) {
        if (candidate.shiftInstanceId == id) shift = candidate;
      }
      if (shift == null) return const SizedBox.shrink();
      return Text(
        '${l10n.outputShift}: ${_shiftLabel(l10n, shift)}',
        style: Theme.of(context).textTheme.bodyMedium,
      );
    }
    if (mine.shifts.isEmpty) return Text(l10n.outputNoShifts);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(l10n.outputNoShiftRunning),
        const SizedBox(height: Spacing.sm),
        DropdownButtonFormField<String>(
          key: OutputDeclarationScreen.shiftPickerKey,
          initialValue: state.chosenShiftInstanceId,
          isExpanded: true,
          decoration: InputDecoration(labelText: l10n.outputShift, border: const OutlineInputBorder()),
          items: [
            for (final shift in mine.shifts)
              DropdownMenuItem<String>(
                value: shift.shiftInstanceId,
                child: Text(_shiftLabel(l10n, shift), overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (id) {
            if (id != null) context.read<OutputDeclarationBloc>().add(OutputShiftChosen(id));
          },
        ),
      ],
    );
  }
}

/// The scan session's two doors: one big primary action, and a lesser one.
///
/// `Bắt đầu quét thùng` is the common case — a new carton's tem, then its bags.
/// `Quét tiếp bao` is for a carton already open (a session that was cancelled, or
/// a colleague's bags to add): it starts on bags and lets the server pick the
/// oldest open carton of the tem's mã and lô. Full width, one under the other —
/// never two equal buttons in a row for a thumb to choose between.
///
/// At the very top sits the reader (camera or hardware scanner), remembered per
/// browser by [OutputReaderCubit]; both doors open the session on it.
///
/// Below it sits the bag type (issue #663): what the carton opened next is
/// filled with. It is the operator's choice, never read off a tem, and it rides
/// on the next carton the session opens.
class _ScanButtons extends StatefulWidget {
  const _ScanButtons({required this.state});

  final OutputDeclarationLoaded state;

  static const double buttonHeight = 72;

  @override
  State<_ScanButtons> createState() => _ScanButtonsState();
}

class _ScanButtonsState extends State<_ScanButtons> {
  String _bagType = bagTypeStandard;
  final OutputReaderCubit _reader = OutputReaderCubit();

  @override
  void dispose() {
    _reader.close();
    super.dispose();
  }

  OutputDeclarationLoaded get state => widget.state;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    // Nowhere to write until a Section and a shift are known.
    final ready = !state.isMutating && state.orgUnitId != null && state.shiftInstanceId != null;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        BlocBuilder<OutputReaderCubit, TemReader>(
          bloc: _reader,
          builder: (context, reader) => KeyedSubtree(
            // Rebuilt fresh when the remembered choice lands after the first frame.
            key: ValueKey<TemReader>(reader),
            child: DropdownButtonFormField<TemReader>(
              key: OutputDeclarationScreen.readerSelectorKey,
              initialValue: reader,
              isExpanded: true,
              decoration: InputDecoration(
                labelText: l10n.outputReaderLabel,
                border: const OutlineInputBorder(),
                isDense: true,
              ),
              items: [
                DropdownMenuItem<TemReader>(value: TemReader.camera, child: Text(l10n.outputReaderCamera)),
                DropdownMenuItem<TemReader>(value: TemReader.scanner, child: Text(l10n.outputReaderScanner)),
              ],
              onChanged: (choice) {
                if (choice != null) _reader.choose(choice);
              },
            ),
          ),
        ),
        const SizedBox(height: Spacing.sm),
        DropdownButtonFormField<String>(
          key: OutputDeclarationScreen.bagTypeKey,
          initialValue: _bagType,
          isExpanded: true,
          decoration: InputDecoration(labelText: l10n.outputBagTypeLabel, border: const OutlineInputBorder()),
          items: [
            DropdownMenuItem<String>(value: bagTypeStandard, child: Text(l10n.outputBagTypeStandard)),
            DropdownMenuItem<String>(value: bagTypeBigBox, child: Text(l10n.outputBagTypeBigBox)),
          ],
          onChanged: (type) {
            if (type != null) setState(() => _bagType = type);
          },
        ),
        const SizedBox(height: Spacing.sm),
        FilledButton.icon(
          key: OutputDeclarationScreen.scanCartonKey,
          style: ButtonStyle(
            minimumSize: const WidgetStatePropertyAll(Size.fromHeight(_ScanButtons.buttonHeight)),
            textStyle: WidgetStatePropertyAll(theme.textTheme.titleMedium),
          ),
          onPressed: ready ? () => _session(context, startsWithCarton: true) : null,
          icon: const Icon(Icons.inventory_2_outlined, size: 28),
          label: Text(l10n.outputDeclarationStartCarton),
        ),
        const SizedBox(height: Spacing.xs),
        TextButton.icon(
          key: OutputDeclarationScreen.scanBagKey,
          style: const ButtonStyle(minimumSize: WidgetStatePropertyAll(Size.fromHeight(48))),
          onPressed: ready ? () => _session(context, startsWithCarton: false) : null,
          icon: const Icon(Icons.qr_code_scanner),
          label: Text(l10n.outputDeclarationContinueBags),
        ),
      ],
    );
  }

  /// Opens the session. Each whole tem it reads is posted through the Bloc and
  /// the answer — the carton as the server counts it, or the sentence that
  /// refused — goes back into the session; nothing here counts.
  Future<void> _session(BuildContext context, {required bool startsWithCarton}) {
    final bloc = context.read<OutputDeclarationBloc>();
    final l10n = AppLocalizations.of(context);
    return AppCameraScan.readSession(
      context,
      startsWithCarton: startsWithCarton,
      reader: _reader.state,
      submit: (codes, {required carton, cartonId}) async {
        final quantity = _printedQuantity(codes);
        // The carton door's pre-check: a tem of a bag's size or less is a bag,
        // and posting it would only be refused. The server still decides.
        if (carton && quantity != null && quantity <= defaultBagSize) {
          return TemSessionStep.refused(l10n.outputErrorNotACarton(_quantity(quantity)));
        }
        final outcome = await bloc.submitScan(
          codes,
          carton: carton,
          cartonId: cartonId,
          bagType: carton ? _bagType : null,
        );
        final answer = outcome.answer;
        if (answer == null) {
          return TemSessionStep.refused(
            _refusalSentence(l10n, outcome.refusalCode, outcome.refusal!, quantity: quantity),
          );
        }
        final scanned = answer.carton;
        return TemSessionStep.accepted(
          scannedBags: scanned?.scannedBags,
          expectedBags: scanned?.expectedBags,
          complete: answer.cartonComplete,
          cartonLabel: scanned == null ? null : '${scanned.productCode} · ${scanned.batch}',
          cartonId: answer.cartonId,
        );
      },
    );
  }
}

/// What a scan's fields symbol says it holds, read the way the server reads a
/// tem; `null` when the scan has no readable quantity.
num? _printedQuantity(List<String> codes) {
  final quantity = LabelPair.read(codes).fields?.quantity;
  return quantity == null ? null : num.tryParse(quantity.replaceAll(',', '.'));
}

/// The supervisor's table: one row per Employee, as the server summed them.
class _SummaryTable extends StatelessWidget {
  const _SummaryTable({required this.summary});

  final OutputByPerson summary;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final columns = [
      AppTableColumn(l10n.outputSummaryEmployee, flex: 3),
      AppTableColumn(l10n.outputDeclarationCartons, width: 96, align: AppColumnAlign.end),
      AppTableColumn(l10n.outputDeclarationBags, width: 96, align: AppColumnAlign.end),
      AppTableColumn(l10n.outputDeclarationPieces, width: 120, align: AppColumnAlign.end),
    ];
    return Column(
      key: OutputDeclarationScreen.byPersonKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppTableHeader(columns: columns),
        for (final row in summary.rows)
          AppTableRow(
            key: OutputDeclarationScreen.personRowKey(row.employeeId),
            columns: columns,
            cells: [
              Text(row.employeeName, overflow: TextOverflow.ellipsis),
              Text('${row.totals.cartons}', style: AppTableRow.numberStyle(context)),
              Text('${row.totals.bags}', style: AppTableRow.numberStyle(context)),
              Text(_quantity(row.totals.pcs), style: AppTableRow.numberStyle(context)),
            ],
          ),
      ],
    );
  }
}

/// One carton: what its tem said, how far it is filled, and the bags inside it.
class _CartonCard extends StatelessWidget {
  const _CartonCard({required this.carton, this.busy = false, this.canCancel = false});

  final OutputCarton carton;

  /// A write is in flight: the cancel action waits for it.
  final bool busy;

  /// Whether the Account may cancel a carton here; false disables Cancel and says why.
  final bool canCancel;

  /// Asks for the reason, then hands the cancellation to the Bloc. This is a
  /// confirmation of its own — it never opens the camera or the scan session.
  Future<void> _cancel(BuildContext context) async {
    final bloc = context.read<OutputDeclarationBloc>();
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => const _CancelCartonDialog(),
    );
    if (reason == null) return;
    bloc.add(OutputCartonCancelRequested(
      cartonId: carton.id,
      reason: reason,
      shiftInstanceId: carton.shiftInstanceId,
    ));
  }

  /// Cancel: disabled while a write is in flight, or without an edit Grant here.
  Widget _cancelButton(BuildContext context, AppLocalizations l10n) => TextButton.icon(
        key: OutputDeclarationScreen.cartonCancelKey(carton.id),
        onPressed: (busy || !canCancel) ? null : () => _cancel(context),
        icon: const Icon(Icons.cancel_outlined),
        label: Text(l10n.outputCartonCancel),
      );

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final palette = AppColors.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: palette.textMuted);
    final cancelled = carton.isCancelled;
    return Card(
      key: OutputDeclarationScreen.cartonKey(carton.id),
      margin: const EdgeInsets.only(bottom: Spacing.sm),
      child: Opacity(
        // A cancelled carton is history: kept in view, but quieter than live work.
        opacity: cancelled ? 0.6 : 1,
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
                  label: cancelled
                      ? l10n.outputCartonStatusCancelled
                      : carton.isComplete
                          ? l10n.outputDeclarationCartonStatusComplete
                          : l10n.outputDeclarationCartonStatusOpen,
                  tone: cancelled
                      ? StatusTone.danger
                      : carton.isComplete
                          ? StatusTone.success
                          : StatusTone.info,
                ),
                if (carton.isBigBox)
                  StatusChip(
                    key: OutputDeclarationScreen.cartonBigBoxKey(carton.id),
                    label: l10n.outputCartonBigBox,
                    tone: StatusTone.neutral,
                  ),
                if (!cancelled)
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
                l10n.outputDeclarationOpenedAt(formatClock(carton.openedAt)),
              ].join(' · '),
              style: muted,
            ),
            if (cancelled)
              Padding(
                key: OutputDeclarationScreen.cartonCancelledKey(carton.id),
                padding: const EdgeInsets.only(top: Spacing.xxs),
                child: Text(
                  l10n.outputCartonCancelledBy(
                    carton.cancelledByDisplayName ?? '—',
                    formatClock(carton.cancelledAt),
                    carton.cancelReason ?? '—',
                  ),
                  style: muted,
                ),
              )
            else ...[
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
            ],
            if (!cancelled && carton.bags.isNotEmpty) ...[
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
            if (!cancelled) ...[
              const SizedBox(height: Spacing.xs),
              Align(
                alignment: AlignmentDirectional.centerEnd,
                child: canCancel
                    ? _cancelButton(context, l10n)
                    : Tooltip(
                        message: l10n.outputCartonCancelSupervisorOnly,
                        child: _cancelButton(context, l10n),
                      ),
              ),
              if (!canCancel)
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: Text(
                    l10n.outputCartonCancelSupervisorOnly,
                    key: OutputDeclarationScreen.cartonCancelReasonKey(carton.id),
                    style: muted,
                    textAlign: TextAlign.end,
                  ),
                ),
            ],
          ],
        ),
      ),
        ),
    );
  }
}

/// The confirmation that cancels a carton: one required reason, 3 to 200
/// characters once trimmed, and a way out that changes nothing. It pops with the
/// trimmed reason; the card hands that to the Bloc.
class _CancelCartonDialog extends StatefulWidget {
  const _CancelCartonDialog();

  static const int minReason = 3;
  static const int maxReason = 200;

  @override
  State<_CancelCartonDialog> createState() => _CancelCartonDialogState();
}

class _CancelCartonDialogState extends State<_CancelCartonDialog> {
  final TextEditingController _reason = TextEditingController();

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  String get _trimmed => _reason.text.trim();

  bool get _valid =>
      _trimmed.length >= _CancelCartonDialog.minReason && _trimmed.length <= _CancelCartonDialog.maxReason;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return AppDialog(
      title: l10n.outputCartonCancelTitle,
      description: l10n.outputCartonCancelBody,
      size: AppDialogSize.form,
      actions: [
        AppDialogAction(
          id: 'keep-carton',
          label: l10n.outputCartonCancelKeep,
          kind: AppDialogActionKind.dismiss,
          onPressed: () => Navigator.of(context).pop(),
        ),
        AppDialogAction(
          id: 'cancel-carton',
          label: l10n.outputCartonCancel,
          kind: AppDialogActionKind.destructive,
          onPressed: _valid ? () => Navigator.of(context).pop(_trimmed) : null,
        ),
      ],
      child: TextField(
        key: OutputDeclarationScreen.cancelReasonKey,
        controller: _reason,
        autofocus: true,
        minLines: 1,
        maxLines: 3,
        maxLength: _CancelCartonDialog.maxReason,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(
          labelText: l10n.outputCartonCancelReason,
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }
}
