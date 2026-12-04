/// The carton QC matrix as the Screen drives it (issue #673): read one
/// production day's cartons, narrow them by shift and Section, look one up from
/// a scanned code, and read the day again every 30 seconds while the Screen is
/// on top (spec D4).
///
/// **The day is the server's.** The first read sends no `date`; the server
/// answers the plant's own today and says which day that is, and the date field
/// shows that answer. Nothing here reads the device's clock. A day the person
/// picked is sent from then on; clearing it goes back to asking the server.
///
/// **The 30-second timer is the Bloc's, and only runs while the Screen is
/// visible.** [CartonQcMatrixVisibilityChanged] tells the Bloc whether another
/// route (the detail) has covered the Screen; a covered Screen's timer is
/// cancelled and the day is read again the moment it uncovers. [close] cancels
/// it too, so a Screen that is disposed never asks again. A tick that fails
/// leaves the matrix on screen as it was: a re-read is not worth replacing a
/// good answer with an error for.
///
/// **A read that arrives late is dropped.** Each read carries a sequence
/// number; an answer for anything but the latest request is ignored, so a tick
/// that was in flight when the person changed the shift cannot overwrite the
/// shift's own answer.
///
/// **Filter options are what the server has shown.** No endpoint lists shift
/// definitions or Sections for this Screen, so the shift and Section pickers
/// offer every shift and Section any answer so far has carried, and keep them
/// when a filter narrows the next answer.
library;

import 'dart:async';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../l10n/notices.dart';
import '../platform/auth_gateway.dart';
import 'carton_qc.dart';
import 'production_api.dart';

/// How often the matrix is read again while visible.
const Duration cartonQcRefreshInterval = Duration(seconds: 30);

sealed class CartonQcMatrixEvent {
  const CartonQcMatrixEvent();
}

/// The Screen opened: the first read, with no date.
class CartonQcMatrixStarted extends CartonQcMatrixEvent {
  const CartonQcMatrixStarted();
}

/// The failure state's retry.
class CartonQcMatrixReloaded extends CartonQcMatrixEvent {
  const CartonQcMatrixReloaded();
}

/// The person picked a production day, or cleared it (null: the server's today).
class CartonQcMatrixDateChanged extends CartonQcMatrixEvent {
  const CartonQcMatrixDateChanged(this.date);

  final String? date;
}

/// The person chose a shift definition, or all of them (null).
class CartonQcMatrixShiftChosen extends CartonQcMatrixEvent {
  const CartonQcMatrixShiftChosen(this.shiftId);

  final String? shiftId;
}

/// The person chose a Section, or all of them (null).
class CartonQcMatrixSectionChosen extends CartonQcMatrixEvent {
  const CartonQcMatrixSectionChosen(this.sectionId);

  final String? sectionId;
}

/// The refresh interval elapsed. Dispatched by the Bloc's own timer.
class CartonQcMatrixRefreshed extends CartonQcMatrixEvent {
  const CartonQcMatrixRefreshed();
}

/// Whether the Screen is the route on top. False pauses the timer; true starts
/// it and reads the day again if the Screen was covered.
class CartonQcMatrixVisibilityChanged extends CartonQcMatrixEvent {
  const CartonQcMatrixVisibilityChanged({required this.visible});

  final bool visible;
}

/// One scanned code, looked up. The carton's id reaches the caller through
/// [done] (null when the lookup was refused; the refusal is then in the state).
class CartonQcLookupRequested extends CartonQcMatrixEvent {
  const CartonQcLookupRequested({required this.serial, required this.done});

  final String serial;
  final Completer<String?> done;
}

/// The person dismissed the lookup's refusal.
class CartonQcLookupDismissed extends CartonQcMatrixEvent {
  const CartonQcLookupDismissed();
}

/// A Section a tile named, as a filter option.
class CartonQcSectionOption {
  const CartonQcSectionOption({required this.id, required this.name});

  final String id;
  final String name;
}

sealed class CartonQcMatrixState {
  const CartonQcMatrixState();
}

class CartonQcMatrixLoading extends CartonQcMatrixState {
  const CartonQcMatrixLoading();
}

class CartonQcMatrixUnavailable extends CartonQcMatrixState {
  const CartonQcMatrixUnavailable({required this.message});

  final String message;
}

class CartonQcMatrixLoaded extends CartonQcMatrixState {
  const CartonQcMatrixLoaded({
    required this.matrix,
    required this.shiftOptions,
    required this.sectionOptions,
    this.pickedDate,
    this.shiftId,
    this.sectionId,
    this.lookupBusy = false,
    this.lookupRefusalCode,
    this.lookupRefusal,
  });

  final CartonQcMatrix matrix;

  /// The day the person picked, or null while the server's own today is shown.
  final String? pickedDate;
  final String? shiftId;
  final String? sectionId;
  final List<CartonQcShift> shiftOptions;
  final List<CartonQcSectionOption> sectionOptions;
  final bool lookupBusy;

  /// Why the last lookup was refused: the API's code (`SERIAL_NOT_FOUND`,
  /// `CARTON_CANCELLED`, ...) and its own sentence for a code the Screen has no
  /// words for.
  final String? lookupRefusalCode;
  final String? lookupRefusal;

  CartonQcMatrixLoaded copyWith({
    CartonQcMatrix? matrix,
    List<CartonQcShift>? shiftOptions,
    List<CartonQcSectionOption>? sectionOptions,
    bool? lookupBusy,
    bool clearRefusal = false,
    String? lookupRefusalCode,
    String? lookupRefusal,
  }) =>
      CartonQcMatrixLoaded(
        matrix: matrix ?? this.matrix,
        pickedDate: pickedDate,
        shiftId: shiftId,
        sectionId: sectionId,
        shiftOptions: shiftOptions ?? this.shiftOptions,
        sectionOptions: sectionOptions ?? this.sectionOptions,
        lookupBusy: lookupBusy ?? this.lookupBusy,
        lookupRefusalCode: clearRefusal ? null : (lookupRefusalCode ?? this.lookupRefusalCode),
        lookupRefusal: clearRefusal ? null : (lookupRefusal ?? this.lookupRefusal),
      );
}

class CartonQcMatrixBloc extends Bloc<CartonQcMatrixEvent, CartonQcMatrixState> {
  CartonQcMatrixBloc({
    required ProductionApi productionApi,
    required AuthGateway authGateway,
    this.refreshInterval = cartonQcRefreshInterval,
  })  : _api = productionApi,
        _auth = authGateway,
        super(const CartonQcMatrixLoading()) {
    on<CartonQcMatrixStarted>((event, emit) => _read(emit, showLoading: true));
    on<CartonQcMatrixReloaded>((event, emit) => _read(emit, showLoading: true));
    on<CartonQcMatrixDateChanged>((event, emit) {
      _pickedDate = event.date;
      return _read(emit);
    });
    on<CartonQcMatrixShiftChosen>((event, emit) {
      _shiftId = event.shiftId;
      return _read(emit);
    });
    on<CartonQcMatrixSectionChosen>((event, emit) {
      _sectionId = event.sectionId;
      return _read(emit);
    });
    on<CartonQcMatrixRefreshed>((event, emit) => _read(emit, quiet: true));
    on<CartonQcMatrixVisibilityChanged>(_onVisibility);
    on<CartonQcLookupRequested>(_onLookup);
    on<CartonQcLookupDismissed>((event, emit) {
      final current = state;
      if (current is CartonQcMatrixLoaded) emit(current.copyWith(clearRefusal: true));
    });
  }

  final ProductionApi _api;
  final AuthGateway _auth;

  /// How often the day is read again while the Screen is visible.
  final Duration refreshInterval;

  String? _pickedDate;
  String? _shiftId;
  String? _sectionId;
  bool _visible = true;
  bool _started = false;
  Timer? _timer;
  int _sequence = 0;
  final Map<String, CartonQcShift> _shifts = {};
  final Map<String, CartonQcSectionOption> _sections = {};

  static const String signedOutMessage = BlocNotice.sessionEnded;

  /// Reads the matrix for the filters now held. [quiet] is a tick: no loading
  /// state, and a failure leaves the screen alone.
  Future<void> _read(Emitter<CartonQcMatrixState> emit, {bool showLoading = false, bool quiet = false}) async {
    _started = true;
    final token = _auth.currentAccessToken;
    if (token == null) {
      if (!quiet) emit(const CartonQcMatrixUnavailable(message: signedOutMessage));
      return;
    }
    final mine = ++_sequence;
    if (showLoading) emit(const CartonQcMatrixLoading());
    try {
      final matrix = await _api.fetchCartonQcMatrix(
        token,
        date: _pickedDate,
        shiftId: _shiftId,
        sectionId: _sectionId,
      );
      if (mine != _sequence || isClosed) return;
      _remember(matrix);
      final current = state;
      emit(CartonQcMatrixLoaded(
        matrix: matrix,
        pickedDate: _pickedDate,
        shiftId: _shiftId,
        sectionId: _sectionId,
        shiftOptions: _shiftOptions(),
        sectionOptions: _sectionOptions(),
        // A tick must not wipe a refusal the person is still reading.
        lookupRefusalCode: current is CartonQcMatrixLoaded ? current.lookupRefusalCode : null,
        lookupRefusal: current is CartonQcMatrixLoaded ? current.lookupRefusal : null,
      ));
      _arm();
    } on ProductionApiException catch (error) {
      if (mine != _sequence || isClosed) return;
      if (quiet && state is CartonQcMatrixLoaded) return;
      emit(CartonQcMatrixUnavailable(message: error.message));
    }
  }

  void _remember(CartonQcMatrix matrix) {
    for (final tile in matrix.tiles) {
      _shifts[tile.shift.id] = tile.shift;
      final sectionId = tile.sectionId;
      if (sectionId != null) {
        _sections[sectionId] = CartonQcSectionOption(id: sectionId, name: tile.sectionName ?? sectionId);
      }
    }
    for (final group in matrix.shifts) {
      _shifts[group.shift.id] = group.shift;
    }
  }

  List<CartonQcShift> _shiftOptions() =>
      _shifts.values.toList()..sort((a, b) => a.startTime.compareTo(b.startTime));

  List<CartonQcSectionOption> _sectionOptions() =>
      _sections.values.toList()..sort((a, b) => a.name.compareTo(b.name));

  /// Starts the periodic timer when the Screen is visible and has been opened.
  void _arm() {
    if (_timer != null || !_visible || !_started || isClosed) return;
    _timer = Timer.periodic(refreshInterval, (_) {
      if (!isClosed) add(const CartonQcMatrixRefreshed());
    });
  }

  void _disarm() {
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _onVisibility(CartonQcMatrixVisibilityChanged event, Emitter<CartonQcMatrixState> emit) async {
    if (event.visible == _visible) return;
    _visible = event.visible;
    if (!_visible) {
      _disarm();
      return;
    }
    if (_started) {
      // Uncovered: what was on screen is as old as the time it was covered.
      _disarm();
      await _read(emit, quiet: true);
      _arm();
    }
  }

  Future<void> _onLookup(CartonQcLookupRequested event, Emitter<CartonQcMatrixState> emit) async {
    final current = state;
    if (current is! CartonQcMatrixLoaded || current.lookupBusy) {
      event.done.complete(null);
      return;
    }
    final token = _auth.currentAccessToken;
    if (token == null) {
      emit(current.copyWith(lookupRefusal: signedOutMessage));
      event.done.complete(null);
      return;
    }
    emit(current.copyWith(lookupBusy: true, clearRefusal: true));
    try {
      final detail = await _api.lookupCartonQc(token, event.serial);
      final after = state;
      if (after is CartonQcMatrixLoaded) emit(after.copyWith(lookupBusy: false));
      event.done.complete(detail.carton.id);
    } on ProductionApiException catch (error) {
      final after = state;
      if (after is CartonQcMatrixLoaded) {
        emit(after.copyWith(
          lookupBusy: false,
          lookupRefusalCode: error.code ?? 'LOOKUP_FAILED',
          lookupRefusal: error.message,
        ));
      }
      event.done.complete(null);
    }
  }

  @override
  Future<void> close() {
    _disarm();
    return super.close();
  }
}
