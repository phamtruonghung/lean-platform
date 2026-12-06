/// The acknowledgement Screen's state machine (Law 91/2025): reads the notice
/// the signed-in Account must acknowledge, holds the checkbox, and sends the
/// version of the notice that was shown. A 409 means the notice changed under
/// the reader: it is read again, the box is cleared and the Screen says so.
library;

import 'package:flutter_bloc/flutter_bloc.dart';

import '../people_api.dart';
import '../platform/auth_gateway.dart';
import 'privacy_notice.dart';

sealed class PrivacyAcknowledgementEvent {
  const PrivacyAcknowledgementEvent();
}

/// The read, also what a failed read's retry dispatches.
class PrivacyAcknowledgementStarted extends PrivacyAcknowledgementEvent {
  const PrivacyAcknowledgementStarted();
}

class PrivacyAcknowledgementToggled extends PrivacyAcknowledgementEvent {
  const PrivacyAcknowledgementToggled(this.accepted);
  final bool accepted;
}

class PrivacyAcknowledgementSubmitted extends PrivacyAcknowledgementEvent {
  const PrivacyAcknowledgementSubmitted();
}

class PrivacyAcknowledgementState {
  const PrivacyAcknowledgementState({
    this.notice,
    this.isLoading = true,
    this.accepted = false,
    this.isSubmitting = false,
    this.acknowledged = false,
    this.noticeChanged = false,
    this.failure,
    this.submitFailure,
  });

  final PrivacyNotice? notice;
  final bool isLoading;
  final bool accepted;
  final bool isSubmitting;

  /// The POST succeeded: the Screen tells the AccountBloc.
  final bool acknowledged;

  /// The last submit was refused with a 409: the notice shown is a new version.
  final bool noticeChanged;

  /// The notice could not be read.
  final String? failure;

  /// The submit failed for a reason other than a version change.
  final String? submitFailure;

  bool get canContinue => notice != null && accepted && !isSubmitting && !acknowledged;

  PrivacyAcknowledgementState copyWith({
    bool? accepted,
    bool? isSubmitting,
    bool? acknowledged,
    String? submitFailure,
  }) =>
      PrivacyAcknowledgementState(
        notice: notice,
        isLoading: isLoading,
        accepted: accepted ?? this.accepted,
        isSubmitting: isSubmitting ?? this.isSubmitting,
        acknowledged: acknowledged ?? this.acknowledged,
        noticeChanged: noticeChanged,
        failure: failure,
        submitFailure: submitFailure,
      );
}

class PrivacyAcknowledgementBloc extends Bloc<PrivacyAcknowledgementEvent, PrivacyAcknowledgementState> {
  PrivacyAcknowledgementBloc({required PeopleApi peopleApi, required AuthGateway authGateway})
      : _api = peopleApi,
        _auth = authGateway,
        super(const PrivacyAcknowledgementState()) {
    on<PrivacyAcknowledgementStarted>((event, emit) => _load(emit, noticeChanged: false));
    on<PrivacyAcknowledgementToggled>((event, emit) => emit(state.copyWith(accepted: event.accepted)));
    on<PrivacyAcknowledgementSubmitted>(_onSubmitted);
  }

  final PeopleApi _api;
  final AuthGateway _auth;

  Future<void> _load(Emitter<PrivacyAcknowledgementState> emit, {required bool noticeChanged}) async {
    emit(const PrivacyAcknowledgementState());
    final token = _auth.currentAccessToken;
    if (token == null) {
      emit(const PrivacyAcknowledgementState(isLoading: false, failure: 'You are not signed in.'));
      return;
    }
    try {
      final notice = await _api.fetchPrivacyNotice(token);
      emit(PrivacyAcknowledgementState(notice: notice, isLoading: false, noticeChanged: noticeChanged));
    } on PeopleApiException catch (error) {
      emit(PrivacyAcknowledgementState(isLoading: false, failure: error.message));
    }
  }

  Future<void> _onSubmitted(
    PrivacyAcknowledgementSubmitted event,
    Emitter<PrivacyAcknowledgementState> emit,
  ) async {
    final notice = state.notice;
    final token = _auth.currentAccessToken;
    if (notice == null || token == null || !state.canContinue) return;
    emit(state.copyWith(isSubmitting: true));
    try {
      await _api.acknowledgePrivacyNotice(token, notice.version);
      emit(state.copyWith(isSubmitting: false, acknowledged: true));
    } on PeopleApiException catch (error) {
      if (error.statusCode == 409) {
        await _load(emit, noticeChanged: true);
        return;
      }
      emit(state.copyWith(isSubmitting: false, submitFailure: error.message));
    }
  }
}
