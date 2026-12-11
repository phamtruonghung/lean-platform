/// The personal data notice's settings (Law 91/2025): an administrator enters
/// the company identity, the data-protection contact and the retention periods
/// the notice shows, and may raise its version so every Account acknowledges it
/// again. Reached through a Destination and a route gated by
/// `ADM_ACCOUNTS_CHANGE`; the server refuses anyone else.
library;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../l10n/app_localizations.dart';
import '../theme.dart';
import '../widgets/app_page_frame.dart';
import '../widgets/app_page_header.dart';
import '../widgets/failure_state.dart';
import '../widgets/notice_text.dart';
import '../widgets/skeleton_list.dart';
import 'privacy_notice.dart';
import 'privacy_notice_settings_bloc.dart';

class PrivacyNoticeSettingsScreen extends StatelessWidget {
  const PrivacyNoticeSettingsScreen({super.key});

  static const double maxWidth = AppLayout.pageWidth;

  static const ValueKey<String> failedKey = ValueKey<String>('privacy-settings-failed');
  static const ValueKey<String> retryKey = ValueKey<String>('privacy-settings-retry');
  static const ValueKey<String> companyNameKey = ValueKey<String>('privacy-settings-company-name');
  static const ValueKey<String> companyAddressKey = ValueKey<String>('privacy-settings-company-address');
  static const ValueKey<String> contactNameKey = ValueKey<String>('privacy-settings-contact-name');
  static const ValueKey<String> contactEmailKey = ValueKey<String>('privacy-settings-contact-email');
  static const ValueKey<String> contactPhoneKey = ValueKey<String>('privacy-settings-contact-phone');
  static const ValueKey<String> versionKey = ValueKey<String>('privacy-settings-version');
  static const ValueKey<String> raiseVersionKey = ValueKey<String>('privacy-settings-raise-version');
  static const ValueKey<String> addRowKey = ValueKey<String>('privacy-settings-add-row');
  static const ValueKey<String> saveKey = ValueKey<String>('privacy-settings-save');
  static const ValueKey<String> savedKey = ValueKey<String>('privacy-settings-saved');
  static const ValueKey<String> failureKey = ValueKey<String>('privacy-settings-failure');

  static ValueKey<String> categoryKey(int index) => ValueKey<String>('privacy-settings-category-$index');
  static ValueKey<String> periodKey(int index) => ValueKey<String>('privacy-settings-period-$index');
  static ValueKey<String> removeRowKey(int index) => ValueKey<String>('privacy-settings-remove-$index');

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = context.watch<PrivacyNoticeSettingsBloc>().state;
    return Scaffold(
      body: switch (state) {
        PrivacyNoticeSettingsLoading() => const SkeletonList(maxWidth: maxWidth),
        PrivacyNoticeSettingsUnavailable(message: final message) => PlatformFailureState(
            key: failedKey,
            title: l10n.privacyNoticeSettingsCouldNotLoad,
            message: message,
            retryKey: retryKey,
            onRetry: () => context.read<PrivacyNoticeSettingsBloc>().add(const PrivacyNoticeSettingsStarted()),
          ),
        PrivacyNoticeSettingsLoaded() => _Form(state: state),
      },
    );
  }
}

class _Form extends StatefulWidget {
  const _Form({required this.state});

  final PrivacyNoticeSettingsLoaded state;

  @override
  State<_Form> createState() => _FormState();
}

class _FormState extends State<_Form> {
  late final TextEditingController _name;
  late final TextEditingController _address;
  late final TextEditingController _contactName;
  late final TextEditingController _contactEmail;
  late final TextEditingController _contactPhone;
  final List<TextEditingController> _categories = [];
  final List<TextEditingController> _periods = [];
  bool _raiseVersion = false;

  @override
  void initState() {
    super.initState();
    final notice = widget.state.notice;
    _name = TextEditingController(text: notice.companyLegalName ?? '');
    _address = TextEditingController(text: notice.companyAddress ?? '');
    _contactName = TextEditingController(text: notice.contactName ?? '');
    _contactEmail = TextEditingController(text: notice.contactEmail ?? '');
    _contactPhone = TextEditingController(text: notice.contactPhone ?? '');
    for (final row in notice.retention) {
      _addRow(row.category, row.period);
    }
  }

  @override
  void dispose() {
    for (final controller in [_name, _address, _contactName, _contactEmail, _contactPhone, ..._categories, ..._periods]) {
      controller.dispose();
    }
    super.dispose();
  }

  void _addRow([String category = '', String period = '']) {
    _categories.add(TextEditingController(text: category));
    _periods.add(TextEditingController(text: period));
  }

  void _removeRow(int index) {
    setState(() {
      _categories.removeAt(index).dispose();
      _periods.removeAt(index).dispose();
    });
  }

  void _save() {
    context.read<PrivacyNoticeSettingsBloc>().add(
          PrivacyNoticeSettingsSaved(
            companyLegalName: _name.text,
            companyAddress: _address.text,
            contactName: _contactName.text,
            contactEmail: _contactEmail.text,
            contactPhone: _contactPhone.text,
            retention: [
              for (var i = 0; i < _categories.length; i++)
                RetentionRow(category: _categories[i].text, period: _periods[i].text),
            ],
            raiseVersion: _raiseVersion,
          ),
        );
  }

  Widget _field(ValueKey<String> key, TextEditingController controller, String label, bool enabled,
      {int maxLines = 1}) {
    return TextField(
      key: key,
      controller: controller,
      enabled: enabled,
      maxLines: maxLines,
      decoration: InputDecoration(labelText: label, border: const OutlineInputBorder()),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final palette = AppColors.of(context);
    final state = widget.state;
    final enabled = !state.isSaving;
    const gap = SizedBox(height: Spacing.md);

    return BlocListener<PrivacyNoticeSettingsBloc, PrivacyNoticeSettingsState>(
      listenWhen: (previous, current) =>
          current is PrivacyNoticeSettingsLoaded && current.saved && !(previous is PrivacyNoticeSettingsLoaded && previous.saved),
      // The version was raised by this save: the box starts again unticked.
      listener: (context, _) => setState(() => _raiseVersion = false),
      child: Center(
        child: AppPageFrame(
          maxWidth: PrivacyNoticeSettingsScreen.maxWidth,
          // Not a lazy ListView: every field and the Save button are built,
          // so none is missing from the tree when scrolled out of view.
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(Spacing.lg, Spacing.xl, Spacing.lg, Spacing.xl),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
              AppPageHeader(
                title: l10n.navPrivacyNoticeSettings,
                description: l10n.privacyNoticeSettingsDescription,
              ),
              gap,
              _field(PrivacyNoticeSettingsScreen.companyNameKey, _name, l10n.privacyNoticeCompanyName, enabled),
              gap,
              _field(PrivacyNoticeSettingsScreen.companyAddressKey, _address, l10n.privacyNoticeCompanyAddress, enabled,
                  maxLines: 2),
              gap,
              Text(l10n.privacyNoticeContactHeading, style: Theme.of(context).textTheme.titleSmall),
              gap,
              _field(PrivacyNoticeSettingsScreen.contactNameKey, _contactName, l10n.privacyNoticeContactName, enabled),
              gap,
              _field(PrivacyNoticeSettingsScreen.contactEmailKey, _contactEmail, l10n.privacyNoticeContactEmail, enabled),
              gap,
              _field(PrivacyNoticeSettingsScreen.contactPhoneKey, _contactPhone, l10n.privacyNoticeContactPhone, enabled),
              gap,
              Text(l10n.privacyNoticeSettingsRetentionHeading, style: Theme.of(context).textTheme.titleSmall),
              gap,
              for (var i = 0; i < _categories.length; i++) ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _field(PrivacyNoticeSettingsScreen.categoryKey(i), _categories[i],
                          l10n.privacyNoticeSettingsCategory, enabled),
                    ),
                    const SizedBox(width: Spacing.md),
                    Expanded(
                      child: _field(PrivacyNoticeSettingsScreen.periodKey(i), _periods[i],
                          l10n.privacyNoticeSettingsPeriod, enabled),
                    ),
                    IconButton(
                      key: PrivacyNoticeSettingsScreen.removeRowKey(i),
                      tooltip: l10n.privacyNoticeSettingsRemoveRow,
                      onPressed: enabled ? () => _removeRow(i) : null,
                      icon: const Icon(Icons.delete_outline),
                    ),
                  ],
                ),
                gap,
              ],
              Align(
                alignment: Alignment.centerLeft,
                widthFactor: 1,
                child: OutlinedButton.icon(
                  key: PrivacyNoticeSettingsScreen.addRowKey,
                  onPressed: enabled ? () => setState(_addRow) : null,
                  icon: const Icon(Icons.add),
                  label: Text(l10n.privacyNoticeSettingsAddRow),
                ),
              ),
              gap,
              Text(
                l10n.privacyNoticeSettingsCurrentVersion(state.notice.version),
                key: PrivacyNoticeSettingsScreen.versionKey,
              ),
              CheckboxListTile(
                key: PrivacyNoticeSettingsScreen.raiseVersionKey,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                value: _raiseVersion,
                onChanged: enabled ? (value) => setState(() => _raiseVersion = value ?? false) : null,
                title: Text(l10n.privacyNoticeSettingsRaiseVersion),
              ),
              if (state.saveFailure != null) ...[
                gap,
                NoticeText(
                  state.saveFailure!,
                  key: PrivacyNoticeSettingsScreen.failureKey,
                  style: AppTypography.dense(context)?.copyWith(color: palette.statusDanger),
                ),
              ],
              if (state.saved) ...[
                gap,
                NoticeText(
                  l10n.privacyNoticeSettingsSaved,
                  key: PrivacyNoticeSettingsScreen.savedKey,
                  style: AppTypography.dense(context)?.copyWith(color: palette.textMuted),
                ),
              ],
              gap,
              Align(
                alignment: Alignment.centerLeft,
                widthFactor: 1,
                child: FilledButton(
                  key: PrivacyNoticeSettingsScreen.saveKey,
                  onPressed: enabled ? _save : null,
                  child: Text(l10n.privacyNoticeSettingsSave),
                ),
              ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
