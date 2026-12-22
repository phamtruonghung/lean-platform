/// "Cấu hình pool SAP" (issue #715, ADR-0077): the administrator's list of pool
/// entries — Section, Team Leader employee numbers (chips), work-centre prefix
/// and the valid-from / valid-to dates. Setting valid-to is the cut-over to
/// scanning.
library;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../l10n/app_localizations.dart';
import '../maintenance/maintenance.dart' show OrgUnitChooser;
import '../people/people.dart'
    show OrgUnitNode, OrgUnitPickerBloc, OrgUnitPickerStarted, PeopleApi;
import '../platform/auth_gateway.dart';
import '../status_tone.dart';
import '../theme.dart';
import '../widgets/app_banner.dart';
import '../widgets/app_date_field.dart';
import '../widgets/app_dialog.dart';
import '../widgets/app_page_frame.dart';
import '../widgets/app_page_header.dart';
import '../widgets/empty_state.dart';
import 'production_api.dart';
import 'sap_claims_screen.dart' show sapErrorText;
import 'sap_output.dart';

sealed class SapPoolsEvent {
  const SapPoolsEvent();
}

class SapPoolsStarted extends SapPoolsEvent {
  const SapPoolsStarted();
}

class SapPoolSaved extends SapPoolsEvent {
  const SapPoolSaved({this.id, required this.fields});

  final String? id;
  final Map<String, Object?> fields;
}

class SapPoolsState {
  const SapPoolsState({
    this.loading = true,
    this.pools = const [],
    this.errorCode,
    this.errorMessage,
  });

  final bool loading;
  final List<SapPool> pools;
  final String? errorCode;
  final String? errorMessage;
}

class SapPoolsBloc extends Bloc<SapPoolsEvent, SapPoolsState> {
  SapPoolsBloc({
    required ProductionApi productionApi,
    required AuthGateway authGateway,
  }) : _api = productionApi,
       _auth = authGateway,
       super(const SapPoolsState()) {
    on<SapPoolsStarted>((e, emit) => _load(emit));
    on<SapPoolSaved>((e, emit) async {
      final token = _auth.currentAccessToken;
      if (token == null) return;
      try {
        await _api.saveSapPool(token, id: e.id, fields: e.fields);
      } on ProductionApiException catch (error) {
        emit(
          SapPoolsState(
            loading: false,
            pools: state.pools,
            errorCode: error.code ?? 'ERROR',
            errorMessage: error.message,
          ),
        );
        return;
      }
      await _load(emit);
    });
  }

  final ProductionApi _api;
  final AuthGateway _auth;

  Future<void> _load(Emitter<SapPoolsState> emit) async {
    final token = _auth.currentAccessToken;
    if (token == null) return;
    try {
      emit(
        SapPoolsState(loading: false, pools: await _api.fetchSapPools(token)),
      );
    } on ProductionApiException catch (error) {
      emit(
        SapPoolsState(
          loading: false,
          errorCode: error.code ?? 'ERROR',
          errorMessage: error.message,
        ),
      );
    }
  }
}

class SapPoolsScreen extends StatelessWidget {
  const SapPoolsScreen({super.key});

  static const ValueKey<String> addKey = ValueKey<String>('sap-pool-add');
  static const ValueKey<String> saveKey = ValueKey<String>('sap-pool-save');
  static const ValueKey<String> orgUnitKey = ValueKey<String>(
    'sap-pool-org-unit',
  );
  static const ValueKey<String> prefixKey = ValueKey<String>('sap-pool-prefix');
  static const ValueKey<String> tlFieldKey = ValueKey<String>(
    'sap-pool-tl-field',
  );
  static const ValueKey<String> tlAddKey = ValueKey<String>('sap-pool-tl-add');
  static const ValueKey<String> errorKey = ValueKey<String>('sap-pools-error');
  static ValueKey<String> editKey(String id) =>
      ValueKey<String>('sap-pool-edit-$id');

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return Scaffold(
      body: AppPageFrame(
        child: BlocBuilder<SapPoolsBloc, SapPoolsState>(
          builder: (context, state) => ListView(
            padding: const EdgeInsets.all(Spacing.lg),
            children: [
              AppPageHeader(
                title: l10n.navSapPools,
                description: l10n.sapPoolsDescription,
              ),
              const SizedBox(height: Spacing.md),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FilledButton(
                  key: addKey,
                  onPressed: () => _edit(context, null),
                  child: Text(l10n.sapPoolAdd),
                ),
              ),
              if (state.errorCode != null) ...[
                const SizedBox(height: Spacing.md),
                AppBanner(
                  key: errorKey,
                  tone: StatusTone.danger,
                  message: sapErrorText(
                    l10n,
                    state.errorCode,
                    state.errorMessage,
                  ),
                ),
              ],
              const SizedBox(height: Spacing.md),
              if (!state.loading && state.pools.isEmpty)
                PlatformEmptyState.noneExist(
                  title: l10n.sapPoolEmpty,
                  message: l10n.sapPoolsDescription,
                ),
              for (final pool in state.pools)
                Card(
                  child: ListTile(
                    title: Text(
                      '${pool.orgUnitName} · ${pool.workCentrePrefix}',
                    ),
                    subtitle: Text(
                      '${pool.teamLeaderEmployeeNos.join(', ')}\n${l10n.sapPoolFrom}: ${pool.validFrom}'
                      '${pool.validTo == null ? '' : '  ${l10n.sapPoolTo}: ${pool.validTo}'}',
                    ),
                    isThreeLine: true,
                    trailing: TextButton(
                      key: editKey(pool.id),
                      onPressed: () => _edit(context, pool),
                      child: Text(l10n.sapPoolEdit),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _edit(BuildContext context, SapPool? pool) async {
    final bloc = context.read<SapPoolsBloc>();
    final fields = await showDialog<Map<String, Object?>>(
      context: context,
      builder: (_) => _PoolDialog(pool: pool),
    );
    if (fields != null) bloc.add(SapPoolSaved(id: pool?.id, fields: fields));
  }
}

class _PoolDialog extends StatefulWidget {
  const _PoolDialog({this.pool});

  final SapPool? pool;

  @override
  State<_PoolDialog> createState() => _PoolDialogState();
}

class _PoolDialogState extends State<_PoolDialog> {
  late String? _orgUnitId = widget.pool?.orgUnitId;
  late String? _orgUnitName = widget.pool?.orgUnitName;
  late final TextEditingController _prefix = TextEditingController(
    text: widget.pool?.workCentrePrefix ?? '',
  );
  final TextEditingController _tl = TextEditingController();
  late final List<String> _tls = [...?widget.pool?.teamLeaderEmployeeNos];
  late String? _from = widget.pool?.validFrom;
  late String? _to = widget.pool?.validTo;

  /// Same tree the Work order list's Org Unit filter browses
  /// (`OrgUnitPickerBloc` through `OrgUnitChooser`).
  Future<void> _pickOrgUnit() async {
    final peopleApi = context.read<PeopleApi>();
    final authGateway = context.read<AuthGateway>();
    final chosen = await showDialog<OrgUnitNode>(
      context: context,
      builder: (dialogContext) => BlocProvider<OrgUnitPickerBloc>(
        create: (_) =>
            OrgUnitPickerBloc(peopleApi: peopleApi, authGateway: authGateway)
              ..add(const OrgUnitPickerStarted()),
        child: Builder(
          builder: (context) {
            final l10n = AppLocalizations.of(context);
            return AppDialog(
              title: l10n.sapPoolOrgUnit,
              size: AppDialogSize.picker,
              actions: [
                AppDialogAction(
                  id: 'sap-pool-org-unit-picker-cancel',
                  label: l10n.sapCancel,
                  kind: AppDialogActionKind.dismiss,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
              child: OrgUnitChooser(
                selectedId: _orgUnitId,
                onSelected: (node) => Navigator.of(context).pop(node),
                title: l10n.sapPoolOrgUnit,
                description: '',
              ),
            );
          },
        ),
      ),
    );
    if (chosen != null) {
      setState(() {
        _orgUnitId = chosen.id;
        _orgUnitName = chosen.name;
      });
    }
  }

  void _addTl() {
    final value = _tl.text.trim();
    if (value.isEmpty || _tls.contains(value)) return;
    setState(() {
      _tls.add(value);
      _tl.clear();
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final valid =
        _orgUnitId != null &&
        _prefix.text.trim().isNotEmpty &&
        _from != null &&
        _tls.isNotEmpty;
    return AlertDialog(
      title: Text(widget.pool == null ? l10n.sapPoolAdd : l10n.sapPoolEdit),
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              ListTile(
                key: SapPoolsScreen.orgUnitKey,
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.sapPoolOrgUnit),
                subtitle: Text(_orgUnitName ?? _orgUnitId ?? '—'),
                trailing: const Icon(Icons.account_tree_outlined),
                onTap: _pickOrgUnit,
              ),
              TextField(
                key: SapPoolsScreen.prefixKey,
                controller: _prefix,
                decoration: InputDecoration(labelText: l10n.sapPoolPrefix),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: Spacing.sm),
              Text(
                l10n.sapPoolTls,
                style: Theme.of(context).textTheme.labelMedium,
              ),
              Wrap(
                spacing: Spacing.xs,
                children: [
                  for (final no in _tls)
                    InputChip(
                      label: Text(no),
                      onDeleted: () => setState(() => _tls.remove(no)),
                    ),
                ],
              ),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: SapPoolsScreen.tlFieldKey,
                      controller: _tl,
                      onSubmitted: (_) => _addTl(),
                    ),
                  ),
                  IconButton(
                    key: SapPoolsScreen.tlAddKey,
                    tooltip: l10n.sapPoolAddTl,
                    icon: const Icon(Icons.add),
                    onPressed: _addTl,
                  ),
                ],
              ),
              const SizedBox(height: Spacing.sm),
              AppDateField(
                name: 'sap-pool-from',
                label: l10n.sapPoolFrom,
                value: _from,
                onChanged: (v) => setState(() => _from = v),
              ),
              AppDateField(
                name: 'sap-pool-to',
                label: l10n.sapPoolTo,
                value: _to,
                optional: true,
                onChanged: (v) => setState(() => _to = v),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.sapCancel),
        ),
        FilledButton(
          key: SapPoolsScreen.saveKey,
          onPressed: valid
              ? () => Navigator.of(context).pop(<String, Object?>{
                  'orgUnitId': _orgUnitId,
                  'teamLeaderEmployeeNos': _tls,
                  'workCentrePrefix': _prefix.text.trim(),
                  'validFrom': _from,
                  if (_to != null) 'validTo': _to,
                })
              : null,
          child: Text(l10n.sapPoolSave),
        ),
      ],
    );
  }
}
