/// Confirming that a Departed Employee is anonymised (ADR-0075): irreversible,
/// so the Screen asks before anything is sent. Cancelling sends nothing; a
/// refusal (403, 409, 404) stays inside the dialog with the API's own message.
library;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../l10n/app_localizations.dart';
import '../theme.dart';
import '../widgets/app_dialog.dart';
import '../widgets/notice_text.dart';
import 'employee.dart';
import 'employee_detail_bloc.dart';

class EmployeeAnonymiseDialog extends StatefulWidget {
  const EmployeeAnonymiseDialog({super.key, required this.employee});

  final EmployeeDetail employee;

  static final ValueKey<String> submitKey = AppDialog.actionKey('employee-anonymise-submit');
  static final ValueKey<String> cancelKey = AppDialog.actionKey('employee-anonymise-cancel');
  static const ValueKey<String> failureKey = ValueKey<String>('employee-anonymise-failure');

  /// Opens the dialog over the detail Screen with the same explicit Bloc
  /// hand-off every dialog in this Module uses.
  static Future<void> open(BuildContext context, EmployeeDetail employee) {
    final bloc = context.read<EmployeeDetailBloc>();
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => BlocProvider<EmployeeDetailBloc>.value(
        value: bloc,
        child: EmployeeAnonymiseDialog(employee: employee),
      ),
    );
  }

  @override
  State<EmployeeAnonymiseDialog> createState() => _EmployeeAnonymiseDialogState();
}

class _EmployeeAnonymiseDialogState extends State<EmployeeAnonymiseDialog> {
  bool _awaiting = false;
  String? _failure;

  void _submit() {
    if (_awaiting) return;
    setState(() {
      _awaiting = true;
      _failure = null;
    });
    context.read<EmployeeDetailBloc>().add(const EmployeeDetailAnonymiseConfirmed());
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
        title: l10n.employeeAnonymiseTitle,
        size: AppDialogSize.picker,
        actions: [
          AppDialogAction(
            id: 'employee-anonymise-cancel',
            label: l10n.commonCancel,
            kind: AppDialogActionKind.dismiss,
            onPressed: _awaiting ? null : () => Navigator.of(context).pop(),
          ),
          AppDialogAction(
            id: 'employee-anonymise-submit',
            label: _awaiting ? l10n.employeeAnonymising : l10n.employeeAnonymiseConfirm,
            onPressed: _awaiting ? null : _submit,
          ),
        ],
        child: SizedBox(
          width: double.infinity,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n.employeeAnonymiseBody,
                style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
              if (_failure != null)
                Padding(
                  key: EmployeeAnonymiseDialog.failureKey,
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
