/// Output as the API answers it, credited to the Employee who produced it
/// (ADR-0071): one person's day (`GET /outputs/mine`), the Section's day per
/// person (`GET /outputs/summary`), and what a scan answers. Each class mirrors
/// one shape from `backend/src/modules/production/outputs.js` (`toCarton`,
/// `toBag`) and `output-routes.js`, and reads it as sent — nothing here
/// recomputes a count, a status or a time the server already decided.
library;

String? _string(Object? value) => value?.toString();

num? _num(Object? value) => value is num ? value : (value is String ? num.tryParse(value) : null);

int _int(Object? value) => value is num ? value.toInt() : (int.tryParse('$value') ?? 0);

/// One bag scanned into a carton: what its tem said and when it was read.
class OutputBag {
  const OutputBag({
    required this.id,
    required this.cartonId,
    required this.productCode,
    required this.batch,
    required this.uom,
    required this.labelId,
    this.quantity,
    this.scannedAt,
    this.scannedByAccountId,
    this.scannedByDisplayName,
    this.employeeId,
    this.employeeName,
  });

  final String id;
  final String cartonId;
  final String productCode;
  final String batch;
  final String uom;

  /// The identity serial the bag's own tem carried — what stops the same
  /// physical bag being counted twice.
  final String labelId;

  final num? quantity;

  /// When the bag was scanned, as the server stamped it.
  final String? scannedAt;
  final String? scannedByAccountId;
  final String? scannedByDisplayName;

  /// The Employee whose output this bag is — not the Account that scanned it.
  final String? employeeId;
  final String? employeeName;

  factory OutputBag.fromJson(Map<String, dynamic> json) => OutputBag(
        id: json['id'].toString(),
        cartonId: json['cartonId'].toString(),
        productCode: json['productCode'] as String? ?? '',
        batch: json['batch'] as String? ?? '',
        uom: json['uom'] as String? ?? '',
        labelId: json['labelId'] as String? ?? '',
        quantity: _num(json['quantity']),
        scannedAt: _string(json['scannedAt']),
        scannedByAccountId: _string(json['scannedByAccountId']),
        scannedByDisplayName: _string(json['scannedByDisplayName']),
        employeeId: _string(json['employeeId']),
        employeeName: _string(json['employeeName']),
      );
}

/// The two things a carton's bags can be (issue #663). The label carries no
/// field that says which, so the operator chooses before a carton is opened.
const String bagTypeStandard = 'standard';
const String bagTypeBigBox = 'big_box';

/// What a standard bag holds, and so the most a bag tem can print: a tem above
/// this is a carton's, at or below it a bag's (ADR-0070).
const int defaultBagSize = 100;

/// One carton and how far it has been filled.
///
/// The bag count it is measured against is the server's `expectedBags`, written
/// when the carton was opened from the quantity printed on its tem — this class
/// never divides anything, so a change to the default bag size cannot make the
/// Screen disagree with the record.
class OutputCarton {
  const OutputCarton({
    required this.id,
    required this.productCode,
    required this.batch,
    required this.uom,
    required this.labelId,
    required this.status,
    required this.expectedBags,
    required this.scannedBags,
    required this.bags,
    this.declaredQuantity,
    this.bagSize,
    this.bagType = bagTypeStandard,
    this.warehouseCode,
    this.openedAt,
    this.completedAt,
    this.openedByAccountId,
    this.openedByDisplayName,
    this.employeeId,
    this.employeeName,
    this.shiftInstanceId,
    this.cancelledAt,
    this.cancelledByDisplayName,
    this.cancelReason,
  });

  final String id;
  final String productCode;
  final String batch;
  final String uom;

  /// The identity serial the carton's own tem carried.
  final String labelId;

  /// `open` while bags are still owed, `complete` once the printed quantity is
  /// covered.
  final String status;

  final int expectedBags;
  final int scannedBags;
  final List<OutputBag> bags;

  final num? declaredQuantity;
  final num? bagSize;

  /// `standard` (bags of [bagSize] pcs) or `big_box`: one bag holds the whole
  /// carton, so the carton completes on its first bag.
  final String bagType;
  final String? warehouseCode;
  final String? openedAt;
  final String? completedAt;
  final String? openedByAccountId;
  final String? openedByDisplayName;

  /// The Employee whose output this carton is — not the Account that opened it.
  final String? employeeId;
  final String? employeeName;

  /// The shift the carton was scanned into: a day lists cartons of several, and
  /// cancelling one is addressed to its own shift.
  final String? shiftInstanceId;

  /// Set once the carton was cancelled (#648): it stays on record as history.
  final String? cancelledAt;
  final String? cancelledByDisplayName;
  final String? cancelReason;

  bool get isComplete => status == 'complete';

  bool get isCancelled => status == 'cancelled';

  bool get isBigBox => bagType == bagTypeBigBox;

  /// How much of the carton is filled, for a progress bar. A carton whose
  /// expected count is zero cannot reach here — the server refuses to open one —
  /// but a screen must not divide by it either.
  double get progress => expectedBags <= 0 ? 0 : (scannedBags / expectedBags).clamp(0, 1).toDouble();

  factory OutputCarton.fromJson(Map<String, dynamic> json) => OutputCarton(
        id: json['id'].toString(),
        productCode: json['productCode'] as String? ?? '',
        batch: json['batch'] as String? ?? '',
        uom: json['uom'] as String? ?? '',
        labelId: json['labelId'] as String? ?? '',
        status: json['status'] as String? ?? 'open',
        expectedBags: _int(json['expectedBags']),
        scannedBags: _int(json['scannedBags']),
        bags: [
          for (final bag in (json['bags'] as List<dynamic>? ?? const <dynamic>[]))
            OutputBag.fromJson(bag as Map<String, dynamic>),
        ],
        declaredQuantity: _num(json['declaredQuantity']),
        bagSize: _num(json['bagSize']),
        bagType: json['bagType'] as String? ?? bagTypeStandard,
        warehouseCode: _string(json['warehouseCode']),
        openedAt: _string(json['openedAt']),
        completedAt: _string(json['completedAt']),
        openedByAccountId: _string(json['openedByAccountId']),
        openedByDisplayName: _string(json['openedByDisplayName']),
        employeeId: _string(json['employeeId']),
        employeeName: _string(json['employeeName']),
        shiftInstanceId: _string(json['shiftInstanceId']),
        cancelledAt: _string(json['cancelledAt']),
        cancelledByDisplayName: _string(json['cancelledByDisplayName']),
        cancelReason: _string(json['cancelReason']),
      );
}

/// A shift's whole declaration as a write answers it (`cancel`): every carton of
/// the shift, cancelled ones included. The totals beside it are the server's and
/// are not read here.
class OutputDeclaration {
  const OutputDeclaration({required this.cartons});

  final List<OutputCarton> cartons;

  factory OutputDeclaration.fromJson(Map<String, dynamic> json) => OutputDeclaration(
        cartons: [
          for (final carton in (json['cartons'] as List<dynamic>? ?? const <dynamic>[]))
            OutputCarton.fromJson(carton as Map<String, dynamic>),
        ],
      );
}

/// A shift instance as the output screens name it: the Section it belongs to,
/// its production day and span, and the shift's own name.
class OutputShift {
  const OutputShift({
    required this.orgUnitId,
    required this.shiftInstanceId,
    required this.productionDate,
    this.startsAt,
    this.endsAt,
    this.status,
    this.shiftName,
  });

  final String orgUnitId;
  final String shiftInstanceId;
  final String productionDate;
  final String? startsAt;
  final String? endsAt;
  final String? status;
  final String? shiftName;

  static OutputShift? fromJsonOrNull(Object? json) =>
      json is Map<String, dynamic> ? OutputShift.fromJson(json) : null;

  factory OutputShift.fromJson(Map<String, dynamic> json) => OutputShift(
        orgUnitId: json['orgUnitId']?.toString() ?? '',
        shiftInstanceId: json['shiftInstanceId']?.toString() ?? '',
        productionDate: json['productionDate'] as String? ?? '',
        startsAt: _string(json['startsAt']),
        endsAt: _string(json['endsAt']),
        status: json['status'] as String?,
        shiftName: _string(json['shiftName']),
      );
}

/// The Section an output read was about.
class OutputSection {
  const OutputSection({required this.id, required this.code, required this.name});

  final String id;
  final String code;
  final String name;

  static OutputSection? fromJsonOrNull(Object? json) => json is Map<String, dynamic>
      ? OutputSection(
          id: json['id'].toString(),
          code: json['code'] as String? ?? '',
          name: json['name'] as String? ?? '',
        )
      : null;
}

/// The Employee an output read was about.
class OutputEmployee {
  const OutputEmployee({required this.id, required this.displayName});

  final String id;
  final String displayName;

  static OutputEmployee? fromJsonOrNull(Object? json) => json is Map<String, dynamic>
      ? OutputEmployee(id: json['id'].toString(), displayName: json['displayName'] as String? ?? '')
      : null;
}

/// A person's totals for the day, as the server summed them.
class OutputTotals {
  const OutputTotals({required this.cartons, required this.bags, required this.pcs});

  final int cartons;
  final int bags;
  final num pcs;

  static const OutputTotals empty = OutputTotals(cartons: 0, bags: 0, pcs: 0);

  factory OutputTotals.fromJson(Object? json) => json is Map<String, dynamic>
      ? OutputTotals(cartons: _int(json['cartons']), bags: _int(json['bags']), pcs: _num(json['pcs']) ?? 0)
      : empty;
}

/// One person's output for a day (`GET /outputs/mine`): their cartons, their
/// totals, the shift running now (if any) and the day's shifts for a picker.
class MyOutputs {
  const MyOutputs({
    required this.date,
    required this.section,
    required this.employee,
    required this.shift,
    required this.shifts,
    required this.cartons,
    required this.totals,
    this.canCancelCartons = false,
  });

  final String date;
  final OutputSection? section;
  final OutputEmployee? employee;

  /// Whether the Account may cancel a carton at this Section (an edit Grant
  /// there), so the page can say so before the tap. Missing means no.
  final bool canCancelCartons;

  /// The shift the server resolved as running; null when none is.
  final OutputShift? shift;
  final List<OutputShift> shifts;
  final List<OutputCarton> cartons;
  final OutputTotals totals;

  factory MyOutputs.fromJson(Map<String, dynamic> json) => MyOutputs(
        date: json['date'] as String? ?? '',
        section: OutputSection.fromJsonOrNull(json['section']),
        employee: OutputEmployee.fromJsonOrNull(json['employee']),
        shift: OutputShift.fromJsonOrNull(json['shift']),
        shifts: [
          for (final shift in (json['shifts'] as List<dynamic>? ?? const <dynamic>[]))
            OutputShift.fromJson(shift as Map<String, dynamic>),
        ],
        cartons: [
          for (final carton in (json['cartons'] as List<dynamic>? ?? const <dynamic>[]))
            OutputCarton.fromJson(carton as Map<String, dynamic>),
        ],
        totals: OutputTotals.fromJson(json['totals']),
        canCancelCartons: json['canCancelCartons'] == true,
      );
}

/// One Employee's row of the supervisor's summary.
class OutputPersonRow {
  const OutputPersonRow({
    required this.employeeId,
    required this.employeeName,
    required this.totals,
  });

  final String employeeId;
  final String employeeName;
  final OutputTotals totals;

  factory OutputPersonRow.fromJson(Map<String, dynamic> json) => OutputPersonRow(
        employeeId: json['employeeId'].toString(),
        employeeName: json['employeeName'] as String? ?? '',
        totals: OutputTotals.fromJson(json),
      );
}

/// One Org Unit a restricted summary is limited to.
class OutputScopeOrgUnit {
  const OutputScopeOrgUnit({required this.id, required this.code, required this.name});

  final String id;
  final String code;
  final String name;

  factory OutputScopeOrgUnit.fromJson(Map<String, dynamic> json) => OutputScopeOrgUnit(
        id: json['id'].toString(),
        code: json['code'] as String? ?? '',
        name: json['name'] as String? ?? '',
      );
}

/// Which people the summary covers, as the server decided: [restricted] says the
/// rows are only those whose work Org Unit is in [orgUnits]. A missing `scope`
/// reads as unrestricted.
class OutputScope {
  const OutputScope({this.restricted = false, this.orgUnits = const <OutputScopeOrgUnit>[]});

  final bool restricted;
  final List<OutputScopeOrgUnit> orgUnits;

  factory OutputScope.fromJsonOrNull(Object? json) {
    if (json is! Map<String, dynamic>) return const OutputScope();
    return OutputScope(
      restricted: json['restricted'] == true,
      orgUnits: [
        for (final unit in (json['orgUnits'] as List<dynamic>? ?? const <dynamic>[]))
          OutputScopeOrgUnit.fromJson(unit as Map<String, dynamic>),
      ],
    );
  }
}

/// A Section's day per person (`GET /outputs/summary`): one row per Employee,
/// and the rows stored before output was credited, counted apart.
class OutputByPerson {
  const OutputByPerson({
    required this.date,
    required this.shift,
    required this.rows,
    required this.unattributed,
    this.scope = const OutputScope(),
  });

  final String date;
  final OutputShift? shift;
  final List<OutputPersonRow> rows;

  /// The rows stored before output was credited; null when the summary is
  /// restricted, because those belong to nobody the caller may see.
  final OutputTotals? unattributed;
  final OutputScope scope;

  factory OutputByPerson.fromJson(Map<String, dynamic> json) => OutputByPerson(
        date: json['date'] as String? ?? '',
        shift: OutputShift.fromJsonOrNull(json['shift']),
        rows: [
          for (final row in (json['rows'] as List<dynamic>? ?? const <dynamic>[]))
            OutputPersonRow.fromJson(row as Map<String, dynamic>),
        ],
        unattributed: json['unattributed'] == null ? null : OutputTotals.fromJson(json['unattributed']),
        scope: OutputScope.fromJsonOrNull(json['scope']),
      );
}

/// What a scan answered: the carton the scan touched, as the server now holds
/// it, and whether that scan completed it. The write also answers the whole
/// shift's declaration, which this Screen does not read — it asks for the
/// person's own day again.
///
/// A carton open (`POST …/outputs`) answers `carton` and no `cartonId`; a bag
/// (`POST …/outputs/bags`) answers both. [cartonId] is therefore the answer's own
/// when it has one and the carton's otherwise, so a caller never has to know
/// which door it came through.
class OutputScanAnswer {
  const OutputScanAnswer({this.cartonId, this.cartonComplete = false, this.carton});

  final String? cartonId;
  final bool cartonComplete;

  /// The carton after the scan: its `scannedBags` and `expectedBags` are what a
  /// counter shows, never client arithmetic.
  final OutputCarton? carton;

  factory OutputScanAnswer.fromJson(Map<String, dynamic> json) {
    final raw = json['carton'];
    final carton = raw is Map<String, dynamic> ? OutputCarton.fromJson(raw) : null;
    return OutputScanAnswer(
      cartonId: _string(json['cartonId']) ?? carton?.id,
      cartonComplete: json['cartonComplete'] == true || (carton?.isComplete ?? false),
      carton: carton,
    );
  }
}
