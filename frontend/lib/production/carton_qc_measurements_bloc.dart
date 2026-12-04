/// The bag measurement list as the Screen drives it (issue #674): the
/// measurements of a window of days, narrowed by product code and batch, and the
/// same list as a CSV file.
///
/// **The window opens on the server's today.** `GET /carton-qc/measurements`
/// refuses a request with neither date, so the first thing the Bloc does is ask
/// for the matrix without a date, as [CartonQcMatrixBloc] does, and take the day
/// the server answers with for both ends of the window. Nothing here reads the
/// device's clock.
///
/// **A read that arrives late is dropped.** Each read carries a sequence number;
/// an answer for anything but the latest request is ignored, so typing a batch
/// letter by letter cannot leave the list showing an earlier letter's rows.
///
/// **The CSV is the list the person is looking at.** It is requested with the
/// filters now held and saved through [fileDownloader] as
/// `bag-measurements-<from>-<to>.csv`.
library;

import 'dart:typed_data';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../l10n/notices.dart';
import '../platform/auth_gateway.dart';
import '../platform/file_download.dart';
import 'carton_qc.dart';
import 'production_api.dart';

sealed class CartonQcMeasurementsEvent {
  const CartonQcMeasurementsEvent();
}

/// The Screen opened: learn the server's today, then read that day.
class CartonQcMeasurementsStarted extends CartonQcMeasurementsEvent {
  const CartonQcMeasurementsStarted();
}

/// The failure state's retry.
class CartonQcMeasurementsReloaded extends CartonQcMeasurementsEvent {
  const CartonQcMeasurementsReloaded();
}

/// The person picked the first day of the window.
class CartonQcMeasurementsFromChanged extends CartonQcMeasurementsEvent {
  const CartonQcMeasurementsFromChanged(this.date);

  final String? date;
}

/// The person picked the last day of the window.
class CartonQcMeasurementsToChanged extends CartonQcMeasurementsEvent {
  const CartonQcMeasurementsToChanged(this.date);

  final String? date;
}

/// The person typed a product code (empty: every product).
class CartonQcMeasurementsProductChanged extends CartonQcMeasurementsEvent {
  const CartonQcMeasurementsProductChanged(this.productCode);

  final String productCode;
}

/// The person typed a batch (empty: every batch).
class CartonQcMeasurementsBatchChanged extends CartonQcMeasurementsEvent {
  const CartonQcMeasurementsBatchChanged(this.batch);

  final String batch;
}

/// The person asked for the list as a CSV file.
class CartonQcMeasurementsCsvRequested extends CartonQcMeasurementsEvent {
  const CartonQcMeasurementsCsvRequested();
}

sealed class CartonQcMeasurementsState {
  const CartonQcMeasurementsState();
}

class CartonQcMeasurementsLoading extends CartonQcMeasurementsState {
  const CartonQcMeasurementsLoading();
}

class CartonQcMeasurementsUnavailable extends CartonQcMeasurementsState {
  const CartonQcMeasurementsUnavailable({required this.message});

  final String message;
}

class CartonQcMeasurementsLoaded extends CartonQcMeasurementsState {
  const CartonQcMeasurementsLoaded({
    required this.from,
    required this.to,
    required this.productCode,
    required this.batch,
    required this.rows,
    this.listError,
    this.csvBusy = false,
    this.csvError,
    this.csvFilename,
  });

  final String? from;
  final String? to;
  final String productCode;
  final String batch;
  final List<CartonQcMeasurementRow> rows;

  /// Why the last read of the list failed; the rows are then the previous ones.
  final String? listError;
  final bool csvBusy;
  final String? csvError;

  /// The file the last CSV was saved as.
  final String? csvFilename;

  CartonQcMeasurementsLoaded copyWith({
    List<CartonQcMeasurementRow>? rows,
    bool clearListError = false,
    String? listError,
    bool? csvBusy,
    bool clearCsv = false,
    String? csvError,
    String? csvFilename,
  }) =>
      CartonQcMeasurementsLoaded(
        from: from,
        to: to,
        productCode: productCode,
        batch: batch,
        rows: rows ?? this.rows,
        listError: clearListError ? null : (listError ?? this.listError),
        csvBusy: csvBusy ?? this.csvBusy,
        csvError: clearCsv ? null : (csvError ?? this.csvError),
        csvFilename: clearCsv ? null : (csvFilename ?? this.csvFilename),
      );
}

class CartonQcMeasurementsBloc extends Bloc<CartonQcMeasurementsEvent, CartonQcMeasurementsState> {
  CartonQcMeasurementsBloc({required ProductionApi productionApi, required AuthGateway authGateway})
      : _api = productionApi,
        _auth = authGateway,
        super(const CartonQcMeasurementsLoading()) {
    on<CartonQcMeasurementsStarted>(_onStarted);
    on<CartonQcMeasurementsReloaded>((event, emit) => _onStarted(const CartonQcMeasurementsStarted(), emit));
    on<CartonQcMeasurementsFromChanged>((event, emit) {
      _from = event.date;
      return _read(emit);
    });
    on<CartonQcMeasurementsToChanged>((event, emit) {
      _to = event.date;
      return _read(emit);
    });
    on<CartonQcMeasurementsProductChanged>((event, emit) {
      _productCode = event.productCode;
      return _read(emit);
    });
    on<CartonQcMeasurementsBatchChanged>((event, emit) {
      _batch = event.batch;
      return _read(emit);
    });
    on<CartonQcMeasurementsCsvRequested>(_onCsv);
  }

  final ProductionApi _api;
  final AuthGateway _auth;

  String? _from;
  String? _to;
  String _productCode = '';
  String _batch = '';
  int _sequence = 0;

  static const String signedOutMessage = BlocNotice.sessionEnded;

  Future<void> _onStarted(CartonQcMeasurementsStarted event, Emitter<CartonQcMeasurementsState> emit) async {
    final token = _auth.currentAccessToken;
    if (token == null) {
      emit(const CartonQcMeasurementsUnavailable(message: signedOutMessage));
      return;
    }
    final mine = ++_sequence;
    emit(const CartonQcMeasurementsLoading());
    try {
      // The server's today: the matrix answers it when no date is sent.
      final matrix = await _api.fetchCartonQcMatrix(token);
      if (mine != _sequence || isClosed) return;
      _from = matrix.date;
      _to = matrix.date;
    } on ProductionApiException catch (error) {
      if (mine != _sequence || isClosed) return;
      emit(CartonQcMeasurementsUnavailable(message: error.message));
      return;
    }
    await _read(emit, firstRead: true);
  }

  /// Reads the list for the filters now held. A failure on the first read is the
  /// failure state; on a later one the previous rows stay, with the reason.
  Future<void> _read(Emitter<CartonQcMeasurementsState> emit, {bool firstRead = false}) async {
    final token = _auth.currentAccessToken;
    if (token == null) {
      emit(const CartonQcMeasurementsUnavailable(message: signedOutMessage));
      return;
    }
    final previous = state;
    final mine = ++_sequence;
    // The filters the person just set show at once, over the rows they replace.
    if (previous is CartonQcMeasurementsLoaded) {
      emit(CartonQcMeasurementsLoaded(
        from: _from,
        to: _to,
        productCode: _productCode,
        batch: _batch,
        rows: previous.rows,
      ));
    }
    try {
      final rows = await _api.fetchBagMeasurements(
        token,
        from: _from,
        to: _to,
        productCode: _productCode,
        batch: _batch,
      );
      if (mine != _sequence || isClosed) return;
      emit(CartonQcMeasurementsLoaded(
        from: _from,
        to: _to,
        productCode: _productCode,
        batch: _batch,
        rows: rows,
      ));
    } on ProductionApiException catch (error) {
      if (mine != _sequence || isClosed) return;
      if (firstRead || previous is! CartonQcMeasurementsLoaded) {
        emit(CartonQcMeasurementsUnavailable(message: error.message));
        return;
      }
      emit(CartonQcMeasurementsLoaded(
        from: _from,
        to: _to,
        productCode: _productCode,
        batch: _batch,
        rows: previous.rows,
        listError: error.message,
      ));
    }
  }

  Future<void> _onCsv(CartonQcMeasurementsCsvRequested event, Emitter<CartonQcMeasurementsState> emit) async {
    final current = state;
    if (current is! CartonQcMeasurementsLoaded || current.csvBusy || current.rows.isEmpty) return;
    final token = _auth.currentAccessToken;
    if (token == null) {
      emit(current.copyWith(csvError: signedOutMessage));
      return;
    }
    emit(current.copyWith(csvBusy: true, clearCsv: true));
    try {
      final bytes = await _api.fetchBagMeasurementsCsv(
        token,
        from: current.from,
        to: current.to,
        productCode: current.productCode,
        batch: current.batch,
      );
      final filename = 'bag-measurements-${current.from ?? ''}-${current.to ?? ''}.csv';
      await fileDownloader(filename, Uint8List.fromList(bytes), 'text/csv');
      final latest = state;
      if (latest is CartonQcMeasurementsLoaded) emit(latest.copyWith(csvBusy: false, csvFilename: filename));
    } on ProductionApiException catch (error) {
      final latest = state;
      if (latest is CartonQcMeasurementsLoaded) emit(latest.copyWith(csvBusy: false, csvError: error.message));
    }
  }
}
