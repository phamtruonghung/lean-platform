/// The Maintenance Module's slice of the fake wire (issue #692): its scripted endpoints, state and
/// recorders, mirroring `lib/maintenance/maintenance_routes.dart`. `FakeWire` mounts it and asks it for its prefixes.
library;

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'dart:async';
import 'package:flutter/material.dart' show Key;
import 'package:flutter_test/flutter_test.dart' show WidgetTester, find;

import '../harness.dart';

/// The Maintenance Module's scripted endpoints, state and recorders, moved out of `FakeWire`.
class MaintenanceWire implements ModuleWire {
  MaintenanceWire({
    Map<String, List<Map<String, dynamic>>>? assets,
    this.assetsStatus = 200,
    this.createAssetStatus = 201,
    this.createAssetMessage = 'an Asset with this code already exists',
    this.patchAssetStatus = 200,
    this.patchAssetMessage = 'That Asset could not be changed.',
    Map<String, List<Map<String, dynamic>>>? workOrders,
    this.workOrdersStatus = 200,
    this.createWorkOrderStatus = 201,
    this.createWorkOrderMessage = 'That Work order could not be raised.',
    List<Map<String, dynamic>>? assigneeCandidates,
    this.assignWorkOrderStatus = 200,
    this.assignWorkOrderMessage = 'That Work order could not be assigned.',
    this.startWorkOrderStatus = 200,
    this.startWorkOrderMessage = 'That Work order could not be started.',
    this.completeWorkOrderStatus = 200,
    this.completeWorkOrderMessage = 'That Work order could not be completed.',
    this.cancelWorkOrderStatus = 200,
    this.cancelWorkOrderMessage = 'That Work order could not be cancelled.',
    Map<String, List<Map<String, dynamic>>>? triageRequests,
    this.requestsStatus = 200,
    Map<String, List<Map<String, dynamic>>>? myRequests,
    this.myRequestsStatus = 200,
    this.createRequestStatus = 201,
    this.createRequestMessage = 'That Request could not be raised.',
    this.acceptRequestStatus = 200,
    this.acceptRequestMessage = 'That Request could not be accepted.',
    this.declineRequestStatus = 200,
    this.declineRequestMessage = 'That Request could not be declined.',
    this.duplicateRequestStatus = 200,
    this.duplicateRequestMessage = 'That Request could not be marked a duplicate.',
    Map<String, List<Map<String, dynamic>>>? downtime,
    this.downtimeStatus = 200,
    List<Map<String, dynamic>>? downtimeReasons,
    this.downtimeReasonsStatus = 200,
    this.createDowntimeStatus = 201,
    this.createDowntimeMessage = 'That Breakdown could not be reported.',
    this.closeDowntimeStatus = 200,
    this.closeDowntimeMessage = 'That stop could not be closed.',
    this.classifyDowntimeStatus = 200,
    this.classifyDowntimeMessage = 'That stop could not be classified.',
    List<Map<String, dynamic>>? jobPlans,
    this.jobPlansStatus = 200,
    this.createJobPlanStatus = 201,
    this.createJobPlanMessage = 'That Job plan could not be added.',
    this.patchJobPlanStatus = 200,
    this.patchJobPlanMessage = 'That Job plan could not be changed.',
    Map<String, List<Map<String, dynamic>>>? pmSchedules,
    this.pmSchedulesStatus = 200,
    this.createPmScheduleStatus = 201,
    this.createPmScheduleMessage = 'That PM schedule could not be created.',
    this.patchPmScheduleStatus = 200,
    this.patchPmScheduleMessage = 'That PM schedule could not be changed.',
    List<Map<String, dynamic>>? unitsOfMeasure,
    this.unitsOfMeasureStatus = 200,
    Map<String, List<Map<String, dynamic>>>? meters,
    this.metersStatus = 200,
    this.createMeterStatus = 201,
    this.createMeterMessage = 'this Asset already has a meter with that code',
    this.recordReadingStatus = 201,
    this.recordReadingMessage =
        'a cumulative meter cannot read lower than its last reading; record a rollover if the counter was reset',
    this.rolloverStatus = 201,
    this.rolloverMessage = 'That rollover could not be recorded.',
    Map<String, List<Map<String, dynamic>>>? workOrderTasks,
    this.workOrderDetailStatus = 200,
    Map<String, Map<String, dynamic>>? workOrderCosts,
    this.labourBookingStatus = 201,
    this.labourBookingMessage = 'That labour could not be booked.',
    this.partBookingStatus = 201,
    this.partBookingMessage = 'That part could not be booked.',
    this.board,
    this.boardStatus = 200,
    this.boardMessage = 'The tier board is unavailable.',
    List<Map<String, dynamic>>? parts,
    this.partsStatus = 200,
    this.createPartStatus = 201,
    this.createPartMessage = 'a Part with this part number already exists',
    Map<String, List<Map<String, dynamic>>>? stores,
    this.storesStatus = 200,
    Map<String, Map<String, dynamic>>? storeRows,
    Map<String, List<Map<String, dynamic>>>? stock,
    this.storeStockStatus = 200,
    this.createReceiptStatus = 201,
    this.createReceiptMessage = 'Part X has only 0 EA on the shelf; this movement would take it below zero.',
    Map<String, dynamic>? floor,
    List<Map<String, dynamic>>? floorWorkOrders,
    this.floorWorkOrdersStatus = 200,
    this.floorIdentifyStatus = 200,
    this.floorIdentifyMessage = 'That Employee number and PIN were not recognised',
    this.floorIdentificationToken = 'identification-1',
    Map<String, dynamic>? floorEmployee,
  })  : assets = assets ?? {},
        workOrders = workOrders ?? {},
        triageRequests = triageRequests ?? {},
        myRequests = myRequests ?? {},
        downtime = downtime ?? {},
        downtimeReasons = downtimeReasons ?? [],
        assigneeCandidates = assigneeCandidates ?? [],
        jobPlans = jobPlans ?? [],
        pmSchedules = pmSchedules ?? {},
        unitsOfMeasure = unitsOfMeasure ??
            [
              unitOfMeasureJson('H', 'Hour'),
              unitOfMeasureJson('EA', 'Each', dimension: 'count'),
            ],
        meters = meters ?? {},
        workOrderTasks = workOrderTasks ?? {},
        workOrderCosts = workOrderCosts ?? {},
        parts = parts ?? [],
        stores = stores ?? {},
        storeRows = storeRows ?? {},
        stock = stock ?? {},
        floor = floor ?? {'orgUnitId': '10', 'orgUnitName': 'Line 1', 'siteId': '1'},
        floorWorkOrders = floorWorkOrders ?? [],
        floorEmployee = floorEmployee ??
            {'id': '20', 'employeeNo': 'EMP-20', 'displayName': 'Tess Technician'};

  /// The `FakeWire` that mounted this fake; shared state and other Modules' fakes are read through it.
  late final FakeWire wire;

  /// `GET /api/maintenance/sites/:siteId/assets`, keyed by Site id.
  Map<String, List<Map<String, dynamic>>> assets;
  int assetsStatus;

  /// `POST /api/maintenance/assets`.
  int createAssetStatus;
  String createAssetMessage;

  /// Every Asset body that actually reached the wire, decoded — so a test can
  /// assert that exactly one request was sent and what Org Unit it carried.
  final List<Map<String, dynamic>> assetPosts = [];

  /// `PATCH /api/maintenance/assets/:id` — retiring, reinstating, nesting and
  /// detaching all land here (issue #61).
  int patchAssetStatus;
  String patchAssetMessage;

  /// Every Asset PATCH that actually reached the wire, as `(id, body)` — so a
  /// test can assert exactly one request was sent and what it carried.
  final List<(String, Map<String, dynamic>)> assetPatches = [];

  /// When set, an Asset PATCH hangs until the test completes it — the same
  /// device [patchGate] uses for Accounts, needed to prove a second row
  /// action while this one is in flight is reported rather than dropped.
  Completer<void>? assetPatchGate;

  /// When set, an Asset listing hangs until the test completes it.
  Completer<void>? assetsGate;

  /// `GET /api/maintenance/sites/:siteId/work-orders`, keyed by Site id.
  Map<String, List<Map<String, dynamic>>> workOrders;
  int workOrdersStatus;

  /// Overrides [workOrders] for one particular `(siteId, orgUnitId)` narrow,
  /// keyed as `'$siteId|$orgUnitId'` — set by a test that wants to prove a
  /// narrowed request answers with a different list than the whole Site's,
  /// distinct from a test that only cares whether `orgUnitId` was sent.
  final Map<String, List<Map<String, dynamic>>> workOrdersByFilter = {};

  /// Every Work order request as `(siteId, orgUnitId, includeHistory)`, so a
  /// test can prove the filter — and the history opt-in (issue #63) — was
  /// actually sent, or not, as the caller chose.
  final List<(String, String?, bool)> workOrderRequests = [];

  /// When set, a Work order listing hangs until the test completes it — the
  /// same device [assetsGate] uses, needed to prove the list shows its own
  /// placeholders while a read is still in flight.
  Completer<void>? workOrdersGate;

  /// `POST /api/maintenance/work-orders`.
  int createWorkOrderStatus;
  String createWorkOrderMessage;

  /// Every Work order body that actually reached the wire, decoded — so a
  /// test can assert exactly one request was sent and what it carried.
  final List<Map<String, dynamic>> workOrderPosts = [];

  /// `GET /api/people/employees/assignee-candidates` (issue #62).
  List<Map<String, dynamic>> assigneeCandidates;

  /// `PUT /api/maintenance/work-orders/:id/assignee`.
  int assignWorkOrderStatus;
  String assignWorkOrderMessage;

  /// Every assign request that actually reached the wire, as `(id, body)` —
  /// so a test can assert exactly one request was sent and what Employee it
  /// carried.
  final List<(String, Map<String, dynamic>)> workOrderAssignRequests = [];

  /// When set, an assign hangs until the test completes it — the same device
  /// [assetPatchGate] uses, needed to prove the assign action is not offered
  /// a second time while one is already in flight.
  Completer<void>? workOrderAssignGate;

  /// `POST /api/maintenance/work-orders/:id/start` (issue #63).
  int startWorkOrderStatus;
  String startWorkOrderMessage;

  /// `POST /api/maintenance/work-orders/:id/complete`.
  int completeWorkOrderStatus;
  String completeWorkOrderMessage;

  /// `POST /api/maintenance/work-orders/:id/cancel`.
  int cancelWorkOrderStatus;
  String cancelWorkOrderMessage;

  /// Every Work order id started, in the order the requests actually reached
  /// the wire — so a test can assert exactly one request was sent.
  final List<String> workOrderStarts = [];

  /// Every complete request that actually reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> workOrderCompletions = [];

  /// Every cancel request that actually reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> workOrderCancellations = [];

  /// When set, a start/complete/cancel hangs until the test completes it —
  /// one gate for all three transitions, the same shape [workOrderAssignGate]
  /// uses, needed to prove no transition is offered a second time while one
  /// is already in flight.
  Completer<void>? workOrderTransitionGate;

  /// `GET /api/maintenance/sites/:siteId/requests` — the triage queue, keyed
  /// by Site id.
  Map<String, List<Map<String, dynamic>>> triageRequests;
  int requestsStatus;

  /// Every triage-queue read's Site id, in the order it reached the wire.
  final List<String> triageRequestSites = [];

  /// When set, a triage-queue read hangs until the test completes it — the
  /// same device [workOrdersGate] uses, needed to prove the queue shows its
  /// own placeholders while a read is still in flight. Also gates the return
  /// from a triage action, since those routes update [triageRequests].
  Completer<void>? requestsGate;

  /// When set, a Request accept hangs until the test completes it — to hold a
  /// triage act open and read the row's controls while it is in flight.
  Completer<void>? requestAcceptGate;

  /// `GET /api/maintenance/sites/:siteId/requests/mine` — the caller's own
  /// Requests, keyed by Site id.
  Map<String, List<Map<String, dynamic>>> myRequests;
  int myRequestsStatus;

  /// Every my-requests read's Site id, in the order it reached the wire.
  final List<String> myRequestSites = [];

  /// When set, a my-requests read hangs until the test completes it.
  Completer<void>? myRequestsGate;

  /// `POST /api/maintenance/requests`.
  int createRequestStatus;
  String createRequestMessage;

  /// Every Request body that actually reached the wire, decoded — so a test
  /// can assert exactly one request was sent and what it carried.
  final List<Map<String, dynamic>> requestPosts = [];

  /// `POST /api/maintenance/requests/:id/accept`.
  int acceptRequestStatus;
  String acceptRequestMessage;

  /// Every accept request that actually reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> requestAccepts = [];

  /// `POST /api/maintenance/requests/:id/decline`.
  int declineRequestStatus;
  String declineRequestMessage;

  /// Every decline request that actually reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> requestDeclines = [];

  /// `POST /api/maintenance/requests/:id/duplicate`.
  int duplicateRequestStatus;
  String duplicateRequestMessage;

  /// Every duplicate request that actually reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> requestDuplicates = [];

  /// `GET /api/maintenance/sites/:siteId/downtime` — open stops by default,
  /// keyed by Site id. Mirrors the server's own default read.
  Map<String, List<Map<String, dynamic>>> downtime;
  int downtimeStatus;

  /// Whether the Downtime list says the server capped it (ADR-0026).
  bool downtimeTruncated = false;

  /// Whether the Work orders list says the server capped it (ADR-0026).
  bool workOrdersTruncated = false;

  /// Every downtime read's Site id, in the order it reached the wire.
  final List<String> downtimeSites = [];

  /// When set, a downtime read hangs until the test completes it — the same
  /// device [requestsGate] uses, needed to prove the list shows its own
  /// placeholders while a read is still in flight.
  Completer<void>? downtimeGate;

  /// When set, a downtime close hangs until the test completes it — to hold a
  /// mutation open and read the row's controls while it is in flight.
  Completer<void>? downtimeCloseGate;

  /// `GET /api/maintenance/downtime-reasons` — the classify picker's own
  /// catalogue.
  List<Map<String, dynamic>> downtimeReasons;
  int downtimeReasonsStatus;

  /// `POST /api/maintenance/downtime`.
  int createDowntimeStatus;
  String createDowntimeMessage;

  /// Every Breakdown body that actually reached the wire, decoded — so a test
  /// can assert exactly one request was sent and what Asset it carried.
  final List<Map<String, dynamic>> downtimePosts = [];

  /// `POST /api/maintenance/downtime/:id/close`.
  int closeDowntimeStatus;
  String closeDowntimeMessage;

  /// Every close request that actually reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> downtimeCloses = [];

  /// `POST /api/maintenance/downtime/:id/classify`.
  int classifyDowntimeStatus;
  String classifyDowntimeMessage;

  /// Every classify request that actually reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> downtimeClassifications = [];

  /// `GET /api/maintenance/job-plans` (issue #74) — the shared catalogue,
  /// deactivated rows included by default, the same shape the real route's
  /// own includeInactive handling follows.
  List<Map<String, dynamic>> jobPlans;
  int jobPlansStatus;

  /// `POST /api/maintenance/job-plans` (administrator only).
  int createJobPlanStatus;
  String createJobPlanMessage;

  /// Every Job plan create body that actually reached the wire, decoded — so a
  /// test can assert exactly one request was sent and what tasks and Skill it
  /// carried.
  final List<Map<String, dynamic>> jobPlanPosts = [];

  /// `PATCH /api/maintenance/job-plans/:id` (administrator only) — deactivate
  /// and reactivate both land here.
  int patchJobPlanStatus;
  String patchJobPlanMessage;

  /// Every Job plan PATCH that reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> jobPlanPatches = [];

  /// When set, a Job plan read hangs until the test completes it — the same
  /// device [downtimeGate] uses, needed to prove the list shows placeholders
  /// while a read is in flight.
  Completer<void>? jobPlansGate;

  /// `GET /api/maintenance/sites/:siteId/pm-schedules`, keyed by Site id.
  Map<String, List<Map<String, dynamic>>> pmSchedules;
  int pmSchedulesStatus;

  /// `POST /api/maintenance/pm-schedules`.
  int createPmScheduleStatus;
  String createPmScheduleMessage;

  /// Every PM schedule create body that actually reached the wire, decoded.
  final List<Map<String, dynamic>> pmSchedulePosts = [];

  /// `PATCH /api/maintenance/pm-schedules/:id` — deactivate and reactivate
  /// both land here.
  int patchPmScheduleStatus;
  String patchPmScheduleMessage;

  /// Every PM schedule PATCH that reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> pmSchedulePatches = [];

  /// When set, a PM schedule read hangs until the test completes it.
  Completer<void>? pmSchedulesGate;

  /// `GET /api/maintenance/units-of-measure` (issue #79, reused by #80) — the
  /// unit picker the meter form and the Part form both read.
  List<Map<String, dynamic>> unitsOfMeasure;
  int unitsOfMeasureStatus;

  /// `GET /api/maintenance/sites/:siteId/meters` (issue #79), keyed by Site id.
  Map<String, List<Map<String, dynamic>>> meters;
  int metersStatus;

  /// Every meter read's Site id, in the order it reached the wire.
  final List<String> meterSites = [];

  /// When set, a meter read hangs until the test completes it.
  Completer<void>? metersGate;

  /// `POST /api/maintenance/meters`.
  int createMeterStatus;
  String createMeterMessage;

  /// Every meter create body that actually reached the wire, decoded.
  final List<Map<String, dynamic>> meterPosts = [];

  /// `POST /api/maintenance/meters/:id/readings`.
  int recordReadingStatus;
  String recordReadingMessage;

  /// Every reading that reached the wire, as `(meterId, body)`.
  final List<(String, Map<String, dynamic>)> meterReadingPosts = [];

  /// `POST /api/maintenance/meters/:id/rollover`.
  int rolloverStatus;
  String rolloverMessage;

  /// Every rollover that reached the wire, as `(meterId, body)`.
  final List<(String, Map<String, dynamic>)> meterRolloverPosts = [];

  /// Every Work order task reading that reached the wire, as
  /// `(workOrderId, taskId, body)` (issue #79).
  final List<(String, String, Map<String, dynamic>)> taskReadingPosts = [];

  /// `GET /api/maintenance/work-orders/:id` (issue #74) — the tasks copied
  /// onto each Work order, keyed by Work order id, merged onto whatever row
  /// [workOrders] holds for the same id.
  Map<String, List<Map<String, dynamic>>> workOrderTasks;
  int workOrderDetailStatus;

  /// Every Work order id a detail read was made for, in the order the
  /// requests reached the wire.
  final List<String> workOrderDetailRequests = [];

  /// When set, a Work order detail read hangs until the test completes it.
  Completer<void>? workOrderDetailGate;

  /// What a Work order has cost so far (issue #75), keyed by Work order id —
  /// the `cost` object the detail read answers with. Absent means the empty
  /// cost. A booking handler appends to this so the re-read reflects it.
  Map<String, Map<String, dynamic>> workOrderCosts;

  /// `POST /api/maintenance/work-orders/:id/labour` (issue #75).
  int labourBookingStatus;
  String labourBookingMessage;

  /// Every labour booking that reached the wire, as `(workOrderId, body)` — so
  /// a test can assert exactly one request was sent and what window and
  /// activity it carried.
  final List<(String, Map<String, dynamic>)> labourPosts = [];

  /// `POST /api/maintenance/work-orders/:id/parts` (issue #75).
  int partBookingStatus;
  String partBookingMessage;

  /// Every part booking that reached the wire, as `(workOrderId, body)`.
  final List<(String, Map<String, dynamic>)> partBookingPosts = [];

  /// `GET /api/maintenance/sites/:siteId/board` (issue #76) — the scripted
  /// board body, or null for an empty board (no Pillars). The Site, Org Unit,
  /// period and date the request carried are scripted onto the body by the
  /// test; this fake answers the same body whoever asks.
  Map<String, dynamic>? board;
  int boardStatus;
  String boardMessage;

  /// Every board read as `(siteId, orgUnitId, periodType, date)`, in the order
  /// the requests reached the wire — so a test can prove a control change sent
  /// exactly one request carrying the new value.
  final List<(String, String?, String, String?)> boardRequests = [];

  /// When set, a board read hangs until the test completes it — the same
  /// device [pmSchedulesGate] uses, needed to prove the board shows its own
  /// placeholder while a read is still in flight.
  Completer<void>? boardGate;

  /// `GET /api/maintenance/parts` (issue #80) — the shared catalogue.
  List<Map<String, dynamic>> parts;
  int partsStatus;

  /// `POST /api/maintenance/parts` (administrator only).
  int createPartStatus;
  String createPartMessage;

  /// Every Part body that actually reached the wire, decoded — so a test can
  /// assert exactly one request was sent and what it carried.
  final List<Map<String, dynamic>> partPosts = [];

  /// `GET /api/maintenance/sites/:siteId/stores`, keyed by Site id.
  Map<String, List<Map<String, dynamic>>> stores;
  int storesStatus;

  /// Every Site id a stores read was made for, in the order it reached the
  /// wire.
  final List<String> storeSites = [];

  /// The single store rows `GET /api/maintenance/stores/:id` and
  /// `GET /api/maintenance/stores/:id/stock` answer with, keyed by store id.
  Map<String, Map<String, dynamic>> storeRows;

  /// `GET /api/maintenance/stores/:storeId/stock`, keyed by store id.
  Map<String, List<Map<String, dynamic>>> stock;
  int storeStockStatus;

  /// Every stock read's store id, in the order it reached the wire.
  final List<String> stockReads = [];

  /// `POST /api/maintenance/stores/:storeId/receipts`.
  int createReceiptStatus;
  String createReceiptMessage;

  /// Every receipt that actually reached the wire, as `(storeId, body)` — so a
  /// test can assert exactly one request was sent and what it carried.
  final List<(String, Map<String, dynamic>)> receiptPosts = [];

  /// `GET /api/maintenance/floor/work-orders` (issue #77) — the device's own
  /// read. [floor] is the Org Unit context the server names, and
  /// [floorWorkOrders] the Open work it returns.
  Map<String, dynamic> floor;
  List<Map<String, dynamic>> floorWorkOrders;
  int floorWorkOrdersStatus;

  /// Every floor read's device credential, in the order it reached the wire.
  final List<String> floorReads = [];

  /// When set, a floor read hangs until the test completes it — the same
  /// device [workOrdersGate] uses, needed to prove the placeholders show while
  /// the read is still in flight.
  Completer<void>? floorGate;

  /// `POST /api/maintenance/floor/identify` (issue #77).
  int floorIdentifyStatus;
  String floorIdentifyMessage;
  String floorIdentificationToken;

  /// The Employee the identify exchange resolves to.
  Map<String, dynamic> floorEmployee;

  /// Every identify request that reached the wire, as `{employeeNo, pin,
  /// device}` — so a test can assert the credential the technician typed and
  /// the device it was presented to.
  final List<Map<String, dynamic>> floorIdentifications = [];

  /// Every floor start that reached the wire, as `{id, device,
  /// identification}` — so a test can assert the transition carried an
  /// individual identification rather than a device credential alone.
  final List<Map<String, dynamic>> floorWorkOrderStarts = [];

  /// Every floor complete that reached the wire, the same shape.
  final List<Map<String, dynamic>> floorWorkOrderCompletions = [];

  /// The Org Unit row for [orgUnitId], resolved off whatever tree rows this
  /// Fake Wire was given (any `parentId` key) — there is no Org Unit lookup
  /// endpoint for this client to call instead, the same reason
  /// `GrantedOrgUnit.where` (org_unit.dart) has no better source either.
  Map<String, dynamic>? orgUnitRowFor(String orgUnitId) {
    for (final nodes in wire.orgUnits.values) {
      for (final node in nodes) {
        if (node['id'] == orgUnitId) return node;
      }
    }
    return null;
  }

  /// Applies a triage action's own changes to every Request row this Fake Wire
  /// holds naming [id] — both the triage queue ([triageRequests]) and the caller's
  /// own list ([myRequests]) — so a re-read honestly shows the change. Returns
  /// the updated row, or null when no list holds it.
  Map<String, dynamic>? _applyRequestChanges(String id, Map<String, dynamic> changes) {
    Map<String, dynamic>? updated;
    Map<String, List<Map<String, dynamic>>> apply(Map<String, List<Map<String, dynamic>>> source) => {
          for (final entry in source.entries)
            entry.key: [
              for (final row in entry.value)
                if (row['id'] == id) (updated = {...row, ...changes}) else row,
            ],
        };
    triageRequests = apply(triageRequests);
    myRequests = apply(myRequests);
    return updated;
  }

  /// Applies a downtime action's own changes to every Downtime event row this
  /// Fake Wire holds naming [id], across every Site's list. Returns the updated
  /// row, or null when no list holds it — so a close/classify response honestly
  /// carries the updated row the real server would send.
  Map<String, dynamic>? _applyDowntimeChanges(String id, Map<String, dynamic> changes) {
    Map<String, dynamic>? updated;
    downtime = {
      for (final entry in downtime.entries)
        entry.key: [
          for (final row in entry.value)
            if (row['id'] == id) (updated = {...row, ...changes}) else row,
        ],
    };
    return updated;
  }

  /// The Site whose Asset register holds [assetId], so a reported Breakdown
  /// lands in the same Site's list — the Fake Wire keeps no real Assets-to-Site
  /// link beyond [assets] itself.
  String? _siteOfAsset(String assetId) {
    for (final entry in assets.entries) {
      for (final asset in entry.value) {
        if (asset['id'] == assetId) return entry.key;
      }
    }
    return null;
  }

  /// The meter row this Fake Wire holds naming [id], or null.
  Map<String, dynamic>? _meterRow(String id) {
    for (final list in meters.values) {
      for (final meter in list) {
        if (meter['id'] == id) return meter;
      }
    }
    return null;
  }

  /// Applies a reading's or rollover's own changes to every meter row this
  /// Fake Wire holds naming [id], across every Site's list. Returns the updated
  /// row, or null when no list holds it.
  Map<String, dynamic>? _applyMeterChanges(String id, Map<String, dynamic> changes) {
    Map<String, dynamic>? updated;
    meters = {
      for (final entry in meters.entries)
        entry.key: [
          for (final row in entry.value)
            if (row['id'] == id) (updated = {...row, ...changes}) else row,
        ],
    };
    return updated;
  }

  /// The Downtime event row this Fake Wire holds naming [id], or null.
  Map<String, dynamic>? _downtimeRow(String id) {
    for (final list in downtime.values) {
      for (final row in list) {
        if (row['id'] == id) return row;
      }
    }
    return null;
  }

  @override
  Future<http.Response?> handle(http.Request request) async {
    final path = request.url.path;
    if (path == '/api/maintenance/floor/work-orders') {
      floorReads.add(request.headers['x-floor-device'] ?? '');
      if (floorGate != null) await floorGate!.future;
      if (floorWorkOrdersStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The floor work is unavailable.'}),
          floorWorkOrdersStatus,
        );
      }
      return http.Response(
        jsonEncode({'floor': floor, 'workOrders': floorWorkOrders}),
        200,
      );
    }
    if (request.method == 'POST' && path == '/api/maintenance/floor/identify') {
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      floorIdentifications.add({
        'employeeNo': sent['employeeNo'],
        'pin': sent['pin'],
        'device': request.headers['x-floor-device'],
      });
      if (floorIdentifyStatus != 200) {
        return http.Response(jsonEncode({'message': floorIdentifyMessage}), floorIdentifyStatus);
      }
      return http.Response(
        jsonEncode({
          'identification': floorIdentificationToken,
          'expiresAt': DateTime.now().add(const Duration(minutes: 2)).toUtc().toIso8601String(),
          'employee': floorEmployee,
        }),
        200,
      );
    }
    if (path.startsWith('/api/maintenance/sites/') && path.endsWith('/board')) {
      final siteId = path.split('/')[4];
      final orgUnitId = request.url.queryParameters['orgUnitId'];
      final periodType = request.url.queryParameters['periodType'] ?? '';
      final date = request.url.queryParameters['date'];
      boardRequests.add((siteId, orgUnitId, periodType, date));
      if (boardGate != null) await boardGate!.future;
      if (boardStatus != 200) {
        return http.Response(jsonEncode({'message': boardMessage}), boardStatus);
      }
      return http.Response(
        jsonEncode(
          board ??
              {
                'site': {'id': siteId, 'name': 'Site', 'timezone': 'Europe/London'},
                'orgUnit': null,
                'period': {'type': periodType, 'start': '2026-01-01', 'end': '2026-01-01'},
                'pillars': const <dynamic>[],
              },
        ),
        200,
      );
    }
    if (path == '/api/maintenance/downtime-reasons') {
      if (downtimeReasonsStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The downtime reasons are unavailable.'}),
          downtimeReasonsStatus,
        );
      }
      return http.Response(jsonEncode({'downtimeReasons': downtimeReasons}), 200);
    }
    if (path.startsWith('/api/maintenance/sites/') && path.endsWith('/downtime')) {
      final siteId = path.split('/')[4];
      downtimeSites.add(siteId);
      if (downtimeGate != null) await downtimeGate!.future;
      if (downtimeStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The downtime events are unavailable.'}),
          downtimeStatus,
        );
      }
      final includeClosed = request.url.queryParameters['includeClosed'] == 'true';
      final siteEvents = downtime[siteId] ?? [];
      // Mirrors the server's own default read: a closed stop is out unless
      // history was asked for by name.
      final sent = includeClosed
          ? siteEvents
          : [
              for (final event in siteEvents)
                if (event['endedAt'] == null) event,
            ];
      return http.Response(jsonEncode({'downtimeEvents': sent, 'truncated': downtimeTruncated}), 200);
    }
    if (request.method == 'POST' && path == '/api/maintenance/downtime') {
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      downtimePosts.add(sent);
      if (createDowntimeStatus != 201) {
        return http.Response(jsonEncode({'message': createDowntimeMessage}), createDowntimeStatus);
      }
      final startedAt = sent['startedAt'] as String?;
      final created = downtimeJson(
        '900',
        assetId: sent['assetId'] as String,
        startedAt: startedAt == null ? null : DateTime.parse(startedAt),
        description: sent['description'] as String?,
      );
      final siteId = _siteOfAsset(created['assetId'] as String);
      if (siteId != null) {
        downtime = {
          ...downtime,
          siteId: [created, ...(downtime[siteId] ?? [])],
        };
      }
      final workOrder = workOrderJson('900', 'WO-900', 'Breakdown');
      return http.Response(
        jsonEncode({'downtimeEvent': created, 'workOrder': workOrder}),
        201,
      );
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/maintenance/downtime/') &&
        path.endsWith('/close')) {
      final id = path.split('/')[4];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      downtimeCloses.add((id, body));
      if (downtimeCloseGate != null) await downtimeCloseGate!.future;
      if (closeDowntimeStatus != 200) {
        return http.Response(jsonEncode({'message': closeDowntimeMessage}), closeDowntimeStatus);
      }
      final current = _downtimeRow(id);
      if (current == null) {
        return http.Response(jsonEncode({'message': 'That Downtime event does not exist.'}), 404);
      }
      final endedAt = body['endedAt'] as String? ?? DateTime.now().toUtc().toIso8601String();
      final started = DateTime.tryParse(current['startedAt'] as String? ?? '');
      final ended = DateTime.tryParse(endedAt);
      final updated = _applyDowntimeChanges(id, {
        'endedAt': endedAt,
        'status': current['downtimeReasonId'] != null ? 'closed' : 'unclassified',
        if (started != null && ended != null)
          'durationMinutes': ended.difference(started).inMinutes,
      });
      return http.Response(jsonEncode({'downtimeEvent': updated}), 200);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/maintenance/downtime/') &&
        path.endsWith('/classify')) {
      final id = path.split('/')[4];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      downtimeClassifications.add((id, body));
      if (classifyDowntimeStatus != 200) {
        return http.Response(
          jsonEncode({'message': classifyDowntimeMessage}),
          classifyDowntimeStatus,
        );
      }
      final current = _downtimeRow(id);
      if (current == null) {
        return http.Response(jsonEncode({'message': 'That Downtime event does not exist.'}), 404);
      }
      final reasonId = body['downtimeReasonId']?.toString();
      String? reasonName;
      for (final reason in downtimeReasons) {
        if (reason['id'].toString() == reasonId) reasonName = reason['name'] as String;
      }
      final updated = _applyDowntimeChanges(id, {
        'downtimeReasonId': reasonId,
        'downtimeReasonName': reasonName,
        if (body['description'] != null) 'description': body['description'],
        'classifiedAt': DateTime.now().toUtc().toIso8601String(),
        'status': current['endedAt'] == null ? 'open' : 'closed',
      });
      return http.Response(jsonEncode({'downtimeEvent': updated}), 200);
    }
    if (path.startsWith('/api/maintenance/sites/') && path.endsWith('/assets')) {
      if (assetsGate != null) await assetsGate!.future;
      if (assetsStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The register is unavailable.'}),
          assetsStatus,
        );
      }
      final siteId = path.split('/')[4];
      final includeRetired = request.url.queryParameters['includeRetired'] == 'true';
      final siteAssets = assets[siteId] ?? [];
      final sent = includeRetired
          ? siteAssets
          : [
              for (final a in siteAssets)
                if (a['isActive'] != false) a,
            ];
      return http.Response(jsonEncode({'assets': sent}), 200);
    }
    if (request.method == 'POST' && path == '/api/maintenance/assets') {
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      assetPosts.add(sent);
      if (createAssetStatus != 201) {
        return http.Response(jsonEncode({'message': createAssetMessage}), createAssetStatus);
      }
      final created = assetJson(
        '900',
        sent['code'] as String,
        sent['name'] as String,
        orgUnitId: sent['orgUnitId'] as String,
        assetType: sent['assetType'] as String,
        criticality: sent['criticality'] as String,
      );
      return http.Response(jsonEncode({'asset': created}), 201);
    }
    if (request.method == 'PATCH' && path.startsWith('/api/maintenance/assets/')) {
      final id = path.split('/').last;
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      assetPatches.add((id, body));
      if (assetPatchGate != null) await assetPatchGate!.future;
      if (patchAssetStatus != 200) {
        return http.Response(jsonEncode({'message': patchAssetMessage}), patchAssetStatus);
      }
      // A move (issue #171) is the one Asset PATCH whose answer the fake
      // cannot produce by echoing the request back: the real server
      // re-reads the row through its own Org Unit join, so the caller sees
      // where the Asset arrived — name included — rather than the id it
      // named. A fake that only echoed the id would let a passing test
      // assert a row the server could never send.
      final movedTo = body['orgUnitId'] as String?;
      final movedToRow = movedTo == null ? null : orgUnitRowFor(movedTo);
      Map<String, dynamic>? updated;
      assets = {
        for (final entry in assets.entries)
          entry.key: [
            for (final a in entry.value)
              if (a['id'] == id)
                (updated = {
                  ...a,
                  ...body,
                  if (movedToRow != null) ...{
                    'orgUnitName': movedToRow['name'] as String,
                    'orgUnitCode': movedToRow['code'] as String,
                    // The Org Unit's own Site, as `toOrgUnit` sends it —
                    // this is what tells the client a move left the Site
                    // the register is showing.
                    'siteId': movedToRow['siteId'] ?? a['siteId'],
                  },
                })
              else a,
          ],
      };
      if (updated == null) {
        return http.Response(jsonEncode({'message': 'That Asset does not exist.'}), 404);
      }
      return http.Response(jsonEncode({'asset': updated}), 200);
    }
    if (request.method == 'POST' && path == '/api/maintenance/job-plans') {
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      jobPlanPosts.add(sent);
      if (createJobPlanStatus != 201) {
        return http.Response(jsonEncode({'message': createJobPlanMessage}), createJobPlanStatus);
      }
      final created = jobPlanJson(
        '900',
        sent['code'] as String,
        sent['name'] as String,
        description: sent['description'] as String?,
        workType: sent['workType'] as String,
        estimatedHours: sent['estimatedHours'] as num?,
        requiresShutdown: sent['requiresShutdown'] == true,
        safetyNote: sent['safetyNote'] as String?,
        tasks: [
          for (final row in (sent['tasks'] as List<dynamic>? ?? const []))
            jobPlanTaskJson(
              't${(row as Map<String, dynamic>)['stepNo']}',
              (row['stepNo'] as num).toInt(),
              row['instruction'] as String,
              skillId: row['skillId']?.toString(),
              skillName: row['skillId'] == null
                  ? null
                  : wire.people.skillCodeNameFor(row['skillId'].toString()).$2,
              estimatedHours: row['estimatedHours'] as num?,
            ),
        ],
      );
      jobPlans = [...jobPlans, created];
      return http.Response(jsonEncode({'jobPlan': created}), 201);
    }
    if (request.method == 'PATCH' && path.startsWith('/api/maintenance/job-plans/')) {
      final id = path.split('/')[4];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      jobPlanPatches.add((id, body));
      if (patchJobPlanStatus != 200) {
        return http.Response(jsonEncode({'message': patchJobPlanMessage}), patchJobPlanStatus);
      }
      Map<String, dynamic>? updated;
      jobPlans = [
        for (final plan in jobPlans)
          if (plan['id'] == id) (updated = {...plan, ...body}) else plan,
      ];
      if (updated == null) {
        return http.Response(jsonEncode({'message': 'Job plan not found'}), 404);
      }
      return http.Response(jsonEncode({'jobPlan': updated}), 200);
    }
    if (path == '/api/maintenance/job-plans') {
      if (jobPlansGate != null) await jobPlansGate!.future;
      if (jobPlansStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The Job plans are unavailable.'}),
          jobPlansStatus,
        );
      }
      final includeInactive = request.url.queryParameters['includeInactive'] != 'false';
      final sent = includeInactive
          ? jobPlans
          : [for (final plan in jobPlans) if (plan['isActive'] != false) plan];
      return http.Response(jsonEncode({'jobPlans': sent}), 200);
    }
    if (request.method == 'POST' && path == '/api/maintenance/pm-schedules') {
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      pmSchedulePosts.add(sent);
      if (createPmScheduleStatus != 201) {
        return http.Response(jsonEncode({'message': createPmScheduleMessage}), createPmScheduleStatus);
      }
      final assetId = sent['assetId'] as String;
      final jobPlanId = sent['jobPlanId'] as String;
      final siteId = _siteOfAsset(assetId);
      final siteAssets = siteId == null ? const <Map<String, dynamic>>[] : (assets[siteId] ?? []);
      final asset = siteAssets.firstWhere(
        (a) => a['id'] == assetId,
        orElse: () => const <String, dynamic>{},
      );
      final jobPlan = jobPlans.firstWhere(
        (p) => p['id'] == jobPlanId,
        orElse: () => const <String, dynamic>{},
      );
      final meterId = sent['assetMeterId'] as String?;
      final meter = meterId == null ? null : _meterRow(meterId);
      final intervalMeter = sent['intervalMeter'] as num?;
      final created = pmScheduleJson(
        '900',
        'PM-900',
        '${jobPlan['name'] ?? 'Job plan'} - ${asset['name'] ?? 'Asset'}',
        assetId: assetId,
        assetCode: asset['code'] as String? ?? 'ASSET',
        assetName: asset['name'] as String? ?? 'Asset',
        jobPlanId: jobPlanId,
        jobPlanName: jobPlan['name'] as String? ?? 'Job plan',
        intervalDays: (sent['intervalDays'] as num?)?.toInt(),
        assetMeterId: meterId,
        meterCode: meter?['code'] as String?,
        meterName: meter?['name'] as String?,
        meterType: meter?['meterType'] as String?,
        intervalMeter: intervalMeter,
        currentMeter: meter?['accumulatedUse'] as num?,
        nextDueMeter: meter == null || intervalMeter == null
            ? null
            : (meter['accumulatedUse'] as num) + intervalMeter,
        anchor: sent['anchor'] as String? ?? 'completed',
        leadTimeDays: (sent['leadTimeDays'] as num?)?.toInt() ?? 7,
        priority: (sent['priority'] as num?)?.toInt() ?? 3,
        nextDueOn: sent['nextDueOn'] as String?,
      );
      if (siteId != null) {
        pmSchedules = {
          ...pmSchedules,
          siteId: [...(pmSchedules[siteId] ?? []), created],
        };
      }
      return http.Response(jsonEncode({'pmSchedule': created}), 201);
    }
    if (request.method == 'PATCH' && path.startsWith('/api/maintenance/pm-schedules/')) {
      final id = path.split('/')[4];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      pmSchedulePatches.add((id, body));
      if (patchPmScheduleStatus != 200) {
        return http.Response(jsonEncode({'message': patchPmScheduleMessage}), patchPmScheduleStatus);
      }
      Map<String, dynamic>? updated;
      pmSchedules = {
        for (final entry in pmSchedules.entries)
          entry.key: [
            for (final schedule in entry.value)
              if (schedule['id'] == id) (updated = {...schedule, ...body}) else schedule,
          ],
      };
      if (updated == null) {
        return http.Response(jsonEncode({'message': 'PM schedule not found'}), 404);
      }
      return http.Response(jsonEncode({'pmSchedule': updated}), 200);
    }
    if (path.startsWith('/api/maintenance/sites/') && path.endsWith('/pm-schedules')) {
      final siteId = path.split('/')[4];
      if (pmSchedulesGate != null) await pmSchedulesGate!.future;
      if (pmSchedulesStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The PM schedules are unavailable.'}),
          pmSchedulesStatus,
        );
      }
      final includeInactive = request.url.queryParameters['includeInactive'] == 'true';
      final siteSchedules = pmSchedules[siteId] ?? [];
      final sent = includeInactive
          ? siteSchedules
          : [for (final schedule in siteSchedules) if (schedule['isActive'] != false) schedule];
      return http.Response(jsonEncode({'pmSchedules': sent}), 200);
    }
    if (path == '/api/maintenance/units-of-measure') {
      if (unitsOfMeasureStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The units of measure are unavailable.'}),
          unitsOfMeasureStatus,
        );
      }
      return http.Response(jsonEncode({'unitsOfMeasure': unitsOfMeasure}), 200);
    }
    if (request.method == 'POST' && path == '/api/maintenance/meters') {
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      meterPosts.add(sent);
      if (createMeterStatus != 201) {
        return http.Response(jsonEncode({'message': createMeterMessage}), createMeterStatus);
      }
      final assetId = sent['assetId'] as String;
      final siteId = _siteOfAsset(assetId);
      final siteAssets = siteId == null ? const <Map<String, dynamic>>[] : (assets[siteId] ?? []);
      final asset = siteAssets.firstWhere(
        (a) => a['id'] == assetId,
        orElse: () => const <String, dynamic>{},
      );
      final created = meterJson(
        '900',
        sent['code'] as String,
        sent['name'] as String,
        assetId: assetId,
        assetCode: asset['code'] as String? ?? 'ASSET',
        assetName: asset['name'] as String? ?? 'Asset',
        orgUnitId: asset['orgUnitId'] as String? ?? '10',
        orgUnitName: asset['orgUnitName'] as String? ?? 'Line 1',
        uomCode: sent['uomCode'] as String,
        meterType: sent['meterType'] as String? ?? 'cumulative',
      );
      if (siteId != null) {
        meters = {
          ...meters,
          siteId: [...(meters[siteId] ?? []), created],
        };
      }
      return http.Response(jsonEncode({'meter': created}), 201);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/maintenance/meters/') &&
        path.endsWith('/readings')) {
      final meterId = path.split('/')[4];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      meterReadingPosts.add((meterId, body));
      if (recordReadingStatus != 201) {
        return http.Response(jsonEncode({'message': recordReadingMessage}), recordReadingStatus);
      }
      final current = _meterRow(meterId);
      if (current == null) {
        return http.Response(jsonEncode({'message': 'Meter not found'}), 404);
      }
      final reading = body['reading'] as num;
      final updated = _applyMeterChanges(meterId, {
        'latestReading': reading,
        'latestReadAt': DateTime.now().toUtc().toIso8601String(),
        'accumulatedUse': reading + (current['rolloverOffset'] as num),
      });
      return http.Response(
        jsonEncode({
          'reading': {'id': '900', 'assetMeterId': meterId, 'reading': reading, 'source': 'manual'},
          'meter': updated,
        }),
        201,
      );
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/maintenance/meters/') &&
        path.endsWith('/rollover')) {
      final meterId = path.split('/')[4];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      meterRolloverPosts.add((meterId, body));
      if (rolloverStatus != 201) {
        return http.Response(jsonEncode({'message': rolloverMessage}), rolloverStatus);
      }
      final current = _meterRow(meterId);
      if (current == null) {
        return http.Response(jsonEncode({'message': 'Meter not found'}), 404);
      }
      final carried = current['accumulatedUse'] as num;
      final newReading = (body['reading'] as num?) ?? 0;
      final updated = _applyMeterChanges(meterId, {
        'rolloverOffset': carried,
        'latestReading': newReading,
        'latestReadAt': DateTime.now().toUtc().toIso8601String(),
        'accumulatedUse': carried + newReading,
      });
      return http.Response(
        jsonEncode({
          'reading': {'id': '901', 'assetMeterId': meterId, 'reading': newReading, 'source': 'manual'},
          'meter': updated,
        }),
        201,
      );
    }
    if (path.startsWith('/api/maintenance/sites/') && path.endsWith('/meters')) {
      final siteId = path.split('/')[4];
      meterSites.add(siteId);
      if (metersGate != null) await metersGate!.future;
      if (metersStatus != 200) {
        return http.Response(jsonEncode({'message': 'The meters are unavailable.'}), metersStatus);
      }
      final assetId = request.url.queryParameters['assetId'];
      final includeInactive = request.url.queryParameters['includeInactive'] == 'true';
      var sent = meters[siteId] ?? [];
      if (assetId != null) {
        sent = [for (final meter in sent) if (meter['assetId'] == assetId) meter];
      }
      if (!includeInactive) {
        sent = [for (final meter in sent) if (meter['isActive'] != false) meter];
      }
      return http.Response(jsonEncode({'meters': sent}), 200);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/maintenance/work-orders/') &&
        path.contains('/tasks/') &&
        path.endsWith('/reading')) {
      // '', 'api', 'maintenance', 'work-orders', ':id', 'tasks', ':taskId', 'reading'.
      final segments = path.split('/');
      final workOrderId = segments[4];
      final taskId = segments[6];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      taskReadingPosts.add((workOrderId, taskId, body));
      final reading = body['reading'] as num;
      Map<String, dynamic>? updatedTask;
      final tasks = workOrderTasks[workOrderId] ?? [];
      workOrderTasks = {
        ...workOrderTasks,
        workOrderId: [
          for (final task in tasks)
            if (task['id'] == taskId) (updatedTask = {...task, 'reading': reading}) else task,
        ],
      };
      if (updatedTask == null) {
        return http.Response(jsonEncode({'message': 'Work order task not found'}), 404);
      }
      return http.Response(
        jsonEncode({
          'reading': {'id': '902', 'reading': reading, 'source': 'manual'},
          'task': updatedTask,
        }),
        201,
      );
    }
    if (request.method == 'GET' && path.startsWith('/api/maintenance/work-orders/')) {
      final id = path.split('/')[4];
      workOrderDetailRequests.add(id);
      if (workOrderDetailGate != null) await workOrderDetailGate!.future;
      if (workOrderDetailStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'That Work order could not be read.'}),
          workOrderDetailStatus,
        );
      }
      Map<String, dynamic>? row;
      for (final list in workOrders.values) {
        for (final workOrder in list) {
          if (workOrder['id'] == id) row = workOrder;
        }
      }
      if (row == null) {
        return http.Response(jsonEncode({'message': 'That Work order does not exist.'}), 404);
      }
      return http.Response(
        jsonEncode({
          'workOrder': {
            ...row,
            'pmScheduleId': null,
            'tasks': workOrderTasks[id] ?? const [],
            'cost': workOrderCosts[id] ?? workOrderCostJson(),
          },
        }),
        200,
      );
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/maintenance/work-orders/') &&
        path.endsWith('/labour')) {
      final workOrderId = path.split('/')[4];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      labourPosts.add((workOrderId, body));
      if (labourBookingStatus != 201) {
        return http.Response(jsonEncode({'message': labourBookingMessage}), labourBookingStatus);
      }
      // Reflect the booking on the next detail read, the same way the
      // server recomputes the cost: the hours follow from the window.
      final start = DateTime.parse(body['startedAt'] as String);
      final end = DateTime.parse(body['endedAt'] as String);
      final hours = end.difference(start).inMinutes / 60;
      final prior = workOrderCosts[workOrderId] ?? workOrderCostJson();
      final activities = [
        for (final row in (prior['labourByActivity'] as List<dynamic>).cast<Map<String, dynamic>>())
          Map<String, dynamic>.from(row),
      ];
      activities.add(labourActivityJson(
        body['activity'] as String,
        hours,
        overtimeHours: body['isOvertime'] == true ? hours : 0,
      ));
      final totalHours = activities.fold<num>(0, (sum, row) => sum + (row['hours'] as num));
      final overtime = activities.fold<num>(0, (sum, row) => sum + (row['overtimeHours'] as num));
      workOrderCosts = {
        ...workOrderCosts,
        workOrderId: {
          ...prior,
          'labourHours': totalHours,
          'overtimeHours': overtime,
          'labourByActivity': activities,
        },
      };
      return http.Response(jsonEncode({'labour': {'id': '900', ...body, 'hours': hours}}), 201);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/maintenance/work-orders/') &&
        path.endsWith('/parts')) {
      final workOrderId = path.split('/')[4];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      partBookingPosts.add((workOrderId, body));
      if (partBookingStatus != 201) {
        return http.Response(jsonEncode({'message': partBookingMessage}), partBookingStatus);
      }
      final quantity = body['quantity'] as num;
      final unitCost = body['unitCost'] as num?;
      final totalCost = unitCost == null ? null : quantity * unitCost;
      final partNo = body['partNo'] as String?;
      // A `stores` booking derives its part number from the catalogue; the
      // fake resolves it off the scripted parts, the same way the real
      // server does.
      final catalogue = body['partId'] == null
          ? null
          : parts.firstWhere(
              (p) => p['id'].toString() == body['partId'].toString(),
              orElse: () => const <String, dynamic>{},
            );
      final prior = workOrderCosts[workOrderId] ?? workOrderCostJson();
      final booked = workOrderPartJson(
        '900',
        partNo: (partNo ?? catalogue?['partNo']) as String?,
        description: (body['description'] as String?) ??
            (catalogue?['description'] as String?) ??
            'Booked part',
        quantity: quantity,
        uomCode: (body['uomCode'] as String?) ?? (catalogue?['uomCode'] as String?) ?? 'EA',
        unitCost: unitCost,
        totalCost: totalCost,
        sourced: body['sourced'] as String? ?? 'stores',
      );
      final bookedParts = [
        ...(prior['parts'] as List<dynamic>).cast<Map<String, dynamic>>(),
        booked,
      ];
      final priced = bookedParts.where((p) => p['totalCost'] != null);
      workOrderCosts = {
        ...workOrderCosts,
        workOrderId: {
          ...prior,
          'parts': bookedParts,
          'partsCost': priced.isEmpty
              ? null
              : priced.fold<num>(0, (sum, p) => sum + (p['totalCost'] as num)),
        },
      };
      return http.Response(jsonEncode({'part': booked}), 201);
    }
    if (path.startsWith('/api/maintenance/sites/') && path.endsWith('/work-orders')) {
      final siteId = path.split('/')[4];
      final orgUnitId = request.url.queryParameters['orgUnitId'];
      final includeHistory = request.url.queryParameters['includeHistory'] == 'true';
      workOrderRequests.add((siteId, orgUnitId, includeHistory));
      if (workOrdersGate != null) await workOrdersGate!.future;
      if (workOrdersStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'Work orders are unavailable.'}),
          workOrdersStatus,
        );
      }
      final scripted = workOrdersByFilter['$siteId|${orgUnitId ?? ''}'];
      final siteWorkOrders = scripted ?? (workOrders[siteId] ?? []);
      // Mirrors the Asset register's own `includeRetired` filtering
      // above: completed/cancelled rows are excluded unless history was
      // asked for (issue #63).
      const historyStatuses = {'completed', 'cancelled'};
      final sent = includeHistory
          ? siteWorkOrders
          : [
              for (final wo in siteWorkOrders)
                if (!historyStatuses.contains(wo['status'])) wo,
            ];
      return http.Response(jsonEncode({'workOrders': sent, 'truncated': workOrdersTruncated}), 200);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/maintenance/work-orders/') &&
        (path.endsWith('/start') || path.endsWith('/complete') || path.endsWith('/cancel'))) {
      // '', 'api', 'maintenance', 'work-orders', ':id', 'start'|'complete'|
      // 'cancel' — segment 4 is the Work order id, segment 5 the action.
      final segments = path.split('/');
      final workOrderId = segments[4];
      final action = segments[5];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      // A floor request is the same endpoint behind a different door
      // (issue #77): recorded separately so a test can prove the device
      // credential and the individual identification each crossed the
      // wire, without disturbing the Account-path lists above.
      final floorDevice = request.headers['x-floor-device'];
      final floorIdentification = request.headers['x-technician-identification'];
      final int status;
      final String message;
      final Map<String, dynamic> update;
      switch (action) {
        case 'start':
          workOrderStarts.add(workOrderId);
          if (floorDevice != null) {
            floorWorkOrderStarts.add({
              'id': workOrderId,
              'device': floorDevice,
              'identification': floorIdentification,
            });
          }
          status = startWorkOrderStatus;
          message = startWorkOrderMessage;
          update = {'status': 'in_progress'};
        case 'complete':
          workOrderCompletions.add((workOrderId, body));
          if (floorDevice != null) {
            floorWorkOrderCompletions.add({
              'id': workOrderId,
              'device': floorDevice,
              'identification': floorIdentification,
              'note': body['note'],
            });
          }
          status = completeWorkOrderStatus;
          message = completeWorkOrderMessage;
          update = {'status': 'completed', 'completionNote': body['note']};
        case 'cancel':
        default:
          workOrderCancellations.add((workOrderId, body));
          status = cancelWorkOrderStatus;
          message = cancelWorkOrderMessage;
          update = {'status': 'cancelled', 'completionNote': body['reason']};
      }
      if (workOrderTransitionGate != null) await workOrderTransitionGate!.future;
      if (status != 200) {
        return http.Response(jsonEncode({'message': message}), status);
      }
      Map<String, dynamic>? updated;
      if (floorDevice != null) {
        floorWorkOrders = [
          for (final wo in floorWorkOrders)
            if (wo['id'] == workOrderId) (updated = {...wo, ...update}) else wo,
        ];
      } else {
        workOrders = {
          for (final entry in workOrders.entries)
            entry.key: [
              for (final wo in entry.value)
                if (wo['id'] == workOrderId) (updated = {...wo, ...update}) else wo,
            ],
        };
      }
      if (updated == null) {
        return http.Response(jsonEncode({'message': 'That Work order does not exist.'}), 404);
      }
      return http.Response(jsonEncode({'workOrder': updated}), 200);
    }
    if (request.method == 'PUT' &&
        path.startsWith('/api/maintenance/work-orders/') &&
        path.endsWith('/assignee')) {
      // '', 'api', 'maintenance', 'work-orders', ':id', 'assignee' —
      // segment 4 is the Work order id.
      final workOrderId = path.split('/')[4];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      // Recorded before the gate, exactly as the asset PATCH handler
      // does — so a test can assert what was sent while the response
      // still hangs.
      workOrderAssignRequests.add((workOrderId, body));
      if (workOrderAssignGate != null) await workOrderAssignGate!.future;
      if (assignWorkOrderStatus != 200) {
        return http.Response(
          jsonEncode({'message': assignWorkOrderMessage}),
          assignWorkOrderStatus,
        );
      }
      final employeeId = body['employeeId'] as String?;
      String? assigneeName;
      for (final candidate in assigneeCandidates) {
        if (candidate['id'] == employeeId) {
          assigneeName = candidate['displayName'] as String;
          break;
        }
      }
      Map<String, dynamic>? updated;
      workOrders = {
        for (final entry in workOrders.entries)
          entry.key: [
            for (final wo in entry.value)
              if (wo['id'] == workOrderId)
                (updated = {...wo, 'assignedTo': employeeId, 'assigneeName': assigneeName})
              else
                wo,
          ],
      };
      if (updated == null) {
        return http.Response(jsonEncode({'message': 'That Work order does not exist.'}), 404);
      }
      return http.Response(jsonEncode({'workOrder': updated}), 200);
    }
    if (request.method == 'POST' && path == '/api/maintenance/work-orders') {
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      workOrderPosts.add(sent);
      if (createWorkOrderStatus != 201) {
        return http.Response(
          jsonEncode({'message': createWorkOrderMessage}),
          createWorkOrderStatus,
        );
      }
      final created = workOrderJson(
        '900',
        'WO-900',
        sent['summary'] as String,
        assetId: sent['assetId'] as String,
        workType: sent['workType'] as String,
        priority: sent['priority'] as int,
      );
      return http.Response(jsonEncode({'workOrder': created}), 201);
    }
    if (request.method == 'POST' && path == '/api/maintenance/requests') {
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      requestPosts.add(sent);
      if (createRequestStatus != 201) {
        return http.Response(jsonEncode({'message': createRequestMessage}), createRequestStatus);
      }
      final created = requestJson(
        '900',
        'MR-900',
        sent['summary'] as String,
        assetId: sent['assetId'] as String,
        description: sent['description'] as String?,
        urgency: sent['urgency'] as String? ?? 'normal',
        productionStopped: sent['productionStopped'] == true,
      );
      return http.Response(jsonEncode({'request': created}), 201);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/maintenance/requests/') &&
        path.endsWith('/accept')) {
      final id = path.split('/')[4];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      requestAccepts.add((id, body));
      if (requestAcceptGate != null) await requestAcceptGate!.future;
      if (acceptRequestStatus != 200) {
        return http.Response(jsonEncode({'message': acceptRequestMessage}), acceptRequestStatus);
      }
      final workOrder = requestWorkOrderJson('900', 'WO-900');
      final updated = _applyRequestChanges(id, {
        'status': 'accepted',
        'triagedAt': DateTime.now().toUtc().toIso8601String(),
        'workOrder': workOrder,
      });
      if (updated == null) {
        return http.Response(jsonEncode({'message': 'That Request does not exist.'}), 404);
      }
      return http.Response(jsonEncode({'request': updated, 'workOrder': workOrder}), 200);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/maintenance/requests/') &&
        path.endsWith('/decline')) {
      final id = path.split('/')[4];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      requestDeclines.add((id, body));
      if (declineRequestStatus != 200) {
        return http.Response(jsonEncode({'message': declineRequestMessage}), declineRequestStatus);
      }
      final updated = _applyRequestChanges(id, {
        'status': 'rejected',
        'rejectionReason': body['reason'],
        'triagedAt': DateTime.now().toUtc().toIso8601String(),
      });
      if (updated == null) {
        return http.Response(jsonEncode({'message': 'That Request does not exist.'}), 404);
      }
      return http.Response(jsonEncode({'request': updated}), 200);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/maintenance/requests/') &&
        path.endsWith('/duplicate')) {
      final id = path.split('/')[4];
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      requestDuplicates.add((id, body));
      if (duplicateRequestStatus != 200) {
        return http.Response(
          jsonEncode({'message': duplicateRequestMessage}),
          duplicateRequestStatus,
        );
      }
      final updated = _applyRequestChanges(id, {
        'status': 'duplicate',
        'duplicateOfId': body['duplicateOfId']?.toString(),
        'triagedAt': DateTime.now().toUtc().toIso8601String(),
      });
      if (updated == null) {
        return http.Response(jsonEncode({'message': 'That Request does not exist.'}), 404);
      }
      return http.Response(jsonEncode({'request': updated}), 200);
    }
    if (path.startsWith('/api/maintenance/sites/') && path.endsWith('/requests/mine')) {
      final siteId = path.split('/')[4];
      myRequestSites.add(siteId);
      if (myRequestsGate != null) await myRequestsGate!.future;
      if (myRequestsStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'Your requests are unavailable.'}),
          myRequestsStatus,
        );
      }
      return http.Response(jsonEncode({'requests': myRequests[siteId] ?? []}), 200);
    }
    if (path.startsWith('/api/maintenance/sites/') && path.endsWith('/requests')) {
      final siteId = path.split('/')[4];
      triageRequestSites.add(siteId);
      if (requestsGate != null) await requestsGate!.future;
      if (requestsStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The requests are unavailable.'}),
          requestsStatus,
        );
      }
      return http.Response(jsonEncode({'requests': triageRequests[siteId] ?? []}), 200);
    }
    if (request.method == 'POST' && path == '/api/maintenance/parts') {
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      partPosts.add(sent);
      if (createPartStatus != 201) {
        return http.Response(jsonEncode({'message': createPartMessage}), createPartStatus);
      }
      final created = partJson(
        '900',
        sent['partNo'] as String,
        sent['description'] as String,
        uomCode: sent['uomCode'] as String,
      );
      parts = [...parts, created];
      return http.Response(jsonEncode({'part': created}), 201);
    }
    if (path == '/api/maintenance/parts') {
      if (partsStatus != 200) {
        return http.Response(jsonEncode({'message': 'The parts catalogue is unavailable.'}), partsStatus);
      }
      final includeInactive = request.url.queryParameters['includeInactive'] == 'true';
      final sent = includeInactive ? parts : [for (final p in parts) if (p['isActive'] != false) p];
      return http.Response(jsonEncode({'parts': sent}), 200);
    }
    if (path.startsWith('/api/maintenance/sites/') && path.endsWith('/stores')) {
      final siteId = path.split('/')[4];
      storeSites.add(siteId);
      if (storesStatus != 200) {
        return http.Response(jsonEncode({'message': 'The stores are unavailable.'}), storesStatus);
      }
      final includeInactive = request.url.queryParameters['includeInactive'] == 'true';
      final siteStores = stores[siteId] ?? [];
      final sent = includeInactive
          ? siteStores
          : [for (final s in siteStores) if (s['isActive'] != false) s];
      return http.Response(jsonEncode({'stores': sent}), 200);
    }
    if (request.method == 'POST' &&
        path.startsWith('/api/maintenance/stores/') &&
        path.endsWith('/receipts')) {
      final storeId = path.split('/')[4];
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      receiptPosts.add((storeId, sent));
      if (createReceiptStatus != 201) {
        return http.Response(jsonEncode({'message': createReceiptMessage}), createReceiptStatus);
      }
      final partId = sent['partId'].toString();
      final quantity = sent['quantity'] as num;
      final existing = [...(stock[storeId] ?? const <Map<String, dynamic>>[])];
      final index = existing.indexWhere((row) => row['partId'].toString() == partId);
      final prior = index >= 0 ? existing[index]['quantity'] as num : 0;
      final onHand = prior + quantity;
      final part = parts.firstWhere(
        (p) => p['id'].toString() == partId,
        orElse: () => const <String, dynamic>{},
      );
      final row = stockLevelJson(
        partId,
        part['partNo'] as String? ?? 'PART',
        part['description'] as String? ?? '',
        onHand,
        uomCode: part['uomCode'] as String? ?? 'EA',
      );
      if (index >= 0) {
        existing[index] = row;
      } else {
        existing.add(row);
      }
      stock = {...stock, storeId: existing};
      return http.Response(
        jsonEncode({
          'movement': {
            'id': '900',
            'partId': partId,
            'partNo': row['partNo'],
            'description': row['description'],
            'uomCode': row['uomCode'],
            'storeId': storeId,
            'quantity': quantity,
            'movementType': 'receipt',
            'reason': sent['reason'] ?? 'received',
            'occurredAt': DateTime.now().toUtc().toIso8601String(),
          },
          'onHand': onHand,
        }),
        201,
      );
    }
    if (path.startsWith('/api/maintenance/stores/') && path.endsWith('/stock')) {
      final storeId = path.split('/')[4];
      stockReads.add(storeId);
      if (storeStockStatus != 200) {
        return http.Response(jsonEncode({'message': 'That store could not be read.'}), storeStockStatus);
      }
      final store = storeRows[storeId];
      if (store == null) {
        return http.Response(jsonEncode({'message': 'Store not found'}), 404);
      }
      return http.Response(jsonEncode({'store': store, 'stock': stock[storeId] ?? []}), 200);
    }
    if (request.method == 'GET' &&
        path.startsWith('/api/maintenance/stores/') &&
        path.split('/').length == 5) {
      final storeId = path.split('/')[4];
      final store = storeRows[storeId];
      if (store == null) {
        return http.Response(jsonEncode({'message': 'Store not found'}), 404);
      }
      return http.Response(jsonEncode({'store': store}), 200);
    }
    return null;
  }
}

/// Forwarders so tests keep reading and writing `wire.x` for the members that now live on
/// [MaintenanceWire] (only the ones a test or helper actually touches).
extension MaintenanceWireMembers on FakeWire {
  Map<String, List<Map<String, dynamic>>> get assets => maintenance.assets;
  set assets(Map<String, List<Map<String, dynamic>>> value) => maintenance.assets = value;
  int get assetsStatus => maintenance.assetsStatus;
  set assetsStatus(int value) => maintenance.assetsStatus = value;
  List<Map<String, dynamic>> get assetPosts => maintenance.assetPosts;
  List<(String, Map<String, dynamic>)> get assetPatches => maintenance.assetPatches;
  Completer<void>? get assetPatchGate => maintenance.assetPatchGate;
  set assetPatchGate(Completer<void>? value) => maintenance.assetPatchGate = value;
  Completer<void>? get assetsGate => maintenance.assetsGate;
  set assetsGate(Completer<void>? value) => maintenance.assetsGate = value;
  Map<String, List<Map<String, dynamic>>> get workOrders => maintenance.workOrders;
  set workOrders(Map<String, List<Map<String, dynamic>>> value) => maintenance.workOrders = value;
  int get workOrdersStatus => maintenance.workOrdersStatus;
  set workOrdersStatus(int value) => maintenance.workOrdersStatus = value;
  Map<String, List<Map<String, dynamic>>> get workOrdersByFilter => maintenance.workOrdersByFilter;
  List<(String, String?, bool)> get workOrderRequests => maintenance.workOrderRequests;
  Completer<void>? get workOrdersGate => maintenance.workOrdersGate;
  set workOrdersGate(Completer<void>? value) => maintenance.workOrdersGate = value;
  String get createWorkOrderMessage => maintenance.createWorkOrderMessage;
  set createWorkOrderMessage(String value) => maintenance.createWorkOrderMessage = value;
  List<Map<String, dynamic>> get workOrderPosts => maintenance.workOrderPosts;
  String get assignWorkOrderMessage => maintenance.assignWorkOrderMessage;
  set assignWorkOrderMessage(String value) => maintenance.assignWorkOrderMessage = value;
  List<(String, Map<String, dynamic>)> get workOrderAssignRequests => maintenance.workOrderAssignRequests;
  Completer<void>? get workOrderAssignGate => maintenance.workOrderAssignGate;
  set workOrderAssignGate(Completer<void>? value) => maintenance.workOrderAssignGate = value;
  String get completeWorkOrderMessage => maintenance.completeWorkOrderMessage;
  set completeWorkOrderMessage(String value) => maintenance.completeWorkOrderMessage = value;
  List<String> get workOrderStarts => maintenance.workOrderStarts;
  List<(String, Map<String, dynamic>)> get workOrderCompletions => maintenance.workOrderCompletions;
  List<(String, Map<String, dynamic>)> get workOrderCancellations => maintenance.workOrderCancellations;
  Completer<void>? get workOrderTransitionGate => maintenance.workOrderTransitionGate;
  set workOrderTransitionGate(Completer<void>? value) => maintenance.workOrderTransitionGate = value;
  Map<String, List<Map<String, dynamic>>> get triageRequests => maintenance.triageRequests;
  set triageRequests(Map<String, List<Map<String, dynamic>>> value) => maintenance.triageRequests = value;
  int get requestsStatus => maintenance.requestsStatus;
  set requestsStatus(int value) => maintenance.requestsStatus = value;
  List<String> get triageRequestSites => maintenance.triageRequestSites;
  Completer<void>? get requestsGate => maintenance.requestsGate;
  set requestsGate(Completer<void>? value) => maintenance.requestsGate = value;
  Completer<void>? get requestAcceptGate => maintenance.requestAcceptGate;
  set requestAcceptGate(Completer<void>? value) => maintenance.requestAcceptGate = value;
  Map<String, List<Map<String, dynamic>>> get myRequests => maintenance.myRequests;
  set myRequests(Map<String, List<Map<String, dynamic>>> value) => maintenance.myRequests = value;
  int get myRequestsStatus => maintenance.myRequestsStatus;
  set myRequestsStatus(int value) => maintenance.myRequestsStatus = value;
  List<Map<String, dynamic>> get requestPosts => maintenance.requestPosts;
  List<(String, Map<String, dynamic>)> get requestAccepts => maintenance.requestAccepts;
  List<(String, Map<String, dynamic>)> get requestDeclines => maintenance.requestDeclines;
  List<(String, Map<String, dynamic>)> get requestDuplicates => maintenance.requestDuplicates;
  Map<String, List<Map<String, dynamic>>> get downtime => maintenance.downtime;
  set downtime(Map<String, List<Map<String, dynamic>>> value) => maintenance.downtime = value;
  int get downtimeStatus => maintenance.downtimeStatus;
  set downtimeStatus(int value) => maintenance.downtimeStatus = value;
  bool get downtimeTruncated => maintenance.downtimeTruncated;
  set downtimeTruncated(bool value) => maintenance.downtimeTruncated = value;
  bool get workOrdersTruncated => maintenance.workOrdersTruncated;
  set workOrdersTruncated(bool value) => maintenance.workOrdersTruncated = value;
  List<String> get downtimeSites => maintenance.downtimeSites;
  Completer<void>? get downtimeGate => maintenance.downtimeGate;
  set downtimeGate(Completer<void>? value) => maintenance.downtimeGate = value;
  Completer<void>? get downtimeCloseGate => maintenance.downtimeCloseGate;
  set downtimeCloseGate(Completer<void>? value) => maintenance.downtimeCloseGate = value;
  List<Map<String, dynamic>> get downtimePosts => maintenance.downtimePosts;
  List<(String, Map<String, dynamic>)> get downtimeCloses => maintenance.downtimeCloses;
  List<(String, Map<String, dynamic>)> get downtimeClassifications => maintenance.downtimeClassifications;
  List<Map<String, dynamic>> get jobPlans => maintenance.jobPlans;
  set jobPlans(List<Map<String, dynamic>> value) => maintenance.jobPlans = value;
  int get jobPlansStatus => maintenance.jobPlansStatus;
  set jobPlansStatus(int value) => maintenance.jobPlansStatus = value;
  List<Map<String, dynamic>> get jobPlanPosts => maintenance.jobPlanPosts;
  List<(String, Map<String, dynamic>)> get jobPlanPatches => maintenance.jobPlanPatches;
  Completer<void>? get jobPlansGate => maintenance.jobPlansGate;
  set jobPlansGate(Completer<void>? value) => maintenance.jobPlansGate = value;
  Map<String, List<Map<String, dynamic>>> get pmSchedules => maintenance.pmSchedules;
  set pmSchedules(Map<String, List<Map<String, dynamic>>> value) => maintenance.pmSchedules = value;
  int get pmSchedulesStatus => maintenance.pmSchedulesStatus;
  set pmSchedulesStatus(int value) => maintenance.pmSchedulesStatus = value;
  List<Map<String, dynamic>> get pmSchedulePosts => maintenance.pmSchedulePosts;
  Completer<void>? get pmSchedulesGate => maintenance.pmSchedulesGate;
  set pmSchedulesGate(Completer<void>? value) => maintenance.pmSchedulesGate = value;
  Map<String, List<Map<String, dynamic>>> get meters => maintenance.meters;
  set meters(Map<String, List<Map<String, dynamic>>> value) => maintenance.meters = value;
  int get metersStatus => maintenance.metersStatus;
  set metersStatus(int value) => maintenance.metersStatus = value;
  List<String> get meterSites => maintenance.meterSites;
  List<Map<String, dynamic>> get meterPosts => maintenance.meterPosts;
  List<(String, Map<String, dynamic>)> get meterReadingPosts => maintenance.meterReadingPosts;
  List<(String, Map<String, dynamic>)> get meterRolloverPosts => maintenance.meterRolloverPosts;
  List<(String, String, Map<String, dynamic>)> get taskReadingPosts => maintenance.taskReadingPosts;
  List<String> get workOrderDetailRequests => maintenance.workOrderDetailRequests;
  List<(String, Map<String, dynamic>)> get labourPosts => maintenance.labourPosts;
  List<(String, Map<String, dynamic>)> get partBookingPosts => maintenance.partBookingPosts;
  int get boardStatus => maintenance.boardStatus;
  set boardStatus(int value) => maintenance.boardStatus = value;
  List<(String, String?, String, String?)> get boardRequests => maintenance.boardRequests;
  Completer<void>? get boardGate => maintenance.boardGate;
  set boardGate(Completer<void>? value) => maintenance.boardGate = value;
  List<Map<String, dynamic>> get parts => maintenance.parts;
  set parts(List<Map<String, dynamic>> value) => maintenance.parts = value;
  int get partsStatus => maintenance.partsStatus;
  set partsStatus(int value) => maintenance.partsStatus = value;
  List<Map<String, dynamic>> get partPosts => maintenance.partPosts;
  Map<String, List<Map<String, dynamic>>> get stores => maintenance.stores;
  set stores(Map<String, List<Map<String, dynamic>>> value) => maintenance.stores = value;
  int get storesStatus => maintenance.storesStatus;
  set storesStatus(int value) => maintenance.storesStatus = value;
  Map<String, List<Map<String, dynamic>>> get stock => maintenance.stock;
  set stock(Map<String, List<Map<String, dynamic>>> value) => maintenance.stock = value;
  int get storeStockStatus => maintenance.storeStockStatus;
  set storeStockStatus(int value) => maintenance.storeStockStatus = value;
  List<(String, Map<String, dynamic>)> get receiptPosts => maintenance.receiptPosts;
  Map<String, dynamic> get floor => maintenance.floor;
  List<Map<String, dynamic>> get floorWorkOrders => maintenance.floorWorkOrders;
  set floorWorkOrders(List<Map<String, dynamic>> value) => maintenance.floorWorkOrders = value;
  int get floorWorkOrdersStatus => maintenance.floorWorkOrdersStatus;
  set floorWorkOrdersStatus(int value) => maintenance.floorWorkOrdersStatus = value;
  List<String> get floorReads => maintenance.floorReads;
  Completer<void>? get floorGate => maintenance.floorGate;
  set floorGate(Completer<void>? value) => maintenance.floorGate = value;
  int get floorIdentifyStatus => maintenance.floorIdentifyStatus;
  set floorIdentifyStatus(int value) => maintenance.floorIdentifyStatus = value;
  String get floorIdentificationToken => maintenance.floorIdentificationToken;
  set floorIdentificationToken(String value) => maintenance.floorIdentificationToken = value;
  List<Map<String, dynamic>> get floorIdentifications => maintenance.floorIdentifications;
  List<Map<String, dynamic>> get floorWorkOrderStarts => maintenance.floorWorkOrderStarts;
  List<Map<String, dynamic>> get floorWorkOrderCompletions => maintenance.floorWorkOrderCompletions;
}

/// One Asset as `GET /api/maintenance/sites/:siteId/assets` sends it.
Map<String, dynamic> assetJson(
  String id,
  String code,
  String name, {
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String siteId = '1',
  String assetType = 'machine',
  String criticality = 'medium',
  bool isActive = true,
  String? parentId,
}) =>
    {
      'id': id,
      'code': code,
      'name': name,
      'assetType': assetType,
      'criticality': criticality,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'orgUnitCode': orgUnitName.toUpperCase().replaceAll(' ', '-'),
      'siteId': siteId,
      'isActive': isActive,
      'parentId': parentId,
      'assetLevel': 'machine',
    };

/// One Work order as `GET /api/maintenance/sites/:siteId/work-orders` sends
/// it (issue #57) — always an open one, since the server itself excludes
/// completed/closed/cancelled from that read.
///
/// Mirrors `toWorkOrder` (backend/src/modules/maintenance/work-orders.js) key
/// for key, in its own field order: a flat row, no nested `asset`/`orgUnit`
/// map and no `assignee` string. A change to one of these should prompt a
/// look at the other.
Map<String, dynamic> workOrderJson(
  String id,
  String workOrderNo,
  String summary, {
  String assetId = '7',
  String assetCode = 'PRESS-1',
  String assetName = 'Press 1',
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String siteId = '1',
  String? description,
  String workType = 'corrective',
  int priority = 3,
  // 'approved' is the first status this slice's own state machine offers
  // (issue #63) — 'open' was never a real status, a leftover the four-state
  // UI made untenable.
  String status = 'approved',
  String? assignedTo,
  String? assigneeName,
  DateTime? createdAt,
  DateTime? updatedAt,
}) =>
    {
      'id': id,
      'workOrderNo': workOrderNo,
      'assetId': assetId,
      'assetCode': assetCode,
      'assetName': assetName,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'siteId': siteId,
      'summary': summary,
      'description': description,
      'workType': workType,
      'priority': priority,
      'status': status,
      'assignedTo': assignedTo,
      'assigneeName': assigneeName,
      'createdAt': (createdAt ?? DateTime.now()).toUtc().toIso8601String(),
      'updatedAt': (updatedAt ?? DateTime.now()).toUtc().toIso8601String(),
    };

/// One activity's booked hours as `workOrderCost.labourByActivity` sends it —
/// mirrors `work-order-cost.js`'s own row shape.
Map<String, dynamic> labourActivityJson(String activity, num hours, {num overtimeHours = 0}) =>
    {'activity': activity, 'hours': hours, 'overtimeHours': overtimeHours};

/// One fitted part as `workOrderCost.parts` sends it — mirrors
/// `toBookedPart` (work-order-cost.js) key for key.
Map<String, dynamic> workOrderPartJson(
  String id, {
  String? partNo,
  String description = 'Bought for this job',
  num quantity = 1,
  String uomCode = 'EA',
  num? unitCost,
  String currency = 'USD',
  num? totalCost,
  String sourced = 'purchased',
}) =>
    {
      'id': id,
      'workOrderId': '101',
      'partNo': partNo,
      'description': description,
      'quantity': quantity,
      'uomCode': uomCode,
      'unitCost': unitCost,
      'currency': currency,
      'totalCost': totalCost,
      'sourced': sourced,
      'fittedAt': null,
    };

/// What a Work order has cost so far (issue #75), as the `cost` object on the
/// detail read sends it — mirrors `workOrderCost` (work-order-cost.js). Labour
/// hours and the parts cost are two separate facts; no combined total exists.
Map<String, dynamic> workOrderCostJson({
  num labourHours = 0,
  num overtimeHours = 0,
  List<Map<String, dynamic>>? labourByActivity,
  List<Map<String, dynamic>>? parts,
  num? partsCost,
}) =>
    {
      'labourHours': labourHours,
      'overtimeHours': overtimeHours,
      'labourByActivity': labourByActivity ?? const [],
      'parts': parts ?? const [],
      'partsCost': partsCost,
    };

/// The Work order an accepted Request produced, as the nested `workOrder` map
/// on a Request row sends it (issue #72, ADR-0014) — `{id, workOrderNo,
/// status}`, nothing more.
Map<String, dynamic> requestWorkOrderJson(
  String id,
  String workOrderNo, {
  String status = 'approved',
}) =>
    {'id': id, 'workOrderNo': workOrderNo, 'status': status};

/// One Request as `GET /api/maintenance/sites/:siteId/requests` (the triage
/// queue), `.../requests/mine`, and the raise/accept/decline/duplicate routes
/// send it (issue #72).
///
/// Mirrors `toRequest` (backend/src/modules/maintenance/requests.js) key for
/// key, in its own field order: a flat row plus a nested `workOrder` map or
/// null. `workOrder` is non-null only for an accepted Request.
Map<String, dynamic> requestJson(
  String id,
  String requestNo,
  String summary, {
  String assetId = '7',
  String assetCode = 'PRESS-1',
  String assetName = 'Press 1',
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String? description,
  String urgency = 'normal',
  bool productionStopped = false,
  String? reportedBy = '20',
  String? reporterName = 'Jane Doe',
  DateTime? reportedAt,
  String status = 'new',
  DateTime? triagedAt,
  String? rejectionReason,
  String? duplicateOfId,
  Map<String, dynamic>? workOrder,
}) =>
    {
      'id': id,
      'requestNo': requestNo,
      'assetId': assetId,
      'assetCode': assetCode,
      'assetName': assetName,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'summary': summary,
      'description': description,
      'urgency': urgency,
      'productionStopped': productionStopped,
      'reportedBy': reportedBy,
      'reporterName': reporterName,
      'reportedAt': (reportedAt ?? DateTime.now()).toUtc().toIso8601String(),
      'status': status,
      'triagedAt': triagedAt?.toUtc().toIso8601String(),
      'rejectionReason': rejectionReason,
      'duplicateOfId': duplicateOfId,
      'workOrder': workOrder,
    };

/// One Downtime event as `GET /api/maintenance/sites/:siteId/downtime`, the
/// Breakdown report and the two row actions send it (issue #73).
///
/// Mirrors `toDowntimeEvent` (backend/src/modules/maintenance/downtime.js) key
/// for key, in its own field order: a flat row, no nested `asset`/`orgUnit`
/// map. `status` is the generated column — `open` while `endedAt` is null,
/// `unclassified` once closed with no reason, `closed` otherwise.
Map<String, dynamic> downtimeJson(
  String id, {
  String assetId = '7',
  String assetCode = 'PRESS-1',
  String assetName = 'Press 1',
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  DateTime? startedAt,
  DateTime? endedAt,
  num? durationMinutes,
  String status = 'open',
  String? downtimeReasonId,
  String? downtimeReasonName,
  String? description,
  String? reportedBy = '20',
  String? reporterName = 'Jane Doe',
  DateTime? classifiedAt,
  String source = 'manual',
}) =>
    {
      'id': id,
      'assetId': assetId,
      'assetCode': assetCode,
      'assetName': assetName,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'startedAt': (startedAt ?? DateTime.now()).toUtc().toIso8601String(),
      'endedAt': endedAt?.toUtc().toIso8601String(),
      'durationMinutes': durationMinutes,
      'status': status,
      'downtimeReasonId': downtimeReasonId,
      'downtimeReasonName': downtimeReasonName,
      'description': description,
      'reportedBy': reportedBy,
      'reporterName': reporterName,
      'classifiedAt': classifiedAt?.toUtc().toIso8601String(),
      'source': source,
    };

/// One Downtime reason as `GET /api/maintenance/downtime-reasons` sends it
/// (issue #73) — the classify picker's own catalogue.
Map<String, dynamic> downtimeReasonJson(
  String id,
  String code,
  String name, {
  String lossCategory = 'unplanned',
  bool isPlanned = false,
  bool requiresComment = false,
}) =>
    {
      'id': id,
      'code': code,
      'name': name,
      'lossCategory': lossCategory,
      'isPlanned': isPlanned,
      'requiresComment': requiresComment,
    };

/// One Job plan task as `GET /api/maintenance/job-plans` sends it (issue #74)
/// — mirrors `toJobPlanTask` (job-plans.js) key for key, with the required
/// Skill's name already resolved by the server's own join.
Map<String, dynamic> jobPlanTaskJson(
  String id,
  int stepNo,
  String instruction, {
  String? skillId,
  String? skillName,
  num? estimatedHours,
}) =>
    {
      'id': id,
      'stepNo': stepNo,
      'instruction': instruction,
      'skillId': skillId,
      'skillName': skillName,
      'estimatedHours': estimatedHours,
    };

/// One Job plan as `GET /api/maintenance/job-plans` sends it (issue #74) —
/// mirrors `toJobPlan` (job-plans.js) key for key: a flat row plus an ordered
/// `tasks` list.
Map<String, dynamic> jobPlanJson(
  String id,
  String code,
  String name, {
  String? description,
  String workType = 'preventive',
  num? estimatedHours,
  bool requiresShutdown = false,
  String? safetyNote,
  bool isActive = true,
  List<Map<String, dynamic>> tasks = const [],
}) =>
    {
      'id': id,
      'code': code,
      'name': name,
      'description': description,
      'workType': workType,
      'estimatedHours': estimatedHours,
      'requiresShutdown': requiresShutdown,
      'safetyNote': safetyNote,
      'isActive': isActive,
      'tasks': tasks,
    };

/// One PM schedule as `GET /api/maintenance/sites/:siteId/pm-schedules` sends
/// it (issue #74) — mirrors `toPmSchedule` (pm-schedules.js) key for key: a
/// flat row, no nested `asset`/`orgUnit`/`jobPlan` maps.
Map<String, dynamic> pmScheduleJson(
  String id,
  String code,
  String name, {
  String assetId = '7',
  String assetCode = 'PRESS-1',
  String assetName = 'Press 1',
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String jobPlanId = '5',
  String jobPlanName = 'Annual service',
  int? intervalDays = 30,
  String? assetMeterId,
  String? meterCode,
  String? meterName,
  String? meterType,
  num? intervalMeter,
  num? lastCompletedMeter,
  num? nextDueMeter,
  num? currentMeter,
  bool meterDue = false,
  String anchor = 'completed',
  int leadTimeDays = 7,
  int priority = 3,
  String? lastCompletedOn,
  String? nextDueOn,
  bool isActive = true,
  int? daysUntilDue,
}) =>
    {
      'id': id,
      'code': code,
      'name': name,
      'assetId': assetId,
      'assetCode': assetCode,
      'assetName': assetName,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'jobPlanId': jobPlanId,
      'jobPlanName': jobPlanName,
      'intervalDays': intervalDays,
      'assetMeterId': assetMeterId,
      'meterCode': meterCode,
      'meterName': meterName,
      'meterType': meterType,
      'intervalMeter': intervalMeter,
      'lastCompletedMeter': lastCompletedMeter,
      'nextDueMeter': nextDueMeter,
      'currentMeter': currentMeter,
      'meterDue': meterDue,
      'anchor': anchor,
      'leadTimeDays': leadTimeDays,
      'priority': priority,
      'lastCompletedOn': lastCompletedOn,
      'nextDueOn': nextDueOn,
      'isActive': isActive,
      'daysUntilDue': daysUntilDue,
    };

/// One meter as `GET /api/maintenance/sites/:siteId/meters` sends it (issue
/// #79) — mirrors `toMeter` (meters.js) key for key.
Map<String, dynamic> meterJson(
  String id,
  String code,
  String name, {
  String assetId = '7',
  String assetCode = 'PRESS-1',
  String assetName = 'Press 1',
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String siteId = '1',
  String uomCode = 'H',
  String uomName = 'Hour',
  String meterType = 'cumulative',
  num rolloverOffset = 0,
  bool isActive = true,
  num? latestReading,
  String? latestReadAt,
  num accumulatedUse = 0,
}) =>
    {
      'id': id,
      'assetId': assetId,
      'assetCode': assetCode,
      'assetName': assetName,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'siteId': siteId,
      'code': code,
      'name': name,
      'uomCode': uomCode,
      'uomName': uomName,
      'meterType': meterType,
      'rolloverOffset': rolloverOffset,
      'isActive': isActive,
      'latestReading': latestReading,
      'latestReadAt': latestReadAt,
      'accumulatedUse': accumulatedUse,
    };

/// One unit of measure as `GET /api/maintenance/units-of-measure` sends it
/// (issue #79, reused by #80) — the baseline catalogue the meter form, the
/// Part form and the Quality Module's Product form (#203) all choose from.
Map<String, dynamic> unitOfMeasureJson(String code, String name, {String dimension = 'time'}) => {
      'code': code,
      'name': name,
      'dimension': dimension,
    };

/// One Work order task as `GET /api/maintenance/work-orders/:id` sends it
/// (issue #74) — mirrors `toWorkOrderTask` (work-orders.js) key for key.
Map<String, dynamic> workOrderTaskJson(
  String id,
  int stepNo,
  String instruction, {
  String? skillId,
  String? skillName,
  String status = 'pending',
  String? note,
  num? reading,
  String? assetMeterId,
  String? meterCode,
  String? meterName,
}) =>
    {
      'id': id,
      'stepNo': stepNo,
      'instruction': instruction,
      'skillId': skillId,
      'skillName': skillName,
      'status': status,
      'note': note,
      'reading': reading,
      'assetMeterId': assetMeterId,
      'meterCode': meterCode,
      'meterName': meterName,
    };

/// One held skill as `GET /api/people/employees/assignee-candidates` sends
/// it, nested under a candidate — mirrors `directory.js`'s per-skill shape
/// plus `isLapsed` (issue #62).
Map<String, dynamic> heldSkillJson(
  String id,
  String skillId,
  String code,
  String name, {
  int proficiencyLevel = 3,
  String? expiresOn,
  bool isLapsed = false,
}) =>
    {
      'id': id,
      'proficiencyLevel': proficiencyLevel,
      'assessedOn': '2024-01-01',
      'expiresOn': expiresOn,
      'isLapsed': isLapsed,
      'skill': {'id': skillId, 'code': code, 'name': name},
    };

/// One candidate as `GET /api/people/employees/assignee-candidates` sends
/// it (issue #62) — every Active Employee, with the skills each currently
/// holds.
Map<String, dynamic> assigneeCandidateJson(
  String id,
  String displayName, {
  String employeeNo = 'E-1',
  List<Map<String, dynamic>> skills = const [],
}) =>
    {
      'id': id,
      'employeeNo': employeeNo,
      'displayName': displayName,
      'skills': skills,
    };

/// One Part as `GET /api/maintenance/parts` sends it (issue #80) — mirrors
/// `toPart` (inventory.js) key for key.
Map<String, dynamic> partJson(
  String id,
  String partNo,
  String description, {
  String uomCode = 'EA',
  bool isActive = true,
}) =>
    {
      'id': id,
      'partNo': partNo,
      'description': description,
      'uomCode': uomCode,
      'isActive': isActive,
    };

/// One Store as `GET /api/maintenance/sites/:siteId/stores` and
/// `GET /api/maintenance/stores/:id` send it (issue #80) — mirrors `toStore`
/// (inventory.js) key for key.
Map<String, dynamic> storeJson(
  String id,
  String code,
  String name, {
  String siteId = '1',
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  bool isActive = true,
}) =>
    {
      'id': id,
      'siteId': siteId,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'code': code,
      'name': name,
      'isActive': isActive,
    };

/// One row of a store's stock as `GET
/// /api/maintenance/stores/:storeId/stock` sends it (issue #80) — mirrors
/// `toStockLevel` (inventory.js) key for key.
Map<String, dynamic> stockLevelJson(
  String partId,
  String partNo,
  String description,
  num quantity, {
  String uomCode = 'EA',
}) =>
    {
      'partId': partId,
      'partNo': partNo,
      'description': description,
      'uomCode': uomCode,
      'quantity': quantity,
    };

/// One KPI as `GET /api/maintenance/sites/:siteId/board` sends it (issue #76).
/// `value` and `targetValue` are `number | null` on the wire: a null `value`
/// is an unmeasured KPI, never a zero.
Map<String, dynamic> boardKpiJson(
  String code,
  String name, {
  String unit = '',
  String direction = 'higher_better',
  int decimalPlaces = 1,
  String formulaText = 'a formula',
  num? value,
  required String status,
  num? targetValue,
}) =>
    {
      'code': code,
      'name': name,
      'unit': unit,
      'direction': direction,
      'decimalPlaces': decimalPlaces,
      'formulaText': formulaText,
      'value': value,
      'status': status,
      'targetValue': targetValue,
    };

/// One Pillar as the board sends it. [hasData] defaults to whether any of
/// [kpis] carries a measured `value`, the same rule the server applies.
Map<String, dynamic> boardPillarJson(
  String code,
  String name, {
  int sortOrder = 0,
  required List<Map<String, dynamic>> kpis,
  bool? hasData,
}) =>
    {
      'code': code,
      'name': name,
      'sortOrder': sortOrder,
      'hasData': hasData ?? kpis.any((kpi) => kpi['value'] != null),
      'kpis': kpis,
    };

/// Picks one record out of an `AppSearchField` the way a person does: type a
/// term, wait out the debounce, then tap the suggestion row the field offers.
///
/// A test that wants to assert what the field *displays* after the pick reads
/// the `TextField`'s own controller — the field writes the chosen record's
/// display string there and renders it as nothing else.
Future<void> pickSuggestion(
  WidgetTester tester, {
  required Key fieldKey,
  required String term,
  required Key suggestionKey,
}) async {
  await typeInSearchField(tester, fieldKey, term);
  await tapIn(tester, find.byKey(suggestionKey));
}
