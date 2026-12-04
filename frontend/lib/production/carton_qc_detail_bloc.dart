/// One carton's QC detail as the Screen drives it (issue #673): the read of
/// `GET /carton-qc/cartons/:id`. The matrix's tile and its scan lookup both open
/// this by the carton's id, so a scanned bag reads the same body as a tapped tile.
///
/// Confirming Đạt / Không đạt and cancelling a check
/// (`ProductionApi.recordCartonQcCheck`, `.cancelCartonQcCheck`), and recording
/// or cancelling a bag measurement (`.recordBagMeasurement`,
/// `.cancelBagMeasurement`), are events on this Bloc. Every write answers a check only, so the Bloc reads the detail
/// again (without a loading flash) rather than patching its own copy; a refusal
/// rides on the loaded state for the Screen to say, after the same re-read, so a
/// 409 race shows the truth beside the message.
library;

import 'package:flutter_bloc/flutter_bloc.dart';

import '../l10n/notices.dart';
import '../platform/auth_gateway.dart';
import 'carton_qc.dart';
import 'production_api.dart';

sealed class CartonQcDetailEvent {
  const CartonQcDetailEvent();
}

/// The Screen opened for [cartonId].
class CartonQcDetailStarted extends CartonQcDetailEvent {
  const CartonQcDetailStarted({required this.cartonId});

  final String cartonId;
}

/// The failure state's retry.
class CartonQcDetailReloaded extends CartonQcDetailEvent {
  const CartonQcDetailReloaded();
}

/// The inspector confirmed the carton Đạt ([result] `pass`) or Không đạt (`fail`,
/// with a [note]).
class CartonQcCheckRecorded extends CartonQcDetailEvent {
  const CartonQcCheckRecorded({required this.result, this.note});

  final String result;
  final String? note;
}

/// The inspector cancelled the live check [checkId] with a [reason].
class CartonQcCheckCancelRequested extends CartonQcDetailEvent {
  const CartonQcCheckCancelRequested({required this.checkId, required this.reason});

  final String checkId;
  final String reason;
}

/// The inspector measured the bag whose tem carries [serial]: 2 [overlapMm] and
/// 8 [lengthMm] readings, a [result] (`pass` or `fail`) and, for a fail, a
/// [note]. On success the detail is read again; a refusal (400 `OVERLAP_INVALID`,
/// `LENGTH_INVALID`, `RESULT_INVALID`, `NOTE_REQUIRED`, or 404 for a serial that
/// is not a live bag tem) rides on [CartonQcDetailLoaded.refusal] and
/// [CartonQcDetailLoaded.refusalCode], so a dialog can stay open and say it.
class CartonQcMeasurementRecorded extends CartonQcDetailEvent {
  const CartonQcMeasurementRecorded({
    required this.serial,
    required this.overlapMm,
    required this.lengthMm,
    required this.result,
    this.note,
  });

  final String serial;
  final List<num> overlapMm;
  final List<num> lengthMm;
  final String result;
  final String? note;
}

/// The inspector cancelled the live measurement [measurementId] with a [reason].
class CartonQcMeasurementCancelRequested extends CartonQcDetailEvent {
  const CartonQcMeasurementCancelRequested({required this.measurementId, required this.reason});

  final String measurementId;
  final String reason;
}

/// The Screen has shown the write's refusal.
class CartonQcRefusalDismissed extends CartonQcDetailEvent {
  const CartonQcRefusalDismissed();
}

sealed class CartonQcDetailState {
  const CartonQcDetailState();
}

class CartonQcDetailLoading extends CartonQcDetailState {
  const CartonQcDetailLoading();
}

class CartonQcDetailUnavailable extends CartonQcDetailState {
  const CartonQcDetailUnavailable({required this.message, this.code});

  final String message;

  /// The API's code (`CARTON_CANCELLED`, `CARTON_NOT_FOUND`, ...) when it sent
  /// one, so the Screen can say it in the reader's language.
  final String? code;
}

class CartonQcDetailLoaded extends CartonQcDetailState {
  const CartonQcDetailLoaded({required this.detail, this.busy = false, this.refusal, this.refusalCode});

  final CartonQcDetail detail;

  /// A write is in flight: the controls wait for it.
  final bool busy;

  /// The server's refusal of the last write, and its code, or null.
  final String? refusal;
  final String? refusalCode;
}

class CartonQcDetailBloc extends Bloc<CartonQcDetailEvent, CartonQcDetailState> {
  CartonQcDetailBloc({required ProductionApi productionApi, required AuthGateway authGateway})
      : _api = productionApi,
        _auth = authGateway,
        super(const CartonQcDetailLoading()) {
    on<CartonQcDetailStarted>((event, emit) {
      _cartonId = event.cartonId;
      return _read(emit);
    });
    on<CartonQcDetailReloaded>((event, emit) => _read(emit));
    on<CartonQcCheckRecorded>(
      (event, emit) => _write(
        emit,
        (token, id) => _api.recordCartonQcCheck(token, id, result: event.result, note: event.note),
      ),
    );
    on<CartonQcCheckCancelRequested>(
      (event, emit) => _write(emit, (token, _) => _api.cancelCartonQcCheck(token, event.checkId, reason: event.reason)),
    );
    on<CartonQcMeasurementRecorded>(
      (event, emit) => _write(
        emit,
        (token, _) => _api.recordBagMeasurement(
          token,
          serial: event.serial,
          overlapMm: event.overlapMm,
          lengthMm: event.lengthMm,
          result: event.result,
          note: event.note,
        ),
      ),
    );
    on<CartonQcMeasurementCancelRequested>(
      (event, emit) => _write(
        emit,
        (token, _) => _api.cancelBagMeasurement(token, event.measurementId, reason: event.reason),
      ),
    );
    on<CartonQcRefusalDismissed>((event, emit) {
      final current = state;
      if (current is CartonQcDetailLoaded) emit(CartonQcDetailLoaded(detail: current.detail));
    });
  }

  final ProductionApi _api;
  final AuthGateway _auth;
  String? _cartonId;

  static const String signedOutMessage = BlocNotice.sessionEnded;

  Future<void> _read(Emitter<CartonQcDetailState> emit) async {
    final id = _cartonId;
    final token = _auth.currentAccessToken;
    if (id == null) return;
    if (token == null) {
      emit(const CartonQcDetailUnavailable(message: signedOutMessage));
      return;
    }
    emit(const CartonQcDetailLoading());
    try {
      emit(CartonQcDetailLoaded(detail: await _api.fetchCartonQcDetail(token, id)));
    } on ProductionApiException catch (error) {
      emit(CartonQcDetailUnavailable(message: error.message, code: error.code));
    }
  }

  /// One write, then the detail again. A refusal is kept on the state after the
  /// re-read, so what the Screen shows is the server's current truth.
  Future<void> _write(
    Emitter<CartonQcDetailState> emit,
    Future<Object?> Function(String token, String cartonId) send,
  ) async {
    final current = state;
    final id = _cartonId;
    final token = _auth.currentAccessToken;
    if (current is! CartonQcDetailLoaded || id == null || current.busy) return;
    if (token == null) {
      emit(const CartonQcDetailUnavailable(message: signedOutMessage));
      return;
    }
    emit(CartonQcDetailLoaded(detail: current.detail, busy: true));
    String? refusal;
    String? refusalCode;
    try {
      await send(token, id);
    } on ProductionApiException catch (error) {
      refusal = error.message;
      refusalCode = error.code;
    }
    try {
      emit(CartonQcDetailLoaded(
        detail: await _api.fetchCartonQcDetail(token, id),
        refusal: refusal,
        refusalCode: refusalCode,
      ));
    } on ProductionApiException catch (error) {
      emit(CartonQcDetailUnavailable(message: error.message, code: error.code));
    }
  }
}
