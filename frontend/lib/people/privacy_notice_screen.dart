/// The personal data (privacy) notice (Law 91/2025): who is responsible for the
/// data, who to contact, what is kept and who can see it, how long it is kept,
/// and how to ask for a correction or deletion.
///
/// Reachable signed out (the sign-in Screen links to it) and signed in (the
/// Shell's account menu), so it is routed outside the Shell and `accountRedirect`
/// lets a signed-out visitor through. A value the administrator has not entered
/// is shown as a clearly marked placeholder, never as an invented fact.
///
/// [PrivacyNoticeBody] is the reusable part: a later Screen shows the same
/// content beside an acknowledgement.
library;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:go_router/go_router.dart';

import '../l10n/app_localizations.dart';
import '../people_api.dart';
import '../platform/auth_gateway.dart';
import '../platform/routes.dart';
import '../theme.dart';
import '../widgets/app_page_frame.dart';
import '../widgets/app_page_header.dart';
import '../widgets/failure_state.dart';
import 'privacy_notice.dart';
import 'privacy_notice_bloc.dart';

class PrivacyNoticeScreen extends StatelessWidget {
  const PrivacyNoticeScreen({super.key});

  static const ValueKey<String> backKey = ValueKey<String>('privacy-notice-back');
  static const ValueKey<String> failureKey = ValueKey<String>('privacy-notice-failure');
  static const ValueKey<String> retryKey = ValueKey<String>('privacy-notice-retry');
  static const ValueKey<String> loadingKey = ValueKey<String>('privacy-notice-loading');

  @override
  Widget build(BuildContext context) {
    return BlocProvider<PrivacyNoticeBloc>(
      create: (_) => PrivacyNoticeBloc(
        peopleApi: context.read<PeopleApi>(),
        authGateway: context.read<AuthGateway>(),
      )..add(const PrivacyNoticeStarted()),
      child: const _Page(),
    );
  }
}

class _Page extends StatelessWidget {
  const _Page();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final bloc = context.read<PrivacyNoticeBloc>();
    final state = context.watch<PrivacyNoticeBloc>().state;
    final Widget content;
    if (state.failure != null) {
      content = PlatformFailureState(
        key: PrivacyNoticeScreen.failureKey,
        title: l10n.privacyNoticeCouldNotLoad,
        message: state.failure!,
        retryKey: PrivacyNoticeScreen.retryKey,
        onRetry: () => bloc.add(const PrivacyNoticeStarted()),
      );
    } else if (state.notice == null) {
      content = const Center(child: CircularProgressIndicator(key: PrivacyNoticeScreen.loadingKey));
    } else {
      content = PrivacyNoticeBody(notice: state.notice!);
    }
    return Scaffold(
      body: SingleChildScrollView(
        child: AppPageFrame(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: Spacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    key: PrivacyNoticeScreen.backKey,
                    // Pushed over the sign-in Screen or the Shell, so there is
                    // normally something to pop; reached by address there is
                    // not, and home is where the redirect sorts out the rest.
                    onPressed: () => context.canPop() ? context.pop() : context.go(Routes.home),
                    icon: const Icon(Icons.arrow_back, size: 18),
                    label: Text(l10n.privacyNoticeBack),
                  ),
                ),
                AppPageHeader(title: l10n.privacyNoticeTitle, description: l10n.privacyNoticeIntro),
                const SizedBox(height: Spacing.lg),
                content,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// The notice's content for one [notice]: reused wherever the notice is shown.
class PrivacyNoticeBody extends StatelessWidget {
  const PrivacyNoticeBody({super.key, required this.notice});

  final PrivacyNotice notice;

  /// Shown wherever the administrator has not entered a value. Every
  /// placeholder carries this key, so a test counts or finds them.
  static const ValueKey<String> placeholderKey = ValueKey<String>('privacy-notice-placeholder');
  static const ValueKey<String> versionKey = ValueKey<String>('privacy-notice-version');
  static const ValueKey<String> companyNameKey = ValueKey<String>('privacy-notice-company-name');
  static const ValueKey<String> companyAddressKey = ValueKey<String>('privacy-notice-company-address');
  static const ValueKey<String> contactNameKey = ValueKey<String>('privacy-notice-contact-name');
  static const ValueKey<String> contactEmailKey = ValueKey<String>('privacy-notice-contact-email');
  static const ValueKey<String> contactPhoneKey = ValueKey<String>('privacy-notice-contact-phone');
  static const ValueKey<String> retentionKey = ValueKey<String>('privacy-notice-retention');
  static const ValueKey<String> rightsKey = ValueKey<String>('privacy-notice-rights');

  /// One personal data group's block.
  static ValueKey<String> groupKey(int number) => ValueKey<String>('privacy-notice-group-$number');

  /// One retention row, by its position.
  static ValueKey<String> retentionRowKey(int index) => ValueKey<String>('privacy-notice-retention-$index');

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final titles = <String>[
      l10n.privacyNoticeGroup1Title,
      l10n.privacyNoticeGroup2Title,
      l10n.privacyNoticeGroup3Title,
      l10n.privacyNoticeGroup4Title,
      l10n.privacyNoticeGroup5Title,
      l10n.privacyNoticeGroup6Title,
      l10n.privacyNoticeGroup7Title,
      l10n.privacyNoticeGroup8Title,
      l10n.privacyNoticeGroup9Title,
      l10n.privacyNoticeGroup10Title,
      l10n.privacyNoticeGroup11Title,
      l10n.privacyNoticeGroup12Title,
    ];
    final texts = <String>[
      l10n.privacyNoticeGroup1Text,
      l10n.privacyNoticeGroup2Text,
      l10n.privacyNoticeGroup3Text,
      l10n.privacyNoticeGroup4Text,
      l10n.privacyNoticeGroup5Text,
      l10n.privacyNoticeGroup6Text,
      l10n.privacyNoticeGroup7Text,
      l10n.privacyNoticeGroup8Text,
      l10n.privacyNoticeGroup9Text,
      l10n.privacyNoticeGroup10Text,
      l10n.privacyNoticeGroup11Text,
      l10n.privacyNoticeGroup12Text,
    ];
    final contactParts = <String>[
      ?notice.contactName,
      ?notice.contactEmail,
      ?notice.contactPhone,
    ];
    final contact = contactParts.isEmpty ? l10n.privacyNoticeNotConfigured : contactParts.join(', ');

    Widget heading(String text) => Padding(
          padding: const EdgeInsets.only(top: Spacing.lg, bottom: Spacing.sm),
          child: Text(text, style: theme.textTheme.titleMedium),
        );

    Widget field(String label, String? value, Key valueKey) => Padding(
          padding: const EdgeInsets.only(bottom: Spacing.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: theme.textTheme.labelMedium),
              value == null
                  ? Text(
                      l10n.privacyNoticeNotConfigured,
                      key: placeholderKey,
                      style: TextStyle(
                        color: theme.colorScheme.error,
                        fontStyle: FontStyle.italic,
                      ),
                    )
                  : Text(value, key: valueKey),
            ],
          ),
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(l10n.privacyNoticeVersion(notice.version), key: versionKey),
        heading(l10n.privacyNoticeControllerHeading),
        field(l10n.privacyNoticeCompanyName, notice.companyLegalName, companyNameKey),
        field(l10n.privacyNoticeCompanyAddress, notice.companyAddress, companyAddressKey),
        heading(l10n.privacyNoticeContactHeading),
        field(l10n.privacyNoticeContactName, notice.contactName, contactNameKey),
        field(l10n.privacyNoticeContactEmail, notice.contactEmail, contactEmailKey),
        field(l10n.privacyNoticeContactPhone, notice.contactPhone, contactPhoneKey),
        heading(l10n.privacyNoticeDataHeading),
        for (var i = 0; i < titles.length; i++)
          Padding(
            key: groupKey(i + 1),
            padding: const EdgeInsets.only(bottom: Spacing.md),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(titles[i], style: theme.textTheme.titleSmall),
                Text(texts[i]),
              ],
            ),
          ),
        heading(l10n.privacyNoticeRetentionHeading),
        if (notice.retention.isEmpty)
          Text(
            l10n.privacyNoticeNotConfigured,
            key: placeholderKey,
            style: TextStyle(color: theme.colorScheme.error, fontStyle: FontStyle.italic),
          )
        else
          Column(
            key: retentionKey,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < notice.retention.length; i++)
                Padding(
                  key: retentionRowKey(i),
                  padding: const EdgeInsets.only(bottom: Spacing.xs),
                  child: Text(
                    l10n.privacyNoticeRetentionRow(notice.retention[i].category, notice.retention[i].period),
                  ),
                ),
            ],
          ),
        heading(l10n.privacyNoticeRightsHeading),
        Text(l10n.privacyNoticeRightsText(contact), key: rightsKey),
      ],
    );
  }
}
