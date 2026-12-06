/// The privacy notice Screen's state machine (Law 91/2025): reads the notice's
/// facts - from the signed-in endpoint when there is a session, from the public
/// one when there is not, because a visitor may read it before signing in.
library;

import 'package:flutter_bloc/flutter_bloc.dart';

import '../people_api.dart';
import '../platform/auth_gateway.dart';
import 'privacy_notice.dart';

sealed class PrivacyNoticeEvent {
  const PrivacyNoticeEvent();
}

/// The read, also what a failed read's retry dispatches.
class PrivacyNoticeStarted extends PrivacyNoticeEvent {
  const PrivacyNoticeStarted();
}

class PrivacyNoticeState {
  const PrivacyNoticeState({this.notice, this.isLoading = true, this.failure});

  final PrivacyNotice? notice;
  final bool isLoading;

  /// The read failed: the notice cannot be shown.
  final String? failure;
}

class PrivacyNoticeBloc extends Bloc<PrivacyNoticeEvent, PrivacyNoticeState> {
  PrivacyNoticeBloc({required PeopleApi peopleApi, required AuthGateway authGateway})
      : _api = peopleApi,
        _auth = authGateway,
        super(const PrivacyNoticeState()) {
    on<PrivacyNoticeStarted>(_onStarted);
  }

  final PeopleApi _api;
  final AuthGateway _auth;

  Future<void> _onStarted(PrivacyNoticeStarted event, Emitter<PrivacyNoticeState> emit) async {
    emit(const PrivacyNoticeState());
    final token = _auth.currentAccessToken;
    try {
      final notice =
          token == null ? await _api.fetchPublicPrivacyNotice() : await _api.fetchPrivacyNotice(token);
      emit(PrivacyNoticeState(notice: notice, isLoading: false));
    } on PeopleApiException catch (error) {
      emit(PrivacyNoticeState(isLoading: false, failure: error.message));
    }
  }
}
