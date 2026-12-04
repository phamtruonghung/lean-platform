/// The carton QC check as the API answers it (issue #673, spec
/// `docs/specs/carton-qc-check.md`): the matrix of cartons an inspector reads
/// (`GET /carton-qc/cartons`), and one carton's detail (`GET /carton-qc/cartons/:id`
/// and `GET /carton-qc/lookup`). Each class mirrors one shape from
/// `backend/src/modules/production/carton-qc.js` (`listMatrix`, `getCartonDetail`,
/// `toCheck`, `toMeasurement`) and reads it as sent: nothing here counts a bag,
/// decides a colour or compares two times the server already settled.
///
/// **Words are not here.** A carton's `status` (`open`, `complete`), a check's
/// `result` (`pass`, `fail`) and a check's `status` (`live`, `cancelled`) are
/// codes; what they read as in either language is `carton_qc_vocabulary.dart`
/// (ADR-0062).
library;

String? _string(Object? value) => value?.toString();

num? _num(Object? value) => value is num ? value : (value is String ? num.tryParse(value) : null);

int _int(Object? value) => value is num ? value.toInt() : (int.tryParse('$value') ?? 0);

/// A shift **definition** (not one day's instance), as a tile and a matrix group
/// carry it: the name the floor knows it by and the clock it starts at.
class CartonQcShift {
  const CartonQcShift({required this.id, required this.name, required this.startTime});

  final String id;
  final String name;

  /// `HH:mm`.
  final String startTime;

  factory CartonQcShift.fromJson(Map<String, dynamic> json) => CartonQcShift(
        id: json['id'].toString(),
        name: json['name'] as String? ?? '',
        startTime: json['startTime'] as String? ?? '',
      );
}

/// One carton as the matrix draws it: a tile.
class CartonQcTile {
  const CartonQcTile({
    required this.id,
    required this.productCode,
    required this.batch,
    required this.scannedBags,
    required this.expectedBags,
    required this.status,
    required this.shift,
    this.openedAt,
    this.productionDate,
    this.shiftInstanceId,
    this.sectionId,
    this.sectionName,
    this.qc,
    this.hasMeasurement = false,
  });

  final String id;

  /// Mã hàng.
  final String productCode;

  /// Lô.
  final String batch;
  final int scannedBags;
  final int expectedBags;

  /// `open` (not yet full), `complete` (full) or `cancelled`. The server never
  /// sends a cancelled one; [CartonQcMatrix.fromJson] drops it all the same.
  final String status;
  final CartonQcShift shift;
  final String? openedAt;

  /// `YYYY-MM-DD`: the production day of the shift the carton was opened in.
  final String? productionDate;
  final String? shiftInstanceId;
  final String? sectionId;
  final String? sectionName;

  /// The result of the carton's live QC check, `pass` or `fail`, or null when
  /// it has none.
  final String? qc;

  /// Whether the carton has a live bag measurement (the ruler).
  final bool hasMeasurement;

  bool get isCancelled => status == cartonQcCancelled;
  bool get isComplete => status == cartonQcComplete;

  factory CartonQcTile.fromJson(Map<String, dynamic> json) => CartonQcTile(
        id: json['id'].toString(),
        productCode: json['productCode'] as String? ?? '',
        batch: json['batch'] as String? ?? '',
        scannedBags: _int(json['scannedBags']),
        expectedBags: _int(json['expectedBags']),
        status: json['status'] as String? ?? cartonQcOpen,
        shift: CartonQcShift.fromJson(json['shift'] as Map<String, dynamic>? ?? const {'id': ''}),
        openedAt: _string(json['openedAt']),
        productionDate: _string(json['productionDate']),
        shiftInstanceId: _string(json['shiftInstanceId']),
        sectionId: _string(json['sectionId']),
        sectionName: _string(json['sectionName']),
        qc: _string(json['qc']),
        hasMeasurement: json['hasMeasurement'] == true,
      );
}

/// The carton statuses, check results and check statuses the API sends.
const String cartonQcOpen = 'open';
const String cartonQcComplete = 'complete';
const String cartonQcCancelled = 'cancelled';
const String cartonQcPass = 'pass';
const String cartonQcFail = 'fail';
const String cartonQcCheckLive = 'live';
const String cartonQcCheckCancelled = 'cancelled';

/// One shift's cartons on the day, in the server's order.
class CartonQcShiftGroup {
  const CartonQcShiftGroup({required this.shift, required this.cartons});

  final CartonQcShift shift;
  final List<CartonQcTile> cartons;

  factory CartonQcShiftGroup.fromJson(Map<String, dynamic> json) => CartonQcShiftGroup(
        shift: CartonQcShift.fromJson(json['shift'] as Map<String, dynamic>),
        cartons: _tiles(json['cartons']),
      );
}

/// Cancelled cartons never render, so they are dropped on the way in rather
/// than at every place a tile is drawn.
List<CartonQcTile> _tiles(Object? raw) => [
      for (final tile in raw as List<dynamic>? ?? const [])
        if ((tile as Map<String, dynamic>)['status'] != cartonQcCancelled) CartonQcTile.fromJson(tile),
    ];

/// The matrix of one production day (`GET /carton-qc/cartons`).
class CartonQcMatrix {
  const CartonQcMatrix({required this.date, required this.carryOver, required this.shifts});

  /// The production day the server answered for: the one asked for, or the
  /// plant's today when none was sent. The date field shows this, never the
  /// device's clock.
  final String date;

  /// Still-open cartons of earlier production days.
  final List<CartonQcTile> carryOver;
  final List<CartonQcShiftGroup> shifts;

  /// Every tile on the matrix, carry-over first.
  Iterable<CartonQcTile> get tiles sync* {
    yield* carryOver;
    for (final group in shifts) {
      yield* group.cartons;
    }
  }

  factory CartonQcMatrix.fromJson(Map<String, dynamic> json) => CartonQcMatrix(
        date: json['date'] as String? ?? '',
        carryOver: _tiles(json['carryOver']),
        shifts: [
          for (final group in json['shifts'] as List<dynamic>? ?? const [])
            CartonQcShiftGroup.fromJson(group as Map<String, dynamic>),
        ],
      );
}

/// The carton a detail is about (`detail.carton`).
class CartonQcCarton {
  const CartonQcCarton({
    required this.id,
    required this.productCode,
    required this.batch,
    required this.expectedBags,
    required this.scannedBags,
    required this.status,
    this.orgUnitId,
    this.shiftInstanceId,
    this.declaredQuantity,
    this.uom,
    this.openedAt,
    this.completedAt,
    this.openedByAccountId,
    this.openedByName,
  });

  final String id;
  final String? orgUnitId;
  final String? shiftInstanceId;
  final String productCode;
  final String batch;
  final num? declaredQuantity;
  final String? uom;
  final int expectedBags;
  final int scannedBags;

  /// `open` or `complete`; a cancelled carton is refused 409 `CARTON_CANCELLED`
  /// and never reaches here.
  final String status;
  final String? openedAt;
  final String? completedAt;
  final String? openedByAccountId;
  final String? openedByName;

  bool get isComplete => status == cartonQcComplete;

  factory CartonQcCarton.fromJson(Map<String, dynamic> json) => CartonQcCarton(
        id: json['id'].toString(),
        orgUnitId: _string(json['orgUnitId']),
        shiftInstanceId: _string(json['shiftInstanceId']),
        productCode: json['productCode'] as String? ?? '',
        batch: json['batch'] as String? ?? '',
        declaredQuantity: _num(json['declaredQuantity']),
        uom: _string(json['uom']),
        expectedBags: _int(json['expectedBags']),
        scannedBags: _int(json['scannedBags']),
        status: json['status'] as String? ?? cartonQcOpen,
        openedAt: _string(json['openedAt']),
        completedAt: _string(json['completedAt']),
        openedByAccountId: _string(json['openedByAccountId']),
        openedByName: _string(json['openedByName']),
      );
}

/// One bag of a carton (`detail.bags`). The server currently sends live bags
/// only (`cancelled_at IS NULL` in `getCartonDetail`), so [isCancelled] is false
/// today; a `cancelledAt` or `status: cancelled` it may send later is drawn as
/// cancelled rather than dropped.
class CartonQcBag {
  const CartonQcBag({
    required this.id,
    required this.serial,
    this.quantity,
    this.uom,
    this.scannedAt,
    this.scannedByAccountId,
    this.scannedByName,
    this.employeeId,
    this.employeeName,
    this.status,
    this.cancelledAt,
  });

  final String id;

  /// The identity serial the bag's own tem carried.
  final String serial;
  final num? quantity;
  final String? uom;
  final String? scannedAt;
  final String? scannedByAccountId;
  final String? scannedByName;

  /// The Employee credited with the bag, and their name.
  final String? employeeId;
  final String? employeeName;

  /// Optional: absent means live.
  final String? status;
  final String? cancelledAt;

  bool get isCancelled => cancelledAt != null || status == cartonQcCancelled;

  factory CartonQcBag.fromJson(Map<String, dynamic> json) => CartonQcBag(
        id: json['id'].toString(),
        serial: json['serial'] as String? ?? '',
        quantity: _num(json['quantity']),
        uom: _string(json['uom']),
        scannedAt: _string(json['scannedAt']),
        scannedByAccountId: _string(json['scannedByAccountId']),
        scannedByName: _string(json['scannedByName']),
        employeeId: _string(json['employeeId']),
        employeeName: _string(json['employeeName']),
        status: _string(json['status']),
        cancelledAt: _string(json['cancelledAt']),
      );
}

/// One QC confirmation of a carton, live or cancelled (`toCheck`). A cancelled
/// one stays on the record with who cancelled it, when and why (D3).
class CartonQcCheck {
  const CartonQcCheck({
    required this.id,
    required this.cartonId,
    required this.result,
    required this.status,
    this.note,
    this.checkedAt,
    this.checkedByAccountId,
    this.checkedByName,
    this.cancelledAt,
    this.cancelledByAccountId,
    this.cancelledByName,
    this.cancelReason,
  });

  final String id;
  final String cartonId;

  /// `pass` (Đạt) or `fail` (Không đạt).
  final String result;
  final String? note;
  final String? checkedAt;
  final String? checkedByAccountId;
  final String? checkedByName;

  /// `live` or `cancelled`.
  final String status;
  final String? cancelledAt;
  final String? cancelledByAccountId;
  final String? cancelledByName;
  final String? cancelReason;

  bool get isLive => status == cartonQcCheckLive;
  bool get isPass => result == cartonQcPass;

  factory CartonQcCheck.fromJson(Map<String, dynamic> json) => CartonQcCheck(
        id: json['id'].toString(),
        cartonId: json['cartonId'].toString(),
        result: json['result'] as String? ?? '',
        note: _string(json['note']),
        checkedAt: _string(json['checkedAt']),
        checkedByAccountId: _string(json['checkedByAccountId']),
        checkedByName: _string(json['checkedByName']),
        status: json['status'] as String? ?? cartonQcCheckLive,
        cancelledAt: _string(json['cancelledAt']),
        cancelledByAccountId: _string(json['cancelledByAccountId']),
        cancelledByName: _string(json['cancelledByName']),
        cancelReason: _string(json['cancelReason']),
      );
}

/// The min, max and average of one group of readings, as the server computed
/// them (`statsOf`): read as sent, never recomputed here.
class CartonQcStats {
  const CartonQcStats({required this.min, required this.max, required this.avg});

  final num min;
  final num max;
  final num avg;

  factory CartonQcStats.fromJson(Object? json) {
    final map = json is Map<String, dynamic> ? json : const <String, dynamic>{};
    return CartonQcStats(
      min: _num(map['min']) ?? 0,
      max: _num(map['max']) ?? 0,
      avg: _num(map['avg']) ?? 0,
    );
  }
}

/// One bag measurement, live or cancelled (`toMeasurement`): 2 overlap and 8
/// length values in mm, with each group's min, max and average, the inspector's
/// result and note. A cancelled one stays on the record with who cancelled it,
/// when and why (D3).
class CartonQcMeasurement {
  const CartonQcMeasurement({
    required this.id,
    required this.bagId,
    required this.cartonId,
    required this.overlapMm,
    required this.lengthMm,
    required this.overlapStats,
    required this.lengthStats,
    required this.result,
    required this.status,
    this.note,
    this.measuredAt,
    this.measuredByAccountId,
    this.measuredByName,
    this.cancelledAt,
    this.cancelledByAccountId,
    this.cancelledByName,
    this.cancelReason,
  });

  final String id;
  final String bagId;
  final String cartonId;
  final List<num> overlapMm;
  final List<num> lengthMm;
  final CartonQcStats overlapStats;
  final CartonQcStats lengthStats;

  /// `pass` or `fail`.
  final String result;
  final String? note;
  final String? measuredAt;
  final String? measuredByAccountId;
  final String? measuredByName;

  /// `live` or `cancelled`.
  final String status;
  final String? cancelledAt;
  final String? cancelledByAccountId;
  final String? cancelledByName;
  final String? cancelReason;

  bool get isLive => status == cartonQcCheckLive;
  bool get isPass => result == cartonQcPass;

  factory CartonQcMeasurement.fromJson(Map<String, dynamic> json) => CartonQcMeasurement(
        id: json['id'].toString(),
        bagId: json['bagId'].toString(),
        cartonId: json['cartonId'].toString(),
        overlapMm: [for (final value in json['overlapMm'] as List<dynamic>? ?? const []) _num(value) ?? 0],
        lengthMm: [for (final value in json['lengthMm'] as List<dynamic>? ?? const []) _num(value) ?? 0],
        overlapStats: CartonQcStats.fromJson(json['overlapStats']),
        lengthStats: CartonQcStats.fromJson(json['lengthStats']),
        result: json['result'] as String? ?? '',
        note: _string(json['note']),
        measuredAt: _string(json['measuredAt']),
        measuredByAccountId: _string(json['measuredByAccountId']),
        measuredByName: _string(json['measuredByName']),
        status: json['status'] as String? ?? cartonQcCheckLive,
        cancelledAt: _string(json['cancelledAt']),
        cancelledByAccountId: _string(json['cancelledByAccountId']),
        cancelledByName: _string(json['cancelledByName']),
        cancelReason: _string(json['cancelReason']),
      );
}

/// One row of the measurement list (`GET /carton-qc/measurements`): the
/// measurement with the carton, bag, product and batch it belongs to.
class CartonQcMeasurementRow {
  const CartonQcMeasurementRow({
    required this.measurement,
    required this.cartonSerial,
    required this.bagSerial,
    required this.productCode,
    required this.batch,
  });

  final CartonQcMeasurement measurement;
  final String cartonSerial;
  final String bagSerial;
  final String productCode;
  final String batch;

  factory CartonQcMeasurementRow.fromJson(Map<String, dynamic> json) => CartonQcMeasurementRow(
        measurement: CartonQcMeasurement.fromJson(json),
        cartonSerial: json['cartonSerial'] as String? ?? '',
        bagSerial: json['bagSerial'] as String? ?? '',
        productCode: json['productCode'] as String? ?? '',
        batch: json['batch'] as String? ?? '',
      );
}

/// A carton, its live bags, every check and every measurement
/// (`getCartonDetail`). [scannedBag] is the bag's id when the inspector arrived
/// by scanning a bag's tem (`GET /carton-qc/lookup`), so the Screen can say
/// which bag it was.
class CartonQcDetail {
  const CartonQcDetail({
    required this.carton,
    required this.bags,
    required this.checks,
    required this.measurements,
    this.scannedBag,
  });

  final CartonQcCarton carton;
  final List<CartonQcBag> bags;

  /// Live and cancelled, oldest first.
  final List<CartonQcCheck> checks;
  final List<CartonQcMeasurement> measurements;
  final String? scannedBag;

  /// The carton's one live check, or null. At most one exists (Q3).
  CartonQcCheck? get liveCheck {
    for (final check in checks) {
      if (check.isLive) return check;
    }
    return null;
  }

  factory CartonQcDetail.fromJson(Map<String, dynamic> json) => CartonQcDetail(
        carton: CartonQcCarton.fromJson(json['carton'] as Map<String, dynamic>),
        bags: [
          for (final bag in json['bags'] as List<dynamic>? ?? const [])
            CartonQcBag.fromJson(bag as Map<String, dynamic>),
        ],
        checks: [
          for (final check in json['checks'] as List<dynamic>? ?? const [])
            CartonQcCheck.fromJson(check as Map<String, dynamic>),
        ],
        measurements: [
          for (final measurement in json['measurements'] as List<dynamic>? ?? const [])
            CartonQcMeasurement.fromJson(measurement as Map<String, dynamic>),
        ],
        scannedBag: _string(json['scannedBag']),
      );
}
