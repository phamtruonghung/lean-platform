/// The SAP output claim Screen's Bloc (issue #715, ADR-0077): the pool of rows
/// a Team Leader declared in SAP, the caller's void claims, and — for a Team
/// Leader — the expired rows. Every write re-reads the pool, so the Screen shows
/// what the server now holds. A refusal is kept as the server's own `code`; the
/// Screen turns it into words.
library;

import 'package:flutter_bloc/flutter_bloc.dart';

import '../l10n/notices.dart';
import '../platform/auth_gateway.dart';
import 'production_api.dart';
import 'sap_output.dart';

sealed class SapClaimsEvent {
  const SapClaimsEvent();
}

class SapClaimsStarted extends SapClaimsEvent {
  const SapClaimsStarted();
}

class SapDateChanged extends SapClaimsEvent {
  const SapDateChanged(this.date);

  final String? date;
}

class SapShiftChanged extends SapClaimsEvent {
  const SapShiftChanged(this.shiftInstanceId);

  final String? shiftInstanceId;
}

class SapMachineChanged extends SapClaimsEvent {
  const SapMachineChanged(this.workCentre);

  final String? workCentre;
}

class SapExpiredTabChanged extends SapClaimsEvent {
  const SapExpiredTabChanged(this.expired);

  final bool expired;
}

class SapClaimRequested extends SapClaimsEvent {
  const SapClaimRequested({required this.confirmation, required this.counter});

  final String confirmation;
  final String counter;
}

class SapBatchClaimRequested extends SapClaimsEvent {
  const SapBatchClaimRequested(this.batch);

  final String batch;
}

class SapClaimRemoved extends SapClaimsEvent {
  const SapClaimRemoved(this.claimId);

  final String claimId;
}

class SapClaimReassigned extends SapClaimsEvent {
  const SapClaimReassigned({required this.claimId, required this.employeeId});

  final String claimId;
  final String employeeId;
}

class SapRowAssigned extends SapClaimsEvent {
  const SapRowAssigned({
    required this.confirmation,
    required this.counter,
    required this.employeeId,
  });

  final String confirmation;
  final String counter;
  final String employeeId;
}

class SapNoticeDismissed extends SapClaimsEvent {
  const SapNoticeDismissed();
}

enum SapClaimsStatus { loading, ready, unavailable, failure }

class SapClaimsState {
  const SapClaimsState({
    this.status = SapClaimsStatus.loading,
    this.date,
    this.shiftInstanceId,
    this.workCentre,
    this.expiredTab = false,
    this.rows = const [],
    this.shiftOptions = const [],
    this.shiftNames = const {},
    this.machineOptions = const [],
    this.expiredRows = const [],
    this.voidClaims = const [],
    this.busy = false,
    this.errorCode,
    this.errorMessage,
    this.batchResult,
  });

  final SapClaimsStatus status;

  /// Null until the person picks a day: the server then answers the previous Production day.
  final String? date;
  final String? shiftInstanceId;
  final String? workCentre;
  final bool expiredTab;
  final List<SapPoolRow> rows;
  final List<String> shiftOptions;

  /// Shift id -> name, for the ids the server named.
  final Map<String, String> shiftNames;
  final List<String> machineOptions;
  final List<SapPoolRow> expiredRows;
  final List<SapClaim> voidClaims;
  final bool busy;

  /// The refusal's `code` (or `sap_unavailable`, or [BlocNotice.sessionEnded]) and the server's own sentence.
  final String? errorCode;
  final String? errorMessage;
  final SapBatchResult? batchResult;

  /// The day the rows are for: the one picked, else the one the server answered.
  String? get shownDate =>
      date ?? (rows.isEmpty ? null : rows.first.productionDate);

  SapClaimsState copyWith({
    SapClaimsStatus? status,
    String? date,
    bool clearDate = false,
    String? shiftInstanceId,
    bool clearShift = false,
    String? workCentre,
    bool clearMachine = false,
    bool? expiredTab,
    List<SapPoolRow>? rows,
    List<String>? shiftOptions,
    Map<String, String>? shiftNames,
    List<String>? machineOptions,
    List<SapPoolRow>? expiredRows,
    List<SapClaim>? voidClaims,
    bool? busy,
    String? errorCode,
    String? errorMessage,
    bool clearError = false,
    SapBatchResult? batchResult,
    bool clearBatch = false,
  }) => SapClaimsState(
    status: status ?? this.status,
    date: clearDate ? null : (date ?? this.date),
    shiftInstanceId: clearShift
        ? null
        : (shiftInstanceId ?? this.shiftInstanceId),
    workCentre: clearMachine ? null : (workCentre ?? this.workCentre),
    expiredTab: expiredTab ?? this.expiredTab,
    rows: rows ?? this.rows,
    shiftOptions: shiftOptions ?? this.shiftOptions,
    shiftNames: shiftNames ?? this.shiftNames,
    machineOptions: machineOptions ?? this.machineOptions,
    expiredRows: expiredRows ?? this.expiredRows,
    voidClaims: voidClaims ?? this.voidClaims,
    busy: busy ?? this.busy,
    errorCode: clearError ? null : (errorCode ?? this.errorCode),
    errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    batchResult: clearBatch ? null : (batchResult ?? this.batchResult),
  );
}

class SapClaimsBloc extends Bloc<SapClaimsEvent, SapClaimsState> {
  SapClaimsBloc({
    required ProductionApi productionApi,
    required AuthGateway authGateway,
    required this.mayManage,
    DateTime Function()? clock,
  }) : _api = productionApi,
       _auth = authGateway,
       _clock = clock ?? DateTime.now,
       super(const SapClaimsState()) {
    on<SapClaimsStarted>((e, emit) => _load(emit));
    on<SapDateChanged>((e, emit) {
      emit(state.copyWith(date: e.date, clearDate: e.date == null));
      return _load(emit);
    });
    on<SapShiftChanged>((e, emit) {
      emit(
        state.copyWith(
          shiftInstanceId: e.shiftInstanceId,
          clearShift: e.shiftInstanceId == null,
        ),
      );
      return _load(emit);
    });
    on<SapMachineChanged>((e, emit) {
      emit(
        state.copyWith(
          workCentre: e.workCentre,
          clearMachine: e.workCentre == null,
        ),
      );
      return _load(emit);
    });
    on<SapExpiredTabChanged>((e, emit) {
      emit(state.copyWith(expiredTab: e.expired));
      return _load(emit);
    });
    on<SapClaimRequested>(
      (e, emit) => _write(
        emit,
        (t) => _api.claimSapRow(
          t,
          confirmation: e.confirmation,
          counter: e.counter,
        ),
      ),
    );
    on<SapBatchClaimRequested>((e, emit) async {
      final date = state.shownDate;
      if (date == null) return;
      await _write(emit, (t) async {
        final result = await _api.claimSapBatch(t, batch: e.batch, date: date);
        emit(state.copyWith(batchResult: result));
        return result;
      });
    });
    on<SapClaimRemoved>(
      (e, emit) => _write(emit, (t) => _api.removeSapClaim(t, e.claimId)),
    );
    on<SapClaimReassigned>(
      (e, emit) => _write(
        emit,
        (t) => _api.reassignSapClaim(t, e.claimId, employeeId: e.employeeId),
      ),
    );
    on<SapRowAssigned>(
      (e, emit) => _write(
        emit,
        (t) => _api.assignSapRow(
          t,
          confirmation: e.confirmation,
          counter: e.counter,
          employeeId: e.employeeId,
        ),
      ),
    );
    on<SapNoticeDismissed>(
      (e, emit) => emit(state.copyWith(clearError: true, clearBatch: true)),
    );
  }

  /// Whether the caller holds `PRD_OUTPUT_CLAIM_MANAGE`: the Team Leader's tools.
  final bool mayManage;

  final ProductionApi _api;
  final AuthGateway _auth;
  final DateTime Function() _clock;

  static String _day(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  SapClaimsState _failed(Object error, {SapClaimsStatus? otherwise}) {
    if (error is ProductionApiException) {
      final unavailable =
          error.statusCode == 503 || error.code == 'sap_unavailable';
      return state.copyWith(
        status: unavailable ? SapClaimsStatus.unavailable : otherwise,
        busy: false,
        errorCode: error.code ?? 'ERROR',
        errorMessage: error.message,
      );
    }
    throw error;
  }

  Future<void> _load(Emitter<SapClaimsState> emit) async {
    final token = _auth.currentAccessToken;
    if (token == null) {
      emit(
        state.copyWith(
          status: SapClaimsStatus.failure,
          errorCode: BlocNotice.sessionEnded,
        ),
      );
      return;
    }
    emit(state.copyWith(status: SapClaimsStatus.loading, clearError: true));
    try {
      if (state.expiredTab) {
        final to = _clock();
        final expired = await _api.fetchSapExpired(
          token,
          from: _day(to.subtract(const Duration(days: 30))),
          to: _day(to),
        );
        emit(
          state.copyWith(
            status: SapClaimsStatus.ready,
            expiredRows: expired,
            busy: false,
          ),
        );
        return;
      }
      final rows = await _api.fetchSapPool(
        token,
        date: state.date,
        shiftInstanceId: state.shiftInstanceId,
        workCentre: state.workCentre,
      );
      // The void banner is the caller's own and best-effort: a failure there must not hide the pool.
      var voids = state.voidClaims;
      try {
        voids = await _api.fetchSapVoid(token);
      } on ProductionApiException {
        // keep the previous banner
      }
      final shifts = {
        ...state.shiftOptions,
        for (final r in rows) ?r.shiftInstanceId,
      }.toList()..sort();
      final machines = {
        ...state.machineOptions,
        for (final r in rows) r.workCentre,
      }.toList()..sort();
      final names = {
        ...state.shiftNames,
        for (final r in rows)
          if (r.shiftInstanceId != null && r.shiftName != null)
            r.shiftInstanceId!: r.shiftName!,
      };
      emit(
        state.copyWith(
          status: SapClaimsStatus.ready,
          rows: rows,
          shiftNames: names,
          voidClaims: voids,
          shiftOptions: shifts,
          machineOptions: machines,
          busy: false,
        ),
      );
    } on ProductionApiException catch (error) {
      emit(_failed(error, otherwise: SapClaimsStatus.failure));
    }
  }

  /// One write, then a re-read; a refusal leaves the rows as they were, with its code.
  Future<void> _write(
    Emitter<SapClaimsState> emit,
    Future<Object?> Function(String token) write,
  ) async {
    final token = _auth.currentAccessToken;
    if (token == null) {
      emit(state.copyWith(errorCode: BlocNotice.sessionEnded));
      return;
    }
    if (state.busy) return;
    emit(state.copyWith(busy: true, clearError: true, clearBatch: true));
    try {
      await write(token);
    } on ProductionApiException catch (error) {
      emit(_failed(error));
      return;
    }
    final keep = state.batchResult;
    await _load(emit);
    if (keep != null) emit(state.copyWith(batchResult: keep));
  }
}
