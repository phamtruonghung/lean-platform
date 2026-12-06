/// Output (issue #644, on top of #638's declaration), driven through the router
/// against a faked wire — the same seam `shift_handover_test.dart` uses:
/// `pumpApp` with a `FakeWire`, act through `WidgetTester`, and assert on what
/// renders and on what the Screen sent. No Bloc's state is read.
///
/// Covers the person's own screen (opens on today with nothing pinned, a scan
/// session whose first tem goes to one route and the rest to another, their
/// cartons with bag progress, their totals), the Account with no Employee link
/// picking itself, the supervisor's By person tab with its CSV, the menu entry,
/// and the old shift address redirecting. The camera is faked as the session's
/// `frames` stream (`AppCameraScan.sessionFrames`), so a "scan" is the two
/// payloads the owner's own tem photographs decoded to. The session itself —
/// many tems, one surface — is `output_scan_session_test.dart`'s.
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:lean_platform/platform/file_download.dart';
import 'package:lean_platform/platform/locale_cubit.dart';
import 'package:lean_platform/production/output_declaration_screen.dart';
import 'package:lean_platform/production/section_board_screen.dart';
import 'package:lean_platform/theme.dart';
import 'package:lean_platform/widgets/app_camera_scan.dart';
import 'package:lean_platform/widgets/app_search_field.dart';

import 'harness.dart';

const _section = '30';
const _shift = '500';
const _outputsAddress = '/production/outputs';
const _boardAddress = '/production/sections/$_section/board?date=2026-05-05';

/// The two symbols one scan of the carton tem the owner photographed decodes
/// to: the fields payload, then the identity payload.
const _cartonTem = '*PLAS8NN005TU120*095L-32824*1800*PC*09*';
const _cartonId = '*CX-40 X 30 X26*15987259*';

/// One bag's tem: the same fields at a bag's quantity, and its own serial.
const _bagTem = '*PLAS8NN005TU120*095L-32824*100*PC*09*';
const _bagId = '*CX-40 X 30 X26*15987101*';

/// The person's day: one carton twelve bags into its eighteen, with the
/// shift running now.
Map<String, dynamic> _mine({Map<String, dynamic>? shift, List<Map<String, dynamic>>? shifts}) =>
    outputsMineJson(
      shift: shift ?? outputShiftJson(_shift),
      shifts: shifts,
      cartons: [outputCartonJson('c1', scannedBags: 12)],
      totals: {'cartons': 3, 'bags': 41, 'pcs': 4100},
    );

/// [linked] is whether the signed-in Account carries an Employee link.
FakeWire _wire({
  bool linked = true,
  Map<String, dynamic>? mine,
  Map<String, dynamic>? summary,
  int scanStatus = 201,
  String scanCode = 'LABEL_ALREADY_SCANNED',
  String? refusal,
}) {
  return FakeWire(
    sites: [siteJson('1', 'HCM', 'Ho Chi Minh')],
    selfEmployeeId: linked ? '7' : null,
    people: PeopleWire(
      employees: [
        employeeJson('7', 'E007', 'Nguyễn Văn An'),
        employeeJson('8', 'E008', 'Tran Thi Binh'),
      ],
    ),
    production: ProductionWire(
      sectionDays: {
        _section: sectionDayJson(_section, shifts: [sectionShiftJson(_shift)]),
      },
      outputsMine: mine ?? _mine(),
      outputsSummary: summary ??
          outputsSummaryJson(
            rows: [
              outputsSummaryRowJson('7', 'Nguyễn Văn An', cartons: 3, bags: 41, pcs: 4100),
              outputsSummaryRowJson('8', 'Trần Thị Bình', cartons: 1, bags: 6, pcs: 600),
            ],
            unattributed: {'cartons': 2, 'bags': 9, 'pcs': 900},
          ),
      outputsCsv: 'employeeId,employeeName,cartons,bags,pcs\r\n7,Nguyễn Văn An,3,41,4100\r\n',
      outputDeclarations: {
        _shift: outputDeclarationJson(
          orgUnitId: _section,
          shiftInstanceId: _shift,
          cartons: [outputCartonJson('c1', scannedBags: 12)],
        ),
      },
      outputScanStatus: scanStatus,
      outputScanCode: scanCode,
      outputScanMessage: refusal ?? 'This carton tem was already scanned on 2026-05-05',
    ),
  );
}

Future<void> _pump(WidgetTester tester, FakeWire wire, String location, {String? language}) async {
  // Always seeded, so one test's language never leaks into the next.
  SharedPreferences.setMockInitialValues(language == null ? <String, Object>{} : {LocaleCubit.storageKey: language});
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1200, 2400);
  addTearDown(tester.view.reset);

  await pumpApp(
    tester,
    gateway: FakeAuthGateway(accessToken: 'a-token'),
    client: wire.client,
    initialLocation: location,
  );
}

/// Replaces the camera for one test with a stream the test feeds: each `add` is
/// one frame, the payloads a camera read at once.
StreamController<List<String>> _camera() {
  final frames = StreamController<List<String>>.broadcast();
  AppCameraScan.sessionFrames = frames.stream;
  addTearDown(() {
    AppCameraScan.sessionFrames = null;
    frames.close();
  });
  return frames;
}

/// One tem read inside a session: the frame, the request it causes, and the
/// pause after the answer.
Future<void> _read(WidgetTester tester, StreamController<List<String>> frames, List<String> codes) async {
  frames.add(codes);
  await tester.pumpAndSettle();
  await tester.pump(CameraTemSessionDialog.pause);
}

/// `Hủy quét`: the one way out that changes nothing.
Future<void> _cancelSession(WidgetTester tester) async {
  await tester.tap(find.byKey(CameraTemSessionDialog.cancelKey));
  await tester.pumpAndSettle();
}

/// Records what the Screen hands the browser to download.
List<(String, Uint8List, String)> _recordDownloads() {
  final saved = <(String, Uint8List, String)>[];
  final original = fileDownloader;
  fileDownloader = (filename, bytes, mimeType) async => saved.add((filename, bytes, mimeType));
  addTearDown(() => fileDownloader = original);
  return saved;
}

Uri _lastMineRead(FakeWire wire) =>
    wire.productionReads.lastWhere((uri) => uri.path == '/api/production/outputs/mine');

void main() {
  testWidgets('the menu opens the output screen on today, with nothing to choose first', (tester) async {
    final wire = _wire();
    await _pump(tester, wire, '/');

    await tapIn(tester, find.byKey(const ValueKey('nav-item-Output')));

    expect(find.byKey(OutputDeclarationScreen.loadedKey), findsOneWidget);
    expect(locationOf(tester, find.byKey(OutputDeclarationScreen.loadedKey)), '/production/outputs');
    // The read named nothing: the server works the day, the Section and the shift
    // out, and a linked Account names no Employee either.
    final read = _lastMineRead(wire);
    expect(read.queryParameters, isEmpty);
    expect(find.textContaining('Self-Closing'), findsWidgets);
  });

  testWidgets('the Output entry is the lit one, and Shift handovers is not', (tester) async {
    final wire = _wire();
    await _pump(tester, wire, _outputsAddress);

    Finder mark() => find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).color == AppPalette.light.navSelectedAccent,
        );
    expect(
      find.descendant(of: find.byKey(const ValueKey('nav-item-Output')), matching: mark()),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byKey(const ValueKey('nav-item-Shift handovers')), matching: mark()),
      findsNothing,
    );
  });

  testWidgets('a carton card shows its bag progress, twelve of eighteen', (tester) async {
    await _pump(tester, _wire(), _outputsAddress);

    expect(find.byKey(OutputDeclarationScreen.cartonProgressKey('c1')), findsOneWidget);
    expect(find.text('12 / 18 bags'), findsOneWidget);
    expect(find.textContaining('PLAS8NN005TU120'), findsWidgets);
  });

  testWidgets('the day\'s totals are the server\'s figures: pieces, bags, cartons', (tester) async {
    await _pump(tester, _wire(), _outputsAddress);

    expect(
      find.descendant(of: find.byKey(OutputDeclarationScreen.totalPiecesKey), matching: find.text('4100')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byKey(OutputDeclarationScreen.totalBagsKey), matching: find.text('41')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: find.byKey(OutputDeclarationScreen.totalCartonsKey), matching: find.text('3')),
      findsOneWidget,
    );
  });

  testWidgets('a carton scan goes to the carton route, and a linked Account names no Employee',
      (tester) async {
    final wire = _wire();
    final camera = _camera();
    await _pump(tester, wire, _outputsAddress);

    await tester.tap(find.byKey(OutputDeclarationScreen.scanCartonKey));
    await tester.pumpAndSettle();
    await _read(tester, camera, [_cartonTem, _cartonId]);

    final write = wire.productionWrites.last;
    expect(write.$1, 'POST');
    expect(write.$2, '/api/production/sections/$_section/shift-instances/$_shift/outputs');
    expect(write.$3?['codes'], [_cartonTem, _cartonId]);
    expect(write.$3?.containsKey('employeeId'), isFalse);
  });

  testWidgets('the bag type selector defaults to the standard bag, and a carton opened without touching it '
      'says standard', (tester) async {
    final wire = _wire();
    final camera = _camera();
    await _pump(tester, wire, _outputsAddress);

    expect(find.byKey(OutputDeclarationScreen.bagTypeKey), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(OutputDeclarationScreen.bagTypeKey),
        matching: find.text('Standard bag (100 pcs)'),
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(OutputDeclarationScreen.scanCartonKey));
    await tester.pumpAndSettle();
    await _read(tester, camera, [_cartonTem, _cartonId]);

    expect(wire.productionWrites.last.$3?['bagType'], 'standard');
  });

  testWidgets('choosing Big box / Full box rides on the carton request, and not on a bag request',
      (tester) async {
    final wire = _wire();
    final camera = _camera();
    await _pump(tester, wire, _outputsAddress);

    await tester.tap(find.byKey(OutputDeclarationScreen.bagTypeKey));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Big box / Full box').last);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(OutputDeclarationScreen.scanCartonKey));
    await tester.pumpAndSettle();
    await _read(tester, camera, [_cartonTem, _cartonId]);
    expect(wire.productionWrites.last.$3?['bagType'], 'big_box');
    await _cancelSession(tester);

    await tester.tap(find.byKey(OutputDeclarationScreen.scanBagKey));
    await tester.pumpAndSettle();
    await _read(tester, camera, [_bagTem, _bagId]);
    expect(wire.productionWrites.last.$2, endsWith('/outputs/bags'));
    expect(wire.productionWrites.last.$3?.containsKey('bagType'), isFalse);
  });

  testWidgets('the server\'s NOT_A_CARTON is shown as the bag-tem sentence in the session', (tester) async {
    final wire = _wire(
      scanStatus: 400,
      scanCode: 'NOT_A_CARTON',
      refusal: 'A carton tem holds more than a bag: this tem holds 1800 PC, so it is a bag tem.',
    );
    final camera = _camera();
    await _pump(tester, wire, _outputsAddress);

    await tester.tap(find.byKey(OutputDeclarationScreen.scanCartonKey));
    await tester.pumpAndSettle();
    await _read(tester, camera, [_cartonTem, _cartonId]);

    expect(
      find.descendant(
        of: find.byKey(CameraTemSessionDialog.messageKey),
        matching: find.text('This is a bag tem (1800 pcs). A carton must hold more than 100 pcs — scan the carton tem.'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(CameraTemSessionDialog.cancelKey), findsOneWidget);
  });

  testWidgets('a big box carton in the list carries a Big box chip, a standard one does not', (tester) async {
    final wire = _wire(
      mine: outputsMineJson(
        shift: outputShiftJson(_shift),
        cartons: [
          outputCartonJson('c1', scannedBags: 12),
          outputCartonJson('c2', bagType: 'big_box', bagSize: 1800, expectedBags: 1),
        ],
        totals: {'cartons': 2, 'bags': 13, 'pcs': 3000},
      ),
    );
    await _pump(tester, wire, _outputsAddress);

    expect(find.byKey(OutputDeclarationScreen.cartonBigBoxKey('c2')), findsOneWidget);
    expect(find.byKey(OutputDeclarationScreen.cartonBigBoxKey('c1')), findsNothing);
  });

  testWidgets('a bag scan goes to the bag route, and names no carton', (tester) async {
    final wire = _wire();
    final camera = _camera();
    await _pump(tester, wire, _outputsAddress);

    await tester.tap(find.byKey(OutputDeclarationScreen.scanBagKey));
    await tester.pumpAndSettle();
    await _read(tester, camera, [_bagTem, _bagId]);

    final write = wire.productionWrites.last;
    expect(write.$2, '/api/production/sections/$_section/shift-instances/$_shift/outputs/bags');
    expect(write.$3?['codes'], [_bagTem, _bagId]);
    // The Screen does not name a carton: the server matches the bag's mã and lô
    // to the oldest open carton of this person's, which is the floor's own rule.
    expect(write.$3?.containsKey('cartonId'), isFalse);
    expect(write.$3?.containsKey('employeeId'), isFalse);
  });

  testWidgets('after a scan the day is read again, and the new figures show', (tester) async {
    final wire = _wire();
    final camera = _camera();
    await _pump(tester, wire, _outputsAddress);
    expect(find.text('12 / 18 bags'), findsOneWidget);

    wire.outputsMine = outputsMineJson(
      shift: outputShiftJson(_shift),
      cartons: [outputCartonJson('c1', scannedBags: 13)],
      totals: {'cartons': 3, 'bags': 42, 'pcs': 4200},
    );
    await tester.tap(find.byKey(OutputDeclarationScreen.scanBagKey));
    await tester.pumpAndSettle();
    await _read(tester, camera, [_bagTem, _bagId]);
    await _cancelSession(tester);

    expect(find.text('13 / 18 bags'), findsOneWidget);
    expect(
      find.descendant(of: find.byKey(OutputDeclarationScreen.totalPiecesKey), matching: find.text('4200')),
      findsOneWidget,
    );
  });

  testWidgets('an Account with no Employee link picks itself, and the Employee rides on the read and '
      'every write', (tester) async {
    final wire = _wire(linked: false);
    final camera = _camera();
    await _pump(tester, wire, _outputsAddress);

    // Nobody to read yet: the picker is on screen and the scan buttons are not
    // offered a day to write to.
    expect(find.byKey(AppSearchField.fieldKey('output-employee')), findsOneWidget);
    expect(find.byKey(OutputDeclarationScreen.scanCartonKey), findsNothing);

    await pickSuggestion(
      tester,
      fieldKey: AppSearchField.fieldKey('output-employee'),
      term: 'Tran',
      suggestionKey: AppSearchField.suggestionKey('output-employee', '8'),
    );
    // Every read from here on names the person.
    expect(_lastMineRead(wire).queryParameters['employeeId'], '8');
    expect(find.byKey(OutputDeclarationScreen.creditedToKey), findsOneWidget);
    expect(find.textContaining('Tran Thi Binh'), findsWidgets);

    await tester.tap(find.byKey(OutputDeclarationScreen.scanCartonKey));
    await tester.pumpAndSettle();
    await _read(tester, camera, [_cartonTem, _cartonId]);

    final write = wire.productionWrites.last;
    expect(write.$2, '/api/production/sections/$_section/shift-instances/$_shift/outputs');
    expect(write.$3?['employeeId'], '8');
  });

  testWidgets('a refused scan shows the record\'s own sentence in the session and keeps the day',
      (tester) async {
    final wire = _wire(
      scanStatus: 409,
      refusal: 'This bag tem was already scanned on 2026-05-05: PLAS8NN005TU120, batch 095L-32824',
    );
    final camera = _camera();
    await _pump(tester, wire, _outputsAddress);

    await tester.tap(find.byKey(OutputDeclarationScreen.scanBagKey));
    await tester.pumpAndSettle();
    await _read(tester, camera, [_bagTem, _bagId]);

    // The sentence is the session's, and the session stays open.
    expect(
      find.descendant(
        of: find.byKey(CameraTemSessionDialog.messageKey),
        matching: find.textContaining('already scanned on 2026-05-05'),
      ),
      findsOneWidget,
    );
    expect(find.byKey(CameraTemSessionDialog.cancelKey), findsOneWidget);
    await _cancelSession(tester);
    // The box the person is holding is still the one on screen, and the page
    // behind carries no refusal of its own.
    expect(find.byKey(OutputDeclarationScreen.refusalKey), findsNothing);
    expect(find.byKey(OutputDeclarationScreen.cartonKey('c1')), findsOneWidget);
  });

  testWidgets('a bag with no open carton of this person\'s says so in the reader\'s words', (tester) async {
    final wire = _wire(
      scanStatus: 409,
      scanCode: 'NO_OPEN_CARTON_FOR_EMPLOYEE',
      refusal: 'No open carton of this mã and lô is credited to this Employee',
    );
    final camera = _camera();
    await _pump(tester, wire, _outputsAddress);

    await tester.tap(find.byKey(OutputDeclarationScreen.scanBagKey));
    await tester.pumpAndSettle();
    await _read(tester, camera, [_bagTem, _bagId]);

    expect(
      find.descendant(
        of: find.byKey(CameraTemSessionDialog.messageKey),
        matching: find.textContaining('no open carton of this product and batch'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('with no shift running, the day\'s shifts are offered and the scan buttons wait for one',
      (tester) async {
    final wire = _wire(
      mine: outputsMineJson(
        shifts: [outputShiftJson('500', shiftName: 'Ca 1'), outputShiftJson('501', shiftName: 'Ca 2')],
        cartons: [outputCartonJson('c1', scannedBags: 12)],
      ),
    );
    wire.outputDeclarations['501'] = outputDeclarationJson(orgUnitId: _section, shiftInstanceId: '501');
    final camera = _camera();
    await _pump(tester, wire, _outputsAddress);

    expect(find.byKey(OutputDeclarationScreen.shiftPickerKey), findsOneWidget);
    expect(tester.widget<FilledButton>(find.byKey(OutputDeclarationScreen.scanCartonKey)).onPressed, isNull);

    await tester.tap(find.byKey(OutputDeclarationScreen.shiftPickerKey));
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('Ca 2').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(OutputDeclarationScreen.scanCartonKey));
    await tester.pumpAndSettle();
    await _read(tester, camera, [_cartonTem, _cartonId]);

    expect(wire.productionWrites.last.$2, '/api/production/sections/$_section/shift-instances/501/outputs');
  });

  testWidgets('a day with no shift at all leaves both scan buttons disabled and writes nothing',
      (tester) async {
    final wire = _wire(mine: outputsMineJson(date: '2000-01-01'));
    await _pump(tester, wire, _outputsAddress);

    expect(find.byKey(OutputDeclarationScreen.shiftPickerKey), findsNothing);
    expect(tester.widget<FilledButton>(find.byKey(OutputDeclarationScreen.scanCartonKey)).onPressed, isNull);
    expect(tester.widget<TextButton>(find.byKey(OutputDeclarationScreen.scanBagKey)).onPressed, isNull);
    expect(wire.productionWrites, isEmpty);
  });

  testWidgets('nothing scanned yet says so, instead of drawing an empty list', (tester) async {
    final wire = _wire(mine: outputsMineJson(shift: outputShiftJson(_shift)));
    await _pump(tester, wire, _outputsAddress);

    expect(find.byKey(OutputDeclarationScreen.emptyKey), findsOneWidget);
    expect(find.text('Nothing scanned yet'), findsOneWidget);
  });

  testWidgets('the old shift address redirects to the output screen with the Section and the shift pinned',
      (tester) async {
    final wire = _wire();
    final camera = _camera();
    await _pump(tester, wire, '/production/sections/$_section/outputs/$_shift?date=2026-05-05');

    expect(find.byKey(OutputDeclarationScreen.loadedKey), findsOneWidget);
    expect(
      locationOf(tester, find.byKey(OutputDeclarationScreen.loadedKey)),
      '/production/outputs?orgUnitId=$_section&shiftInstanceId=$_shift&date=2026-05-05',
    );
    final read = _lastMineRead(wire);
    expect(read.queryParameters['orgUnitId'], _section);
    expect(read.queryParameters['date'], '2026-05-05');

    // The pinned shift is the one written to, whatever is running.
    await tester.tap(find.byKey(OutputDeclarationScreen.scanCartonKey));
    await tester.pumpAndSettle();
    await _read(tester, camera, [_cartonTem, _cartonId]);
    expect(wire.productionWrites.last.$2, '/api/production/sections/$_section/shift-instances/$_shift/outputs');
  });

  testWidgets('the Section board offers output for each shift, and it opens pinned', (tester) async {
    final wire = _wire();
    await _pump(tester, wire, _boardAddress);

    final entry = find.byKey(SectionBoardScreen.outputDeclarationKey(_shift));
    expect(entry, findsOneWidget);

    await tester.tap(entry);
    await tester.pumpAndSettle();

    expect(find.byKey(OutputDeclarationScreen.loadedKey), findsOneWidget);
    expect(
      locationOf(tester, find.byKey(OutputDeclarationScreen.loadedKey)),
      '/production/outputs?orgUnitId=$_section&shiftInstanceId=$_shift&date=2026-05-05',
    );
  });

  testWidgets('the By person tab shows a row per Employee and the unattributed counts apart',
      (tester) async {
    final wire = _wire();
    await _pump(tester, wire, _outputsAddress);

    await tapIn(tester, find.byKey(OutputDeclarationScreen.tabByPersonKey));

    final summaryRead = wire.productionReads.lastWhere((uri) => uri.path.endsWith('/outputs/summary'));
    expect(summaryRead.queryParameters['orgUnitId'], _section);
    expect(summaryRead.queryParameters['date'], '2026-05-05');

    expect(find.byKey(OutputDeclarationScreen.personRowKey('7')), findsOneWidget);
    expect(find.byKey(OutputDeclarationScreen.personRowKey('8')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(OutputDeclarationScreen.personRowKey('7')),
        matching: find.text('4100'),
      ),
      findsOneWidget,
    );
    expect(find.text('Trần Thị Bình'), findsOneWidget);
    // Not folded into anybody's row.
    expect(find.byKey(OutputDeclarationScreen.unattributedKey), findsOneWidget);
    expect(find.textContaining('2 cartons, 9 bags, 900 pieces'), findsOneWidget);
  });

  testWidgets('Export CSV downloads the server\'s file, byte-order mark and all', (tester) async {
    final wire = _wire();
    final saved = _recordDownloads();
    await _pump(tester, wire, _outputsAddress);
    await tapIn(tester, find.byKey(OutputDeclarationScreen.tabByPersonKey));

    await tapIn(tester, find.byKey(OutputDeclarationScreen.exportCsvKey));

    final csvRead = wire.productionReads.lastWhere((uri) => uri.queryParameters['format'] == 'csv');
    expect(csvRead.queryParameters['orgUnitId'], _section);
    expect(saved, hasLength(1));
    expect(saved.single.$1, 'output-by-person-2026-05-05.csv');
    expect(saved.single.$3, startsWith('text/csv'));
    expect(saved.single.$2.take(3), [0xEF, 0xBB, 0xBF]);
    expect(find.byKey(OutputDeclarationScreen.exportedKey), findsOneWidget);
  });

  testWidgets('a Section with nobody credited says so on the By person tab', (tester) async {
    final wire = _wire(summary: outputsSummaryJson());
    await _pump(tester, wire, _outputsAddress);

    await tapIn(tester, find.byKey(OutputDeclarationScreen.tabByPersonKey));

    expect(find.text('No output was declared on this day.'), findsOneWidget);
    expect(find.byKey(OutputDeclarationScreen.unattributedKey), findsNothing);
  });

  Future<void> openPickerAndPick(WidgetTester tester) async {
    await tapIn(tester, find.byKey(OutputDeclarationScreen.viewSomeoneElseKey));
    await pickSuggestion(
      tester,
      fieldKey: AppSearchField.fieldKey('output-employee'),
      term: 'Tran',
      suggestionKey: AppSearchField.suggestionKey('output-employee', '8'),
    );
  }

  List<Uri> mineReads(FakeWire wire) =>
      wire.productionReads.where((uri) => uri.path == '/api/production/outputs/mine').toList();

  testWidgets('a linked supervisor opens the picker, picks a colleague, and the read names that '
      'Employee', (tester) async {
    final wire = _wire();
    await _pump(tester, wire, _outputsAddress);
    // Nothing to choose by default: the picker waits behind one button.
    expect(find.byKey(AppSearchField.fieldKey('output-employee')), findsNothing);
    expect(find.byKey(OutputDeclarationScreen.viewSomeoneElseKey), findsOneWidget);

    await openPickerAndPick(tester);

    expect(_lastMineRead(wire).queryParameters['employeeId'], '8');
    expect(find.byKey(OutputDeclarationScreen.showingDayOfKey), findsOneWidget);
    expect(find.text("Showing Tran Thi Binh's day"), findsOneWidget);
  });

  testWidgets('a linked Account that names nobody reads its own day with no employeeId', (tester) async {
    final wire = _wire();
    await _pump(tester, wire, _outputsAddress);
    expect(mineReads(wire), isNotEmpty);
    expect(mineReads(wire).every((uri) => !uri.queryParameters.containsKey('employeeId')), isTrue);

    await openPickerAndPick(tester);
    final before = mineReads(wire).length;
    expect(_lastMineRead(wire).queryParameters['employeeId'], '8');

    await tapIn(tester, find.byKey(OutputDeclarationScreen.backToMyDayKey));

    // The picker is closed again, not re-opened unasked.
    expect(find.byKey(OutputDeclarationScreen.viewSomeoneElseKey), findsOneWidget);
    expect(find.byKey(AppSearchField.fieldKey('output-employee')), findsNothing);
    expect(mineReads(wire).length, before + 1);
    expect(_lastMineRead(wire).queryParameters.containsKey('employeeId'), isFalse);
    expect(find.byKey(OutputDeclarationScreen.showingDayOfKey), findsNothing);
    expect(find.byKey(OutputDeclarationScreen.scanCartonKey), findsOneWidget);
  });

  testWidgets('a linked Account looking at a colleague is not offered the scan doors', (tester) async {
    final wire = _wire();
    await _pump(tester, wire, _outputsAddress);
    expect(find.byKey(OutputDeclarationScreen.scanCartonKey), findsOneWidget);
    expect(find.byKey(OutputDeclarationScreen.scanBagKey), findsOneWidget);

    await openPickerAndPick(tester);

    expect(find.byKey(OutputDeclarationScreen.scanCartonKey), findsNothing);
    expect(find.byKey(OutputDeclarationScreen.scanBagKey), findsNothing);
  });

  testWidgets('a pick outside the caller\'s reach shows the server\'s sentence and keeps the previous '
      'day on screen', (tester) async {
    final wire = FakeWire(
      sites: [siteJson('1', 'HCM', 'Ho Chi Minh')],
      selfEmployeeId: '7',
      people: PeopleWire(
        employees: [
          employeeJson('7', 'E007', 'Nguyễn Văn An'),
          employeeJson('8', 'E008', 'Tran Thi Binh'),
        ],
      ),
      production: ProductionWire(
        sectionDays: {
          _section: sectionDayJson(_section, shifts: [sectionShiftJson(_shift)]),
        },
        outputsMine: _mine(),
        outputsMineOutsideReach: {'8'},
      ),
    );
    await _pump(tester, wire, _outputsAddress);

    await openPickerAndPick(tester);

    expect(_lastMineRead(wire).queryParameters['employeeId'], '8');
    expect(find.byKey(OutputDeclarationScreen.failedKey), findsNothing);
    expect(find.byKey(OutputDeclarationScreen.refusalKey), findsOneWidget);
    // The Screen's own sentence, not the server's (which has no full stop).
    expect(find.text('That person works outside the Org Units you may act in.'), findsOneWidget);
    // Still the signed-in person's own day.
    expect(find.byKey(OutputDeclarationScreen.cartonKey('c1')), findsOneWidget);
    expect(find.byKey(OutputDeclarationScreen.showingDayOfKey), findsNothing);
  });

  FakeWire outsideReachWire() => FakeWire(
        sites: [siteJson('1', 'HCM', 'Ho Chi Minh')],
        selfEmployeeId: '7',
        people: PeopleWire(
          employees: [
            employeeJson('7', 'E007', 'Nguyễn Văn An'),
            employeeJson('8', 'E008', 'Tran Thi Binh'),
          ],
        ),
        production: ProductionWire(
          sectionDays: {
            _section: sectionDayJson(_section, shifts: [sectionShiftJson(_shift)]),
          },
          outputsMine: _mine(),
          outputsMineOutsideReach: {'8'},
        ),
      );

  testWidgets('the reach refusal shows on the By person tab too, once', (tester) async {
    final wire = outsideReachWire();
    await _pump(tester, wire, _outputsAddress);

    await tapIn(tester, find.byKey(OutputDeclarationScreen.tabByPersonKey));
    await openPickerAndPick(tester);

    expect(_lastMineRead(wire).queryParameters['employeeId'], '8');
    expect(find.byKey(OutputDeclarationScreen.refusalKey), findsOneWidget);
    expect(find.text('That person works outside the Org Units you may act in.'), findsOneWidget);
    // Still on the By person tab.
    expect(find.byKey(OutputDeclarationScreen.scanCartonKey), findsNothing);
    expect(find.byKey(OutputDeclarationScreen.exportCsvKey), findsOneWidget);
  });

  testWidgets('an unlinked Account refused a pick sees the refusal once', (tester) async {
    final wire = FakeWire(
      sites: [siteJson('1', 'HCM', 'Ho Chi Minh')],
      selfEmployeeId: null,
      people: PeopleWire(
        employees: [
          employeeJson('7', 'E007', 'Nguyễn Văn An'),
          employeeJson('8', 'E008', 'Tran Thi Binh'),
        ],
      ),
      production: ProductionWire(
        sectionDays: {
          _section: sectionDayJson(_section, shifts: [sectionShiftJson(_shift)]),
        },
        outputsMine: _mine(),
        outputsMineOutsideReach: {'8'},
      ),
    );
    await _pump(tester, wire, _outputsAddress);

    await pickSuggestion(
      tester,
      fieldKey: AppSearchField.fieldKey('output-employee'),
      term: 'Tran',
      suggestionKey: AppSearchField.suggestionKey('output-employee', '8'),
    );

    expect(_lastMineRead(wire).queryParameters['employeeId'], '8');
    expect(find.byKey(OutputDeclarationScreen.refusalKey), findsOneWidget);
    expect(find.text('That person works outside the Org Units you may act in.'), findsOneWidget);
  });

  testWidgets('the reach refusal is a Vietnamese sentence under the Vietnamese language', (tester) async {
    final wire = outsideReachWire();
    await _pump(tester, wire, _outputsAddress, language: 'vi');

    await openPickerAndPick(tester);

    expect(find.byKey(OutputDeclarationScreen.refusalKey), findsOneWidget);
    expect(find.text('Người này làm việc ngoài các Đơn vị tổ chức bạn được phép thao tác.'), findsOneWidget);
    expect(find.textContaining('That person works'), findsNothing);
  });

  testWidgets('a restricted summary names the Org Units it is limited to', (tester) async {
    final wire = _wire(
      summary: outputsSummaryJson(
        rows: [outputsSummaryRowJson('7', 'Nguyễn Văn An', cartons: 3, bags: 41, pcs: 4100)],
        unattributed: null,
        scope: {
          'restricted': true,
          'orgUnits': [
            {'id': '30', 'code': 'SC', 'name': 'Self-Closing'},
            {'id': '31', 'code': 'PK', 'name': 'Packing'},
          ],
        },
      ),
    );
    await _pump(tester, wire, _outputsAddress);

    await tapIn(tester, find.byKey(OutputDeclarationScreen.tabByPersonKey));

    expect(find.byKey(OutputDeclarationScreen.scopeKey), findsOneWidget);
    expect(find.text('Showing only the people in: Self-Closing, Packing'), findsOneWidget);
  });

  testWidgets('an unrestricted summary says nothing about scope', (tester) async {
    final wire = _wire();
    await _pump(tester, wire, _outputsAddress);

    await tapIn(tester, find.byKey(OutputDeclarationScreen.tabByPersonKey));

    expect(find.byKey(OutputDeclarationScreen.scopeKey), findsNothing);
    expect(find.byKey(OutputDeclarationScreen.unattributedKey), findsOneWidget);
  });

  testWidgets('a summary with no unattributed counts renders no unattributed row', (tester) async {
    final wire = _wire(
      summary: outputsSummaryJson(
        rows: [outputsSummaryRowJson('7', 'Nguyễn Văn An', cartons: 3, bags: 41, pcs: 4100)],
        unattributed: null,
        scope: {'restricted': true, 'orgUnits': <Map<String, dynamic>>[]},
      ),
    );
    await _pump(tester, wire, _outputsAddress);

    await tapIn(tester, find.byKey(OutputDeclarationScreen.tabByPersonKey));

    expect(find.byKey(OutputDeclarationScreen.personRowKey('7')), findsOneWidget);
    expect(find.byKey(OutputDeclarationScreen.unattributedKey), findsNothing);
  });
}
