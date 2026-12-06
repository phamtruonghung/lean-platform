/// Cancelling a carton scanned by mistake (issue #648), driven through the
/// router against a faked wire: act through `WidgetTester`, assert on what
/// renders and on what the Screen sent. No Bloc's state is read.
///
/// A live carton offers `Hủy thùng`; the confirmation asks for a reason of at
/// least three characters before it sends anything; a cancelled carton stays in
/// the list as history, muted, with who, when and why and no progress bar. The
/// confirmation never opens the camera.
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:lean_platform/production/output_declaration_screen.dart';
import 'package:lean_platform/widgets/app_camera_scan.dart';

import 'harness.dart';

const _section = '30';
const _shift = '500';
const _outputsAddress = '/production/outputs';
const _cancelPath = '/api/production/sections/$_section/shift-instances/$_shift/outputs/cartons/c1/cancel';

List<Map<String, dynamic>> _cartons() => [
      outputCartonJson('c1', scannedBags: 12),
      outputCartonJson('c2', scannedBags: 18, status: 'complete', completedAt: '2026-05-05T01:40:00.000Z'),
      outputCartonJson(
        'c3',
        scannedBags: 4,
        status: 'cancelled',
        cancelledAt: '2026-05-05T02:15:00.000Z',
        cancelledByDisplayName: 'Lê Văn Giám',
        cancelReason: 'Scanned the wrong box',
      ),
    ];

FakeWire _wire({bool canCancelCartons = true}) {
  return FakeWire(
    sites: [siteJson('1', 'HCM', 'Ho Chi Minh')],
    selfEmployeeId: '7',
    people: PeopleWire(
      employees: [employeeJson('7', 'E007', 'Nguyễn Văn An')],
    ),
    production: ProductionWire(
      sectionDays: {
        _section: sectionDayJson(_section, shifts: [sectionShiftJson(_shift)]),
      },
      outputsMine: outputsMineJson(
        shift: outputShiftJson(_shift),
        cartons: _cartons(),
        totals: {'cartons': 2, 'bags': 30, 'pcs': 3000},
        canCancelCartons: canCancelCartons,
      ),
      outputDeclarations: {
        _shift: outputDeclarationJson(orgUnitId: _section, shiftInstanceId: _shift, cartons: _cartons()),
      },
    ),
  );
}

Future<void> _pump(WidgetTester tester, FakeWire wire) async {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1200, 2400);
  addTearDown(tester.view.reset);
  await pumpApp(
    tester,
    gateway: FakeAuthGateway(accessToken: 'a-token'),
    client: wire.client,
    initialLocation: _outputsAddress,
  );
}

Future<void> _openConfirmation(WidgetTester tester, String cartonId) async {
  await tester.tap(find.byKey(OutputDeclarationScreen.cartonCancelKey(cartonId)));
  await tester.pumpAndSettle();
}

VoidCallback? _confirmAction(WidgetTester tester) =>
    tester.widget<FilledButton>(find.byKey(OutputDeclarationScreen.cancelConfirmKey)).onPressed;

void main() {
  setUpAll(loadAppFonts);

  testWidgets('Hủy thùng is offered on a live carton, open or complete, and not on a cancelled one',
      (tester) async {
    await _pump(tester, _wire());

    expect(find.byKey(OutputDeclarationScreen.cartonCancelKey('c1')), findsOneWidget);
    expect(find.byKey(OutputDeclarationScreen.cartonCancelKey('c2')), findsOneWidget);
    expect(find.byKey(OutputDeclarationScreen.cartonCancelKey('c3')), findsNothing);
  });

  testWidgets('without an edit Grant at the Section, Hủy thùng is disabled and says who can cancel (#651)',
      (tester) async {
    final wire = _wire(canCancelCartons: false);
    await _pump(tester, wire);

    for (final id in ['c1', 'c2']) {
      final button = find.byKey(OutputDeclarationScreen.cartonCancelKey(id));
      expect(button, findsOneWidget);
      expect(tester.widget<TextButton>(button).onPressed, isNull, reason: 'carton $id');
      final reason = find.byKey(OutputDeclarationScreen.cartonCancelReasonKey(id));
      expect(reason, findsOneWidget);
      expect(
        tester.widget<Text>(reason).data,
        'Only a supervisor with an edit Grant at this Section can cancel a carton. Ask your supervisor.',
      );
    }
    // A cancelled carton has no Cancel, so nothing to explain.
    expect(find.byKey(OutputDeclarationScreen.cartonCancelReasonKey('c3')), findsNothing);

    await tester.tap(find.byKey(OutputDeclarationScreen.cartonCancelKey('c1')), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byKey(OutputDeclarationScreen.cancelReasonKey), findsNothing, reason: 'no confirmation opens');
    expect(wire.productionWrites, isEmpty);
  });

  testWidgets('with an edit Grant at the Section, Hủy thùng is enabled and no reason line shows (#651)',
      (tester) async {
    await _pump(tester, _wire());

    final button = find.byKey(OutputDeclarationScreen.cartonCancelKey('c1'));
    expect(tester.widget<TextButton>(button).onPressed, isNotNull);
    expect(find.byKey(OutputDeclarationScreen.cartonCancelReasonKey('c1')), findsNothing);
  });

  testWidgets('the confirmation needs a reason of three characters: nothing is sent before then',
      (tester) async {
    final wire = _wire();
    await _pump(tester, wire);
    await _openConfirmation(tester, 'c1');

    expect(find.byKey(OutputDeclarationScreen.cancelReasonKey), findsOneWidget);
    expect(_confirmAction(tester), isNull, reason: 'no reason yet');

    await tester.enterText(find.byKey(OutputDeclarationScreen.cancelReasonKey), '  ab  ');
    await tester.pump();
    expect(_confirmAction(tester), isNull, reason: 'two characters once trimmed');

    await tester.enterText(find.byKey(OutputDeclarationScreen.cancelReasonKey), 'abc');
    await tester.pump();
    expect(_confirmAction(tester), isNotNull);

    expect(wire.productionWrites, isEmpty);
  });

  testWidgets('keeping the carton closes the confirmation and sends nothing', (tester) async {
    final wire = _wire();
    await _pump(tester, wire);
    await _openConfirmation(tester, 'c1');

    await tester.tap(find.byKey(OutputDeclarationScreen.cancelKeepKey));
    await tester.pumpAndSettle();

    expect(find.byKey(OutputDeclarationScreen.cancelReasonKey), findsNothing);
    expect(wire.productionWrites, isEmpty);
    expect(find.byKey(OutputDeclarationScreen.cartonProgressKey('c1')), findsOneWidget);
  });

  testWidgets('cancelling sends exactly one request with the trimmed reason, and never opens the camera',
      (tester) async {
    final wire = _wire();
    await _pump(tester, wire);
    await _openConfirmation(tester, 'c1');

    await tester.enterText(find.byKey(OutputDeclarationScreen.cancelReasonKey), '  Wrong box  ');
    await tester.pump();
    await tester.tap(find.byKey(OutputDeclarationScreen.cancelConfirmKey));
    await tester.pumpAndSettle();

    expect(wire.productionWrites, hasLength(1));
    final write = wire.productionWrites.single;
    expect(write.$1, 'POST');
    expect(write.$2, _cancelPath);
    expect(write.$3, {'reason': 'Wrong box'});
    expect(find.byKey(CameraTemSessionDialog.cancelKey), findsNothing, reason: 'no scan session');

    // The day is read again: c1 is now history, with who, when and why.
    expect(find.byKey(OutputDeclarationScreen.cartonCancelKey('c1')), findsNothing);
    expect(find.byKey(OutputDeclarationScreen.cartonCancelledKey('c1')), findsOneWidget);
    expect(find.textContaining('Wrong box'), findsOneWidget);
  });

  testWidgets('a cancelled carton shows who, when and why, and no progress bar', (tester) async {
    await _pump(tester, _wire());

    final card = find.byKey(OutputDeclarationScreen.cartonKey('c3'));
    expect(card, findsOneWidget);
    expect(
      find.descendant(of: card, matching: find.byKey(OutputDeclarationScreen.cartonStatusKey('c3'))),
      findsOneWidget,
    );
    expect(find.descendant(of: card, matching: find.text('Cancelled')), findsOneWidget);
    expect(
      find.descendant(
        of: card,
        matching: find.byKey(OutputDeclarationScreen.cartonCancelledKey('c3')),
      ),
      findsOneWidget,
    );
    expect(find.descendant(of: card, matching: find.textContaining('Lê Văn Giám')), findsOneWidget);
    expect(find.descendant(of: card, matching: find.textContaining('Scanned the wrong box')), findsOneWidget);
    expect(find.descendant(of: card, matching: find.byType(LinearProgressIndicator)), findsNothing);
    expect(find.byKey(OutputDeclarationScreen.cartonProgressKey('c3')), findsNothing);

    // A live carton still has its bar.
    expect(
      find.descendant(
        of: find.byKey(OutputDeclarationScreen.cartonKey('c1')),
        matching: find.byType(LinearProgressIndicator),
      ),
      findsOneWidget,
    );
  });

  testWidgets('the totals stay the server\'s: a cancelled carton is listed but not counted by the Screen',
      (tester) async {
    await _pump(tester, _wire());

    expect(
      find.descendant(of: find.byKey(OutputDeclarationScreen.totalCartonsKey), matching: find.text('2')),
      findsOneWidget,
    );
  });
}
