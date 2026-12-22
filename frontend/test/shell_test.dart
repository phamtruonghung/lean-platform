import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

import 'package:lean_platform/app_version.dart';
import 'package:lean_platform/l10n/app_localizations.dart';
import 'package:lean_platform/people/people_api.dart';
import 'package:lean_platform/platform/destinations.dart';
import 'package:lean_platform/platform/modal_layer.dart';
import 'package:lean_platform/platform/router.dart' show Routes;
import 'package:lean_platform/platform/shell.dart';
import 'package:lean_platform/theme.dart';
import 'package:lean_platform/widgets/palette_toggle.dart';

import 'harness.dart' show loadAppFonts;

/// Stand-in destinations, so these tests exercise the Shell's navigation and
/// role filtering rather than whichever destinations the Platform happens to
/// offer today.
const _directory = Destination(
  label: 'Directory',
  icon: Icons.badge_outlined,
  path: '/directory',
);
const _approvals = Destination(
  label: 'Approvals',
  icon: Icons.how_to_reg_outlined,
  path: '/approvals',
  roles: {Roles.admin},
);
const _testDestinations = [_directory, _approvals];

/// Stand-ins for the grouping tests (#100, ADR-0020): Home ungrouped, two
/// People destinations, one Maintenance destination gated to a role above
/// operator, and one Administration destination gated to admin — enough to
/// exercise every group boundary and both non-admin roles without pulling in
/// the real `platformDestinations`, which is what `_testDestinations` above
/// already avoids for the ungrouped tests.
const _groupedHome = Destination(label: 'Home', icon: Icons.home_outlined, path: '/home');
const _groupedDirectory = Destination(
  label: 'Directory',
  icon: Icons.people_outline,
  path: '/directory',
  group: DestinationGroupNames.people,
);
const _groupedJobRoles = Destination(
  label: 'Job roles',
  icon: Icons.badge_outlined,
  path: '/job-roles',
  group: DestinationGroupNames.people,
);
const _groupedAssets = Destination(
  label: 'Assets',
  icon: Icons.precision_manufacturing_outlined,
  path: '/assets',
  roles: {Roles.supervisor},
  group: DestinationGroupNames.maintenance,
);
const _groupedApprovals = Destination(
  label: 'Approvals',
  icon: Icons.how_to_reg_outlined,
  path: '/approvals',
  roles: {Roles.admin},
  group: DestinationGroupNames.administration,
);
const _groupedDestinations = [
  _groupedHome,
  _groupedDirectory,
  _groupedJobRoles,
  _groupedAssets,
  _groupedApprovals,
];

/// Destinations on the real `Routes` addresses, so the catalogue has a word for
/// each one — `_groupedHome`'s `/home` is a fixture-only path the catalogue
/// cannot know, and would render its English fallback. Used by the rail's
/// language test, which is about the catalogue's words rather than grouping.
const _localisedDestinations = [
  Destination(label: 'Home', icon: Icons.home_outlined, path: Routes.home),
  Destination(
    label: 'Assets',
    icon: Icons.precision_manufacturing_outlined,
    path: Routes.assets,
  ),
  Destination(label: 'Work orders', icon: Icons.assignment_outlined, path: Routes.workOrders),
  Destination(label: 'Approvals', icon: Icons.how_to_reg_outlined, path: Routes.approvals),
];

/// Two Destinations where one address sits *under* another's (issue #211): the
/// CAPA list at `/actions/capas` beneath the action log's own `/actions`. Kept
/// out of `_groupedDestinations` on purpose — the goldens render that fixture's
/// sidebar, and a sixth nav item would move every pixel of them. The child is
/// first because `_harness` opens on the first Destination's path.
const _nestedChild = Destination(
  label: 'CAPAs',
  icon: Icons.verified_outlined,
  path: '/actions/capas',
);
const _nestedParent = Destination(
  label: 'Action log',
  icon: Icons.assignment_turned_in_outlined,
  path: '/actions',
);
const _nestedDestinations = [_nestedChild, _nestedParent];

const _account = AccountActive(id: '1', email: 'a@b.c', displayName: 'A B', role: Roles.admin);

/// The longest labels the real Destination list carries (issue #385's sweep).
/// `_testDestinations`' own two are short enough to fit one line at any scale,
/// so they cannot exercise the clip this fixture is for.
const _longDestinations = [
  Destination(
    label: 'Product standard costs',
    icon: Icons.request_quote_outlined,
    path: '/product-standard-costs',
  ),
  Destination(
    label: 'Customer complaints',
    icon: Icons.report_outlined,
    path: '/complaints',
  ),
  Destination(
    label: 'Non-conformances',
    icon: Icons.fact_check_outlined,
    path: '/nonconformances',
  ),
];

/// The Shell mounted on a real router over the stand-in destinations — the
/// same wiring `router.dart` uses, so selecting a destination really is a
/// change of address.
Widget _harness({
  List<Destination> destinations = _testDestinations,
  VoidCallback? onSignOut,
  bool darkPalette = false,
  VoidCallback? onToggleDarkPalette,
  Locale locale = const Locale('en'),
}) {
  final router = GoRouter(
    initialLocation: destinations.first.path,
    routes: [
      ShellRoute(
        builder: (context, state, child) => PlatformShell(
          destinations: destinations,
          currentLocation: state.uri.path,
          onDestinationSelected: (destination) => context.go(destination.path),
          account: _account,
          onSignOut: onSignOut ?? () {},
          darkPalette: darkPalette,
          onToggleDarkPalette: onToggleDarkPalette ?? () {},
          modalLayer: ModalLayer(),
          child: child,
        ),
        routes: [
          for (final destination in destinations)
            GoRoute(
              path: destination.path,
              builder: (context, state) => Center(child: Text('${destination.label} Screen')),
            ),
        ],
      ),
    ],
  );
  // The Shell is localised (issue t_c68dfd6e), so a mount outside `PlatformApp`
  // supplies the catalogues the app itself supplies — the same way this harness
  // supplies the theme and the router. English by default, because the
  // assertions that name a label name the English one; a test about the chosen
  // language passes `locale:`.
  return MaterialApp.router(
    theme: buildAppTheme(),
    routerConfig: router,
    locale: locale,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
  );
}

BoxDecoration? _highlightOf(WidgetTester tester, String label) {
  // The fill is the Destination's own `Container`. There can be more than one
  // inside a nav item since issue #401 (`AppFocusRing` wraps the item), so the
  // one asked for is the one that paints a decoration.
  final container = tester
      .widgetList<Container>(
        find.descendant(
          of: find.byKey(ValueKey('nav-item-$label')),
          matching: find.byType(Container),
        ),
      )
      .firstWhere((candidate) => candidate.decoration != null);
  return container.decoration as BoxDecoration?;
}

void _useNarrowWindow(WidgetTester tester) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(600, 800);
  addTearDown(tester.view.reset);
}

/// A window comfortably above the 700px rail breakpoint, with a fixed
/// `devicePixelRatio` — same reasoning as [_useNarrowWindow], needed so the
/// two golden tests below (#105) render a deterministic pixel size rather
/// than whatever `flutter test`'s own default test surface happens to be.
void _useWideWindow(WidgetTester tester) {
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1200, 800);
  addTearDown(tester.view.reset);
}

/// A paragraph that had to clip — the reading `palette_text_scale_sweep_test`
/// uses (issue #385): either it ellipsized, or it was laid out shorter than the
/// text needs at the width it was given.
bool _clips(RenderParagraph paragraph) {
  if (paragraph.didExceedMaxLines) return true;
  final wanted = paragraph.getMaxIntrinsicHeight(paragraph.size.width);
  return paragraph.size.height + 0.5 < wanted;
}

/// The message of the nearest `Tooltip` above [element], or null when there is
/// none. Comparing it with the paragraph's own text is the point: the account
/// footer sits inside the account menu's tooltip, whose message is "Account
/// menu", so *a* tooltip above is not the same as the value being disclosed.
String? _tooltipAbove(Element element) {
  String? message;
  element.visitAncestorElements((ancestor) {
    final widget = ancestor.widget;
    if (widget is Tooltip) {
      message = widget.message;
      return false;
    }
    return true;
  });
  return message;
}

/// The label paragraph of the Destination named [label], inside its nav item.
RenderParagraph _labelParagraph(WidgetTester tester, String label) {
  final finder = find.descendant(
    of: find.byKey(ValueKey('nav-item-$label')),
    matching: find.text(label),
  );
  return tester.renderObject<RenderParagraph>(finder);
}

void main() {
  testWidgets('the sidebar carries every destination it is given, and the brand',
      (tester) async {
    await tester.pumpWidget(_harness());
    await tester.pumpAndSettle();

    expect(find.byKey(PlatformShell.sidebarKey), findsOneWidget);
    expect(find.text('Platform'), findsOneWidget);
    for (final destination in _testDestinations) {
      expect(find.text(destination.label), findsOneWidget);
    }
  });

  testWidgets('the account footer shows the build version, muted and on one line (#297)',
      (tester) async {
    await tester.pumpWidget(_harness());
    await tester.pumpAndSettle();

    final finder = find.byKey(PlatformShell.appVersionKey);
    expect(finder, findsOneWidget);
    expect(find.text(appVersion), findsOneWidget);
    final text = tester.widget<Text>(finder);
    expect(text.maxLines, 1);
    expect(text.style?.color, isNotNull);
  });

  testWidgets('selecting a destination navigates by address and swaps the Screen',
      (tester) async {
    await tester.pumpWidget(_harness());
    await tester.pumpAndSettle();
    expect(find.text('Directory Screen'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('nav-item-Approvals')));
    await tester.pumpAndSettle();

    expect(find.text('Approvals Screen'), findsOneWidget);
    expect(find.text('Directory Screen'), findsNothing);
    // The sidebar is the same one: it did not rebuild from scratch around a
    // new Screen.
    expect(find.byKey(PlatformShell.sidebarKey), findsOneWidget);

    // The address really changed, which is what puts the destination in the
    // browser's history and makes its back button work — the history itself
    // belongs to go_router's browser integration, not to the Shell.
    final router = GoRouter.of(tester.element(find.byKey(PlatformShell.sidebarKey)));
    expect(router.state.uri.path, '/approvals');
  });

  testWidgets('the current destination is marked and the others are not', (tester) async {
    await tester.pumpWidget(_harness());
    await tester.pumpAndSettle();

    final scheme = buildAppTheme().colorScheme;
    expect(_highlightOf(tester, 'Directory')?.color, scheme.primaryContainer);
    expect(_highlightOf(tester, 'Approvals')?.color, isNull);

    await tester.tap(find.byKey(const ValueKey('nav-item-Approvals')));
    await tester.pumpAndSettle();

    expect(_highlightOf(tester, 'Approvals')?.color, scheme.primaryContainer);
    expect(_highlightOf(tester, 'Directory')?.color, isNull);
  });

  testWidgets('the destination list shrinks for a role that earns fewer', (tester) async {
    await tester.pumpWidget(
      _harness(
        destinations: destinationsFor(role: Roles.operator, destinations: _testDestinations),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Directory'), findsOneWidget);
    expect(find.text('Approvals'), findsNothing);
  });

  testWidgets('the footer names the signed-in Account and signs it out', (tester) async {
    var signedOut = 0;
    await tester.pumpWidget(_harness(onSignOut: () => signedOut++));
    await tester.pumpAndSettle();

    expect(find.text('A B'), findsOneWidget);
    expect(find.text('a@b.c'), findsOneWidget);

    await tester.tap(find.byTooltip('Sign out'));
    await tester.pumpAndSettle();
    expect(signedOut, 1);
  });

  testWidgets('a wide window gets the expanded sidebar with labels', (tester) async {
    await tester.pumpWidget(_harness());
    await tester.pumpAndSettle();

    expect(
      tester.getSize(find.byKey(PlatformShell.sidebarKey)).width,
      PlatformShell.expandedWidth,
    );
    expect(find.text('Approvals'), findsOneWidget);
  });

  // Issue #385's sweep found this in the Shell's chrome rather than in a
  // Screen: at twice the text the longest Destination labels ellipsized inside
  // the 260px rail and there was no way to read them. The rail is measured from
  // the *window*, so it must not grow with the text — the labels have to use the
  // width they get, and anything that still does not fit has to be disclosed the
  // way `DisclosingText` discloses a clipped table cell.
  testWidgets('at twice the text every Destination label is readable or disclosed (#385)',
      (tester) async {
    // Real Roboto, as the goldens below load: without it `flutter_test`'s
    // placeholder font is a square per glyph, which is wider than any real
    // label and would measure a clip the app does not have.
    await loadAppFonts();
    tester.view.devicePixelRatio = 1.0;
    // The narrowest window that still draws the expanded sidebar.
    tester.view.physicalSize = const Size(PlatformShell.railBreakpoint, 1200);
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearAllTestValues);

    await tester.pumpWidget(_harness(destinations: _longDestinations));
    await tester.pumpAndSettle();

    // Still the measured rail: the fix is in the labels, not in the width.
    expect(
      tester.getSize(find.byKey(PlatformShell.sidebarKey)).width,
      PlatformShell.expandedWidth,
    );

    final sidebar = find.byKey(PlatformShell.sidebarKey);
    final undisclosed = <String>[];
    for (final element in find.descendant(of: sidebar, matching: find.byType(RichText)).evaluate()) {
      final paragraph = element.renderObject;
      if (paragraph is! RenderParagraph) continue;
      if (!_clips(paragraph)) continue;
      if (_tooltipAbove(element) == paragraph.text.toPlainText()) continue;
      undisclosed.add('"${paragraph.text.toPlainText()}"');
    }
    expect(undisclosed, isEmpty, reason: 'clipped with no way to read it: $undisclosed');

    // Disclosed is the floor, not the goal: the longest labels are readable in
    // full at this scale, which is what one line could not do.
    for (final destination in _longDestinations) {
      expect(
        _labelParagraph(tester, destination.label).didExceedMaxLines,
        isFalse,
        reason: '"${destination.label}" still ellipsizes at 200% text',
      );
    }
  });

  testWidgets('below the breakpoint the sidebar collapses to an icon rail with tooltips',
      (tester) async {
    _useNarrowWindow(tester);
    await tester.pumpWidget(_harness());
    await tester.pumpAndSettle();

    expect(
      tester.getSize(find.byKey(PlatformShell.sidebarKey)).width,
      PlatformShell.collapsedWidth,
    );
    for (final destination in _testDestinations) {
      expect(find.text(destination.label), findsNothing);
      expect(find.byTooltip(destination.label), findsOneWidget);
    }
    expect(find.byTooltip('Sign out'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('nav-item-Approvals')));
    await tester.pumpAndSettle();
    expect(find.text('Approvals Screen'), findsOneWidget);
  });

  // The rail is the one place a Destination's name is not drawn as text, so it
  // is the one place the language sweep over `Text('…')` could not see — and it
  // stayed English all the way through the first Vietnamese Shell (issue
  // t_c68dfd6e's review). On the rail the tooltip *is* the label: it is the only
  // way a reader learns the Destination's name, so it has to follow the reader's
  // language like the expanded sidebar's own words do.
  testWidgets('on the rail, the only words a Destination has are in the chosen language',
      (tester) async {
    _useNarrowWindow(tester);
    await tester.pumpWidget(
      _harness(destinations: _localisedDestinations, locale: const Locale('vi')),
    );
    await tester.pumpAndSettle();

    for (final (english, vietnamese) in [
      ('Home', 'Trang chủ'),
      ('Assets', 'Tài sản'),
      ('Work orders', 'Lệnh công việc'),
      ('Approvals', 'Phê duyệt'),
    ]) {
      expect(find.byTooltip(vietnamese), findsOneWidget, reason: vietnamese);
      expect(find.byTooltip(english), findsNothing, reason: '$english stayed English');
    }

    // The footer's two controls carry words too: sign-out was translated with the
    // rest of the chrome, and the palette switch's tooltip used to be a constant
    // written into the widget itself.
    expect(find.byTooltip('Đăng xuất'), findsOneWidget);
    expect(find.byTooltip('Giao diện tối'), findsOneWidget);
    expect(find.byTooltip(PaletteToggle.toDarkTooltip), findsNothing,
        reason: "the footer's palette switch speaks the reader's language");
  });

  // Grouping (#100, ADR-0020): the sidebar files destinations under headings
  // rather than one flat column. `_groupedDestinations` stands in for the
  // real `platformDestinations` so these tests exercise the Shell's own
  // grouping and role-filtering behaviour rather than today's real list.

  testWidgets('the groups render in order, with each destination under its own heading',
      (tester) async {
    await tester.pumpWidget(_harness(destinations: _groupedDestinations));
    await tester.pumpAndSettle();

    double dyOf(Finder finder) => tester.getTopLeft(finder).dy;
    final positions = <String, double>{
      'Home': dyOf(find.byKey(const ValueKey('nav-item-Home'))),
      'PEOPLE': dyOf(find.text('PEOPLE')),
      'Directory': dyOf(find.byKey(const ValueKey('nav-item-Directory'))),
      'Job roles': dyOf(find.byKey(const ValueKey('nav-item-Job roles'))),
      'MAINTENANCE': dyOf(find.text('MAINTENANCE')),
      'Assets': dyOf(find.byKey(const ValueKey('nav-item-Assets'))),
      'ADMINISTRATION': dyOf(find.text('ADMINISTRATION')),
      'Approvals': dyOf(find.byKey(const ValueKey('nav-item-Approvals'))),
    };
    final orderedByPosition = positions.keys.toList()
      ..sort((a, b) => positions[a]!.compareTo(positions[b]!));

    // The heading text is uppercased (rule 5's visual weight), and each
    // destination sits directly beneath the heading its `group` names —
    // this single top-to-bottom ordering proves both at once.
    expect(orderedByPosition, [
      'Home',
      'PEOPLE',
      'Directory',
      'Job roles',
      'MAINTENANCE',
      'Assets',
      'ADMINISTRATION',
      'Approvals',
    ]);
  });

  testWidgets('a role that earns fewer destinations sees fewer groups', (tester) async {
    final operatorDestinations = destinationsFor(
      role: Roles.operator,
      destinations: _groupedDestinations,
    );
    await tester.pumpWidget(_harness(destinations: operatorDestinations));
    await tester.pumpAndSettle();

    // Operator earns Home and the People destinations (no `roles` set on
    // either), but not Assets (supervisor-and-above) or Approvals
    // (admin-only) — so only People's heading survives.
    expect(find.text('PEOPLE'), findsOneWidget);
    expect(find.text('MAINTENANCE'), findsNothing);
    expect(find.text('ADMINISTRATION'), findsNothing);
  });

  testWidgets('a group whose destinations are all filtered away renders no heading',
      (tester) async {
    final supervisorDestinations = destinationsFor(
      role: Roles.supervisor,
      destinations: _groupedDestinations,
    );
    await tester.pumpWidget(_harness(destinations: supervisorDestinations));
    await tester.pumpAndSettle();

    // A supervisor earns People and Maintenance (Assets), but Administration
    // held only the admin-only Approvals — every one of its destinations was
    // filtered away, so its heading must not render at all, not even empty.
    expect(find.text('PEOPLE'), findsOneWidget);
    expect(find.text('MAINTENANCE'), findsOneWidget);
    expect(find.text('ADMINISTRATION'), findsNothing);
  });

  testWidgets('the rail below the breakpoint renders no headings, only a hairline per boundary',
      (tester) async {
    _useNarrowWindow(tester);
    await tester.pumpWidget(_harness(destinations: _groupedDestinations));
    await tester.pumpAndSettle();

    expect(find.text('PEOPLE'), findsNothing);
    expect(find.text('MAINTENANCE'), findsNothing);
    expect(find.text('ADMINISTRATION'), findsNothing);

    // Three group boundaries (Home|People, People|Maintenance,
    // Maintenance|Administration) plus the account footer's own divider.
    expect(find.byType(Divider), findsNWidgets(4));

    for (final destination in _groupedDestinations) {
      expect(find.byTooltip(destination.label), findsOneWidget);
    }
  });

  testWidgets('the current destination is still marked after grouping', (tester) async {
    await tester.pumpWidget(_harness(destinations: _groupedDestinations));
    await tester.pumpAndSettle();

    final scheme = buildAppTheme().colorScheme;
    expect(_highlightOf(tester, 'Home')?.color, scheme.primaryContainer);
    expect(_highlightOf(tester, 'Directory')?.color, isNull);

    await tester.tap(find.byKey(const ValueKey('nav-item-Directory')));
    await tester.pumpAndSettle();

    expect(_highlightOf(tester, 'Directory')?.color, scheme.primaryContainer);
    expect(_highlightOf(tester, 'Home')?.color, isNull);
  });

  testWidgets('selecting a grouped destination still navigates by address', (tester) async {
    await tester.pumpWidget(_harness(destinations: _groupedDestinations));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('nav-item-Assets')));
    await tester.pumpAndSettle();

    expect(find.text('Assets Screen'), findsOneWidget);
    final router = GoRouter.of(tester.element(find.byKey(PlatformShell.sidebarKey)));
    expect(router.state.uri.path, '/assets');
  });

  // The Dark palette item in the account menu (issue #366). The Shell is
  // pumped with no provider: it is handed a value and a callback.
  group('the Dark palette item in the account menu (#366)', () {
    testWidgets('is offered, labelled, and pressing it calls the callback', (tester) async {
      var toggled = 0;
      await tester.pumpWidget(_harness(onToggleDarkPalette: () => toggled++));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(PlatformShell.accountMenuKey));
      await tester.pumpAndSettle();

      final item = find.byKey(PlatformShell.themeToggleKey);
      expect(item, findsOneWidget);
      expect(find.descendant(of: item, matching: find.text('Dark palette')), findsOneWidget);

      await tester.tap(item);
      await tester.pumpAndSettle();
      expect(toggled, 1);
      // Choosing it is not choosing Change password.
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('shows a check mark only while the dark palette is on', (tester) async {
      for (final dark in [false, true]) {
        await tester.pumpWidget(_harness(darkPalette: dark));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(PlatformShell.accountMenuKey));
        await tester.pumpAndSettle();

        expect(
          find.descendant(
            of: find.byKey(PlatformShell.themeToggleKey),
            matching: find.byIcon(Icons.check),
          ),
          dark ? findsOneWidget : findsNothing,
          reason: 'darkPalette: $dark',
        );

        await tester.tapAt(Offset.zero); // dismiss the menu
        await tester.pumpAndSettle();
      }
    });
  });

  // The selected Destination's own mark (issue #168). The golden holds it too,
  // but a golden cannot tell one DecoratedBox from another and says nothing
  // about the rail — and the rail is where this deliberately is NOT drawn
  // (there is no room for a mark beside an icon without pushing it off centre).
  group('the selected Destination\'s mark', () {
    Finder mark() => find.byWidgetPredicate(
          (widget) =>
              widget is DecoratedBox &&
              widget.decoration is BoxDecoration &&
              (widget.decoration as BoxDecoration).color ==
                  AppPalette.light.navSelectedAccent,
        );

    testWidgets('is drawn in the selected Destination and nowhere else',
        (tester) async {
      _useWideWindow(tester);
      await tester.pumpWidget(_harness(destinations: _groupedDestinations));
      await tester.pumpAndSettle();

      // `_harness` opens on the first Destination's own path, so Home is the
      // selected one here.
      expect(
        find.descendant(of: find.byKey(const ValueKey('nav-item-Home')), matching: mark()),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byKey(const ValueKey('nav-item-Directory')), matching: mark()),
        findsNothing,
      );
      // One mark, not one per Destination: the gutter is reserved on every
      // Destination so selection never shifts a label, and only the selected
      // one fills it.
      expect(mark(), findsOneWidget);
    });

    testWidgets('is not drawn on the collapsed rail', (tester) async {
      _useNarrowWindow(tester);
      await tester.pumpWidget(_harness(destinations: _groupedDestinations));
      await tester.pumpAndSettle();

      expect(mark(), findsNothing);
    });

    testWidgets('marks the most specific Destination when one address sits under another',
        (tester) async {
      _useWideWindow(tester);
      await tester.pumpWidget(_harness(destinations: _nestedDestinations));
      await tester.pumpAndSettle();

      // The address is `/actions/capas`, which is beneath `/actions` as well as
      // being its own Destination: one mark, on the entry the reader is
      // actually in, and none on the entry whose address merely prefixes it.
      expect(
        find.descendant(of: find.byKey(const ValueKey('nav-item-CAPAs')), matching: mark()),
        findsOneWidget,
      );
      expect(
        find.descendant(of: find.byKey(const ValueKey('nav-item-Action log')), matching: mark()),
        findsNothing,
      );
      expect(mark(), findsOneWidget);

      // And on the parent's own address the parent is the one marked, so the
      // rule is "the deepest match" rather than "the last Destination wins".
      await tester.tap(find.byKey(const ValueKey('nav-item-Action log')));
      await tester.pumpAndSettle();
      expect(
        find.descendant(of: find.byKey(const ValueKey('nav-item-Action log')), matching: mark()),
        findsOneWidget,
      );
      expect(mark(), findsOneWidget);
    });
  });

  // Golden tests (issue #105): the Shell's own chrome, either side of the
  // 700px rail breakpoint. These extend this file's own `_harness` mount
  // rather than introducing a second one — AGENTS.md §5 allows exactly two
  // test seams, and a golden here is `matchesGoldenFile` against the same
  // pumped mount every other test in this file already uses, asserting on
  // pixels instead of text. `_groupedDestinations` is used (not
  // `_testDestinations`) so the golden actually exercises the grouped
  // sidebar #100 landed, not the flat pre-grouping layout.
  group('goldens (#105)', () {
    // Real Roboto, not `flutter_test`'s placeholder-box font — see
    // `loadAppFonts`'s own header in `harness.dart` for why a golden needs
    // this and no other test in this file does.
    setUpAll(loadAppFonts);

    testWidgets('the expanded sidebar, above the 700px breakpoint', (tester) async {
      _useWideWindow(tester);
      await tester.pumpWidget(_harness(destinations: _groupedDestinations));
      await tester.pumpAndSettle();

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/shell_expanded.png'),
      );
    });

    testWidgets('the icon rail, below the 700px breakpoint', (tester) async {
      _useNarrowWindow(tester);
      await tester.pumpWidget(_harness(destinations: _groupedDestinations));
      await tester.pumpAndSettle();

      await expectLater(
        find.byType(MaterialApp),
        matchesGoldenFile('goldens/shell_rail.png'),
      );
    });
  });
}
