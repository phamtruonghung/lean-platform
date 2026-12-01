/// An output declaration as the API answers it: a shift's cartons, the bags
/// scanned into them, and the summary over both. Each class mirrors one shape
/// from `backend/src/modules/production/outputs.js` (`listOutputs`, `toCarton`,
/// `toBag`) and reads it as sent — nothing here recomputes a count, a status or
/// a time the server already decided.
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
      );
}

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
    this.warehouseCode,
    this.openedAt,
    this.completedAt,
    this.openedByAccountId,
    this.openedByDisplayName,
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
  final String? warehouseCode;
  final String? openedAt;
  final String? completedAt;
  final String? openedByAccountId;
  final String? openedByDisplayName;

  bool get isComplete => status == 'complete';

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
        warehouseCode: _string(json['warehouseCode']),
        openedAt: _string(json['openedAt']),
        completedAt: _string(json['completedAt']),
        openedByAccountId: _string(json['openedByAccountId']),
        openedByDisplayName: _string(json['openedByDisplayName']),
      );
}

/// The totals across a shift's declaration, as the server summed them.
class OutputSummary {
  const OutputSummary({
    required this.cartons,
    required this.completeCartons,
    required this.expectedBags,
    required this.scannedBags,
    required this.declaredQuantity,
  });

  final int cartons;
  final int completeCartons;
  final int expectedBags;
  final int scannedBags;
  final num declaredQuantity;

  static const OutputSummary empty = OutputSummary(
    cartons: 0,
    completeCartons: 0,
    expectedBags: 0,
    scannedBags: 0,
    declaredQuantity: 0,
  );

  factory OutputSummary.fromJson(Map<String, dynamic>? json) {
    if (json == null) return empty;
    return OutputSummary(
      cartons: _int(json['cartons']),
      completeCartons: _int(json['completeCartons']),
      expectedBags: _int(json['expectedBags']),
      scannedBags: _int(json['scannedBags']),
      declaredQuantity: _num(json['declaredQuantity']) ?? 0,
    );
  }
}

/// The Section and shift instance a declaration belongs to.
class OutputShift {
  const OutputShift({
    required this.orgUnitId,
    required this.shiftInstanceId,
    required this.productionDate,
    this.startsAt,
    this.endsAt,
    this.status,
  });

  final String orgUnitId;
  final String shiftInstanceId;
  final String productionDate;
  final String? startsAt;
  final String? endsAt;
  final String? status;

  factory OutputShift.fromJson(Map<String, dynamic>? json) => OutputShift(
        orgUnitId: json?['orgUnitId']?.toString() ?? '',
        shiftInstanceId: json?['shiftInstanceId']?.toString() ?? '',
        productionDate: json?['productionDate'] as String? ?? '',
        startsAt: _string(json?['startsAt']),
        endsAt: _string(json?['endsAt']),
        status: json?['status'] as String?,
      );
}

/// One shift's declaration: its cartons, and the totals over them.
class OutputDeclaration {
  const OutputDeclaration({
    required this.shift,
    required this.cartons,
    required this.summary,
  });

  final OutputShift shift;
  final List<OutputCarton> cartons;
  final OutputSummary summary;

  /// The cartons that still owe bags, oldest first as the server ordered them.
  List<OutputCarton> get openCartons => [
        for (final carton in cartons)
          if (!carton.isComplete) carton,
      ];

  factory OutputDeclaration.fromJson(Map<String, dynamic> json) => OutputDeclaration(
        shift: OutputShift.fromJson(json['shift'] as Map<String, dynamic>?),
        cartons: [
          for (final carton in (json['cartons'] as List<dynamic>? ?? const <dynamic>[]))
            OutputCarton.fromJson(carton as Map<String, dynamic>),
        ],
        summary: OutputSummary.fromJson(json['summary'] as Map<String, dynamic>?),
      );
}

/// What a scan answered: the declaration as it now stands, the carton the scan
/// touched, and whether that scan completed it.
class OutputScanAnswer {
  const OutputScanAnswer({
    required this.declaration,
    this.cartonId,
    this.cartonComplete = false,
  });

  final OutputDeclaration declaration;
  final String? cartonId;
  final bool cartonComplete;

  factory OutputScanAnswer.fromJson(Map<String, dynamic> json) => OutputScanAnswer(
        declaration: OutputDeclaration.fromJson(json),
        cartonId: _string(json['cartonId']),
        cartonComplete: json['cartonComplete'] == true,
      );
}
