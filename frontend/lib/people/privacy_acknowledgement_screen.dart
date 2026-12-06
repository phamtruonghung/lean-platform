/// The Screen an approved Account is held on until it has acknowledged the
/// current version of the personal data notice (Law 91/2025). `accountRedirect`
/// sends it here after the temporary password is clear and moves it on once
/// [AccountBloc] knows the acknowledgement was recorded. Outside the Shell, so
/// it carries its own sign-out like the change-password Screen.
library;

import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';

import '../l10n/app_localizations.dart';
import '../people_api.dart';
import '../platform/account_bloc.dart';
import '../platform/auth_gateway.dart';
import '../theme.dart';
import '../widgets/app_page_frame.dart';
import '../widgets/app_page_header.dart';
import '../widgets/failure_state.dart';
import '../widgets/notice_text.dart';
import 'privacy_acknowledgement_bloc.dart';
import 'privacy_notice_screen.dart';

class PrivacyAcknowledgementScreen extends StatelessWidget {
  const PrivacyAcknowledgementScreen({super.key});

  static const ValueKey<String> checkboxKey = ValueKey<String>('privacy-acknowledgement-checkbox');
  static const ValueKey<String> continueKey = ValueKey<String>('privacy-acknowledgement-continue');
  static const ValueKey<String> signOutKey = ValueKey<String>('privacy-acknowledgement-sign-out');
  static const ValueKey<String> changedKey = ValueKey<String>('privacy-acknowledgement-changed');
  static const ValueKey<String> submitFailureKey = ValueKey<String>('privacy-acknowledgement-submit-failure');
  static const ValueKey<String> failureKey = ValueKey<String>('privacy-acknowledgement-failure');
  static const ValueKey<String> retryKey = ValueKey<String>('privacy-acknowledgement-retry');
  static const ValueKey<String> loadingKey = ValueKey<String>('privacy-acknowledgement-loading');

  @override
  Widget build(BuildContext context) {
    return BlocProvider<PrivacyAcknowledgementBloc>(
      create: (_) => PrivacyAcknowledgementBloc(
        peopleApi: context.read<PeopleApi>(),
        authGateway: context.read<AuthGateway>(),
      )..add(const PrivacyAcknowledgementStarted()),
      child: const _Page(),
    );
  }
}

class _Page extends StatelessWidget {
  const _Page();

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final palette = AppColors.of(context);
    final bloc = context.read<PrivacyAcknowledgementBloc>();
    return BlocConsumer<PrivacyAcknowledgementBloc, PrivacyAcknowledgementState>(
      listenWhen: (previous, current) => !previous.acknowledged && current.acknowledged,
      listener: (context, state) =>
          context.read<AccountBloc>().add(const AccountPrivacyNoticeAcknowledged()),
      builder: (context, state) {
        final Widget content;
        if (state.failure != null) {
          content = PlatformFailureState(
            key: PrivacyAcknowledgementScreen.failureKey,
            title: l10n.privacyAckCouldNotLoad,
            message: state.failure!,
            retryKey: PrivacyAcknowledgementScreen.retryKey,
            onRetry: () => bloc.add(const PrivacyAcknowledgementStarted()),
          );
        } else if (state.notice == null) {
          content = const Center(child: CircularProgressIndicator(key: PrivacyAcknowledgementScreen.loadingKey));
        } else {
          content = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (state.noticeChanged)
                Padding(
                  key: PrivacyAcknowledgementScreen.changedKey,
                  padding: const EdgeInsets.only(bottom: Spacing.md),
                  child: NoticeText(
                    l10n.privacyAckChanged,
                    style: AppTypography.dense(context)?.copyWith(color: palette.statusDanger),
                  ),
                ),
              PrivacyNoticeBody(notice: state.notice!),
              const SizedBox(height: Spacing.lg),
              CheckboxListTile(
                key: PrivacyAcknowledgementScreen.checkboxKey,
                value: state.accepted,
                controlAffinity: ListTileControlAffinity.leading,
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.privacyAckCheckbox),
                onChanged: state.isSubmitting
                    ? null
                    : (value) => bloc.add(PrivacyAcknowledgementToggled(value ?? false)),
              ),
              if (state.submitFailure != null)
                Padding(
                  key: PrivacyAcknowledgementScreen.submitFailureKey,
                  padding: const EdgeInsets.only(top: Spacing.sm),
                  child: NoticeText(
                    state.submitFailure!,
                    style: AppTypography.dense(context)?.copyWith(color: palette.statusDanger),
                  ),
                ),
              const SizedBox(height: Spacing.md),
              FilledButton(
                key: PrivacyAcknowledgementScreen.continueKey,
                onPressed: state.canContinue ? () => bloc.add(const PrivacyAcknowledgementSubmitted()) : null,
                child: Text(l10n.privacyAckContinue),
              ),
            ],
          );
        }
        return Scaffold(
          appBar: AppBar(
            title: Text(l10n.shellBrand),
            actions: [
              TextButton(
                key: PrivacyAcknowledgementScreen.signOutKey,
                onPressed: () => context.read<AccountBloc>().add(const AccountSignOutRequested()),
                child: Text(l10n.shellSignOut),
              ),
            ],
          ),
          body: SingleChildScrollView(
            child: AppPageFrame(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: Spacing.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppPageHeader(title: l10n.privacyAckTitle, description: l10n.privacyAckIntro),
                    const SizedBox(height: Spacing.lg),
                    content,
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
