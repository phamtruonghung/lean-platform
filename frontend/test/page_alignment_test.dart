/// Every page's title, description and content start at the same left edge
/// (issue #193).
///
/// **What this test is for.** A `Center` around a `ConstrainedBox` sizes itself
/// to its child, and a `Column` of `Text`s sizes itself to its longest line — so
/// a page whose content is a title, a description and a row of buttons
/// shrink-wrapped to the width of its own longest sentence and floated to the
/// middle of the window. Measured before the fix: `/stores`' title and
/// description began 142px right of the card beneath them, `/approval-queue`'s
/// 106px, and `/skills`' rows sat 43px inside their own card with their actions
/// against the text rather than at the row's right-hand end. Which pages showed
/// it depended on whether their content happened to contain something that
/// forces a width, so it read as "some pages look wrong" rather than as one bug.
///
/// **What it claims.** For every Screen in the table: its title starts at the
/// page frame's own left inset; its description starts at the same place; the
/// first card on the page starts there too; and the left-most text inside that
/// card is inset only by the row's own padding. A page that drifts — by
/// shrink-wrapping its header, by centring a list block, or by moving its
/// content frame — fails here rather than being noticed by eye on whichever page
/// happens to be looked at next.
///
/// **What it does not claim.** Anything about a page's vertical rhythm, its
/// copy, or the deliberate insets that belong to a row's own shape: the
/// Directory's and the Approval queue's rows carry a 40px avatar and are 68px
/// in, and the Org Units tree indents by depth, so those name their own bound
/// below. Nor anything about the centred shared states (an empty or failed read
/// is centred on purpose, and is not a page header).
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/theme.dart';
import 'package:lean_platform/widgets/app_page_frame.dart';
import 'package:lean_platform/platform/destinations.dart';

import 'harness.dart';

/// A page to audit: where it is reached, the file that renders it, what its title
/// says, a phrase from its description (empty when the Screen writes none), the
/// page's own left inset (16 by default, `Spacing.lg` — Home pads by
/// `Spacing.xl`), and the largest inset its first row's own text may have inside
/// its card (20 by default, which is one row's own padding plus a pixel of
/// rounding; a row built around a 40px avatar is 68 in, and a tree indents by
/// depth).
class _Page {
  const _Page(
    this.route,
    this.screenFile,
    this.title,
    this.descriptionPrefix, {
    this.inset = Spacing.lg,
    this.maxRowInset = 20,
  });

  final String route;
  final String screenFile;
  final String title;
  final String descriptionPrefix;
  final double inset;
  final double maxRowInset;
}

const _pages = <_Page>[
  // Home's address is `/`, and its second line repeats the Shell's own footer
  // text, so it is asserted by title and card rather than by that line.
  _Page('/', 'lib/home_screen.dart', 'Welcome, A B', '', inset: Spacing.xl),
  _Page('/directory', 'lib/people/directory_screen.dart', 'Directory', 'Who works here',
      maxRowInset: 68),
  _Page('/job-roles', 'lib/people/job_roles_screen.dart', 'Job roles', 'What an Employee does'),
  // What an Account may do (issue #492, ADR-0061): title, description and the
  // first role row all start at the card's own inset, like the job role
  // catalogue it is laid out after.
  _Page('/settings', 'lib/platform/settings_screen.dart', 'Settings', 'How the Platform looks'),
  _Page('/roles', 'lib/people/roles_screen.dart', 'Roles', 'What an Account may do'),
  _Page('/skills', 'lib/people/skills_screen.dart', 'Skills', 'What the plant qualifies'),
  // The two cost catalogues (issue #252). Flat lists of rows at the card's own
  // padding, like the Product catalogue, so the default bound holds for each.
  // Audited rather than excluded even though their Destinations are an
  // administrator's: the addresses themselves are open to any active Account
  // (cost-rate-routes.js/product-cost-routes.js), and a page a reader can reach
  // is a page whose alignment is asserted — the same reasoning the Safety
  // Module's two catalogues already carry below.
  _Page('/cost-rates', 'lib/people/cost_rates_screen.dart', 'Cost rates', 'What an hour costs'),
  _Page('/product-costs', 'lib/people/product_costs_screen.dart', 'Product standard costs',
      'What a unit is costed at'),
  // The tree indents by depth and leads with a disclosure control.
  _Page('/org-units', 'lib/people/org_units_screen.dart', 'Org Units', "A Site's own shape",
      maxRowInset: 44),
  _Page('/assets', 'lib/maintenance/assets_screen.dart', 'Assets', ''),
  _Page('/parts', 'lib/maintenance/parts_screen.dart', 'Parts', ''),
  _Page('/stores', 'lib/maintenance/stores_screen.dart', 'Stores', 'The shelves that hold parts'),
  _Page('/work-orders', 'lib/maintenance/work_orders_screen.dart', 'Work orders', ''),
  _Page('/my-requests', 'lib/maintenance/my_requests_screen.dart', 'My requests', ''),
  _Page('/requests', 'lib/maintenance/requests_screen.dart', 'Triage queue', ''),
  _Page('/downtime', 'lib/maintenance/downtime_screen.dart', 'Downtime', ''),
  _Page('/pm-schedules', 'lib/maintenance/pm_schedules_screen.dart', 'PM schedules', ''),
  _Page('/meters', 'lib/maintenance/meters_screen.dart', 'Meters', ''),
  _Page('/job-plans', 'lib/maintenance/job_plans_screen.dart', 'Job plans', ''),
  _Page('/accounts', 'lib/people/accounts_screen.dart', 'Accounts', ''),
  _Page('/approvals', 'lib/people/approval_queue_screen.dart', 'Approval queue', '',
      maxRowInset: 68),
  _Page('/actions', 'lib/actions/actions_screen.dart', 'Actions', ''),
  _Page('/tier-board', 'lib/maintenance/tier_board_screen.dart', 'Tier board', ''),
  _Page('/skill-coverage', 'lib/people/skill_coverage_screen.dart', 'Skill coverage', ''),
  // The Production Module (issue #389's design pass). Both Screens now set their
  // title in an `AppPageHeader`, so both are audited here rather than excluded:
  // the board's title is the Section's own name, and the handover's names the
  // Section it belongs to. Its first card is the numbers section, whose rows sit
  // at the card's own padding.
  _Page('/production/sections/30/board?date=2026-05-05', 'lib/production/section_board_screen.dart',
      'Self-Closing', 'Every shift of the production day'),
  _Page('/production/sections/30/handover/500?date=2026-05-05', 'lib/production/shift_handover_screen.dart',
      'Shift handover · Self-Closing', '2026-05-05 ·'),
  // Output (issues #637, #644): its title in the `AppPageHeader`, the production
  // day and the Section's name beneath it, and the cartons' cards at the frame's
  // own inset.
  _Page('/production/outputs?orgUnitId=30&shiftInstanceId=500&date=2026-05-05',
      'lib/production/output_declaration_screen.dart', 'Output', '2026-05-05 ·'),
  // The carton QC matrix (issue #673): its title in the `AppPageHeader`, then
  // the filters, the scan field and the tiles at the frame's own inset. It
  // writes no description and its tiles are not cards.
  _Page('/production/carton-qc', 'lib/production/carton_qc_screen.dart', 'Carton QC check', ''),
  // The bag measurement list (issue #674): a child of the matrix, its title in
  // the `AppPageHeader`, then the filters and the table at the frame's own inset.
  _Page('/production/carton-qc/measurements', 'lib/production/carton_qc_measurements_screen.dart',
      'Bag measurements', ''),
  // The KPI Module's three Screens (ADR-0055). Reached from Insights and from a
  // catalogue row; each sets its title and rows in the usual frame. The Review's
  // title names its day, which is the fixture's `review_date`, and the Targets'
  // is the KPI's own code and title.
  _Page('/kpi', 'lib/kpi/kpi_catalogue_screen.dart', 'KPI catalogue', 'The KPIs of the MTU line'),
  _Page('/kpi/review', 'lib/kpi/kpi_review_screen.dart', 'KPI Review for 2026-10-30', 'Judge each KPI'),
  _Page('/kpi/1/targets', 'lib/kpi/kpi_targets_screen.dart', 'OEE · Overall equipment effectiveness',
      'KPI Targets'),
  // The Quality Module's two catalogues (issue #203). Defect codes is a tree,
  // so its rows indent by depth one level at a time — the first row is a root
  // at the card's own padding, which is why the default bound holds here where
  // the Org Units tree (whose first row leads with a disclosure control) needs
  // its own.
  _Page('/products', 'lib/quality/products_screen.dart', 'Products', 'What the plant makes'),
  _Page('/defect-codes', 'lib/quality/defect_codes_screen.dart', 'Defect codes',
      'The kinds of thing found wrong'),
  // The Non-conformance register (issue #205). Its rows are cards of text at
  // the card's own padding, so the default bound holds.
  _Page('/non-conformances', 'lib/quality/nonconformances_screen.dart', 'Non-conformances',
      'What was found not to conform'),
  // The Non-conformance detail page (issue #391's design law 3, followed up
  // after S4): its head is `AppPageHeader('Non-conformance')`, drawn above the
  // state switch, and the record's own number and chips are the summary card's
  // — so the page head and the card under it start at the frame's own left
  // edge like any other page's. Audited rather than excluded.
  _Page('/non-conformances/701', 'lib/quality/nonconformance_detail_screen.dart',
      'Non-conformance', ''),
  // The CAPA list (issue #211). Its rows are cards of text at the card's own
  // padding too, so the default bound holds here as well.
  _Page('/actions/capas', 'lib/actions/capas_screen.dart', 'CAPAs',
      'The investigations opened on a Concern'),
  // The Customer list and the complaint register (issue #214). Both are pages
  // with a frame, a heading and rows at the card's own padding, so the default
  // bound holds for each.
  _Page('/customers', 'lib/quality/customers_screen.dart', 'Customers', 'Who the plant'),
  _Page('/complaints', 'lib/quality/complaints_screen.dart', 'Customer complaints',
      'What customers have complained about'),
  // The Customer complaint detail page (issue #391's design law 3, followed up
  // after S4): `_Header()` renders outside its state switch and the title is
  // `AppPageHeader('Customer complaint')`; the Customer and Product a reader
  // used to see in the title are the summary card's. Audited rather than
  // excluded.
  _Page('/complaints/70', 'lib/quality/complaint_detail_screen.dart', 'Customer complaint', ''),
  // The Supplier list and the supplier NCR register (issue #215) — the same
  // pair turned outward, and the same shape: a page with a frame, a heading and
  // rows at the card's own padding, so the default bound holds for each.
  _Page('/suppliers', 'lib/quality/suppliers_screen.dart', 'Suppliers', 'Who the plant buys'),
  _Page('/supplier-ncrs', 'lib/quality/supplier_ncrs_screen.dart', 'Supplier NCRs',
      'What arrived wrong'),
  // The Supplier NCR detail page (issue #391's design law 3, followed up after
  // S4): the same shape again — `_Header()` outside the switch, the title
  // `AppPageHeader('Supplier NCR')`, and the Supplier and Product in the
  // summary card. Audited rather than excluded.
  _Page('/supplier-ncrs/80', 'lib/quality/supplier_ncr_detail_screen.dart', 'Supplier NCR', ''),
  // The CAPA report (issue #212). Audited rather than excluded, and the
  // audited shape is the point of the ticket: it is a page with a frame, a
  // heading and a column of cards even though it is reached outside the Shell,
  // so its title, its description and its first section must all start at the
  // frame's own left edge like any other page's. It pads by `Spacing.xl` (the
  // token its own `ListView`-free document layout spends) and its width is its
  // own 1100 rather than `AppLayout.pageWidth` — a width this test deliberately
  // does not assert, because page widths are not a rule here.
  // The Safety incident register (issue #226). Its rows are cards of text at
  // the card's own padding, so the default bound holds.
  _Page('/safety/incidents', 'lib/safety/incidents_screen.dart', 'Safety incidents',
      'What went wrong at this Site'),
  // The Safety incident detail page (issue #391's design law 3, followed up
  // after S5): its title row is now `AppPageHeader('Safety incident')` rather
  // than the record's own number, so it is audited here instead of excluded —
  // the page head, the summary card and the first row inside it all start at
  // the frame's own left edge.
  _Page('/safety/incidents/901', 'lib/safety/incident_detail_screen.dart', 'Safety incident', ''),
  // The Safety observation register (issue #230). Its rows are cards of text
  // at the card's own padding, the same shape the incident register above
  // keeps, so the default bound holds.
  _Page('/safety/observations', 'lib/safety/observations_screen.dart', 'Safety observations',
      'What was seen before anything went wrong'),
  // The Safety observation detail page (issue #391's design law 3, followed up
  // after S5): the same shape as the incident's — `AppPageHeader('Safety
  // observation')` naming the Screen, the record's own type in the summary
  // card — so it is audited rather than excluded.
  _Page('/safety/observations/701', 'lib/safety/observation_detail_screen.dart',
      'Safety observation', ''),
  // The Safety Module's two catalogues (issue #224). Flat lists of rows at the
  // card's own padding, like the Product catalogue, so the default bound holds
  // for each. Audited rather than excluded even though their Destinations are
  // an administrator's: the addresses themselves are open to any active
  // Account (injury-type-routes.js/body-part-routes.js), and a page a reader
  // can reach is a page whose alignment is asserted.
  _Page('/safety/injury-types', 'lib/safety/injury_types_screen.dart', 'Injury types',
      'What an injury was'),
  _Page('/safety/body-parts', 'lib/safety/body_parts_screen.dart', 'Body parts',
      'Where on the body an injury was'),
  _Page('/actions/capas/801/report', 'lib/actions/capa_report_screen.dart',
      'CAPA report',
      'The 8D record of this investigation',
      inset: Spacing.xl),
  // The two Actions detail Screens (issue #396's design pass). Both used to be
  // excluded here — "its title is the record's own title, not a page heading" —
  // and neither is any more: each now leads with `AppPageHeader('Action')` /
  // `AppPageHeader('CAPA')` and carries the record's identity in a summary card
  // beneath it, so the page head and the card under it start at the frame's own
  // left edge like any other page's. The first card's own text sits at the
  // card's `Spacing.lg` padding, inside the default 20px row bound.
  _Page('/actions/501', 'lib/actions/action_detail_screen.dart', 'Action', ''),
  // One Assessment's detail (issue #588, slice 6): its title is the
  // Assessment's own title, its description starts with the number, and its
  // first card is the facts section at the card's own padding. The Assessment
  // is set on the wire in `main` below.
  _Page('/assessments/5', 'lib/people/assessment_detail_screen.dart',
      'Kiểm tra quy trình Braiding', 'AS-HCM-2026-00005'),
  _Page('/actions/capas/801', 'lib/actions/capa_detail_screen.dart', 'CAPA', ''),
  // The attendance-to-confirm worklist (issue #250). Its rows are plain
  // `ListTile`s, not `Card`s — the same shape `attendance_picker_screen.dart`'s
  // own rows take — so only the title/description half of this audit
  // actually exercises anything; there is no card-row inset to bound.
  _Page('/attendance/to-confirm', 'lib/people/attendance_to_confirm_screen.dart',
      'Attendance to confirm', 'Past shifts whose sheet is missing'),
  // The per-Employee worked-hours summary (issue #263). Reached under the
  // directory detail (`/directory/:id/work-hours`) and nested like the
  // worklist above; its day rows live at the card's own padding, so the
  // default row bound holds. Audited at the fixture Employee's own address.
  _Page('/directory/7/work-hours', 'lib/people/worked_hours_screen.dart',
      'Worked hours', 'The confirmed hours this Employee actually worked'),
  // Leave requests (issue #265). Rows are plain padded rows inside the list
  // card, so the default row bound holds.
  _Page('/leave-requests', 'lib/people/leave_requests_screen.dart', 'Leave requests',
      'Ask to be away from work'),
  // The Training record register (issue #287). Rows are padded rows inside
  // the list card, so the default row bound holds.
  _Page('/training', 'lib/people/training_screen.dart', 'Training records',
      'What the plant has trained people on'),
  // A Trainee's own outstanding answers (issue #289). Its rows are cards with
  // the two answer buttons; the audited fixture has none outstanding, so the
  // title/description half is what this exercises.
  _Page('/training/to-confirm', 'lib/people/training_to_confirm_screen.dart',
      'Training to confirm', 'Training records sent to you'),
  // The caller's own Signature (issue #317). The audited fixture keeps none,
  // so the empty state shows and the title/description half is what this
  // exercises.
  _Page('/me/signature', 'lib/people/my_signature_screen.dart', 'My signature',
      'Your own mark'),
];

/// Every Screen that is **not** audited, with the reason — so that a Screen this
/// table does not cover is a decision somebody made rather than an omission. The
/// coverage test below fails on a new `*_screen.dart` that is in neither this map
/// nor the table above, and on a stale entry here whose file has been renamed or
/// deleted.
const _excluded = <String, String>{
  'lib/people/employee_detail_screen.dart':
      "its title is the Employee's own name, not a page heading",
  'lib/maintenance/work_order_detail_screen.dart':
      "its title is the Work order's own number, not a page heading",
  'lib/production/carton_qc_detail_screen.dart':
      "its title is the carton's own product code and batch, not a page heading",
  'lib/maintenance/store_stock_screen.dart':
      "its title is the Store's own name, not a page heading",
  'lib/maintenance/floor_screen.dart': 'no page frame: a floor surface, not a page',
  'lib/auth/sign_in_screen.dart': 'a centred card on purpose, and no page frame',
  'lib/auth/awaiting_approval_screen.dart': 'a centred card on purpose, and no page frame',
  'lib/platform/change_password_screen.dart': 'a centred card on purpose, and no page frame',
  'lib/platform/access_denied_screen.dart': 'a centred state on purpose',
  'lib/platform/not_found_screen.dart': 'a centred state on purpose',
  'lib/platform/session_error_screen.dart': 'a centred state on purpose',
  'lib/people/training_detail_screen.dart':
      "its title is the Training record's own number, not a page heading",
  'lib/people/training_form_screen.dart':
      "its title is the plant form's own bilingual heading, not a page heading",
  'lib/people/attendance_sheet_screen.dart':
      'reached by shift instance id; its rows are plain list items, not the audited card-row shape',
  'lib/people/attendance_picker_screen.dart':
      'a chooser (an Org Unit tree and a date field), not a browsable register of card rows',
  'lib/people/assessment_questions_screen.dart':
      'it opens on a process picker and an empty state, and has no row to measure an inset '
          'against until a person has chosen a process; its header is still one `AppPageHeader` in '
          'one `AppPageFrame`, so the title and description start at the frame edge like every other page',
  'lib/quality/slide_show_screen.dart':
      'a wall: its body is a full-bleed picture with the facts over it, not a page of card '
          'rows to measure an inset against. Its header is still one `AppPageFrame`, so the '
          'title and description start at the frame edge like every other page',
  // The Assessments register (issue #588, slice 3): its first card exists only
  // once the server has answered with rows, and the audit's one firehose wire
  // carries none for this address; the cross-palette sweep covers it instead.
  // Its header is still one `AppPageHeader` in one `AppPageFrame`.
  'lib/people/assessments_screen.dart':
      'the register has no card until the server has answered, and the audit\'s shared wire '
          'carries no Assessments; its rows are covered by the palette and text-scale sweep',
  // The create form and the sitting are not registers at all: one is fields and
  // pickers, the other a full-height paper with its own sticky header.
  'lib/people/assessment_create_screen.dart':
      'a form — text fields, choices and pickers — with no register of card rows to measure '
          'an inset against',
  'lib/people/assessment_sitting_screen.dart':
      'a sitting: a full-height paper with its own sticky header and navigator, not a page '
          'frame of card rows',
  // Slice 4: the marking queue's first card exists only once the server has
  // answered with rows, and the marking paper and the result are stacks of
  // Question cards under a score band rather than a register; the cross-palette
  // sweep covers all three. Each header is one `AppPageHeader` in one `AppPageFrame`.
  'lib/people/assessment_marking_queue_screen.dart':
      'the queue has no card until the server has answered, and the audit\'s shared wire '
          'carries no submitted Attempts; its rows are covered by the palette and text-scale sweep',
  'lib/people/assessment_marking_screen.dart':
      'a paper of Question cards under a score band, not a register of rows to measure an '
          'inset against',
  'lib/people/assessment_result_screen.dart':
      'a result: a score band over Question cards, not a register of rows to measure an '
          'inset against',
};

/// One wire for every page in the table: each Screen finds the collection it
/// reads, so what is measured is a rendered page rather than a loading
/// placeholder or a failed read.
FakeWire _wire() => FakeWire(
      sites: [siteJson('1', 'HCM', 'Ho Chi Minh')],
      // The roles editor's own two reads (issue #492, ADR-0061), so the page's
      // first card is the role list rather than its empty state: the audit
      // measures where a list's first row sits, and an empty state would be
      // measuring the wrong card.
      permissions: [
        permissionJson('PPL_DIRECTORY_DISPLAY', module: 'People', label: 'Directory'),
      ],
      roles: [
        appRoleJson('1', 'ROLE_STANDARD',
            name: 'Standard', isDefault: true, permissionCodes: ['PPL_DIRECTORY_DISPLAY'], holderCount: 1),
      ],
      orgUnits: {
        null: [orgUnitJson('10', 'Assembly')],
        '10': [orgUnitJson('11', 'Line 1', parentId: '10', unitType: 'line')],
      },
      assets: {
        '1': [assetJson('1', 'PRESS-1', 'Press 1')],
      },
      workOrders: {
        '1': [workOrderJson('101', 'WO-101', 'Belt is slipping')],
      },
      parts: [partJson('1', 'PART-1', 'Bearing')],
      stores: {
        '1': [storeJson('1', 'HCM-STORE', 'Main store')],
      },
      employees: [employeeJson('7', 'E-7', 'Alice Nguyen')],
      jobRoles: [jobRoleJson('20', 'WELD', 'Welder')],
      // The two cost catalogues (issue #252), so each page renders its card
      // rather than an empty state and the row assertion actually runs.
      costRates: [costRateJson('900')],
      productCosts: [productCostJson('950')],
      skills: [skillJson('30', 'WELD', 'Welding')],
      jobPlans: [jobPlanJson('1', 'JP-1', 'Monthly check')],
      meters: {
        '1': [meterJson('1', 'M-1', 'Hours')],
      },
      accounts: [accountJson('1', 'admin@b.c', role: Roles.admin)],
      queue: [pendingJson('7', 'new@b.c', DateTime.now())],
      triageRequests: {
        '1': [requestJson('1', 'REQ-1', 'Motor running hot')],
      },
      actions: {
        '1': [actionJson('501', 'AC-HCM-2026-00001', 'Guard keeps working loose')],
      },
      // The two Actions detail pages (issue #396), so each renders its summary
      // card rather than a failed read and the card assertion actually runs. The
      // CAPA both detail pages read is the one the report's own fixture below
      // already provides.
      actionDetails: {
        '501': actionJson('501', 'AC-HCM-2026-00001', 'Guard keeps working loose'),
      },
      // One KPI (ADR-0055), so the KPI catalogue, Review and Targets pages render
      // their rows rather than an empty state and the row assertions actually run.
      kpi: KpiWire(
        kpis: [_kpi],
        kpiTargets: {
          1: kpiTargetsJson(
            _kpi,
            current: [kpiCurrentTargetJson('Daily', 85)],
            history: [kpiHistoryEntryJson(1, 'Daily', '2026-01-01', 85)],
          ),
        },
        kpiReviewRows: [kpiReviewRowJson(1, 'Overall equipment effectiveness', unit: '%', target: 85)],
      ),
      // The Quality Module's two catalogues (issue #203), so both pages render
      // their card rather than an empty state and the row assertion actually
      // runs.
      products: [productJson('40', 'PRD-1', 'Gearbox')],
      defectCodes: [defectCodeJson('41', 'DIM-OOT', 'Out of tolerance')],
      // The Customer list and one Site's complaints (issue #214), so both
      // pages render their rows rather than an empty state and the row
      // assertions actually run.
      customers: [customerJson('60', 'CUST-1', 'Acme Bearings')],
      // The Supplier list and one Site's supplier NCRs (issue #215), for the
      // same reason: both pages render their rows rather than an empty state.
      suppliers: [supplierJson('50', 'SUP-1', 'Northwind Fasteners')],
      supplierNcrs: {
        '1': [supplierNcrJson('80', 'SN-2026-00001', responseDueDate: '2099-01-01')],
      },
      // The Non-conformance detail page (issue #391's design law 3, followed up
      // after S4), so it renders its summary card rather than a failed read and
      // the card assertion actually runs.
      nonconformances: {
        '1': [nonconformanceJson('701', 'NC-HCM-2026-00001')],
      },
      // The Safety incident register (issue #226), so the page renders its
      // card rather than an empty state and the row assertion actually runs.
      safetyIncidents: {
        '1': [safetyIncidentJson('901', 'SI-HCM-2026-00001')],
      },
      // The Safety observation register (issue #230), for the same reason.
      safetyObservations: {
        '1': [safetyObservationJson('701')],
      },
      // The Safety Module's two catalogues (issue #224), for the same reason:
      // each page renders its card rather than an empty state.
      injuryTypes: [injuryTypeJson('61', 'FRA', 'Fracture')],
      bodyParts: [bodyPartJson('71', 'HAND', 'Hand')],
      complaints: {
        '1': [
          customerComplaintJson('70', 'CC-2026-00001', responseDueDate: '2099-01-01'),
        ],
      },
      // The investigation the CAPA report reads (issue #212). Its own read is a
      // CAPA rather than a collection, so this table's one report page finds it
      // by id and renders its sections rather than a loading placeholder.
      capas: {
        '801': capaJson('801', 'CA-HCM-2026-00001', 'The guard keeps working loose',
            orgUnitId: '10', orgUnitName: 'Assembly'),
      },
      // The attendance-to-confirm worklist (issue #250), so the page renders
      // an entry rather than the empty state.
      attendanceToConfirm: [attendanceToConfirmEntryJson('501')],
      // Leave requests (issue #265), so the page renders a row rather than
      // the empty state.
      leaveRequestsMine: [leaveRequestJson('1')],
      // The Training record register (issue #287), so the page renders a row
      // rather than the empty state.
      trainingRecords: [trainingRecordJson('1')],
      // The per-Employee worked-hours summary (issue #263), so the page
      // renders its day rows rather than the empty state and the row
      // assertion actually runs. Employee '7' is the fixture Employee above.
      employeeWorkedHours: workedHoursSummaryJson(
        days: [workedHoursDayJson('2026-05-04')],
        scheduledMinutes: 450,
        workedMinutes: 450,
      ),
      // The Production Module (issue #389): one Section, one shift with no
      // handover (the handover page opens its draft) and one submitted handover
      // with a machine line, so the board renders its counts, a shift header and
      // a machine tile rather than the empty state.
      production: ProductionWire(
        sectionAssets: {
          '30': [sectionAssetJson('a1', 'PRESS-1', 'Press 1')],
        },
        sectionDays: {
          '30': sectionDayJson(
            '30',
            shifts: [
              sectionShiftJson('500', exceptions: const ['no_handover']),
              sectionShiftJson('501', handover: _submittedHandover),
            ],
          ),
        },
        handovers: {_submittedHandover['id'] as String: _submittedHandover},
        cartonQcMatrix: cartonQcMatrixJson(shifts: [
          cartonQcShiftGroupJson([cartonQcTileJson('1')]),
        ]),
        outputsMine: outputsMineJson(
          shift: outputShiftJson('500'),
          cartons: [
            outputCartonJson(
              'c1',
              scannedBags: 2,
              bags: [outputBagJson('b1', cartonId: 'c1'), outputBagJson('b2', cartonId: 'c1')],
            ),
          ],
          totals: {'cartons': 1, 'bags': 2, 'pcs': 200},
        ),
        outputDeclarations: {
          '500': outputDeclarationJson(
            orgUnitId: '30',
            shiftInstanceId: '500',
            cartons: [
              outputCartonJson(
                'c1',
                scannedBags: 2,
                bags: [outputBagJson('b1', cartonId: 'c1'), outputBagJson('b2', cartonId: 'c1')],
              ),
            ],
          ),
        },
      ),
      // The output declaration (issue #637): one carton two bags into its
      // eighteen, so the page draws a progress bar and bag rows rather than the
      // empty state.
      // Output (issue #644) reads the signed-in person's own day, so the Account
      // is linked to an Employee and the page is the populated one, not the picker.
      selfEmployeeId: '7',
    );

/// The one submitted handover the board's second shift carries (issue #389).
final Map<String, dynamic> _submittedHandover = shiftHandoverJson(
  'h501',
  orgUnitId: '30',
  shiftInstanceId: '501',
  status: 'submitted',
  authorDisplayName: 'B Team Leader',
  snapshot: const {'oee': 0.82},
  machineLines: [
    {
      'id': 'ml-a1',
      'assetId': 'a1',
      'assetCode': 'PRESS-1',
      'assetName': 'Press 1',
      'state': 'running',
      'walked': false,
    },
  ],
);

/// The one KPI behind the three KPI pages' rows.
final Map<String, dynamic> _kpi = kpiCatalogueRowJson(1, 'OEE', 'Overall equipment effectiveness', unit: '%');

void main() {
  for (final page in _pages) {
    testWidgets('${page.route} starts its title, description and rows at one left edge',
        (tester) async {
      tester.view.devicePixelRatio = 1.0;
      tester.view.physicalSize = const Size(1440, 900);
      addTearDown(tester.view.reset);

      final wire = _wire();
      // One Assessment's detail (issue #588, slice 6) reads this one.
      wire.assessmentRegister = [assessmentJson(5, number: 'AS-HCM-2026-00005')];
      await pumpApp(
        tester,
        gateway: FakeAuthGateway(accessToken: 'a-token'),
        client: wire.client,
        initialLocation: page.route,
      );

      // The page's own frame — the box the Screen laid its content out in.
      final frame = find.byType(AppPageFrame);
      expect(frame, findsWidgets, reason: '${page.route} renders no page frame');
      final box = tester.getRect(frame.first);
      final expected = box.left + page.inset;

      // The Screen's own title, not the sidebar's label of the same word: a
      // title is `headlineSmall` (18px), the rail's label is `bodyMedium`.
      final title = find.byWidgetPredicate(
        (w) => w is Text && w.data == page.title && w.style?.fontSize == 18,
      );
      expect(title, findsOneWidget, reason: '${page.route} shows no title');
      expect(
        tester.getTopLeft(title.first).dx,
        closeTo(expected, 1.5),
        reason: '${page.route}: the title does not start at the page frame\'s own inset',
      );

      if (page.descriptionPrefix.isNotEmpty) {
        final desc = find.textContaining(page.descriptionPrefix);
        expect(desc, findsWidgets, reason: '${page.route} shows no description');
        expect(
          tester.getTopLeft(desc.first).dx,
          closeTo(expected, 1.5),
          reason: '${page.route}: the description is not flush with the title',
        );
      }

      // The first card and the left-most text inside it, where the page has one
      // (a page that lays out a table has no card, and is covered by the two
      // assertions above).
      final cards = find.byType(Card);
      if (cards.evaluate().isEmpty) return;
      var minCardX = double.infinity;
      Widget? firstCard;
      for (final element in cards.evaluate()) {
        final x = tester.getTopLeft(find.byWidget(element.widget)).dx;
        if (x < minCardX) {
          minCardX = x;
          firstCard = element.widget;
        }
      }
      expect(
        minCardX,
        closeTo(expected, 1.5),
        reason: '${page.route}: the first card does not start at the title\'s left edge',
      );

      final texts = find.descendant(of: find.byWidget(firstCard!), matching: find.byType(Text));
      var minTextX = double.infinity;
      for (final element in texts.evaluate()) {
        final x = tester.getTopLeft(find.byWidget(element.widget)).dx;
        if (x < minTextX) minTextX = x;
      }
      if (minTextX == double.infinity) return;
      expect(
        minTextX - minCardX,
        lessThanOrEqualTo(page.maxRowInset),
        reason: '${page.route}: the first row\'s own text is inset ${(minTextX - minCardX).round()}px '
            'inside its card — a row that shrink-wraps inside a centre-aligned column',
      );
    });
  }

  // Coverage, so that adding a Screen is a decision rather than an omission
  // (issue #195). Every Screen in the client is either audited above or named in
  // `_excluded` with a reason; a new file fails here until its author chooses.
  test('every Screen is either audited or excluded by name', () {
    final screens = Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .map((file) => file.path)
        .where((path) => path.endsWith('_screen.dart'))
        .toList()
      ..sort();

    final audited = {for (final page in _pages) page.screenFile};
    final uncovered = [
      for (final path in screens)
        if (!audited.contains(path) && !_excluded.containsKey(path))
          '$path: neither audited in page_alignment_test.dart\'s table nor excluded '
              'with a reason. Add it to one of them — an audit means asserting where '
              'its title, description and first row start; an exclusion means saying why '
              'the rule does not apply to it.',
    ];
    expect(uncovered, isEmpty, reason: uncovered.join('\n'));

    // And the other direction: an exclusion for a file that no longer exists hides a
    // Screen from this test rather than describing it.
    final stale = [
      for (final path in _excluded.keys)
        if (!screens.contains(path)) '$path is excluded here but is not a Screen in lib/',
    ];
    expect(stale, isEmpty, reason: stale.join('\n'));
  });
}
