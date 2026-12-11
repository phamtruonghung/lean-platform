/// The administrator's edit of the privacy notice's facts (Law 91/2025): reads
/// the notice, saves a new one with `PUT /api/people/privacy-notice`.
///
/// The version only stays or rises: [PrivacyNoticeSettingsSaved.raiseVersion]
/// sends the current version plus one, and nothing here can send a lower one.
/// The API's own refusal (400) is carried to the Screen as written.
library;

import 'package:flutter_bloc/flutter_bloc.dart';

import '../l10n/notices.dart';
import '../people_api.dart';
import '../platform/auth_gateway.dart';
import 'privacy_notice.dart';

sealed class PrivacyNoticeSettingsEvent {
  const PrivacyNoticeSettingsEvent();
}

/// The read, also what a failed read's retry dispatches.
class PrivacyNoticeSettingsStarted extends PrivacyNoticeSettingsEvent {
  const PrivacyNoticeSettingsStarted();
}

/// The form has decided. A blank text clears that fact (the API reads an empty
/// string as null).
class PrivacyNoticeSettingsSaved extends PrivacyNoticeSettingsEvent {
  const PrivacyNoticeSettingsSaved({
    required this.companyLegalName,
    required this.companyAddress,
    required this.contactName,
    required this.contactEmail,
    required this.contactPhone,
    required this.retention,
    this.raiseVersion = false,
  });

  final String companyLegalName;
  final String companyAddress;
  final String contactName;
  final String contactEmail;
  final String contactPhone;
  final List<RetentionRow> retention;
  final bool raiseVersion;
}

sealed class PrivacyNoticeSettingsState {
  const PrivacyNoticeSettingsState();
}

class PrivacyNoticeSettingsLoading extends PrivacyNoticeSettingsState {
  const PrivacyNoticeSettingsLoading();
}

class PrivacyNoticeSettingsUnavailable extends PrivacyNoticeSettingsState {
  const PrivacyNoticeSettingsUnavailable({required this.message});

  final String message;
}

class PrivacyNoticeSettingsLoaded extends PrivacyNoticeSettingsState {
  const PrivacyNoticeSettingsLoaded({
    required this.notice,
    this.isSaving = false,
    this.saveFailure,
    this.saved = false,
  });

  /// The notice as last read or saved.
  final PrivacyNotice notice;
  final bool isSaving;

  /// Why the last save did not land: the API's own sentence.
  final String? saveFailure;

  /// The last save landed.
  final bool saved;
}

class PrivacyNoticeSettingsBloc extends Bloc<PrivacyNoticeSettingsEvent, PrivacyNoticeSettingsState> {
  PrivacyNoticeSettingsBloc({required PeopleApi peopleApi, required AuthGateway authGateway})
      : _api = peopleApi,
        _auth = authGateway,
        super(const PrivacyNoticeSettingsLoading()) {
    on<PrivacyNoticeSettingsStarted>(_onStarted);
    on<PrivacyNoticeSettingsSaved>(_onSaved);
  }

  final PeopleApi _api;
  final AuthGateway _auth;

  Future<void> _onStarted(PrivacyNoticeSettingsStarted event, Emitter<PrivacyNoticeSettingsState> emit) async {
    emit(const PrivacyNoticeSettingsLoading());
    final token = _auth.currentAccessToken;
    if (token == null) {
      emit(const PrivacyNoticeSettingsUnavailable(message: BlocNotice.sessionEnded));
      return;
    }
    try {
      emit(PrivacyNoticeSettingsLoaded(notice: await _api.fetchPrivacyNotice(token)));
    } on PeopleApiException catch (error) {
      emit(PrivacyNoticeSettingsUnavailable(message: error.message));
    }
  }

  Future<void> _onSaved(PrivacyNoticeSettingsSaved event, Emitter<PrivacyNoticeSettingsState> emit) async {
    final current = state;
    if (current is! PrivacyNoticeSettingsLoaded || current.isSaving) return;
    final token = _auth.currentAccessToken;
    if (token == null) {
      emit(PrivacyNoticeSettingsLoaded(notice: current.notice, saveFailure: BlocNotice.sessionEnded));
      return;
    }
    emit(PrivacyNoticeSettingsLoaded(notice: current.notice, isSaving: true));
    final body = <String, Object?>{
      'companyLegalName': event.companyLegalName.trim(),
      'companyAddress': event.companyAddress.trim(),
      'dataProtectionContact': {
        'name': event.contactName.trim(),
        'email': event.contactEmail.trim(),
        'phone': event.contactPhone.trim(),
      },
      'retention': [
        for (final row in event.retention)
          // A row left wholly blank is no row; a half-filled one goes to the
          // API, which says what is missing.
          if (row.category.trim().isNotEmpty || row.period.trim().isNotEmpty)
            {'category': row.category.trim(), 'period': row.period.trim()},
      ],
      if (event.raiseVersion) 'version': current.notice.version + 1,
    };
    try {
      final saved = await _api.updatePrivacyNotice(token, body);
      emit(PrivacyNoticeSettingsLoaded(notice: saved, saved: true));
    } on PeopleApiException catch (error) {
      emit(PrivacyNoticeSettingsLoaded(notice: current.notice, saveFailure: error.message));
    }
  }
}
