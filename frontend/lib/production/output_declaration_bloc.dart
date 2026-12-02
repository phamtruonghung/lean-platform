/// A person's output as the Screen drives it: read their day, open a carton from
/// a scan, fill one bag from a scan, and read the Section's day per person.
///
/// **Whose output it is** (ADR-0071). An Account linked to an Employee is that
/// Employee: the server resolves the credit, and nothing here names anyone. An
/// Account with no link has the person pick themselves from the Section's
/// Employees, and that `employeeId` rides on every read and every write. The
/// Bloc learns which it is from the Account (`accountLinked`), and also from the
/// server: a 400 `EMPLOYEE_REQUIRED` on the first read means the link is not
/// there whatever the client believed, and the picker opens.
///
/// **Every scan re-reads the day.** A write answers the whole shift's
/// declaration — everybody's cartons — which is not what this Screen shows, so a
/// successful scan asks for the person's own day again and renders what the
/// record now holds. The bag count that completes a carton is the server's
/// decision, not the client's arithmetic.
///
/// A refused scan (a tem already read, a bag of another batch, a carton that is
/// already full, a colleague's carton) leaves the day on screen and puts the
/// API's own sentence in [OutputsLoaded.refusal].
library;

import 'dart:typed_data';

import 'package:flutter_bloc/flutter_bloc.dart';

import '../l10n/notices.dart';
import '../people/people.dart' show Employee;
import '../people_api.dart';
import '../platform/auth_gateway.dart';
import '../platform/file_download.dart';
import 'output_declaration.dart';
import 'production_api.dart';

sealed class OutputDeclarationEvent {
  const OutputDeclarationEvent();
}

/// The Screen opened. Everything but [accountLinked] is optional: with nothing
/// pinned it is today, the person's own Section, and the shift running now.
class OutputDeclarationStarted extends OutputDeclarationEvent {
  const OutputDeclarationStarted({
    required this.accountLinked,
    this.orgUnitId,
    this.shiftInstanceId,
    this.date,
  });

  /// Whether the signed-in Account carries an Employee link.
  final bool accountLinked;

  /// A Section pinned by the address (the board's shift row).
  final String? orgUnitId;

  /// A shift instance pinned by the address, written to instead of the running
  /// one.
  final String? shiftInstanceId;

  final String? date;
}

/// The failure state's retry: the same read again.
class OutputDeclarationReloaded extends OutputDeclarationEvent {
  const OutputDeclarationReloaded();
}

/// An Account with no Employee link chose who it is working as.
class OutputEmployeePicked extends OutputDeclarationEvent {
  const OutputEmployeePicked(this.employee);

  final OutputEmployee employee;
}

/// An Account with no Employee link wants to work as somebody else.
class OutputEmployeeCleared extends OutputDeclarationEvent {
  const OutputEmployeeCleared();
}

/// The person changed the day.
class OutputDateChanged extends OutputDeclarationEvent {
  const OutputDateChanged(this.date);

  final String? date;
}

/// No shift is running, so the person chose one of the day's.
class OutputShiftChosen extends OutputDeclarationEvent {
  const OutputShiftChosen(this.shiftInstanceId);

  final String shiftInstanceId;
}

/// A carton's tem was scanned: both symbols in one scan.
class CartonScanSubmitted extends OutputDeclarationEvent {
  const CartonScanSubmitted({required this.codes, this.bagSize});

  final List<String> codes;
  final num? bagSize;
}

/// A bag's tem was scanned, into [cartonId] or — when the Screen is not naming
/// one — the oldest open carton of the bag's mã and lô that is this person's.
class BagScanSubmitted extends OutputDeclarationEvent {
  const BagScanSubmitted({required this.codes, this.cartonId});

  final List<String> codes;
  final String? cartonId;
}

/// The "By person" tab was opened, or its day or shift changed.
class OutputSummaryRequested extends OutputDeclarationEvent {
  const OutputSummaryRequested({this.shiftInstanceId, this.keepShift = false});

  /// Narrow the summary to one shift; null is the whole day.
  final String? shiftInstanceId;

  /// Re-read with the shift filter already chosen (a new day, a retry).
  final bool keepShift;
}

/// The payroll file for the summary on screen.
class OutputCsvRequested extends OutputDeclarationEvent {
  const OutputCsvRequested();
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
    required this.accountLinked,
    this.pinnedOrgUnitId,
    this.pinnedShiftInstanceId,
    this.date,
    this.employee,
    this.mine,
    this.chosenShiftInstanceId,
    this.isMutating = false,
    this.refusal,
    this.refusalCode,
    this.completedCartonId,
    this.summary,
    this.summaryShiftInstanceId,
    this.summaryLoading = false,
    this.summaryError,
    this.csvBusy = false,
    this.csvError,
    this.csvFilename,
  });

  final bool accountLinked;
  final String? pinnedOrgUnitId;
  final String? pinnedShiftInstanceId;

  /// The day asked for; null is "the server's own": the running shift's day,
  /// else the Site's today.
  final String? date;

  /// Who an unlinked Account is working as; null until they pick.
  final OutputEmployee? employee;

  /// The person's day; null while an unlinked Account has not picked yet.
  final MyOutputs? mine;

  /// The shift the person chose because none was running.
  final String? chosenShiftInstanceId;

  final bool isMutating;

  /// Why the last scan did not land, as the API said it. Cleared by the next
  /// scan, so a refusal never outlives the act it refused.
  final String? refusal;

  /// The API's machine-readable code for [refusal] (`NO_OPEN_CARTON_FOR_EMPLOYEE`,
  /// ...), so the Screen can say it in the reader's language.
  final String? refusalCode;

  /// The carton the last scan completed, so the Screen can say so once.
  final String? completedCartonId;

  final OutputByPerson? summary;
  final String? summaryShiftInstanceId;
  final bool summaryLoading;
  final String? summaryError;

  final bool csvBusy;
  final String? csvError;

  /// The file the last export saved, so the Screen can say so once.
  final String? csvFilename;

  /// Whether the Screen is waiting for an unlinked Account to say who it is.
  bool get needsEmployee => !accountLinked && employee == null;

  /// The Section reads and writes are about: the pinned one, else the one the
  /// server resolved.
  String? get orgUnitId => pinnedOrgUnitId ?? mine?.section?.id;

  /// The shift a scan is written to: the pinned one, else the one running, else
  /// the one the person chose.
  String? get shiftInstanceId =>
      pinnedShiftInstanceId ?? mine?.shift?.shiftInstanceId ?? chosenShiftInstanceId;

  /// The day the Section's summary is read for.
  String? get summaryDate => date ?? mine?.date;

  OutputDeclarationLoaded copyWith({
    String? date,
    bool clearDate = false,
    OutputEmployee? employee,
    bool clearEmployee = false,
    MyOutputs? mine,
    bool clearMine = false,
    String? chosenShiftInstanceId,
    bool clearChosenShift = false,
    bool? isMutating,
    String? refusal,
    String? refusalCode,
    String? completedCartonId,
    bool clearRefusal = false,
    bool clearCompleted = false,
    OutputByPerson? summary,
    String? summaryShiftInstanceId,
    bool clearSummaryShift = false,
    bool? summaryLoading,
    String? summaryError,
    bool clearSummaryError = false,
    bool? csvBusy,
    String? csvError,
    String? csvFilename,
    bool clearCsv = false,
    bool clearSummary = false,
  }) =>
      OutputDeclarationLoaded(
        accountLinked: accountLinked,
        pinnedOrgUnitId: pinnedOrgUnitId,
        pinnedShiftInstanceId: pinnedShiftInstanceId,
        date: clearDate ? null : (date ?? this.date),
        employee: clearEmployee ? null : (employee ?? this.employee),
        mine: clearMine ? null : (mine ?? this.mine),
        chosenShiftInstanceId: clearChosenShift ? null : (chosenShiftInstanceId ?? this.chosenShiftInstanceId),
        isMutating: isMutating ?? this.isMutating,
        refusal: clearRefusal ? null : (refusal ?? this.refusal),
        refusalCode: clearRefusal ? null : (refusalCode ?? this.refusalCode),
        completedCartonId: clearCompleted ? null : (completedCartonId ?? this.completedCartonId),
        summary: clearSummary ? null : (summary ?? this.summary),
        summaryShiftInstanceId:
            clearSummaryShift ? null : (summaryShiftInstanceId ?? this.summaryShiftInstanceId),
        summaryLoading: summaryLoading ?? this.summaryLoading,
        summaryError: clearSummaryError ? null : (summaryError ?? this.summaryError),
        csvBusy: csvBusy ?? this.csvBusy,
        csvError: clearCsv ? null : (csvError ?? this.csvError),
        csvFilename: clearCsv ? null : (csvFilename ?? this.csvFilename),
      );
}

class OutputDeclarationBloc extends Bloc<OutputDeclarationEvent, OutputDeclarationState> {
  OutputDeclarationBloc({
    required ProductionApi productionApi,
    required PeopleApi peopleApi,
    required AuthGateway authGateway,
  })  : _api = productionApi,
        _people = peopleApi,
        _auth = authGateway,
        super(const OutputDeclarationLoading()) {
    on<OutputDeclarationStarted>(_onStarted);
    on<OutputDeclarationReloaded>(_onReloaded);
    on<OutputEmployeePicked>(_onEmployeePicked);
    on<OutputEmployeeCleared>(_onEmployeeCleared);
    on<OutputDateChanged>(_onDateChanged);
    on<OutputShiftChosen>(_onShiftChosen);
    on<CartonScanSubmitted>(_onCartonScan);
    on<BagScanSubmitted>(_onBagScan);
    on<OutputSummaryRequested>(_onSummary);
    on<OutputCsvRequested>(_onCsv);
  }

  final ProductionApi _api;
  final PeopleApi _people;
  final AuthGateway _auth;

  OutputDeclarationStarted? _started;

  /// Whether the "By person" tab has been opened, so a new day re-reads it.
  bool _summaryWanted = false;

  static const String signedOutMessage = BlocNotice.sessionEnded;

  /// What the picker offers: Employees matching [term], of the Section when one
  /// is known.
  Future<List<Employee>> searchEmployees(String term) async {
    final token = _auth.currentAccessToken;
    if (token == null) return const <Employee>[];
    final current = state;
    return _people.fetchEmployees(
      token,
      search: term,
      orgUnitId: current is OutputDeclarationLoaded ? current.orgUnitId : _started?.orgUnitId,
      limit: 11,
    );
  }

  Future<void> _onStarted(OutputDeclarationStarted event, Emitter<OutputDeclarationState> emit) async {
    _started = event;
    _summaryWanted = false;
    await _open(
      emit,
      OutputDeclarationLoaded(
        accountLinked: event.accountLinked,
        pinnedOrgUnitId: event.orgUnitId,
        pinnedShiftInstanceId: event.shiftInstanceId,
        date: event.date,
      ),
    );
  }

  Future<void> _onReloaded(OutputDeclarationReloaded event, Emitter<OutputDeclarationState> emit) async {
    final started = _started;
    if (started == null) return;
    final previous = state;
    final employee = previous is OutputDeclarationLoaded ? previous.employee : null;
    await _open(
      emit,
      OutputDeclarationLoaded(
        accountLinked: started.accountLinked,
        pinnedOrgUnitId: started.orgUnitId,
        pinnedShiftInstanceId: started.shiftInstanceId,
        date: previous is OutputDeclarationLoaded ? previous.date : started.date,
        employee: employee,
      ),
    );
  }

  Future<void> _open(Emitter<OutputDeclarationState> emit, OutputDeclarationLoaded start) async {
    if (_auth.currentAccessToken == null) {
      emit(const OutputDeclarationUnavailable(message: signedOutMessage));
      return;
    }
    emit(const OutputDeclarationLoading());
    if (start.needsEmployee) {
      // An unlinked Account has nobody to read until it says who it is.
      emit(start);
      return;
    }
    await _read(emit, start);
  }

  /// Reads the person's day into [base]. A refusal keeps nothing on screen but
  /// its message — except the one the server gives when the link is not there.
  Future<void> _read(Emitter<OutputDeclarationState> emit, OutputDeclarationLoaded base) async {
    final token = _auth.currentAccessToken;
    if (token == null) {
      emit(const OutputDeclarationUnavailable(message: signedOutMessage));
      return;
    }
    try {
      final mine = await _api.fetchMyOutputs(
        token,
        date: base.date,
        orgUnitId: base.pinnedOrgUnitId,
        employeeId: base.accountLinked ? null : base.employee?.id,
      );
      emit(base.copyWith(mine: mine));
    } on ProductionApiException catch (error) {
      if (error.code == 'EMPLOYEE_REQUIRED' && base.accountLinked) {
        // The Account has no Employee link whatever the client believed.
        _started = OutputDeclarationStarted(
          accountLinked: false,
          orgUnitId: _started?.orgUnitId,
          shiftInstanceId: _started?.shiftInstanceId,
          date: _started?.date,
        );
        emit(OutputDeclarationLoaded(
          accountLinked: false,
          pinnedOrgUnitId: base.pinnedOrgUnitId,
          pinnedShiftInstanceId: base.pinnedShiftInstanceId,
          date: base.date,
        ));
        return;
      }
      emit(OutputDeclarationUnavailable(message: error.message));
    }
  }

  Future<void> _onEmployeePicked(OutputEmployeePicked event, Emitter<OutputDeclarationState> emit) async {
    final current = state;
    if (current is! OutputDeclarationLoaded || current.accountLinked) return;
    emit(const OutputDeclarationLoading());
    await _read(
      emit,
      current.copyWith(employee: event.employee, clearRefusal: true, clearCompleted: true, clearSummary: true),
    );
    if (_summaryWanted) add(OutputSummaryRequested(shiftInstanceId: current.summaryShiftInstanceId, keepShift: true));
  }

  void _onEmployeeCleared(OutputEmployeeCleared event, Emitter<OutputDeclarationState> emit) {
    final current = state;
    if (current is! OutputDeclarationLoaded || current.accountLinked) return;
    emit(current.copyWith(
      clearEmployee: true,
      clearMine: true,
      clearSummary: true,
      clearRefusal: true,
      clearCompleted: true,
      clearChosenShift: true,
      clearCsv: true,
    ));
  }

  Future<void> _onDateChanged(OutputDateChanged event, Emitter<OutputDeclarationState> emit) async {
    final current = state;
    if (current is! OutputDeclarationLoaded) return;
    final next = current.copyWith(
      date: event.date,
      clearDate: event.date == null,
      clearChosenShift: true,
      clearRefusal: true,
      clearCompleted: true,
      clearSummary: true,
      clearSummaryShift: true,
      clearCsv: true,
    );
    if (next.needsEmployee) {
      emit(next);
      return;
    }
    emit(const OutputDeclarationLoading());
    await _read(emit, next);
    if (_summaryWanted) add(const OutputSummaryRequested());
  }

  void _onShiftChosen(OutputShiftChosen event, Emitter<OutputDeclarationState> emit) {
    final current = state;
    if (current is! OutputDeclarationLoaded) return;
    emit(current.copyWith(chosenShiftInstanceId: event.shiftInstanceId));
  }

  Future<void> _onCartonScan(CartonScanSubmitted event, Emitter<OutputDeclarationState> emit) =>
      _scan(emit, (token, loaded) => _api.openOutputCarton(
            token,
            loaded.orgUnitId!,
            loaded.shiftInstanceId!,
            codes: event.codes,
            bagSize: event.bagSize,
            employeeId: loaded.accountLinked ? null : loaded.employee?.id,
          ));

  Future<void> _onBagScan(BagScanSubmitted event, Emitter<OutputDeclarationState> emit) =>
      _scan(emit, (token, loaded) => _api.scanOutputBag(
            token,
            loaded.orgUnitId!,
            loaded.shiftInstanceId!,
            codes: event.codes,
            cartonId: event.cartonId,
            employeeId: loaded.accountLinked ? null : loaded.employee?.id,
          ));

  Future<void> _scan(
    Emitter<OutputDeclarationState> emit,
    Future<OutputScanAnswer> Function(String token, OutputDeclarationLoaded loaded) send,
  ) async {
    final current = state;
    if (current is! OutputDeclarationLoaded || current.isMutating) return;
    // Nothing to write to: no Section resolved, or no shift to put it in.
    if (current.orgUnitId == null || current.shiftInstanceId == null || current.needsEmployee) return;

    final token = _auth.currentAccessToken;
    if (token == null) {
      emit(current.copyWith(refusal: signedOutMessage));
      return;
    }

    emit(current.copyWith(isMutating: true, clearRefusal: true, clearCompleted: true));
    final OutputScanAnswer answer;
    try {
      answer = await send(token, current);
    } on ProductionApiException catch (error) {
      // The day on screen is still the server's last word, so it stays; only
      // the refusal is new.
      emit(current.copyWith(isMutating: false, refusal: error.message, refusalCode: error.code));
      return;
    }
    try {
      final mine = await _api.fetchMyOutputs(
        token,
        date: current.date,
        orgUnitId: current.pinnedOrgUnitId,
        employeeId: current.accountLinked ? null : current.employee?.id,
      );
      emit(current.copyWith(
        mine: mine,
        isMutating: false,
        completedCartonId: answer.cartonComplete ? answer.cartonId : null,
        clearSummary: true,
      ));
    } on ProductionApiException catch (error) {
      emit(current.copyWith(isMutating: false, refusal: error.message));
    }
    if (_summaryWanted) add(OutputSummaryRequested(shiftInstanceId: current.summaryShiftInstanceId, keepShift: true));
  }

  Future<void> _onSummary(OutputSummaryRequested event, Emitter<OutputDeclarationState> emit) async {
    _summaryWanted = true;
    final current = state;
    if (current is! OutputDeclarationLoaded) return;
    final orgUnitId = current.orgUnitId;
    final date = current.summaryDate;
    final shiftId = event.keepShift ? current.summaryShiftInstanceId : event.shiftInstanceId;
    if (orgUnitId == null || date == null) return;
    final token = _auth.currentAccessToken;
    if (token == null) {
      emit(current.copyWith(summaryError: signedOutMessage));
      return;
    }
    emit(current.copyWith(
      summaryLoading: true,
      clearSummaryError: true,
      clearCsv: true,
      summaryShiftInstanceId: shiftId,
      clearSummaryShift: shiftId == null,
    ));
    try {
      final summary = await _api.fetchOutputSummary(
        token,
        orgUnitId: orgUnitId,
        date: date,
        shiftInstanceId: shiftId,
      );
      final latest = state;
      if (latest is! OutputDeclarationLoaded) return;
      emit(latest.copyWith(summary: summary, summaryLoading: false));
    } on ProductionApiException catch (error) {
      final latest = state;
      if (latest is! OutputDeclarationLoaded) return;
      emit(latest.copyWith(summaryLoading: false, summaryError: error.message));
    }
  }

  Future<void> _onCsv(OutputCsvRequested event, Emitter<OutputDeclarationState> emit) async {
    final current = state;
    if (current is! OutputDeclarationLoaded || current.csvBusy) return;
    final orgUnitId = current.orgUnitId;
    final date = current.summaryDate;
    final token = _auth.currentAccessToken;
    if (orgUnitId == null || date == null || token == null) return;
    emit(current.copyWith(csvBusy: true, clearCsv: true));
    try {
      final bytes = await _api.fetchOutputSummaryCsv(
        token,
        orgUnitId: orgUnitId,
        date: date,
        shiftInstanceId: current.summaryShiftInstanceId,
      );
      final filename = 'output-by-person-$date.csv';
      await fileDownloader(filename, Uint8List.fromList(bytes), 'text/csv;charset=utf-8');
      final latest = state;
      if (latest is OutputDeclarationLoaded) emit(latest.copyWith(csvBusy: false, csvFilename: filename));
    } on ProductionApiException catch (error) {
      final latest = state;
      if (latest is OutputDeclarationLoaded) emit(latest.copyWith(csvBusy: false, csvError: error.message));
    }
  }
}
