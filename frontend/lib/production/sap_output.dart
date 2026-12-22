/// Output declared in SAP and claimed by operators (issue #715, ADR-0077), as
/// `GET /api/production/sap-output/*` answers it. Read as sent: the server
/// decides the window, the state and the plant time; nothing is recomputed here.
library;

String? _s(Object? v) => v?.toString();

num _n(Object? v) => v is num ? v : (v is String ? num.tryParse(v) ?? 0 : 0);

/// The live claim a pool row carries, when someone holds it.
class SapClaimRef {
  const SapClaimRef({
    required this.id,
    required this.employeeId,
    required this.employeeName,
    required this.state,
  });

  final String id;
  final String employeeId;
  final String employeeName;
  final String state;

  factory SapClaimRef.fromJson(Map<String, dynamic> json) => SapClaimRef(
    id: json['id'].toString(),
    employeeId: _s(json['employeeId']) ?? '',
    employeeName: _s(json['employeeName']) ?? '',
    state: _s(json['state']) ?? 'live',
  );
}

/// One SAP row, identified by [confirmation] + [counter].
class SapPoolRow {
  const SapPoolRow({
    required this.confirmation,
    required this.counter,
    required this.workCentre,
    required this.productCode,
    required this.batch,
    required this.quantity,
    required this.declaredAt,
    required this.windowOpen,
    this.shiftInstanceId,
    this.shiftName,
    this.productionDate,
    this.claim,
  });

  final String confirmation;
  final String counter;
  final String workCentre;
  final String productCode;
  final String batch;
  final num quantity;
  final String? declaredAt;
  final bool windowOpen;
  final String? shiftInstanceId;

  /// The Shift's own name, when the server sends one; the screens fall back to "Ca {id}".
  final String? shiftName;
  final String? productionDate;
  final SapClaimRef? claim;

  bool get isClaimed => claim != null;

  String get key => '$confirmation|$counter';

  factory SapPoolRow.fromJson(Map<String, dynamic> json) => SapPoolRow(
    confirmation: json['confirmation'].toString(),
    counter: json['counter'].toString(),
    workCentre: _s(json['workCentre']) ?? '',
    productCode: _s(json['productCode']) ?? '',
    batch: _s(json['batch']) ?? '',
    quantity: _n(json['quantity']),
    declaredAt: _s(json['declaredAt']),
    windowOpen: json['windowOpen'] == true,
    shiftInstanceId: _s(json['shiftInstanceId']),
    shiftName: _s(json['shiftName']),
    productionDate: _s(json['productionDate']),
    claim: json['claim'] is Map<String, dynamic>
        ? SapClaimRef.fromJson(json['claim'] as Map<String, dynamic>)
        : null,
  );
}

/// A claim as `POST /claims` and `GET /void` answer it.
class SapClaim {
  const SapClaim({
    required this.id,
    required this.confirmation,
    required this.counter,
    required this.workCentre,
    required this.productCode,
    required this.batch,
    required this.quantity,
    required this.state,
    this.employeeName,
    this.productionDate,
  });

  final String id;
  final String confirmation;
  final String counter;
  final String workCentre;
  final String productCode;
  final String batch;
  final num quantity;
  final String state;
  final String? employeeName;
  final String? productionDate;

  factory SapClaim.fromJson(Map<String, dynamic> json) => SapClaim(
    id: json['id'].toString(),
    confirmation: _s(json['confirmation']) ?? '',
    counter: _s(json['counter']) ?? '',
    workCentre: _s(json['workCentre']) ?? '',
    productCode: _s(json['productCode']) ?? '',
    batch: _s(json['batch']) ?? '',
    quantity: _n(json['quantity']),
    state: _s(json['state']) ?? '',
    employeeName: _s(json['employeeName']),
    productionDate: _s(json['productionDate']),
  );
}

class SapSkipped {
  const SapSkipped({
    required this.confirmation,
    required this.counter,
    required this.reason,
  });

  final String confirmation;
  final String counter;
  final String reason;
}

/// What "Nhận cả lô" did: what was claimed and what was left.
class SapBatchResult {
  const SapBatchResult({required this.claimed, required this.skipped});

  final List<SapClaim> claimed;
  final List<SapSkipped> skipped;

  factory SapBatchResult.fromJson(Map<String, dynamic> json) => SapBatchResult(
    claimed: [
      for (final c in (json['claimed'] as List? ?? const []))
        SapClaim.fromJson(c as Map<String, dynamic>),
    ],
    skipped: [
      for (final s
          in (json['skipped'] as List? ?? const [])
              .cast<Map<String, dynamic>>())
        SapSkipped(
          confirmation: s['confirmation'].toString(),
          counter: s['counter'].toString(),
          reason: _s(s['reason']) ?? '',
        ),
    ],
  );
}

/// The person's claimed SAP output over a range: a line apart from scanned output.
class SapMine {
  const SapMine({required this.totalQuantity, required this.totalClaims});

  final num totalQuantity;
  final int totalClaims;

  factory SapMine.fromJson(Map<String, dynamic> json) => SapMine(
    totalQuantity: _n(json['totalQuantity']),
    totalClaims: _n(json['totalClaims']).toInt(),
  );
}

/// One pool configuration entry.
class SapPool {
  const SapPool({
    required this.id,
    required this.orgUnitId,
    required this.orgUnitName,
    required this.teamLeaderEmployeeNos,
    required this.workCentrePrefix,
    required this.validFrom,
    this.validTo,
  });

  final String id;
  final String orgUnitId;
  final String orgUnitName;
  final List<String> teamLeaderEmployeeNos;
  final String workCentrePrefix;
  final String validFrom;
  final String? validTo;

  factory SapPool.fromJson(Map<String, dynamic> json) => SapPool(
    id: json['id'].toString(),
    orgUnitId: json['orgUnitId'].toString(),
    orgUnitName: _s(json['orgUnitName']) ?? '',
    teamLeaderEmployeeNos: [
      for (final e in (json['teamLeaderEmployeeNos'] as List? ?? const []))
        e.toString(),
    ],
    workCentrePrefix: _s(json['workCentrePrefix']) ?? '',
    validFrom: _s(json['validFrom']) ?? '',
    validTo: _s(json['validTo']),
  );
}
