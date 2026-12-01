/// A shift's output declaration as the Screen drives it: read it, open a carton
/// from a scan, fill one bag from a scan.
///
/// Every scan answers with the whole declaration re-read — the server's own
/// counts, statuses and times — so the Screen re-renders from what the record
/// now holds rather than patching its copy. That is the same rule
/// `SectionBoardBloc` follows for an acknowledgement, and for the same reason:
/// the bag count that completes a carton is the server's decision, not the
/// client's arithmetic.
///
/// A refused scan (a tem already read, a bag of another batch, a carton that is
/// already full) leaves the declaration on screen and puts the API's own
/// sentence in [OutputDeclarationLoaded.refusal]: the person holding the tem is
/// told which tem was refused and why, in the words the record was refused in.
library;

import 'package:flutter_bloc/flutter_bloc.dart';

import '../l10n/notices.dart';
import '../platform/auth_gateway.dart';
import 'output_declaration.dart';
import 'production_api.dart';

sealed class OutputDeclarationEvent {
  const OutputDeclarationEvent();
}

class OutputDeclarationStarted extends OutputDeclarationEvent {
  const OutputDeclarationStarted({required this.orgUnitId, required this.shiftInstanceId});

  final String orgUnitId;
  final String shiftInstanceId;
}

/// A carton's tem was scanned: both symbols in one scan.
class CartonScanSubmitted extends OutputDeclarationEvent {
  const CartonScanSubmitted({required this.codes, this.bagSize});

  final List<String> codes;
  final num? bagSize;
}

/// A bag's tem was scanned, into [cartonId] or — when the Screen is not naming
/// one — the oldest open carton of the bag's mã and lô.
class BagScanSubmitted extends OutputDeclarationEvent {
  const BagScanSubmitted({required this.codes, this.cartonId});

  final List<String> codes;
  final String? cartonId;
}

sealed class OutputDeclarationState {
  const OutputDeclarationState();
}

class OutputDeclarationLoading extends OutputDeclarationState {
  const OutputDeclarationLoading();
}

class OutputDeclarationUnavailable extends OutputDeclarationState {
  const OutputDeclarationUnavailable({required this.message});

  final String message;
}

class OutputDeclarationLoaded extends OutputDeclarationState {
  const OutputDeclarationLoaded({
    required this.declaration,
    this.isMutating = false,
    this.refusal,
    this.completedCartonId,
  });

  final OutputDeclaration declaration;
  final bool isMutating;

  /// Why the last scan did not land, as the API said it. Cleared by the next
  /// scan, so a refusal never outlives the act it refused.
  final String? refusal;

  /// The carton the last scan completed, so the Screen can say so once. Null
  /// after any other scan.
  final String? completedCartonId;

  OutputDeclarationLoaded copyWith({
    OutputDeclaration? declaration,
    bool? isMutating,
    String? refusal,
    String? completedCartonId,
    bool clearRefusal = false,
    bool clearCompleted = false,
  }) =>
      OutputDeclarationLoaded(
        declaration: declaration ?? this.declaration,
        isMutating: isMutating ?? this.isMutating,
        refusal: clearRefusal ? null : (refusal ?? this.refusal),
        completedCartonId: clearCompleted ? null : (completedCartonId ?? this.completedCartonId),
      );
}

class OutputDeclarationBloc extends Bloc<OutputDeclarationEvent, OutputDeclarationState> {
  OutputDeclarationBloc({required ProductionApi productionApi, required AuthGateway authGateway})
      : _api = productionApi,
        _auth = authGateway,
        super(const OutputDeclarationLoading()) {
    on<OutputDeclarationStarted>(_onStarted);
    on<CartonScanSubmitted>(_onCartonScan);
    on<BagScanSubmitted>(_onBagScan);
  }

  final ProductionApi _api;
  final AuthGateway _auth;

  String? _orgUnitId;
  String? _shiftInstanceId;

  static const String signedOutMessage = BlocNotice.sessionEnded;

  Future<void> _onStarted(OutputDeclarationStarted event, Emitter<OutputDeclarationState> emit) async {
    _orgUnitId = event.orgUnitId;
    _shiftInstanceId = event.shiftInstanceId;
    final token = _auth.currentAccessToken;
    if (token == null) {
      emit(const OutputDeclarationUnavailable(message: signedOutMessage));
      return;
    }
    emit(const OutputDeclarationLoading());
    try {
      emit(OutputDeclarationLoaded(
        declaration: await _api.fetchOutputs(token, event.orgUnitId, event.shiftInstanceId),
      ));
    } on ProductionApiException catch (error) {
      emit(OutputDeclarationUnavailable(message: error.message));
    }
  }

  Future<void> _onCartonScan(CartonScanSubmitted event, Emitter<OutputDeclarationState> emit) =>
      _scan(emit, (token, orgUnitId, shiftInstanceId) => _api.openOutputCarton(
            token,
            orgUnitId,
            shiftInstanceId,
            codes: event.codes,
            bagSize: event.bagSize,
          ));

  Future<void> _onBagScan(BagScanSubmitted event, Emitter<OutputDeclarationState> emit) =>
      _scan(emit, (token, orgUnitId, shiftInstanceId) => _api.scanOutputBag(
            token,
            orgUnitId,
            shiftInstanceId,
            codes: event.codes,
            cartonId: event.cartonId,
          ));

  Future<void> _scan(
    Emitter<OutputDeclarationState> emit,
    Future<OutputScanAnswer> Function(String token, String orgUnitId, String shiftInstanceId) send,
  ) async {
    final current = state;
    if (current is! OutputDeclarationLoaded || current.isMutating) return;

    final token = _auth.currentAccessToken;
    if (token == null) {
      emit(current.copyWith(refusal: signedOutMessage));
      return;
    }

    emit(current.copyWith(isMutating: true, clearRefusal: true, clearCompleted: true));
    try {
      final answer = await send(token, _orgUnitId!, _shiftInstanceId!);
      emit(OutputDeclarationLoaded(
        declaration: answer.declaration,
        completedCartonId: answer.cartonComplete ? answer.cartonId : null,
      ));
    } on ProductionApiException catch (error) {
      // The declaration on screen is still the server's last word, so it stays;
      // only the refusal is new.
      emit(current.copyWith(isMutating: false, refusal: error.message));
    }
  }
}
