/// Correcting an existing Employee's record (issue #87): the employee
/// number, the name, the employment type, the work email — whichever of
/// those actually changed.
///
/// Unlike `AccountCorrectionDialog`, which always replaces the whole role and
/// Grant set, this dialog sends only the fields the caller actually edited:
/// `updateEmployee` (directory.js) only ever touches the keys present in the
/// body, and a one-field correction re-sending every other field unchanged
/// would still be honest about the *value* but dishonest about the *act* —
/// the ticket's own criterion is "a one-field edit must send one field, not
/// the whole record re-sent".
library;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../l10n/app_localizations.dart';
import '../platform/auth_gateway.dart';
import '../widgets/app_search_field.dart';
import 'people_api.dart';
import '../theme.dart';
import '../widgets/app_dialog.dart';
import '../widgets/app_scan_field.dart';
import 'employee.dart';
import 'employee_detail_bloc.dart';
import 'employee_ref.dart';
import 'employment_type.dart';
import '../l10n/vocabulary.dart';
import '../widgets/notice_text.dart';

class EmployeeCorrectionDialog extends StatefulWidget {
  const EmployeeCorrectionDialog({super.key, required this.employee});

  final EmployeeDetail employee;

  static const ValueKey<String> employeeNoKey = ValueKey<String>('employee-correction-employee-no');
  static const ValueKey<String> firstNameKey = ValueKey<String>('employee-correction-first-name');
  static const ValueKey<String> lastNameKey = ValueKey<String>('employee-correction-last-name');
  static const ValueKey<String> employmentTypeKey =
      ValueKey<String>('employee-correction-employment-type');
  static const ValueKey<String> workEmailKey = ValueKey<String>('employee-correction-work-email');
  static const String _directManagerFieldName = 'employee-direct-manager';
  static ValueKey<String> get directManagerSearchKey =>
      AppSearchField.fieldKey(_directManagerFieldName);
  static ValueKey<String> directManagerResultKey(String employeeId) =>
      AppSearchField.suggestionKey(_directManagerFieldName, employeeId);
  static const ValueKey<String> directManagerClearKey =
      ValueKey<String>('employee-correction-direct-manager-clear');
  static final ValueKey<String> submitKey = AppDialog.actionKey('employee-correction-submit');
  static final ValueKey<String> cancelKey = AppDialog.actionKey('employee-correction-cancel');
  static const ValueKey<String> failureKey = ValueKey<String>('employee-correction-failure');

  /// Opens the correction over the detail Screen. `showDialog` builds its
  /// route under the Navigator, which is not a descendant of the route-scoped
  /// `BlocProvider` the Screen lives in — so the Bloc is handed across
  /// explicitly, the same device every other dialog in this Module uses.
  static Future<void> open(BuildContext context, EmployeeDetail employee) {
    final bloc = context.read<EmployeeDetailBloc>();
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => BlocProvider<EmployeeDetailBloc>.value(
        value: bloc,
        child: EmployeeCorrectionDialog(employee: employee),
      ),
    );
  }

  @override
  State<EmployeeCorrectionDialog> createState() => _EmployeeCorrectionDialogState();
}

class _EmployeeCorrectionDialogState extends State<EmployeeCorrectionDialog> {
  late final TextEditingController _employeeNo =
      TextEditingController(text: widget.employee.employeeNo);
  late final TextEditingController _firstName = TextEditingController(text: widget.employee.firstName);
  late final TextEditingController _lastName = TextEditingController(text: widget.employee.lastName);
  late final TextEditingController _workEmail =
      TextEditingController(text: widget.employee.workEmail ?? '');
  late String _employmentType = widget.employee.employmentType;
  late EmployeeRef? _directManager = widget.employee.directManager;

  bool _awaiting = false;
  String? _failure;

  @override
  void dispose() {
    _employeeNo.dispose();
    _firstName.dispose();
    _lastName.dispose();
    _workEmail.dispose();
    super.dispose();
  }

  bool get _complete =>
      _employeeNo.text.trim().isNotEmpty &&
      _firstName.text.trim().isNotEmpty &&
      _lastName.text.trim().isNotEmpty;

  /// Only the keys whose value actually changed from what this dialog opened
  /// with — never the whole form, whatever was left untouched.
  Map<String, Object?> get _changes {
    final changes = <String, Object?>{};
    final employeeNo = _employeeNo.text.trim();
    if (employeeNo != widget.employee.employeeNo) changes['employeeNo'] = employeeNo;
    final firstName = _firstName.text.trim();
    if (firstName != widget.employee.firstName) changes['firstName'] = firstName;
    final lastName = _lastName.text.trim();
    if (lastName != widget.employee.lastName) changes['lastName'] = lastName;
    if (_employmentType != widget.employee.employmentType) {
      changes['employmentType'] = _employmentType;
    }
    final workEmail = _workEmail.text.trim();
    final currentWorkEmail = widget.employee.workEmail ?? '';
    if (workEmail != currentWorkEmail) changes['workEmail'] = workEmail.isEmpty ? null : workEmail;
    if (_directManager?.id != widget.employee.directManager?.id) {
      // The wire reads ids as strings but takes an integer here (a string is
      // refused with 400), or an explicit null to clear it.
      final id = _directManager?.id;
      changes['managerEmployeeId'] = id == null ? null : int.parse(id);
    }
    return changes;
  }

  /// The Directory, minus this Employee: nobody is their own direct manager.
  Future<List<Employee>> _fetchManagerSuggestions(String term) async {
    final token = context.read<AuthGateway>().currentAccessToken;
    if (token == null) throw PeopleApiException('Not signed in.');
    final found = await context.read<PeopleApi>().fetchEmployees(token, search: term, limit: 11);
    return [
      for (final employee in found)
        if (employee.id != widget.employee.id) employee,
    ];
  }

  void _submit() {
    if (!_complete || _awaiting) return;
    final changes = _changes;
    if (changes.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _awaiting = true;
      _failure = null;
    });
    context.read<EmployeeDetailBloc>().add(EmployeeDetailCorrectionConfirmed(changes));
  }

  void _onDetailChanged(BuildContext context, EmployeeDetailState state) {
    if (!_awaiting || state is! EmployeeDetailLoaded || state.isMutating) return;
    if (state.mutationFailure != null) {
      setState(() {
        _awaiting = false;
        _failure = state.mutationFailure;
      });
      return;
    }
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    return BlocListener<EmployeeDetailBloc, EmployeeDetailState>(
      listener: _onDetailChanged,
      child: AppDialog(
        title: l10n.employeeCorrectionCorrectSRecord(widget.employee.displayName),
        size: AppDialogSize.form,
        // `child` last, as `sort_child_properties_last` requires.
        actions: [
          AppDialogAction(
            id: 'employee-correction-cancel',
            label: l10n.commonCancel,
            kind: AppDialogActionKind.dismiss,
            onPressed: _awaiting ? null : () => Navigator.of(context).pop(),
          ),
          AppDialogAction(
            id: 'employee-correction-submit',
            label: _awaiting ? l10n.commonSaving : l10n.commonSave,
            onPressed: _complete && !_awaiting ? _submit : null,
          ),
        ],
        child: SizedBox(
          width: double.infinity,
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                AppScanField(
                  key: EmployeeCorrectionDialog.employeeNoKey,
                  controller: _employeeNo,
                  label: l10n.commonEmployeeNumber,
                  enabled: !_awaiting,
                  autofocus: true,
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: Spacing.md),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        key: EmployeeCorrectionDialog.firstNameKey,
                        controller: _firstName,
                        enabled: !_awaiting,
                        onChanged: (_) => setState(() {}),
                        decoration:
                            InputDecoration(labelText: l10n.commonFirstName, border: OutlineInputBorder()),
                      ),
                    ),
                    const SizedBox(width: Spacing.md),
                    Expanded(
                      child: TextField(
                        key: EmployeeCorrectionDialog.lastNameKey,
                        controller: _lastName,
                        enabled: !_awaiting,
                        onChanged: (_) => setState(() {}),
                        decoration:
                            InputDecoration(labelText: l10n.commonLastName, border: OutlineInputBorder()),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: Spacing.md),
                DropdownButtonFormField<String>(
                  key: EmployeeCorrectionDialog.employmentTypeKey,
                  initialValue: _employmentType,
                  decoration:
                      InputDecoration(labelText: l10n.commonEmploymentType, border: OutlineInputBorder()),
                  items: [
                    for (final type in employmentTypes)
                      DropdownMenuItem<String>(value: type, child: Text(employmentTypeLabel(l10n, type))),
                  ],
                  onChanged: _awaiting
                      ? null
                      : (value) => setState(() => _employmentType = value ?? _employmentType),
                ),
                const SizedBox(height: Spacing.md),
                TextField(
                  key: EmployeeCorrectionDialog.workEmailKey,
                  controller: _workEmail,
                  enabled: !_awaiting,
                  decoration: InputDecoration(
                    labelText: l10n.commonWorkEmailOptional,
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: Spacing.md),
                Text(l10n.commonDirectManager, style: theme.textTheme.labelLarge),
                const SizedBox(height: Spacing.xs),
                if (_directManager != null)
                  Row(
                    children: [
                      Expanded(child: Text(_directManager!.label)),
                      TextButton(
                        key: EmployeeCorrectionDialog.directManagerClearKey,
                        onPressed: _awaiting ? null : () => setState(() => _directManager = null),
                        child: Text(l10n.commonRemove),
                      ),
                    ],
                  )
                else
                  Text(
                    l10n.commonNoDirectManager,
                    style: theme.textTheme.bodyMedium
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                const SizedBox(height: Spacing.sm),
                AppSearchField<Employee>(
                  name: EmployeeCorrectionDialog._directManagerFieldName,
                  label: l10n.employeeCorrectionSearchDirectManager,
                  enabled: !_awaiting,
                  // The choice is shown above, never echoed into the box.
                  value: null,
                  onChanged: (_) {},
                  onSelected: (employee) => setState(
                    () => _directManager = EmployeeRef(
                      id: employee.id,
                      employeeNo: employee.employeeNo,
                      displayName: employee.displayName,
                    ),
                  ),
                  fetchSuggestions: _fetchManagerSuggestions,
                  suggestionBuilder: (context, employee) => Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: Spacing.md, vertical: Spacing.sm),
                    child: Text('${employee.employeeNo} · ${employee.displayName}'),
                  ),
                  idOf: (employee) => employee.id,
                  displayStringFor: (employee) => '${employee.employeeNo} · ${employee.displayName}',
                  codeOf: (employee) => employee.employeeNo,
                ),
                if (_failure != null)
                  Padding(
                    key: EmployeeCorrectionDialog.failureKey,
                    padding: const EdgeInsets.only(top: Spacing.md),
                    child: NoticeText(
                      _failure!,
                      style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.error),
                    ),
                  ),
              ],
          ),
        ),
      ),
    );
  }
}
