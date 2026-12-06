/// The Quality Module's slice of the fake wire (issue #692): its scripted endpoints, state and
/// recorders, mirroring `lib/quality/quality_routes.dart`. `FakeWire` mounts it and asks it for its prefixes.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:flutter/material.dart' show Key, TextField;
import 'package:flutter_test/flutter_test.dart' show WidgetTester, find;
import 'package:lean_platform/quality/quality_photo.dart';
import 'package:lean_platform/quality/quality_photo_picker.dart';

import '../harness.dart';

/// The Quality Module's scripted endpoints, state and recorders, moved out of `FakeWire`.
class QualityWire implements ModuleWire {
  QualityWire({
    this.floorCataloguesStatus = 200,
    this.floorNonconformanceStatus = 201,
    this.floorNonconformanceMessage = "Outside the caller's granted Org Units",
    List<Map<String, dynamic>>? products,
    this.productsStatus = 200,
    this.createProductStatus = 201,
    this.createProductMessage = 'a Product with this code already exists',
    this.updateProductStatus = 200,
    this.updateProductMessage = 'That Product could not be changed.',
    List<Map<String, dynamic>>? defectCodes,
    this.defectCodesStatus = 200,
    this.createDefectCodeStatus = 201,
    this.createDefectCodeMessage = 'a Defect code with this code already exists',
    this.updateDefectCodeStatus = 200,
    this.updateDefectCodeMessage = 'That Defect code could not be changed.',
    List<Map<String, dynamic>>? customers,
    this.customersStatus = 200,
    this.createCustomerStatus = 201,
    this.createCustomerMessage = 'a Customer with this code already exists',
    this.updateCustomerStatus = 200,
    this.updateCustomerMessage = 'That Customer could not be changed.',
    Map<String, List<Map<String, dynamic>>>? complaints,
    this.complaintsStatus = 200,
    this.complaintDetailStatus = 200,
    this.complaintsTruncated = false,
    this.createComplaintStatus = 201,
    this.createComplaintMessage = 'customerId must be a valid Customer id',
    this.respondToComplaintStatus = 200,
    this.respondToComplaintMessage = 'responseNote is required to close a complaint',
    this.complaintNonconformanceStatus = 201,
    this.complaintNonconformanceMessage = 'that Non-conformance is about another Product',
    this.linkComplaintStatus = 200,
    this.linkComplaintMessage = 'this Customer complaint already names a Non-conformance',
    List<Map<String, dynamic>>? suppliers,
    this.suppliersStatus = 200,
    this.createSupplierStatus = 201,
    this.createSupplierMessage = 'a Supplier with this code already exists',
    this.updateSupplierStatus = 200,
    this.updateSupplierMessage = 'That Supplier could not be changed.',
    Map<String, List<Map<String, dynamic>>>? supplierNcrs,
    this.supplierNcrsStatus = 200,
    this.supplierNcrDetailStatus = 200,
    this.supplierNcrsTruncated = false,
    this.createSupplierNcrStatus = 201,
    this.createSupplierNcrMessage = 'supplierId must be a valid Supplier id',
    this.supplierNcrDispositionStatus = 200,
    this.supplierNcrDispositionMessage = 'disposition must be one of: return_to_supplier, scrap',
    this.supplierNcrCloseStatus = 200,
    this.supplierNcrCloseMessage = 'that supplier NCR is closed and cannot be changed',
    this.supplierNcrNonconformanceStatus = 201,
    this.supplierNcrNonconformanceMessage =
        'productId is required: this supplier NCR carries no Product to record the Non-conformance about',
    this.linkSupplierNcrStatus = 200,
    this.linkSupplierNcrMessage = 'this supplier NCR already names a Non-conformance',
    Map<String, List<Map<String, dynamic>>>? nonconformances,
    this.nonconformancesStatus = 200,
    this.nonconformancesTruncated = false,
    this.createNonconformanceStatus = 201,
    this.createNonconformanceMessage = 'productId must be a valid Product id',
    this.changeNonconformanceStatus = 200,
    this.changeNonconformanceMessage = 'severity cannot be lowered; only a holder of Quality authority may do that',
    this.increaseNonconformanceQuantityStatus = 200,
    this.increaseNonconformanceQuantityMessage = 'the affected quantity can only be increased',
    this.recordNonconformanceActStatus = 201,
    this.recordNonconformanceActMessage =
        'that is more than the quantity still undecided on this Non-conformance',
  })  : products = products ?? [],
        defectCodes = defectCodes ?? [],
        customers = customers ?? [],
        complaints = complaints ?? {},
        suppliers = suppliers ?? [],
        supplierNcrs = supplierNcrs ?? {},
        nonconformances = nonconformances ?? {};

  /// The `FakeWire` that mounted this fake; shared state and other Modules' fakes are read through it.
  late final FakeWire wire;

  /// `GET /api/quality/products` (issue #203) — the Product catalogue.
  List<Map<String, dynamic>> products;

  int productsStatus;

  /// `POST /api/quality/products` (administrator only).
  int createProductStatus;
  String createProductMessage;

  /// `PATCH /api/quality/products/:id` (administrator only).
  int updateProductStatus;
  String updateProductMessage;

  /// Every Product create body that actually reached the wire, decoded — so a
  /// test can assert exactly one request was sent and what it carried.
  final List<Map<String, dynamic>> productPosts = [];

  /// Every Product correction body that actually reached the wire, as
  /// `(id, body)` — so a test can assert that a correction sent only the field
  /// that changed, and that a non-administrator's Screen sent nothing at all.
  final List<(String, Map<String, dynamic>)> productPatches = [];

  /// Every Product list request's query parameters, in the order they reached
  /// the wire — `includeInactive` and `search` carried through exactly as sent,
  /// so a test proves what the Screen asked for rather than what the Fake Wire
  /// happened to apply.
  final List<Map<String, String>> productListRequests = [];

  /// `GET /api/quality/defect-codes`.
  List<Map<String, dynamic>> defectCodes;

  int defectCodesStatus;

  /// `POST /api/quality/defect-codes` (administrator only).
  int createDefectCodeStatus;
  String createDefectCodeMessage;

  /// `PATCH /api/quality/defect-codes/:id` (administrator only).
  int updateDefectCodeStatus;
  String updateDefectCodeMessage;

  /// Every Defect code create body that actually reached the wire, decoded.
  final List<Map<String, dynamic>> defectCodePosts = [];

  /// Every Defect code correction body that actually reached the wire, as
  /// `(id, body)`.
  final List<(String, Map<String, dynamic>)> defectCodePatches = [];

  /// Every Defect code list request's query parameters.
  final List<Map<String, String>> defectCodeListRequests = [];

  /// `GET /api/quality/customers` (issue #214) — the Customer list.
  List<Map<String, dynamic>> customers;
  int customersStatus;

  /// `POST /api/quality/customers` (administrator only).
  int createCustomerStatus;
  String createCustomerMessage;

  /// `PATCH /api/quality/customers/:id` (administrator only).
  int updateCustomerStatus;
  String updateCustomerMessage;

  /// Every Customer create body that reached the wire, decoded.
  final List<Map<String, dynamic>> customerPosts = [];

  /// Every Customer correction body that reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> customerPatches = [];

  /// Every Customer list request's query parameters.
  final List<Map<String, String>> customerListRequests = [];

  /// `GET /api/quality/sites/:siteId/complaints` (issue #214) — the register,
  /// keyed by Site id. The wire applies the two filters the address takes:
  /// `status`, and `orgUnitId` with everything beneath it (by walking the same
  /// `orgUnits` fixture the Non-conformance register uses).
  Map<String, List<Map<String, dynamic>>> complaints;
  int complaintsStatus;

  /// `GET /api/quality/complaints/:id` — the record's own read. A status other
  /// than 200 answers that status with a message, so a test can pump a failed
  /// read and assert what the page still carries.
  int complaintDetailStatus;

  bool complaintsTruncated;

  /// `POST /api/quality/sites/:siteId/complaints` — recording one.
  int createComplaintStatus;
  String createComplaintMessage;

  /// `POST /api/quality/complaints/:id/respond` — closing it with its
  /// response.
  int respondToComplaintStatus;
  String respondToComplaintMessage;

  /// `POST /api/quality/complaints/:id/nonconformance` — recording the record
  /// that controls the complained-of product.
  int complaintNonconformanceStatus;
  String complaintNonconformanceMessage;

  /// `POST /api/quality/complaints/:id/link` — linking an existing one.
  int linkComplaintStatus;
  String linkComplaintMessage;

  /// Every complaint record body that reached the wire, decoded.
  final List<Map<String, dynamic>> complaintPosts = [];

  /// Every complaint response body, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> complaintResponds = [];

  /// Every record-from-complaint body, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> complaintNonconformancePosts = [];

  /// Every link body, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> complaintLinks = [];

  /// Every complaint list request's query parameters, in the order they reached
  /// the wire — so a test proves what the Screen asked for rather than what
  /// this Fake Wire happened to apply.
  final List<Map<String, String>> complaintListRequests = [];

  /// Every complaint detail read's path, in order.
  final List<String> complaintReads = [];

  /// `GET /api/quality/suppliers` (issue #215) — the Supplier list.
  List<Map<String, dynamic>> suppliers;
  int suppliersStatus;

  /// `POST /api/quality/suppliers` (administrator only).
  int createSupplierStatus;
  String createSupplierMessage;

  /// `PATCH /api/quality/suppliers/:id` (administrator only).
  int updateSupplierStatus;
  String updateSupplierMessage;

  /// Every Supplier create body that reached the wire, decoded.
  final List<Map<String, dynamic>> supplierPosts = [];

  /// Every Supplier correction body that reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> supplierPatches = [];

  /// Every Supplier list request's query parameters.
  final List<Map<String, String>> supplierListRequests = [];

  /// `GET /api/quality/sites/:siteId/supplier-ncrs` (issue #215) — the register,
  /// keyed by Site id. The wire applies the three filters the address takes:
  /// `status`, `supplierId`, and `orgUnitId` with everything beneath it (by
  /// walking the same `orgUnits` fixture the Non-conformance register uses).
  Map<String, List<Map<String, dynamic>>> supplierNcrs;
  int supplierNcrsStatus;

  /// `GET /api/quality/supplier-ncrs/:id` — the record's own read, failing on
  /// any status but 200. See [complaintDetailStatus].
  int supplierNcrDetailStatus;

  bool supplierNcrsTruncated;

  /// `POST /api/quality/sites/:siteId/supplier-ncrs` — recording one.
  int createSupplierNcrStatus;
  String createSupplierNcrMessage;

  /// `POST /api/quality/supplier-ncrs/:id/disposition` — the Supplier's
  /// disposition and what was recovered.
  int supplierNcrDispositionStatus;
  String supplierNcrDispositionMessage;

  /// `POST /api/quality/supplier-ncrs/:id/close` — the one transition.
  int supplierNcrCloseStatus;
  String supplierNcrCloseMessage;

  /// `POST /api/quality/supplier-ncrs/:id/nonconformance` — recording the record
  /// that controls the received lot.
  int supplierNcrNonconformanceStatus;
  String supplierNcrNonconformanceMessage;

  /// `POST /api/quality/supplier-ncrs/:id/link` — linking an existing one.
  int linkSupplierNcrStatus;
  String linkSupplierNcrMessage;

  /// Every supplier NCR record body that reached the wire, decoded.
  final List<Map<String, dynamic>> supplierNcrPosts = [];

  /// Every disposition body, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> supplierNcrDispositions = [];

  /// Every close, as the id it named.
  final List<String> supplierNcrCloses = [];

  /// Every record-from-NCR body, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> supplierNcrNonconformancePosts = [];

  /// Every link body, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> supplierNcrLinks = [];

  /// Every supplier NCR list request's query parameters, in the order they
  /// reached the wire — so a test proves what the Screen asked for rather than
  /// what this Fake Wire happened to apply.
  final List<Map<String, String>> supplierNcrListRequests = [];

  /// Every supplier NCR detail read's path, in order.
  final List<String> supplierNcrReads = [];

  /// `GET /api/quality/sites/:siteId/nonconformances` (issue #205) — the
  /// register, keyed by Site id.
  ///
  /// The wire applies the filters it has enough on a row to honour honestly:
  /// `orgUnitId` (the row's own Org Unit or any descendant of it, by walking
  /// the `orgUnits` fixture), `status`, `defectCodeId`, `productId`,
  /// `severity` and the production-day range. `serve` is a client-side read
  /// filter, and what the *Screen* asked for is asserted from
  /// [nonconformanceListRequests] rather than from this.
  Map<String, List<Map<String, dynamic>>> nonconformances;
  int nonconformancesStatus;
  bool nonconformancesTruncated;

  /// `POST /api/quality/sites/:siteId/nonconformances` — recording one. A
  /// refusal is scripted with [createNonconformanceStatus], the shape every
  /// other write's `status` field keeps.
  int createNonconformanceStatus;
  String createNonconformanceMessage;

  /// `PATCH /api/quality/nonconformances/:id` — raising the severity and
  /// recording containment.
  int changeNonconformanceStatus;
  String changeNonconformanceMessage;

  /// `POST /api/quality/nonconformances/:id/quantity` — increasing the
  /// affected quantity.
  int increaseNonconformanceQuantityStatus;
  String increaseNonconformanceQuantityMessage;

  /// The five writes issue #206 adds — the Disposition, the Concession, the
  /// lowered severity, the reopen and the cancel. One refusal pair for all
  /// five: a test scripts the answer the API would give (a 409 for a
  /// Disposition larger than what is undecided, a 403 for a caller without
  /// Quality authority) and points it at whichever address it is about.
  int recordNonconformanceActStatus;
  String recordNonconformanceActMessage;

  /// Every Non-conformance list request's query parameters, in the order they
  /// reached the wire — so a test proves what the Screen asked for (which
  /// filters, and only the filters that are set) rather than what this Fake
  /// Wire happened to apply.
  final List<Map<String, String>> nonconformanceListRequests = [];

  /// Every Non-conformance detail read's path, in order — `GET
  /// /api/quality/nonconformances/:id`, so a test can prove which record the
  /// Screen went and read.
  final List<String> nonconformanceReads = [];

  /// Every recording body that actually reached the wire, decoded.
  final List<Map<String, dynamic>> nonconformancePosts = [];

  /// Every change body that reached the wire, as `(id, body)` — a severity
  /// raising or a containment, never both in one request.
  final List<(String, Map<String, dynamic>)> nonconformancePatches = [];

  /// Every quantity body that reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> nonconformanceQuantityPosts = [];

  /// Every Disposition body that reached the wire, as `(id, body)` (issue
  /// #206) — a record against an id, never the register.
  final List<(String, Map<String, dynamic>)> nonconformanceDispositionPosts = [];

  /// Every Concession body that reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> nonconformanceConcessionPosts = [];

  /// Every lowered-severity body that reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> nonconformanceLowerSeverityPosts = [];

  /// Every reopen body that reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> nonconformanceReopenPosts = [];

  /// Every cancel body that reached the wire, as `(id, body)`.
  final List<(String, Map<String, dynamic>)> nonconformanceCancelPosts = [];

  /// The Non-conformance rows a link answers with, keyed by Concern id — what
  /// a test scripts the Concern's own read to show after a link. The fake
  /// appends to a stored detail when it can, and this is the escape hatch for
  /// a case where the stored detail is not the one under test.
  Map<String, List<Map<String, dynamic>>> linkedNonconformances = {};

  /// `GET /api/quality/floor/products` and `.../defect-codes` (issue #207) —
  /// the shared device's own reads of the two catalogues it must choose from.
  /// Served off the [products]/[defectCodes] fixtures above, so a test seeds
  /// one list and both doors answer with it, the way one `products` table
  /// backs both addresses in the real API.
  int floorCataloguesStatus;

  /// Every floor catalogue read's device credential, in the order it reached
  /// the wire.
  final List<String> floorCatalogueReads = [];

  /// `POST /api/quality/floor/nonconformances` (issue #207) — recording one
  /// from a device. A refusal is scripted with [floorNonconformanceStatus],
  /// the shape every other write's `status` field keeps.
  int floorNonconformanceStatus;
  String floorNonconformanceMessage;

  /// Every floor recording that reached the wire, as `{device,
  /// identification, body}` — so a test can assert that the device credential
  /// and the individual identification each crossed the wire and exactly what
  /// was recorded.
  final List<Map<String, dynamic>> floorNonconformancePosts = [];

  int _nextProductId = 700;
  int _nextDefectCodeId = 750;
  int _nextNonconformanceId = 900;
  int _nextCustomerId = 600;
  int _nextComplaintId = 700;

  int _nextSupplierId = 500;
  int _nextSupplierNcrId = 800;

  // -------------------------------------------------------------------------
  // Pictures of a Quality issue, and the Site's slide show (issue #419).
  //
  // Their own section rather than branches inside the two registers' blocks:
  // the picture addresses hang off the same records, and the show is a Site
  // read, so putting them here keeps `_qualityPictures` the one place that
  // knows the four shapes and lets the existing register handlers stay as they
  // are. `issueImages` is what each record holds, keyed `<kind>:<id>`; a test
  // seeds it, or uploads into it.
  // -------------------------------------------------------------------------

  /// The pictures each record holds, keyed `'<kind>:<id>'`.
  final Map<String, List<Map<String, dynamic>>> issueImages = {};

  /// The bytes every picture address answers with. One picture's worth is
  /// enough for a widget test, and a real PNG so `Image.memory` can decode it.
  Uint8List issueImageBytes = onePixelPng;

  /// One Site's chosen issues, as `GET /sites/:siteId/slide-show` sends them.
  List<Map<String, dynamic>> slideShowIssues = [];

  int slideShowStatus = 200;
  String slideShowMessage = 'The slide show is unavailable.';
  int uploadImageStatus = 201;
  String uploadImageMessage = 'that picture is 9000000 bytes; the most a slide can hold is 5242880';
  int slideShowChoiceStatus = 200;
  String slideShowChoiceMessage = "Outside the caller's granted Org Units";
  int deleteImageStatus = 204;

  /// What was sent, for a test that asks what the Screen asked for.
  final List<(String, String, String?)> uploadImageRequests = [];

  /// (kind, id, chosen) for every slide-show toggle.
  final List<(String, String, bool)> slideShowChoiceRequests = [];

  /// The ordered list every `PUT .../slide-show/order` sent.
  final List<List<Map<String, dynamic>>> slideShowOrderRequests = [];

  /// The siteId of every `GET .../slide-show`, so a test can prove which Site
  /// the wall asked about.
  final List<String> slideShowSiteRequests = [];

  /// Looks a Non-conformance up by id across every Site's list, which is what
  /// the detail route does — a record read by address, not by Site.
  Map<String, dynamic>? nonconformanceById(String id) {
    for (final rows in nonconformances.values) {
      for (final row in rows) {
        if (row['id'] == id) return row;
      }
    }
    return null;
  }

  /// [orgUnitId] and every Org Unit beneath it, read off the `orgUnits`
  /// fixture (keyed by parent id) — what `?orgUnitId=` means on the real
  /// register, where the narrowing is the baseline's own ltree walk
  /// (`ou.path <@ $path`).
  Set<String> nonconformanceOrgUnitScope(String orgUnitId) {
    final found = <String>{orgUnitId};
    var grew = true;
    while (grew) {
      grew = false;
      for (final entry in wire.orgUnits.entries) {
        final parent = entry.key;
        if (parent == null || !found.contains(parent)) continue;
        for (final child in entry.value) {
          if (found.add(child['id'] as String)) grew = true;
        }
      }
    }
    return found;
  }

  /// One complaint wherever it sits, by id — what every complaint write in this
  /// fake re-reads after changing it, since the real routes answer the whole
  /// record rather than a patch.
  Map<String, dynamic>? complaintById(String id) {
    for (final rows in complaints.values) {
      for (final row in rows) {
        if (row['id'] == id) return row;
      }
    }
    return null;
  }

  /// Replaces one complaint row wherever it sits, keeping the list's order.
  void _replaceComplaint(String id, Map<String, dynamic> updated) {
    complaints = {
      for (final entry in complaints.entries)
        entry.key: [
          for (final row in entry.value)
            if (row['id'] == id) updated else row,
        ],
    };
  }

  /// One supplier NCR wherever it sits, by id — what every write in this fake
  /// re-reads after changing it, since the real routes answer the whole record
  /// rather than a patch.
  Map<String, dynamic>? supplierNcrById(String id) {
    for (final rows in supplierNcrs.values) {
      for (final row in rows) {
        if (row['id'] == id) return row;
      }
    }
    return null;
  }

  /// Replaces one supplier NCR row wherever it sits, keeping the list's order.
  void _replaceSupplierNcr(String id, Map<String, dynamic> updated) {
    supplierNcrs = {
      for (final entry in supplierNcrs.entries)
        entry.key: [
          for (final row in entry.value)
            if (row['id'] == id) updated else row,
        ],
    };
  }

  /// Replaces one Non-conformance row wherever it sits, keeping the list's
  /// order — what every write in this fake answers with, since the real
  /// routes answer the whole record rather than a patch.
  void replaceNonconformance(String id, Map<String, dynamic> updated) {
    nonconformances = {
      for (final entry in nonconformances.entries)
        entry.key: [
          for (final row in entry.value)
            if (row['id'] == id) updated else row,
        ],
    };
  }

  /// Recomputes a row's cached disposition total and the status that follows
  /// from it, the way `settleDispositionStatus` (nonconformances.js) does for a
  /// real record (issue #206): the whole quantity having a Disposition closes
  /// it, part of it makes it `dispositioned`. A cancelled row is left alone,
  /// since a cancelled Non-conformance accepts nothing further.
  Map<String, dynamic> _settleDispositions(Map<String, dynamic> row) {
    if (row['status'] == 'cancelled') return row;
    final dispositions = (row['dispositions'] as List<dynamic>? ?? const []);
    var total = 0.0;
    for (final disposition in dispositions) {
      total += (disposition as Map<String, dynamic>)['quantity'] as num;
    }
    final affected = (row['quantityAffected'] as num).toDouble();
    final closed = total >= affected;
    return {
      ...row,
      'quantityDispositioned': total,
      'status': closed ? 'closed' : 'dispositioned',
      'closedAt': closed ? DateTime.now().toUtc().toIso8601String() : null,
    };
  }

  /// The production day a row is filed against — the row's own
  /// `productionDate` where it has one, and the detected date otherwise, which
  /// is the same fallback the real register's date range applies (ADR-0017's
  /// documented case of a Site with no shift calendar covering the moment).
  String _nonconformanceDayOf(Map<String, dynamic> row) {
    final productionDate = row['productionDate'] as String?;
    if (productionDate != null && productionDate.isNotEmpty) return productionDate;
    final detectedAt = row['detectedAt'] as String?;
    if (detectedAt == null || detectedAt.length < 10) return '';
    return detectedAt.substring(0, 10);
  }

  http.Response? _qualityPictures(http.Request request) {
    final path = request.url.path;
    final method = request.method;

    // One picture's bytes, and its removal: `.../:id/images/:imageId`.
    final imageAddress = RegExp(
      r'^/api/quality/(nonconformances|complaints)/([^/]+)/images/([^/]+)$',
    ).firstMatch(path);
    if (imageAddress != null) {
      final id = imageAddress.group(3)!;
      if (method == 'GET') {
        return http.Response.bytes(issueImageBytes, 200, headers: {'content-type': 'image/png'});
      }
      if (method == 'DELETE') {
        if (deleteImageStatus != 204) {
          return http.Response(jsonEncode({'message': "Outside the caller's granted Org Units"}), deleteImageStatus);
        }
        final key = '${_kindOf(imageAddress.group(1)!)}:${imageAddress.group(2)!}';
        issueImages[key] = [
          for (final image in issueImages[key] ?? const <Map<String, dynamic>>[])
            if (image['id'] != id) image,
        ];
        return http.Response('', 204);
      }
    }

    // The list and the upload: `.../:id/images`.
    final listAddress = RegExp(
      r'^/api/quality/(nonconformances|complaints)/([^/]+)/images$',
    ).firstMatch(path);
    if (listAddress != null) {
      final key = '${_kindOf(listAddress.group(1)!)}:${listAddress.group(2)!}';
      if (method == 'GET') {
        return http.Response(jsonEncode({'images': issueImages[key] ?? const []}), 200);
      }
      if (method == 'POST') {
        uploadImageRequests.add((
          _kindOf(listAddress.group(1)!),
          listAddress.group(2)!,
          request.url.queryParameters['caption'],
        ));
        if (uploadImageStatus != 201) {
          return http.Response(jsonEncode({'message': uploadImageMessage}), uploadImageStatus);
        }
        final rows = [...(issueImages[key] ?? const <Map<String, dynamic>>[])];
        final image = {
          'id': '${rows.length + 1}',
          'kind': _kindOf(listAddress.group(1)!),
          'contentType': request.headers['content-type'] ?? 'image/png',
          'width': 800,
          'height': 600,
          'bytes': request.bodyBytes.length,
          'caption': request.url.queryParameters['caption'],
          'createdAt': '2026-11-02T08:00:00.000Z',
        };
        issueImages[key] = [...rows, image];
        return http.Response(jsonEncode({'image': image}), 201);
      }
    }

    // The order the show plays in.
    final orderAddress = RegExp(r'^/api/quality/sites/([^/]+)/slide-show/order$').firstMatch(path);
    if (orderAddress != null && method == 'PUT') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final slides = (body['slides'] as List<dynamic>).cast<Map<String, dynamic>>();
      slideShowOrderRequests.add(slides);
      final reordered = [
        for (var index = 0; index < slides.length; index++)
          for (final issue in slideShowIssues)
            if (issue['kind'] == slides[index]['kind'] && issue['id'] == slides[index]['id'])
              {...issue, 'position': index + 1},
      ];
      slideShowIssues = reordered;
      return http.Response(jsonEncode({'siteId': orderAddress.group(1), 'issues': slideShowIssues}), 200);
    }

    // One Site's show.
    final showAddress = RegExp(r'^/api/quality/sites/([^/]+)/slide-show$').firstMatch(path);
    if (showAddress != null && method == 'GET') {
      slideShowSiteRequests.add(showAddress.group(1)!);
      if (slideShowStatus != 200) {
        return http.Response(jsonEncode({'message': slideShowMessage}), slideShowStatus);
      }
      return http.Response(
        jsonEncode({'siteId': showAddress.group(1), 'issues': slideShowIssues}),
        200,
      );
    }

    // Choose an issue, or take it off the wall.
    final choiceAddress =
        RegExp(r'^/api/quality/slide-show/(nonconformance|complaint)/([^/]+)$').firstMatch(path);
    if (choiceAddress != null && method == 'PUT') {
      final kind = choiceAddress.group(1)!;
      final id = choiceAddress.group(2)!;
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final chosen = body['chosen'] == true;
      slideShowChoiceRequests.add((kind, id, chosen));
      if (slideShowChoiceStatus != 200) {
        return http.Response(jsonEncode({'message': slideShowChoiceMessage}), slideShowChoiceStatus);
      }
      // The record's own flag is what the register row and the detail Screen
      // re-read, so the fake moves it too — otherwise a Screen that re-reads
      // (as the real one does) would answer the old value and the test would
      // be asserting a lie.
      if (kind == 'nonconformance') {
        final row = nonconformanceById(id);
        if (row != null) replaceNonconformance(id, {...row, 'inSlideShow': chosen});
      } else {
        final row = complaintById(id);
        if (row != null) _replaceComplaint(id, {...row, 'inSlideShow': chosen});
      }
      return http.Response(
        jsonEncode({'kind': kind, 'id': id, 'inSlideShow': chosen, 'position': chosen ? 1 : null}),
        200,
      );
    }

    return null;
  }

  String _kindOf(String pathSegment) =>
      pathSegment == 'nonconformances' ? 'nonconformance' : 'complaint';

  @override
  Future<http.Response?> handle(http.Request request) async {
    final path = request.url.path;
    final pictureAnswer = _qualityPictures(request);
    if (pictureAnswer != null) return pictureAnswer;
    // The Supplier list and the supplier NCRs (issue #215). Mirrors
    // supplier-routes.js and supplier-ncr-routes.js: the list applies
    // `includeInactive` and `search`, the register applies the Supplier, the
    // status and the Org Unit with everything beneath it, and every write
    // answers the whole record the way the real routes do.
    if (request.method == 'POST' && path == '/api/quality/suppliers') {
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      supplierPosts.add(sent);
      if (createSupplierStatus != 201) {
        return http.Response(
          jsonEncode({'message': createSupplierMessage}),
          createSupplierStatus,
        );
      }
      final id = (_nextSupplierId++).toString();
      final created = supplierJson(
        id,
        sent['code'] as String,
        sent['name'] as String,
        contactEmail: sent['contactEmail'] as String?,
      );
      suppliers = [...suppliers, created];
      return http.Response(jsonEncode({'supplier': created}), 201);
    }
    if (request.method == 'PATCH' && path.startsWith('/api/quality/suppliers/')) {
      final id = path.substring('/api/quality/suppliers/'.length);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      supplierPatches.add((id, body));
      if (updateSupplierStatus != 200) {
        return http.Response(
          jsonEncode({'message': updateSupplierMessage}),
          updateSupplierStatus,
        );
      }
      Map<String, dynamic>? updated;
      suppliers = [
        for (final row in suppliers)
          if (row['id'] == id) (updated = {...row, ...body}) else row,
      ];
      if (updated == null) {
        return http.Response(jsonEncode({'message': 'Supplier not found'}), 404);
      }
      return http.Response(jsonEncode({'supplier': updated}), 200);
    }
    if (path == '/api/quality/suppliers') {
      supplierListRequests.add(request.url.queryParameters);
      if (suppliersStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The Supplier list is unavailable.'}),
          suppliersStatus,
        );
      }
      final query = request.url.queryParameters;
      final includeInactive = query['includeInactive'] == 'true';
      final term = (query['search'] ?? '').trim().toLowerCase();
      final sent = [
        for (final row in suppliers)
          if (includeInactive || row['isActive'] != false)
            if (term.isEmpty ||
                (row['code'] as String).toLowerCase().contains(term) ||
                (row['name'] as String).toLowerCase().contains(term))
              row,
      ];
      return http.Response(jsonEncode({'suppliers': sent}), 200);
    }
    if (path.startsWith('/api/quality/sites/') && path.endsWith('/supplier-ncrs')) {
      final siteId = path.split('/')[4];
      if (request.method == 'POST') {
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        supplierNcrPosts.add(sent);
        if (createSupplierNcrStatus != 201) {
          return http.Response(
            jsonEncode({'message': createSupplierNcrMessage}),
            createSupplierNcrStatus,
          );
        }
        final supplierId = sent['supplierId'] as String;
        final orgUnitId = sent['orgUnitId'] as String;
        Map<String, dynamic>? supplier;
        for (final row in suppliers) {
          if (row['id'] == supplierId) supplier = row;
        }
        if (supplier == null) {
          return http.Response(jsonEncode({'message': 'Supplier not found'}), 404);
        }
        final productId = sent['productId'] as String?;
        Map<String, dynamic>? product;
        for (final row in products) {
          if (row['id'] == productId) product = row;
        }
        final defectCodeId = sent['defectCodeId'] as String?;
        Map<String, dynamic>? defectCode;
        for (final code in defectCodes) {
          if (code['id'] == defectCodeId) defectCode = code;
        }
        final quantity = sent['quantity'] as num?;
        final responseDueDate = sent['responseDueDate'] as String?;
        final id = (_nextSupplierNcrId++).toString();
        final created = supplierNcrJson(
          id,
          'SN-2026-${id.padLeft(5, '0')}',
          supplierId: supplierId,
          supplierCode: supplier['code'] as String? ?? 'SUP-?',
          supplierName: supplier['name'] as String? ?? 'Supplier',
          productId: productId,
          productCode: product?['code'] as String?,
          productName: product?['name'] as String?,
          defectCodeId: defectCodeId,
          defectCodeCode: defectCode?['code'] as String?,
          defectCodeName: defectCode?['name'] as String?,
          orgUnitId: orgUnitId,
          orgUnitName: wire.people.orgUnitNameFor(orgUnitId),
          siteId: siteId,
          incomingLotRef: sent['incomingLotRef'] as String?,
          purchaseRef: sent['purchaseRef'] as String?,
          quantityAffected: quantity ?? 0,
          uomCode: sent['uomCode'] as String? ??
              product?['uomCode'] as String? ??
              'EA',
          disposition: sent['disposition'] as String? ?? 'return_to_supplier',
          responseDueDate: responseDueDate,
          responseDueAt: responseDueDate == null
              ? null
              : '${responseDueDate}T23:59:59.999999+07:00',
          description: sent['description'] as String?,
        );
        supplierNcrs = {
          ...supplierNcrs,
          siteId: [created, ...(supplierNcrs[siteId] ?? const [])],
        };
        return http.Response(jsonEncode({'supplierNcr': created}), 201);
      }
      supplierNcrListRequests.add(request.url.queryParameters);
      if (supplierNcrsStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The supplier NCR register is unavailable.'}),
          supplierNcrsStatus,
        );
      }
      final query = request.url.queryParameters;
      final orgUnitId = query['orgUnitId'];
      final scope = orgUnitId == null ? null : nonconformanceOrgUnitScope(orgUnitId);
      final status = query['status'];
      final supplierId = query['supplierId'];
      final sent = [
        for (final row in supplierNcrs[siteId] ?? const <Map<String, dynamic>>[])
          if (scope == null || scope.contains(row['orgUnitId']))
            if (status == null || row['status'] == status)
              if (supplierId == null || row['supplierId'] == supplierId) row,
      ];
      return http.Response(
        jsonEncode({'supplierNcrs': sent, 'truncated': supplierNcrsTruncated}),
        200,
      );
    }
    if (path.startsWith('/api/quality/supplier-ncrs/')) {
      final remainder = path.substring('/api/quality/supplier-ncrs/'.length);

      if (remainder.endsWith('/disposition') && request.method == 'POST') {
        final id = remainder.substring(0, remainder.length - '/disposition'.length);
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        supplierNcrDispositions.add((id, sent));
        final row = supplierNcrById(id);
        if (row == null) {
          return http.Response(jsonEncode({'message': 'Supplier NCR not found'}), 404);
        }
        if (supplierNcrDispositionStatus != 200) {
          return http.Response(
            jsonEncode({'message': supplierNcrDispositionMessage}),
            supplierNcrDispositionStatus,
          );
        }
        final disposition = sent['disposition'] as String?;
        const allowed = [
          'return_to_supplier',
          'scrap',
          'rework_at_cost',
          'sort',
          'use_as_is',
        ];
        if (disposition == null || !allowed.contains(disposition)) {
          return http.Response(
            jsonEncode({
              'message': 'disposition must be one of: ${allowed.join(', ')}',
            }),
            400,
          );
        }
        final cost = sent['costRecovered'] as num?;
        if (cost != null && cost < 0) {
          return http.Response(
            jsonEncode({'message': 'costRecovered must be at least 0'}),
            400,
          );
        }
        final updated = {
          ...row,
          'disposition': disposition,
          'costRecovered': cost,
          'currency': sent['currency'] as String? ?? row['currency'],
        };
        _replaceSupplierNcr(id, updated);
        return http.Response(jsonEncode({'supplierNcr': updated}), 200);
      }

      if (remainder.endsWith('/close') && request.method == 'POST') {
        final id = remainder.substring(0, remainder.length - '/close'.length);
        supplierNcrCloses.add(id);
        final row = supplierNcrById(id);
        if (row == null) {
          return http.Response(jsonEncode({'message': 'Supplier NCR not found'}), 404);
        }
        if (supplierNcrCloseStatus != 200) {
          return http.Response(
            jsonEncode({'message': supplierNcrCloseMessage}),
            supplierNcrCloseStatus,
          );
        }
        if (row['status'] == 'closed' || row['status'] == 'rejected') {
          return http.Response(
            jsonEncode({
              'message': 'that supplier NCR is ${row['status']} and cannot be changed',
            }),
            409,
          );
        }
        final closed = {
          ...row,
          'status': 'closed',
          'closedAt': DateTime.now().toUtc().toIso8601String(),
          // A closed NCR is never marked late — the real read's own rule
          // (supplier-ncrs.js).
          'isOverdue': false,
        };
        _replaceSupplierNcr(id, closed);
        return http.Response(jsonEncode({'supplierNcr': closed}), 200);
      }

      if (remainder.endsWith('/nonconformance') && request.method == 'POST') {
        final id = remainder.substring(0, remainder.length - '/nonconformance'.length);
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        supplierNcrNonconformancePosts.add((id, sent));
        final row = supplierNcrById(id);
        if (row == null) {
          return http.Response(jsonEncode({'message': 'Supplier NCR not found'}), 404);
        }
        if (supplierNcrNonconformanceStatus != 201) {
          return http.Response(
            jsonEncode({'message': supplierNcrNonconformanceMessage}),
            supplierNcrNonconformanceStatus,
          );
        }
        final productId = (sent['productId'] as String?) ?? row['productId'] as String?;
        if (productId == null) {
          return http.Response(
            jsonEncode({
              'message': 'productId is required: this supplier NCR carries no Product to '
                  'record the Non-conformance about',
            }),
            400,
          );
        }
        final defectCodeId =
            (sent['defectCodeId'] as String?) ?? row['defectCodeId'] as String?;
        if (defectCodeId == null) {
          return http.Response(
            jsonEncode({
              'message': 'defectCodeId is required: this supplier NCR carries no Defect '
                  'code to record the Non-conformance with',
            }),
            400,
          );
        }
        Map<String, dynamic>? product;
        for (final candidate in products) {
          if (candidate['id'] == productId) product = candidate;
        }
        final siteId = row['siteId'] as String;
        final ncId = (_nextNonconformanceId++).toString();
        final recorded = nonconformanceJson(
          ncId,
          'NC-HCM-2026-${ncId.padLeft(5, '0')}',
          detectionPoint: 'incoming',
          severity: row['severity'] as String? ?? 'major',
          quantityAffected: (sent['quantity'] as num?) ??
              (row['quantityAffected'] as num?) ??
              1,
          lotRef: row['incomingLotRef'] as String?,
          description: sent['description'] as String? ?? row['description'] as String?,
          immediateContainment: sent['immediateContainment'] as String?,
          orgUnitId: row['orgUnitId'] as String,
          orgUnitName: row['orgUnitName'] as String,
          siteId: siteId,
          productId: productId,
          productCode: product?['code'] as String? ?? 'PRD-?',
          productName: product?['name'] as String? ?? 'Product',
          defectCodeId: defectCodeId,
          defectCodeCode: row['defectCodeCode'] as String? ?? 'CODE-?',
          defectCodeName: row['defectCodeName'] as String? ?? 'Defect code',
        );
        nonconformances = {
          ...nonconformances,
          siteId: [recorded, ...(nonconformances[siteId] ?? const [])],
        };
        final linked = {
          ...row,
          'productId': productId,
          'productCode': product?['code'] as String? ?? row['productCode'],
          'productName': product?['name'] as String? ?? row['productName'],
          'defectCodeId': defectCodeId,
          'nonconformance': supplierNcrNonconformanceJson(
            ncId,
            recorded['issueNo'] as String,
            detectionPoint: 'incoming',
            severity: recorded['severity'] as String,
            quantityAffected: recorded['quantityAffected'] as num?,
          ),
        };
        _replaceSupplierNcr(id, linked);
        return http.Response(
          jsonEncode({'nonconformance': recorded, 'supplierNcr': linked}),
          201,
        );
      }

      if (remainder.endsWith('/link') && request.method == 'POST') {
        final id = remainder.substring(0, remainder.length - '/link'.length);
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        supplierNcrLinks.add((id, sent));
        final row = supplierNcrById(id);
        if (row == null) {
          return http.Response(jsonEncode({'message': 'Supplier NCR not found'}), 404);
        }
        if (linkSupplierNcrStatus != 200) {
          return http.Response(
            jsonEncode({'message': linkSupplierNcrMessage}),
            linkSupplierNcrStatus,
          );
        }
        if (row['nonconformance'] != null) {
          return http.Response(
            jsonEncode({'message': 'this supplier NCR already names a Non-conformance'}),
            409,
          );
        }
        final nonconformanceId = sent['nonconformanceId'] as String?;
        Map<String, dynamic>? candidate;
        for (final rows in nonconformances.values) {
          for (final nc in rows) {
            if (nc['id'] == nonconformanceId) candidate = nc;
          }
        }
        if (candidate == null) {
          return http.Response(
            jsonEncode({'message': 'Non-conformance not found'}),
            404,
          );
        }
        final linked = {
          ...row,
          'nonconformance': supplierNcrNonconformanceJson(
            nonconformanceId!,
            candidate['issueNo'] as String,
            detectionPoint: candidate['detectionPoint'] as String? ?? 'incoming',
            severity: candidate['severity'] as String? ?? 'major',
            quantityAffected: candidate['quantityAffected'] as num?,
          ),
        };
        _replaceSupplierNcr(id, linked);
        return http.Response(jsonEncode({'supplierNcr': linked}), 200);
      }

      if (request.method == 'GET') {
        supplierNcrReads.add(path);
        if (supplierNcrDetailStatus != 200) {
          return http.Response(
            jsonEncode({'message': 'The Supplier NCR could not be read.'}),
            supplierNcrDetailStatus,
          );
        }
        final row = supplierNcrById(remainder);
        if (row == null) {
          return http.Response(jsonEncode({'message': 'Supplier NCR not found'}), 404);
        }
        return http.Response(jsonEncode({'supplierNcr': row}), 200);
      }
    }
    // The Customer list and the customer complaints (issue #214). Mirrors
    // customer-routes.js and customer-complaint-routes.js: the list applies
    // `includeInactive` and `search`, the register applies the status and
    // the Org Unit with everything beneath it, and every complaint write
    // answers the whole record the way the real routes do.
    if (request.method == 'POST' && path == '/api/quality/customers') {
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      customerPosts.add(sent);
      if (createCustomerStatus != 201) {
        return http.Response(
          jsonEncode({'message': createCustomerMessage}),
          createCustomerStatus,
        );
      }
      final id = (_nextCustomerId++).toString();
      final created = customerJson(
        id,
        sent['code'] as String,
        sent['name'] as String,
        contactEmail: sent['contactEmail'] as String?,
      );
      customers = [...customers, created];
      return http.Response(jsonEncode({'customer': created}), 201);
    }
    if (request.method == 'PATCH' && path.startsWith('/api/quality/customers/')) {
      final id = path.substring('/api/quality/customers/'.length);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      customerPatches.add((id, body));
      if (updateCustomerStatus != 200) {
        return http.Response(
          jsonEncode({'message': updateCustomerMessage}),
          updateCustomerStatus,
        );
      }
      Map<String, dynamic>? updated;
      customers = [
        for (final row in customers)
          if (row['id'] == id) (updated = {...row, ...body}) else row,
      ];
      if (updated == null) {
        return http.Response(jsonEncode({'message': 'Customer not found'}), 404);
      }
      return http.Response(jsonEncode({'customer': updated}), 200);
    }
    if (path == '/api/quality/customers') {
      customerListRequests.add(request.url.queryParameters);
      if (customersStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The Customer list is unavailable.'}),
          customersStatus,
        );
      }
      final query = request.url.queryParameters;
      final includeInactive = query['includeInactive'] == 'true';
      final term = (query['search'] ?? '').trim().toLowerCase();
      final sent = [
        for (final row in customers)
          if (includeInactive || row['isActive'] != false)
            if (term.isEmpty ||
                (row['code'] as String).toLowerCase().contains(term) ||
                (row['name'] as String).toLowerCase().contains(term))
              row,
      ];
      return http.Response(jsonEncode({'customers': sent}), 200);
    }
    if (path.startsWith('/api/quality/sites/') && path.endsWith('/complaints')) {
      final siteId = path.split('/')[4];
      if (request.method == 'POST') {
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        complaintPosts.add(sent);
        if (createComplaintStatus != 201) {
          return http.Response(
            jsonEncode({'message': createComplaintMessage}),
            createComplaintStatus,
          );
        }
        final customerId = sent['customerId'] as String;
        final productId = sent['productId'] as String;
        final orgUnitId = sent['orgUnitId'] as String;
        Map<String, dynamic>? customer;
        for (final row in customers) {
          if (row['id'] == customerId) customer = row;
        }
        Map<String, dynamic>? product;
        for (final row in products) {
          if (row['id'] == productId) product = row;
        }
        final defectCodeId = sent['defectCodeId'] as String?;
        Map<String, dynamic>? defectCode;
        for (final code in defectCodes) {
          if (code['id'] == defectCodeId) defectCode = code;
        }
        final quantity = sent['quantity'] as num?;
        final responseDueDate = sent['responseDueDate'] as String?;
        final id = (_nextComplaintId++).toString();
        final created = customerComplaintJson(
          id,
          'CC-2026-${id.padLeft(5, '0')}',
          customerId: customerId,
          customerCode: customer?['code'] as String? ?? 'CUST-?',
          customerName: customer?['name'] as String? ?? 'Customer',
          productId: productId,
          productCode: product?['code'] as String? ?? 'PRD-?',
          productName: product?['name'] as String? ?? 'Product',
          defectCodeId: defectCodeId,
          defectCodeCode: defectCode?['code'] as String?,
          defectCodeName: defectCode?['name'] as String?,
          orgUnitId: orgUnitId,
          orgUnitName: wire.people.orgUnitNameFor(orgUnitId),
          siteId: siteId,
          complaintType: sent['complaintType'] as String? ?? 'quality',
          severity: sent['severity'] as String? ?? 'major',
          quantityAffected: quantity,
          uomCode: quantity == null ? null : (product?['uomCode'] as String? ?? 'EA'),
          customerRef: sent['customerRef'] as String?,
          lotRef: sent['lotRef'] as String?,
          description: sent['description'] as String? ?? '',
          responseDueDate: responseDueDate,
          responseDueAt:
              responseDueDate == null ? null : '${responseDueDate}T23:59:59.999999+07:00',
          isWarranty: sent['isWarranty'] == true,
        );
        complaints = {
          ...complaints,
          siteId: [created, ...(complaints[siteId] ?? const [])],
        };
        return http.Response(jsonEncode({'complaint': created}), 201);
      }
      complaintListRequests.add(request.url.queryParameters);
      if (complaintsStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The complaint register is unavailable.'}),
          complaintsStatus,
        );
      }
      final query = request.url.queryParameters;
      final orgUnitId = query['orgUnitId'];
      final scope = orgUnitId == null ? null : nonconformanceOrgUnitScope(orgUnitId);
      final status = query['status'];
      final sent = [
        for (final row in complaints[siteId] ?? const <Map<String, dynamic>>[])
          if (scope == null || scope.contains(row['orgUnitId']))
            if (status == null || row['status'] == status) row,
      ];
      return http.Response(
        jsonEncode({'complaints': sent, 'truncated': complaintsTruncated}),
        200,
      );
    }
    if (path.startsWith('/api/quality/complaints/')) {
      final remainder = path.substring('/api/quality/complaints/'.length);

      if (remainder.endsWith('/respond') && request.method == 'POST') {
        final id = remainder.substring(0, remainder.length - '/respond'.length);
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        complaintResponds.add((id, sent));
        final row = complaintById(id);
        if (row == null) {
          return http.Response(jsonEncode({'message': 'Customer complaint not found'}), 404);
        }
        if (respondToComplaintStatus != 200) {
          return http.Response(
            jsonEncode({'message': respondToComplaintMessage}),
            respondToComplaintStatus,
          );
        }
        final note = (sent['responseNote'] as String?)?.trim() ?? '';
        if (note.isEmpty) {
          return http.Response(
            jsonEncode({'message': 'responseNote is required to close a complaint'}),
            400,
          );
        }
        final closed = {
          ...row,
          'status': 'closed',
          'closedAt': DateTime.now().toUtc().toIso8601String(),
          'firstResponseAt': row['firstResponseAt'] ??
              DateTime.now().toUtc().toIso8601String(),
          'responseNote': note,
          // A complaint that is finished with is never marked late — the
          // real read's own rule (customer-complaints.js).
          'isOverdue': false,
        };
        _replaceComplaint(id, closed);
        return http.Response(jsonEncode({'complaint': closed}), 200);
      }

      if (remainder.endsWith('/nonconformance') && request.method == 'POST') {
        final id = remainder.substring(0, remainder.length - '/nonconformance'.length);
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        complaintNonconformancePosts.add((id, sent));
        final row = complaintById(id);
        if (row == null) {
          return http.Response(jsonEncode({'message': 'Customer complaint not found'}), 404);
        }
        if (complaintNonconformanceStatus != 201) {
          return http.Response(
            jsonEncode({'message': complaintNonconformanceMessage}),
            complaintNonconformanceStatus,
          );
        }
        final siteId = row['siteId'] as String;
        final ncId = (_nextNonconformanceId++).toString();
        final recorded = nonconformanceJson(
          ncId,
          'NC-HCM-2026-${ncId.padLeft(5, '0')}',
          detectionPoint: 'customer',
          severity: row['severity'] as String? ?? 'major',
          quantityAffected: (sent['quantity'] as num?) ??
              (row['quantityAffected'] as num?) ??
              1,
          lotRef: row['lotRef'] as String?,
          description: sent['description'] as String? ?? row['description'] as String?,
          immediateContainment: sent['immediateContainment'] as String?,
          orgUnitId: row['orgUnitId'] as String,
          orgUnitName: row['orgUnitName'] as String,
          siteId: siteId,
          productId: row['productId'] as String,
          productCode: row['productCode'] as String,
          productName: row['productName'] as String,
          defectCodeId: (sent['defectCodeId'] as String?) ?? row['defectCodeId'] as String,
          defectCodeCode: row['defectCodeCode'] as String? ?? 'CODE-?',
          defectCodeName: row['defectCodeName'] as String? ?? 'Defect code',
        );
        nonconformances = {
          ...nonconformances,
          siteId: [recorded, ...(nonconformances[siteId] ?? const [])],
        };
        final linked = {
          ...row,
          'nonconformance': complaintNonconformanceJson(
            ncId,
            recorded['issueNo'] as String,
            detectionPoint: 'customer',
            severity: recorded['severity'] as String,
            quantityAffected: recorded['quantityAffected'] as num,
          ),
        };
        _replaceComplaint(id, linked);
        return http.Response(
          jsonEncode({'nonconformance': recorded, 'complaint': linked}),
          201,
        );
      }

      if (remainder.endsWith('/link') && request.method == 'POST') {
        final id = remainder.substring(0, remainder.length - '/link'.length);
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        complaintLinks.add((id, sent));
        final row = complaintById(id);
        if (row == null) {
          return http.Response(jsonEncode({'message': 'Customer complaint not found'}), 404);
        }
        if (linkComplaintStatus != 200) {
          return http.Response(
            jsonEncode({'message': linkComplaintMessage}),
            linkComplaintStatus,
          );
        }
        final candidateId = sent['nonconformanceId'] as String;
        final candidate = nonconformanceById(candidateId);
        if (candidate == null) {
          return http.Response(jsonEncode({'message': 'Non-conformance not found'}), 404);
        }
        final linked = {
          ...row,
          'nonconformance': complaintNonconformanceJson(
            candidateId,
            candidate['issueNo'] as String,
            status: candidate['status'] as String,
            detectionPoint: candidate['detectionPoint'] as String,
            severity: candidate['severity'] as String,
            quantityAffected: candidate['quantityAffected'] as num,
          ),
        };
        _replaceComplaint(id, linked);
        return http.Response(jsonEncode({'complaint': linked}), 200);
      }

      if (remainder.isNotEmpty && !remainder.contains('/')) {
        complaintReads.add(path);
        if (complaintDetailStatus != 200) {
          return http.Response(
            jsonEncode({'message': 'The Customer complaint could not be read.'}),
            complaintDetailStatus,
          );
        }
        final row = complaintById(remainder);
        if (row == null) {
          return http.Response(jsonEncode({'message': 'Customer complaint not found'}), 404);
        }
        return http.Response(jsonEncode({'complaint': row}), 200);
      }
    }
    // The Quality Module's floor door (issue #207): the two catalogues a
    // device must choose from, and the recording it makes. Mirrors
    // quality/floor-routes.js — the reads answer the same catalogues the
    // Account-facing addresses above answer (active rows only, which is
    // all the floor read offers), and the write answers the row the API
    // would have written, with the identified Employee as its detected-by
    // and no Account at all.
    if (request.method == 'GET' &&
        (path == '/api/quality/floor/products' ||
            path == '/api/quality/floor/defect-codes')) {
      floorCatalogueReads.add(request.headers['x-floor-device'] ?? '');
      if (floorCataloguesStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The floor catalogue is unavailable.'}),
          floorCataloguesStatus,
        );
      }
      if (path.endsWith('/defect-codes')) {
        return http.Response(
          jsonEncode({
            'defectCodes': [
              for (final code in defectCodes)
                if (code['isActive'] != false) code,
            ],
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'products': [
            for (final product in products)
              if (product['isActive'] != false) product,
          ],
        }),
        200,
      );
    }
    if (request.method == 'POST' && path == '/api/quality/floor/nonconformances') {
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      floorNonconformancePosts.add({
        'device': request.headers['x-floor-device'],
        'identification': request.headers['x-technician-identification'],
        'body': sent,
      });
      if (floorNonconformanceStatus != 201) {
        return http.Response(
          jsonEncode({'message': floorNonconformanceMessage}),
          floorNonconformanceStatus,
        );
      }
      final productId = sent['productId'] as String;
      final defectCodeId = sent['defectCodeId'] as String;
      final orgUnitId = sent['orgUnitId'] as String;
      Map<String, dynamic>? product;
      for (final row in products) {
        if (row['id'] == productId) product = row;
      }
      Map<String, dynamic>? defectCode;
      for (final code in defectCodes) {
        if (code['id'] == defectCodeId) defectCode = code;
      }
      final containment = sent['immediateContainment'] as String?;
      final id = (_nextNonconformanceId++).toString();
      final created = {
        ...nonconformanceJson(
          id,
          'NC-HCM-2026-${id.padLeft(5, '0')}',
          status: containment == null ? 'open' : 'contained',
          detectionPoint: sent['detectionPoint'] as String,
          severity:
              sent['severity'] as String? ?? (defectCode?['defaultSeverity'] as String? ?? 'minor'),
          quantityAffected: sent['quantity'] as num,
          uomCode: product?['uomCode'] as String? ?? 'EA',
          lotRef: sent['lotRef'] as String?,
          // The floor door names an Employee and no Account — the two are
          // never both filled (nonconformances.js's own note).
          recordedByAccountId: null,
          description: sent['description'] as String?,
          immediateContainment: containment,
          orgUnitId: orgUnitId,
          orgUnitName: wire.people.orgUnitNameFor(orgUnitId),
          productId: productId,
          productCode: product?['code'] as String? ?? 'PRD-?',
          productName: product?['name'] as String? ?? 'Product',
          defectCodeId: defectCodeId,
          defectCodeCode: defectCode?['code'] as String? ?? 'CODE-?',
          defectCodeName: defectCode?['name'] as String? ?? 'Defect code',
          defectCodeDefaultSeverity:
              defectCode?['defaultSeverity'] as String? ?? 'minor',
        ),
        'detectedBy': wire.maintenance.floorEmployee['id'],
      };
      return http.Response(jsonEncode({'nonconformance': created}), 201);
    }
    // The Quality Module's two catalogues (issue #203). Each pair of
    // handlers mirrors its own route file: the write answers the row the
    // real one answers with, and the read applies `includeInactive` and
    // `search` the way products.js's listProducts does — after every other
    // filter, so a test can prove a search the way the registration test
    // proves a query.
    if (request.method == 'POST' && path == '/api/quality/products') {
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      productPosts.add(sent);
      if (createProductStatus != 201) {
        return http.Response(jsonEncode({'message': createProductMessage}), createProductStatus);
      }
      final id = (_nextProductId++).toString();
      final uomCode = sent['uomCode'] as String;
      String? uomName;
      for (final row in wire.maintenance.unitsOfMeasure) {
        if (row['code'] == uomCode) uomName = row['name'] as String?;
      }
      final created = productJson(
        id,
        sent['code'] as String,
        sent['name'] as String,
        uomCode: uomCode,
        uomName: uomName ?? uomCode,
      );
      products = [...products, created];
      return http.Response(jsonEncode({'product': created}), 201);
    }
    if (request.method == 'PATCH' && path.startsWith('/api/quality/products/')) {
      final id = path.substring('/api/quality/products/'.length);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      productPatches.add((id, body));
      if (updateProductStatus != 200) {
        return http.Response(jsonEncode({'message': updateProductMessage}), updateProductStatus);
      }
      Map<String, dynamic>? updated;
      products = [
        for (final product in products)
          if (product['id'] == id) (updated = {...product, ...body}) else product,
      ];
      if (updated == null) {
        return http.Response(jsonEncode({'message': 'Product not found'}), 404);
      }
      return http.Response(jsonEncode({'product': updated}), 200);
    }
    if (path == '/api/quality/products') {
      productListRequests.add(request.url.queryParameters);
      if (productsStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The Product catalogue is unavailable.'}),
          productsStatus,
        );
      }
      final includeInactive = request.url.queryParameters['includeInactive'] == 'true';
      final search = request.url.queryParameters['search'];
      var sent = includeInactive
          ? products
          : [for (final product in products) if (product['isActive'] != false) product];
      if (search != null && search.isNotEmpty) {
        final needle = search.toLowerCase();
        sent = [
          for (final product in sent)
            if ((product['code'] as String).toLowerCase().contains(needle) ||
                (product['name'] as String).toLowerCase().contains(needle))
              product,
        ];
      }
      return http.Response(jsonEncode({'products': sent}), 200);
    }
    if (request.method == 'POST' && path == '/api/quality/defect-codes') {
      final sent = jsonDecode(request.body) as Map<String, dynamic>;
      defectCodePosts.add(sent);
      if (createDefectCodeStatus != 201) {
        return http.Response(
          jsonEncode({'message': createDefectCodeMessage}),
          createDefectCodeStatus,
        );
      }
      final id = (_nextDefectCodeId++).toString();
      final created = defectCodeJson(
        id,
        sent['code'] as String,
        sent['name'] as String,
        parentId: sent['parentId']?.toString(),
        category: sent['category'] as String? ?? 'product',
        defaultSeverity: sent['defaultSeverity'] as String? ?? 'minor',
      );
      defectCodes = [...defectCodes, created];
      return http.Response(jsonEncode({'defectCode': created}), 201);
    }
    if (request.method == 'PATCH' && path.startsWith('/api/quality/defect-codes/')) {
      final id = path.substring('/api/quality/defect-codes/'.length);
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      defectCodePatches.add((id, body));
      if (updateDefectCodeStatus != 200) {
        return http.Response(
          jsonEncode({'message': updateDefectCodeMessage}),
          updateDefectCodeStatus,
        );
      }
      Map<String, dynamic>? updated;
      defectCodes = [
        for (final code in defectCodes)
          if (code['id'] == id) (updated = {...code, ...body}) else code,
      ];
      if (updated == null) {
        return http.Response(jsonEncode({'message': 'Defect code not found'}), 404);
      }
      return http.Response(jsonEncode({'defectCode': updated}), 200);
    }
    if (path == '/api/quality/defect-codes') {
      defectCodeListRequests.add(request.url.queryParameters);
      if (defectCodesStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The Defect code catalogue is unavailable.'}),
          defectCodesStatus,
        );
      }
      final includeInactive = request.url.queryParameters['includeInactive'] == 'true';
      final sent = includeInactive
          ? defectCodes
          : [for (final code in defectCodes) if (code['isActive'] != false) code];
      return http.Response(jsonEncode({'defectCodes': sent}), 200);
    }
    // The Non-conformance register, and one record with its own quantity
    // history (issue #205). Mirrors nonconformance-routes.js: the list
    // applies the filters the address takes — Org Unit and everything
    // beneath it, status, Defect code, Product, severity, a production-day
    // range — the record answers the row the API would have written, and
    // every write answers the whole record the way the real routes do.
    if (path.startsWith('/api/quality/sites/') && path.endsWith('/nonconformances')) {
      final siteId = path.split('/')[4];
      if (request.method == 'POST') {
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        nonconformancePosts.add(sent);
        if (createNonconformanceStatus != 201) {
          return http.Response(
            jsonEncode({'message': createNonconformanceMessage}),
            createNonconformanceStatus,
          );
        }
        final productId = sent['productId'] as String;
        final defectCodeId = sent['defectCodeId'] as String;
        final orgUnitId = sent['orgUnitId'] as String;
        Map<String, dynamic>? product;
        for (final row in products) {
          if (row['id'] == productId) product = row;
        }
        Map<String, dynamic>? defectCode;
        for (final code in defectCodes) {
          if (code['id'] == defectCodeId) defectCode = code;
        }
        final severity =
            sent['severity'] as String? ?? (defectCode?['defaultSeverity'] as String? ?? 'minor');
        final containment = sent['immediateContainment'] as String?;
        final id = (_nextNonconformanceId++).toString();
        final created = nonconformanceJson(
          id,
          'NC-HCM-2026-${id.padLeft(5, '0')}',
          status: containment == null ? 'open' : 'contained',
          detectionPoint: sent['detectionPoint'] as String,
          severity: severity,
          quantityAffected: sent['quantity'] as num,
          uomCode: product?['uomCode'] as String? ?? 'EA',
          lotRef: sent['lotRef'] as String?,
          recordedByAccountId: '1',
          description: sent['description'] as String?,
          immediateContainment: containment,
          orgUnitId: orgUnitId,
          orgUnitName: wire.people.orgUnitNameFor(orgUnitId),
          siteId: siteId,
          productId: productId,
          productCode: product?['code'] as String? ?? 'PRD-?',
          productName: product?['name'] as String? ?? 'Product',
          defectCodeId: defectCodeId,
          defectCodeCode: defectCode?['code'] as String? ?? 'CODE-?',
          defectCodeName: defectCode?['name'] as String? ?? 'Defect code',
          defectCodeDefaultSeverity:
              defectCode?['defaultSeverity'] as String? ?? 'minor',
          assetId: sent['assetId'] as String?,
          detectedAt: sent['detectedAt'] as String?,
        );
        nonconformances = {
          ...nonconformances,
          siteId: [created, ...(nonconformances[siteId] ?? const [])],
        };
        return http.Response(jsonEncode({'nonconformance': created}), 201);
      }
      nonconformanceListRequests.add(request.url.queryParameters);
      if (nonconformancesStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The register is unavailable.'}),
          nonconformancesStatus,
        );
      }
      final query = request.url.queryParameters;
      final orgUnitId = query['orgUnitId'];
      final scope = orgUnitId == null ? null : nonconformanceOrgUnitScope(orgUnitId);
      final status = query['status'];
      final defectCodeId = query['defectCodeId'];
      final productId = query['productId'];
      final severity = query['severity'];
      final from = query['from'];
      final to = query['to'];
      final sent = [
        for (final row in nonconformances[siteId] ?? const <Map<String, dynamic>>[])
          if (scope == null || scope.contains(row['orgUnitId']))
            if (status == null || row['status'] == status)
              if (defectCodeId == null || row['defectCodeId'] == defectCodeId)
                if (productId == null || row['productId'] == productId)
                  if (severity == null || row['severity'] == severity)
                    if (from == null || _nonconformanceDayOf(row).compareTo(from) >= 0)
                      if (to == null || _nonconformanceDayOf(row).compareTo(to) <= 0) row,
      ];
      return http.Response(
        jsonEncode({'nonconformances': sent, 'truncated': nonconformancesTruncated}),
        200,
      );
    }
    if (path.startsWith('/api/quality/nonconformances/')) {
      final remainder = path.substring('/api/quality/nonconformances/'.length);
      if (remainder.endsWith('/quantity') && request.method == 'POST') {
        final id = remainder.substring(0, remainder.length - '/quantity'.length);
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        nonconformanceQuantityPosts.add((id, sent));
        final row = nonconformanceById(id);
        if (row == null) {
          return http.Response(jsonEncode({'message': 'Non-conformance not found'}), 404);
        }
        final quantity = sent['quantity'] as num;
        final current = row['quantityAffected'] as num;
        if (increaseNonconformanceQuantityStatus != 200) {
          return http.Response(
            jsonEncode({'message': increaseNonconformanceQuantityMessage}),
            increaseNonconformanceQuantityStatus,
          );
        }
        // Mirrors the real route's own refusal, so a widget test that
        // sends a decrease sees what a client sees rather than a fake
        // that quietly accepts it.
        if (quantity <= current) {
          return http.Response(
            jsonEncode({
              'message': quantity == current
                  ? 'the affected quantity is already that; a change records a difference'
                  : 'the affected quantity can only be increased'
            }),
            409,
          );
        }
        final changes = [
          ...(row['quantityChanges'] as List<dynamic>? ?? const []),
          quantityChangeJson(
            '$id-${(row['quantityChanges'] as List<dynamic>? ?? const []).length + 1}',
            current,
            quantity,
            note: sent['note'] as String?,
            changedByAccountName: 'Ann Operator',
          ),
        ];
        final updated = {...row, 'quantityAffected': quantity, 'quantityChanges': changes};
        replaceNonconformance(id, updated);
        return http.Response(jsonEncode({'nonconformance': updated}), 200);
      }
      // The five writes issue #206 adds, each its own address: the
      // Disposition, the Concession, the lowered severity, the reopen and
      // the cancel. Each answers the whole record, as the real routes do.
      const actAddresses = <String>[
        '/dispositions',
        '/concession',
        '/lower-severity',
        '/reopen',
        '/cancel',
      ];
      String? act;
      if (request.method == 'POST') {
        for (final suffix in actAddresses) {
          if (remainder.endsWith(suffix)) act = suffix;
        }
      }
      if (act != null) {
        final id = remainder.substring(0, remainder.length - act.length);
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        final row = nonconformanceById(id);
        if (row == null) {
          return http.Response(jsonEncode({'message': 'Non-conformance not found'}), 404);
        }
        switch (act) {
          case '/dispositions':
            nonconformanceDispositionPosts.add((id, sent));
          case '/concession':
            nonconformanceConcessionPosts.add((id, sent));
          case '/lower-severity':
            nonconformanceLowerSeverityPosts.add((id, sent));
          case '/reopen':
            nonconformanceReopenPosts.add((id, sent));
          case '/cancel':
            nonconformanceCancelPosts.add((id, sent));
        }
        if (recordNonconformanceActStatus != 201) {
          return http.Response(
            jsonEncode({'message': recordNonconformanceActMessage}),
            recordNonconformanceActStatus,
          );
        }
        final corrections = [
          ...(row['corrections'] as List<dynamic>? ?? const []),
        ];
        Map<String, dynamic> updated = {...row};
        switch (act) {
          case '/dispositions':
          case '/concession':
            final concession = act == '/concession';
            final disposition = dispositionJson(
              '$id-d${(row['dispositions'] as List<dynamic>? ?? const []).length + 1}',
              dispositionType:
                  concession ? 'use_as_is' : sent['dispositionType'] as String,
              isConcession: concession,
              quantity: sent['quantity'] as num,
              uomCode: row['uomCode'] as String,
              reworkMinutes: (sent['reworkMinutes'] as num?) ?? 0,
              reference: sent['reference'] as String?,
              note: sent['note'] as String?,
              decidedByAccountName: 'Ann Operator',
            );
            updated = {
              ...row,
              'dispositions': [
                ...(row['dispositions'] as List<dynamic>? ?? const []),
                disposition,
              ],
            };
            updated = _settleDispositions(updated);
          case '/lower-severity':
            corrections.add(
              correctionJson(
                '$id-c${corrections.length + 1}',
                kind: 'severity_lowered',
                previousSeverity: row['severity'] as String?,
                newSeverity: sent['severity'] as String?,
                note: sent['note'] as String,
                correctedByAccountName: 'Ann Operator',
              ),
            );
            updated = {
              ...row,
              'severity': sent['severity'],
              'corrections': corrections,
            };
          case '/reopen':
            corrections.add(
              correctionJson(
                '$id-c${corrections.length + 1}',
                kind: 'reopened',
                previousSeverity: null,
                newSeverity: null,
                previousStatus: row['status'] as String?,
                newStatus: 'dispositioned',
                note: sent['note'] as String,
                correctedByAccountName: 'Ann Operator',
              ),
            );
            updated = {
              ...row,
              'status': 'dispositioned',
              'closedAt': null,
              'corrections': corrections,
            };
          case '/cancel':
            corrections.add(
              correctionJson(
                '$id-c${corrections.length + 1}',
                kind: 'cancelled',
                previousSeverity: null,
                newSeverity: null,
                previousStatus: row['status'] as String?,
                newStatus: 'cancelled',
                note: sent['note'] as String,
                correctedByAccountName: 'Ann Operator',
              ),
            );
            updated = {
              ...row,
              'status': 'cancelled',
              'closedAt': DateTime.now().toUtc().toIso8601String(),
              'corrections': corrections,
            };
        }
        replaceNonconformance(id, updated);
        return http.Response(
          jsonEncode({'nonconformance': updated}),
          act == '/dispositions' || act == '/concession' ? 201 : 200,
        );
      }
      if (request.method == 'PATCH') {
        final sent = jsonDecode(request.body) as Map<String, dynamic>;
        nonconformancePatches.add((remainder, sent));
        final row = nonconformanceById(remainder);
        if (row == null) {
          return http.Response(jsonEncode({'message': 'Non-conformance not found'}), 404);
        }
        if (changeNonconformanceStatus != 200) {
          return http.Response(
            jsonEncode({'message': changeNonconformanceMessage}),
            changeNonconformanceStatus,
          );
        }
        final updated = {...row};
        if (sent['severity'] != null) updated['severity'] = sent['severity'];
        if (sent['immediateContainment'] != null) {
          updated['immediateContainment'] = sent['immediateContainment'];
          if (updated['status'] == 'open') updated['status'] = 'contained';
        }
        replaceNonconformance(remainder, updated);
        return http.Response(jsonEncode({'nonconformance': updated}), 200);
      }
      nonconformanceReads.add(path);
      if (nonconformancesStatus != 200) {
        return http.Response(
          jsonEncode({'message': 'The register is unavailable.'}),
          nonconformancesStatus,
        );
      }
      final row = nonconformanceById(remainder);
      if (row == null) {
        return http.Response(jsonEncode({'message': 'Non-conformance not found'}), 404);
      }
      return http.Response(jsonEncode({'nonconformance': row}), 200);
    }
    return null;
  }
}

/// Forwarders so tests keep reading and writing `wire.x` for the members that now live on
/// [QualityWire] (only the ones a test or helper actually touches).
extension QualityWireMembers on FakeWire {
  Map<String, List<Map<String, dynamic>>> get issueImages => quality.issueImages;
  List<Map<String, dynamic>> get products => quality.products;
  int get productsStatus => quality.productsStatus;
  set productsStatus(int value) => quality.productsStatus = value;
  int get createProductStatus => quality.createProductStatus;
  set createProductStatus(int value) => quality.createProductStatus = value;
  List<Map<String, dynamic>> get productPosts => quality.productPosts;
  List<(String, Map<String, dynamic>)> get productPatches => quality.productPatches;
  List<Map<String, String>> get productListRequests => quality.productListRequests;
  List<Map<String, dynamic>> get defectCodes => quality.defectCodes;
  int get defectCodesStatus => quality.defectCodesStatus;
  set defectCodesStatus(int value) => quality.defectCodesStatus = value;
  List<Map<String, dynamic>> get defectCodePosts => quality.defectCodePosts;
  List<(String, Map<String, dynamic>)> get defectCodePatches => quality.defectCodePatches;
  List<Map<String, String>> get defectCodeListRequests => quality.defectCodeListRequests;
  int get createCustomerStatus => quality.createCustomerStatus;
  set createCustomerStatus(int value) => quality.createCustomerStatus = value;
  String get createCustomerMessage => quality.createCustomerMessage;
  set createCustomerMessage(String value) => quality.createCustomerMessage = value;
  List<Map<String, dynamic>> get customerPosts => quality.customerPosts;
  List<(String, Map<String, dynamic>)> get customerPatches => quality.customerPatches;
  List<Map<String, String>> get customerListRequests => quality.customerListRequests;
  Map<String, List<Map<String, dynamic>>> get complaints => quality.complaints;
  set complaints(Map<String, List<Map<String, dynamic>>> value) => quality.complaints = value;
  int get createComplaintStatus => quality.createComplaintStatus;
  set createComplaintStatus(int value) => quality.createComplaintStatus = value;
  String get createComplaintMessage => quality.createComplaintMessage;
  set createComplaintMessage(String value) => quality.createComplaintMessage = value;
  int get respondToComplaintStatus => quality.respondToComplaintStatus;
  set respondToComplaintStatus(int value) => quality.respondToComplaintStatus = value;
  String get respondToComplaintMessage => quality.respondToComplaintMessage;
  set respondToComplaintMessage(String value) => quality.respondToComplaintMessage = value;
  List<Map<String, dynamic>> get complaintPosts => quality.complaintPosts;
  List<(String, Map<String, dynamic>)> get complaintResponds => quality.complaintResponds;
  List<(String, Map<String, dynamic>)> get complaintNonconformancePosts => quality.complaintNonconformancePosts;
  List<(String, Map<String, dynamic>)> get complaintLinks => quality.complaintLinks;
  List<Map<String, String>> get complaintListRequests => quality.complaintListRequests;
  List<String> get complaintReads => quality.complaintReads;
  int get createSupplierStatus => quality.createSupplierStatus;
  set createSupplierStatus(int value) => quality.createSupplierStatus = value;
  String get createSupplierMessage => quality.createSupplierMessage;
  set createSupplierMessage(String value) => quality.createSupplierMessage = value;
  List<Map<String, dynamic>> get supplierPosts => quality.supplierPosts;
  List<(String, Map<String, dynamic>)> get supplierPatches => quality.supplierPatches;
  List<Map<String, String>> get supplierListRequests => quality.supplierListRequests;
  Map<String, List<Map<String, dynamic>>> get supplierNcrs => quality.supplierNcrs;
  set supplierNcrs(Map<String, List<Map<String, dynamic>>> value) => quality.supplierNcrs = value;
  int get createSupplierNcrStatus => quality.createSupplierNcrStatus;
  set createSupplierNcrStatus(int value) => quality.createSupplierNcrStatus = value;
  String get createSupplierNcrMessage => quality.createSupplierNcrMessage;
  set createSupplierNcrMessage(String value) => quality.createSupplierNcrMessage = value;
  int get supplierNcrDispositionStatus => quality.supplierNcrDispositionStatus;
  set supplierNcrDispositionStatus(int value) => quality.supplierNcrDispositionStatus = value;
  String get supplierNcrDispositionMessage => quality.supplierNcrDispositionMessage;
  set supplierNcrDispositionMessage(String value) => quality.supplierNcrDispositionMessage = value;
  List<Map<String, dynamic>> get supplierNcrPosts => quality.supplierNcrPosts;
  List<(String, Map<String, dynamic>)> get supplierNcrDispositions => quality.supplierNcrDispositions;
  List<String> get supplierNcrCloses => quality.supplierNcrCloses;
  List<(String, Map<String, dynamic>)> get supplierNcrNonconformancePosts => quality.supplierNcrNonconformancePosts;
  List<Map<String, String>> get supplierNcrListRequests => quality.supplierNcrListRequests;
  List<String> get supplierNcrReads => quality.supplierNcrReads;
  Map<String, List<Map<String, dynamic>>> get nonconformances => quality.nonconformances;
  int get createNonconformanceStatus => quality.createNonconformanceStatus;
  set createNonconformanceStatus(int value) => quality.createNonconformanceStatus = value;
  String get createNonconformanceMessage => quality.createNonconformanceMessage;
  set createNonconformanceMessage(String value) => quality.createNonconformanceMessage = value;
  int get recordNonconformanceActStatus => quality.recordNonconformanceActStatus;
  set recordNonconformanceActStatus(int value) => quality.recordNonconformanceActStatus = value;
  String get recordNonconformanceActMessage => quality.recordNonconformanceActMessage;
  set recordNonconformanceActMessage(String value) => quality.recordNonconformanceActMessage = value;
  List<Map<String, String>> get nonconformanceListRequests => quality.nonconformanceListRequests;
  List<String> get nonconformanceReads => quality.nonconformanceReads;
  List<Map<String, dynamic>> get nonconformancePosts => quality.nonconformancePosts;
  List<(String, Map<String, dynamic>)> get nonconformancePatches => quality.nonconformancePatches;
  List<(String, Map<String, dynamic>)> get nonconformanceQuantityPosts => quality.nonconformanceQuantityPosts;
  List<(String, Map<String, dynamic>)> get nonconformanceDispositionPosts => quality.nonconformanceDispositionPosts;
  List<(String, Map<String, dynamic>)> get nonconformanceConcessionPosts => quality.nonconformanceConcessionPosts;
  List<(String, Map<String, dynamic>)> get nonconformanceLowerSeverityPosts => quality.nonconformanceLowerSeverityPosts;
  List<(String, Map<String, dynamic>)> get nonconformanceReopenPosts => quality.nonconformanceReopenPosts;
  List<(String, Map<String, dynamic>)> get nonconformanceCancelPosts => quality.nonconformanceCancelPosts;
  int get floorCataloguesStatus => quality.floorCataloguesStatus;
  set floorCataloguesStatus(int value) => quality.floorCataloguesStatus = value;
  List<String> get floorCatalogueReads => quality.floorCatalogueReads;
  int get floorNonconformanceStatus => quality.floorNonconformanceStatus;
  set floorNonconformanceStatus(int value) => quality.floorNonconformanceStatus = value;
  List<Map<String, dynamic>> get floorNonconformancePosts => quality.floorNonconformancePosts;
  List<Map<String, dynamic>> get slideShowIssues => quality.slideShowIssues;
  set slideShowIssues(List<Map<String, dynamic>> value) => quality.slideShowIssues = value;
  int get slideShowStatus => quality.slideShowStatus;
  set slideShowStatus(int value) => quality.slideShowStatus = value;
  String get slideShowMessage => quality.slideShowMessage;
  set slideShowMessage(String value) => quality.slideShowMessage = value;
  int get uploadImageStatus => quality.uploadImageStatus;
  set uploadImageStatus(int value) => quality.uploadImageStatus = value;
  String get uploadImageMessage => quality.uploadImageMessage;
  List<(String, String, String?)> get uploadImageRequests => quality.uploadImageRequests;
  List<(String, String, bool)> get slideShowChoiceRequests => quality.slideShowChoiceRequests;
  List<List<Map<String, dynamic>>> get slideShowOrderRequests => quality.slideShowOrderRequests;
  List<String> get slideShowSiteRequests => quality.slideShowSiteRequests;
  Map<String, dynamic>? complaintById(String id) => quality.complaintById(id);
}

/// A real, decodable 1×1 PNG — the bytes every picture address in [FakeWire]
/// answers with (issue #419).
///
/// A fixture rather than a placeholder string because `Image.memory` decodes
/// its argument: garbage bytes throw inside the widget, which a widget test
/// sees as a rendering exception rather than as the picture it asked for. 67
/// bytes is the whole of a transparent single pixel.
final Uint8List onePixelPng = Uint8List.fromList(const <int>[
  0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, //
  0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
  0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4,
  0x89, 0x00, 0x00, 0x00, 0x0a, 0x49, 0x44, 0x41,
  0x54, 0x78, 0x9c, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0d, 0x0a, 0x2d, 0xb4, 0x00,
  0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44, 0xae,
  0x42, 0x60, 0x82,
]);

/// One Product as `GET /api/quality/products` sends it (issue #203) — mirrors
/// `toProduct` (products.js) key for key, `uomName` included: the API joins the
/// unit's own name onto the row, so a fixture that omitted it would let a test
/// assert a catalogue the server cannot answer.
Map<String, dynamic> productJson(
  String id,
  String code,
  String name, {
  String uomCode = 'EA',
  String uomName = 'Each',
  bool isActive = true,
}) =>
    {
      'id': id,
      'code': code,
      'name': name,
      'uomCode': uomCode,
      'uomName': uomName,
      'isActive': isActive,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };

/// One Defect code as `GET /api/quality/defect-codes` sends it (issue #203) —
/// mirrors `toDefectCode` (defect-codes.js) key for key: the tree is flat, each
/// row naming its own parent rather than carrying children.
Map<String, dynamic> defectCodeJson(
  String id,
  String code,
  String name, {
  String? parentId,
  String category = 'product',
  String defaultSeverity = 'minor',
  bool isActive = true,
}) =>
    {
      'id': id,
      'parentId': parentId,
      'code': code,
      'name': name,
      'category': category,
      'defaultSeverity': defaultSeverity,
      'isActive': isActive,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };

/// One Customer as `GET /api/quality/customers` sends it (issue #214) — mirrors
/// `toCustomer` (customers.js) key for key.
Map<String, dynamic> customerJson(
  String id,
  String code,
  String name, {
  String? contactEmail,
  bool isActive = true,
}) =>
    {
      'id': id,
      'code': code,
      'name': name,
      'contactEmail': contactEmail,
      'isActive': isActive,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };

/// One Customer complaint as `GET /api/quality/complaints/:id` and the register
/// send it (issue #214) — mirrors `toComplaint` (customer-complaints.js) key for
/// key, the nested `nonconformance` summary included: the API answers every
/// complaint with the record that controls its product, so a fixture that
/// omitted it would let a test assert a shape the server cannot send.
Map<String, dynamic> customerComplaintJson(
  String id,
  String complaintNo, {
  String status = 'open',
  String customerId = '60',
  String customerCode = 'CUST-1',
  String customerName = 'Acme Bearings',
  String productId = '40',
  String productCode = 'PRD-1',
  String productName = 'Gearbox',
  String? defectCodeId = '41',
  String? defectCodeCode = 'DIM-OOT',
  String? defectCodeName = 'Out of tolerance',
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String siteId = '1',
  String siteCode = 'HCM',
  String siteName = 'Ho Chi Minh',
  String complaintType = 'quality',
  String severity = 'major',
  num? quantityAffected = 20,
  String? uomCode = 'EA',
  String? customerRef,
  String? lotRef,
  String description = 'Twenty of the last delivery will not seat on the shaft.',
  String? receivedAt,
  String? responseDueDate,
  String? responseDueAt,
  bool isOverdue = false,
  int? daysOverdue,
  String? firstResponseAt,
  bool isWarranty = false,
  String? closedAt,
  String? responseNote,
  Map<String, dynamic>? nonconformance,
}) =>
    {
      'id': id,
      'complaintNo': complaintNo,
      'status': status,
      'customerId': customerId,
      'customerCode': customerCode,
      'customerName': customerName,
      'productId': productId,
      'productCode': productCode,
      'productName': productName,
      'defectCodeId': defectCodeId,
      'defectCodeCode': defectCodeCode,
      'defectCodeName': defectCodeName,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'siteId': siteId,
      'siteCode': siteCode,
      'siteName': siteName,
      'complaintType': complaintType,
      'severity': severity,
      'quantityAffected': quantityAffected,
      'uomCode': uomCode,
      'customerRef': customerRef,
      'lotRef': lotRef,
      'description': description,
      'receivedAt': receivedAt ?? DateTime.now().toUtc().toIso8601String(),
      'responseDueDate': responseDueDate,
      'responseDueAt': responseDueAt,
      'isOverdue': isOverdue,
      'daysOverdue': daysOverdue,
      'firstResponseAt': firstResponseAt,
      'isWarranty': isWarranty,
      'claimCost': null,
      'currency': 'USD',
      'closedAt': closedAt,
      'responseNote': responseNote,
      'nonconformance': nonconformance,
    };

/// The Non-conformance a complaint names, as the nested summary on the
/// complaint's own read sends it (issue #214) — mirrors the projection
/// customer-complaints.js builds from the linked `quality_issues` row.
Map<String, dynamic> complaintNonconformanceJson(
  String id,
  String issueNo, {
  String status = 'open',
  String detectionPoint = 'customer',
  String severity = 'major',
  num? quantityAffected = 20,
  String? detectedOn,
}) =>
    {
      'id': id,
      'issueNo': issueNo,
      'status': status,
      'detectionPoint': detectionPoint,
      'severity': severity,
      'quantityAffected': quantityAffected,
      'detectedOn': detectedOn,
    };

/// One Supplier as `GET /api/quality/suppliers` sends it (issue #215) — mirrors
/// `toSupplier` (suppliers.js) key for key.
Map<String, dynamic> supplierJson(
  String id,
  String code,
  String name, {
  String? contactEmail,
  bool isActive = true,
}) =>
    {
      'id': id,
      'code': code,
      'name': name,
      'contactEmail': contactEmail,
      'isActive': isActive,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
    };

/// One supplier NCR as `GET /api/quality/supplier-ncrs/:id` and the register
/// send it (issue #215) — mirrors `toSupplierNcr` (supplier-ncrs.js) key for
/// key, the nested `nonconformance` summary included: the API answers every NCR
/// with the record that controls the received lot, so a fixture that omitted it
/// would let a test assert a shape the server cannot send.
Map<String, dynamic> supplierNcrJson(
  String id,
  String ncrNo, {
  String status = 'open',
  String supplierId = '50',
  String supplierCode = 'SUP-1',
  String supplierName = 'Northwind Fasteners',
  String? productId = '40',
  String? productCode = 'PRD-1',
  String? productName = 'Gearbox',
  String? defectCodeId = '41',
  String? defectCodeCode = 'DIM-OOT',
  String? defectCodeName = 'Out of tolerance',
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String siteId = '1',
  String siteCode = 'HCM',
  String siteName = 'Ho Chi Minh',
  String? incomingLotRef,
  String? purchaseRef,
  num quantityAffected = 250,
  String uomCode = 'EA',
  String disposition = 'return_to_supplier',
  String? detectedAt,
  String? responseDueDate,
  String? responseDueAt,
  bool isOverdue = false,
  int? daysOverdue,
  num? costRecovered,
  String currency = 'USD',
  String? description,
  String? closedAt,
  Map<String, dynamic>? nonconformance,
}) =>
    {
      'id': id,
      'ncrNo': ncrNo,
      'status': status,
      'supplierId': supplierId,
      'supplierCode': supplierCode,
      'supplierName': supplierName,
      'productId': productId,
      'productCode': productCode,
      'productName': productName,
      'defectCodeId': defectCodeId,
      'defectCodeCode': defectCodeCode,
      'defectCodeName': defectCodeName,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'siteId': siteId,
      'siteCode': siteCode,
      'siteName': siteName,
      'incomingLotRef': incomingLotRef,
      'purchaseRef': purchaseRef,
      'quantityAffected': quantityAffected,
      'uomCode': uomCode,
      'disposition': disposition,
      'detectedAt': detectedAt ?? DateTime.now().toUtc().toIso8601String(),
      'responseDueDate': responseDueDate,
      'responseDueAt': responseDueAt,
      'isOverdue': isOverdue,
      'daysOverdue': daysOverdue,
      'costRecovered': costRecovered,
      'currency': currency,
      'description': description,
      'closedAt': closedAt,
      'nonconformance': nonconformance,
    };

/// The Non-conformance a supplier NCR names, as the nested summary on the NCR's
/// own read sends it (issue #215) — mirrors the projection supplier-ncrs.js
/// builds from the linked `quality_issues` row.
Map<String, dynamic> supplierNcrNonconformanceJson(
  String id,
  String issueNo, {
  String status = 'open',
  String detectionPoint = 'incoming',
  String severity = 'major',
  num? quantityAffected = 250,
  String? detectedOn,
}) =>
    {
      'id': id,
      'issueNo': issueNo,
      'status': status,
      'detectionPoint': detectionPoint,
      'severity': severity,
      'quantityAffected': quantityAffected,
      'detectedOn': detectedOn,
    };

/// One Non-conformance as `GET /api/quality/nonconformances/:id` and the
/// register send it (issue #205) — mirrors `toNonconformance`
/// (nonconformances.js) key for key, `quantityChanges` included: the API
/// answers every non-conformance with its own history, so a fixture that
/// omitted it would let a test assert a shape the server cannot send.
Map<String, dynamic> nonconformanceJson(
  String id,
  String issueNo, {
  String status = 'open',
  String detectionPoint = 'in_process',
  String severity = 'minor',
  num quantityAffected = 1,
  num quantityDispositioned = 0,
  String uomCode = 'EA',
  String? lotRef,
  String? detectedAt,
  String? recordedByAccountId = '1',
  String? description,
  String? immediateContainment,
  String orgUnitId = '10',
  String orgUnitName = 'Line 1',
  String siteId = '1',
  String siteCode = 'HCM',
  String siteName = 'Ho Chi Minh',
  String productId = '40',
  String productCode = 'PRD-1',
  String productName = 'Gearbox',
  String defectCodeId = '41',
  String defectCodeCode = 'DIM-OOT',
  String defectCodeName = 'Out of tolerance',
  String defectCodeDefaultSeverity = 'minor',
  String? assetId,
  String? assetCode,
  String? assetName,
  String? shiftInstanceId,
  String? productionDate,
  String? shiftCode,
  String? shiftName,
  String? closedAt,
  List<Map<String, dynamic>>? quantityChanges,
  List<Map<String, dynamic>>? dispositions,
  List<Map<String, dynamic>>? corrections,
  List<Map<String, dynamic>>? concerns,
}) =>
    {
      'id': id,
      'issueNo': issueNo,
      'status': status,
      'detectionPoint': detectionPoint,
      'severity': severity,
      'quantityAffected': quantityAffected,
      'quantityDispositioned': quantityDispositioned,
      'uomCode': uomCode,
      'lotRef': lotRef,
      'detectedAt': detectedAt ?? DateTime.now().toUtc().toIso8601String(),
      'recordedByAccountId': recordedByAccountId,
      'description': description,
      'immediateContainment': immediateContainment,
      'orgUnitId': orgUnitId,
      'orgUnitName': orgUnitName,
      'siteId': siteId,
      'siteCode': siteCode,
      'siteName': siteName,
      'productId': productId,
      'productCode': productCode,
      'productName': productName,
      'defectCodeId': defectCodeId,
      'defectCodeCode': defectCodeCode,
      'defectCodeName': defectCodeName,
      'defectCodeDefaultSeverity': defectCodeDefaultSeverity,
      'assetId': assetId,
      'assetCode': assetCode,
      'assetName': assetName,
      'shiftInstanceId': shiftInstanceId,
      'productionDate': productionDate,
      'shiftCode': shiftCode,
      'shiftName': shiftName,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'updatedAt': DateTime.now().toUtc().toIso8601String(),
      'quantityChanges': quantityChanges ?? const <Map<String, dynamic>>[],
      'closedAt': closedAt,
      'dispositions': dispositions ?? const <Map<String, dynamic>>[],
      'corrections': corrections ?? const <Map<String, dynamic>>[],
      // The Concerns this record is evidence behind (issue #208), always
      // present — an empty list is "nothing is being done about the cause",
      // which is a state the Screen renders rather than a missing field.
      'concerns': concerns ?? const <Map<String, dynamic>>[],
    };

/// One Non-conformance among a Concern's own `nonconformances` array (issue
/// #208) — mirrors `toLinkedNonconformance` (actions.js) key for key. Built
/// from a `nonconformanceJson` row so the two fixtures cannot drift apart about
/// what a Non-conformance is called.
///
/// The `dispositions` it carries (issue #212) are the row's own, passed through
/// unchanged: the server's read sends Quality's `toDisposition` shape there, so
/// a fixture built with `dispositionJson` rows is what the API would answer,
/// and the CAPA report's own section reads exactly those keys.
Map<String, dynamic> linkedNonconformanceJson(
  Map<String, dynamic> nonconformance, {
  bool isSource = false,
}) =>
    {
      'id': nonconformance['id'],
      'issueNo': nonconformance['issueNo'],
      'status': nonconformance['status'],
      'severity': nonconformance['severity'],
      'detectionPoint': nonconformance['detectionPoint'],
      'quantityAffected': nonconformance['quantityAffected'],
      'uomCode': nonconformance['uomCode'],
      'lotRef': nonconformance['lotRef'],
      'detectedAt': nonconformance['detectedAt'],
      'orgUnitId': nonconformance['orgUnitId'],
      'orgUnitName': nonconformance['orgUnitName'],
      'productId': nonconformance['productId'],
      'productCode': nonconformance['productCode'],
      'productName': nonconformance['productName'],
      'defectCodeId': nonconformance['defectCodeId'],
      'defectCodeCode': nonconformance['defectCodeCode'],
      'defectCodeName': nonconformance['defectCodeName'],
      'dispositions': nonconformance['dispositions'] ?? const <Map<String, dynamic>>[],
      'isSource': isSource,
      'linkedAt': '2026-09-15T03:00:00.000Z',
    };

/// One row of a Non-conformance's quantity history, as the API sends it —
/// mirrors `toQuantityChange` (nonconformances.js) key for key.
Map<String, dynamic> quantityChangeJson(
  String id,
  num previousQuantity,
  num newQuantity, {
  String? note,
  String? changedAt,
  String? changedByAccountId = '1',
  String? changedByAccountName = 'Ann Operator',
  String? changedByEmployeeId,
  String? changedByEmployeeName,
}) =>
    {
      'id': id,
      'previousQuantity': previousQuantity,
      'newQuantity': newQuantity,
      'changedAt': changedAt ?? DateTime.now().toUtc().toIso8601String(),
      'note': note,
      'changedByAccountId': changedByAccountId,
      'changedByAccountName': changedByAccountName,
      'changedByEmployeeId': changedByEmployeeId,
      'changedByEmployeeName': changedByEmployeeName,
    };

/// One Disposition as the API sends it (issue #206) — mirrors
/// `toDisposition` (nonconformances.js) key for key, so a fixture cannot let a
/// test assert a shape the server does not send.
Map<String, dynamic> dispositionJson(
  String id, {
  String dispositionType = 'scrap',
  bool? isConcession,
  num quantity = 1,
  String uomCode = 'EA',
  num reworkMinutes = 0,
  String? decidedAt,
  String? reference,
  String? note,
  String? decidedByAccountId = '1',
  String? decidedByAccountName = 'Ann Operator',
  String? decidedByEmployeeId,
  String? decidedByEmployeeName,
}) =>
    {
      'id': id,
      'dispositionType': dispositionType,
      'isConcession': isConcession ?? dispositionType == 'use_as_is',
      'quantity': quantity,
      'uomCode': uomCode,
      'reworkMinutes': reworkMinutes,
      'decidedAt': decidedAt ?? DateTime.now().toUtc().toIso8601String(),
      'reference': reference,
      'note': note,
      'decidedByAccountId': decidedByAccountId,
      'decidedByAccountName': decidedByAccountName,
      'decidedByEmployeeId': decidedByEmployeeId,
      'decidedByEmployeeName': decidedByEmployeeName,
    };

/// One correction as the API sends it (issue #206) — mirrors `toCorrection`
/// (nonconformances.js) key for key.
Map<String, dynamic> correctionJson(
  String id, {
  String kind = 'severity_lowered',
  String? previousSeverity = 'major',
  String? newSeverity = 'minor',
  String? previousStatus,
  String? newStatus,
  String note = 'Only the label was misprinted.',
  String? correctedAt,
  String? correctedByAccountId = '1',
  String? correctedByAccountName = 'Ann Operator',
}) =>
    {
      'id': id,
      'kind': kind,
      'previousSeverity': previousSeverity,
      'newSeverity': newSeverity,
      'previousStatus': previousStatus,
      'newStatus': newStatus,
      'note': note,
      'correctedAt': correctedAt ?? DateTime.now().toUtc().toIso8601String(),
      'correctedByAccountId': correctedByAccountId,
      'correctedByAccountName': correctedByAccountName,
    };

/// A [QualityPhotoPicker] that answers with whatever the test says the person
/// chose (null: they chose nothing, a thrown exception: the file was not a
/// picture), and counts how often it was asked (issue #419).
class FakeQualityPhotoPicker implements QualityPhotoPicker {
  FakeQualityPhotoPicker({this.chosen, this.refusal});

  PickedPhoto? chosen;

  /// Thrown instead of answering, when a test is about a refused file.
  QualityPhotoException? refusal;

  int asked = 0;

  @override
  Future<PickedPhoto?> pickPhoto() async {
    asked += 1;
    if (refusal != null) throw refusal!;
    return chosen;
  }
}

/// A picture the fake picker can hand back: the harness's real 1×1 PNG, so a
/// thumbnail built from it actually decodes.
PickedPhoto fakePickedPhoto({String contentType = 'image/png', Uint8List? bytes}) =>
    PickedPhoto(
      bytes: bytes ?? onePixelPng,
      contentType: contentType,
      width: 1,
      height: 1,
    );

/// What an `AppSearchField` at [fieldKey] is currently displaying, read off
/// the `TextField`'s own controller.
String searchFieldText(WidgetTester tester, Key fieldKey) =>
    tester.widget<TextField>(find.byKey(fieldKey)).controller!.text;
