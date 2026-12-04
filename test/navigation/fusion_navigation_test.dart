import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/focus/input_mode_tracker.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/navigation/fusion_navigation.dart';
import 'package:plezy/navigation/home_theme.dart';
import 'package:plezy/navigation/navigation_tabs.dart';
import 'package:plezy/widgets/app_glass_surface.dart';
import 'package:plezy/widgets/app_icon.dart';
import 'package:plezy/widgets/fusion_home_hero.dart';
import 'package:plezy/widgets/hero_metadata_badges.dart';
import 'package:plezy/media/media_version.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:liquid_glass_widgets/widgets/shared/glass_focus_region.dart';
import 'package:plezy/theme/glass_policy.dart';
import 'package:plezy/theme/mono_presentation.dart';
import 'package:plezy/theme/mono_theme.dart';
import 'package:plezy/theme/velo_brand.dart';
import 'package:plezy/services/glass_controller.dart';
import 'package:plezy/services/settings_service.dart';

import '../test_helpers/media_items.dart';
import '../test_helpers/prefs.dart';
import '../test_helpers/preview_fonts.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(loadPreviewFonts);
  setUp(() async {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    await SettingsService.getInstance();
    LocaleSettings.setLocaleSync(AppLocale.en);
  });

  test('overflow keeps extra destinations and excludes primary navigation and search', () {
    final tabs = secondaryNavigationTabs(
      NavigationTab.getVisibleTabs(isOffline: false, hasLiveTv: true, hasExplore: true),
    );
    expect(tabs.map((tab) => tab.id), [NavigationTabId.liveTv, NavigationTabId.explore, NavigationTabId.downloads]);
    expect(secondaryNavigationTabs(NavigationTab.getVisibleTabs(isOffline: true)).map((tab) => tab.id), [
      NavigationTabId.downloads,
    ]);
  });

  testWidgets('home navigation respects light appearance over artwork', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: previewFontTheme(monoTheme(dark: false)),
        home: Scaffold(
          bottomNavigationBar: FusionNavigation(
            tabs: NavigationTab.getVisibleTabs(isOffline: false),
            selectedTab: NavigationTabId.discover,
            onSelected: (_) {},
          ),
        ),
      ),
    );
    final bar = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    expect(bar.selectedLabelColor, VeloBrand.foreground(Brightness.light));
    expect(bar.settings!.glassColor.withValues(alpha: 1).computeLuminance(), greaterThan(.7));
  });

  for (final (tab, dark, backdrop) in [
    (NavigationTabId.discover, false, const Color(0xff101323)),
    (NavigationTabId.discover, true, const Color(0xff101323)),
    (NavigationTabId.settings, false, VeloPalette.lightBackground),
  ]) {
    testWidgets('unselected glass tabs contrast with the capsule on ${tab.name}, dark=$dark', (tester) async {
      final controller = HomeThemeController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          theme: monoTheme(dark: dark),
          home: HomeThemeScope(
            controller: controller,
            fallbackColor: backdrop,
            child: Scaffold(
              backgroundColor: backdrop,
              bottomNavigationBar: FusionNavigation(
                tabs: NavigationTab.getVisibleTabs(isOffline: false),
                selectedTab: tab,
                onSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      final bar = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
      final surface = Color.alphaBlend(bar.settings!.glassColor, backdrop);
      final background = surface.computeLuminance();
      for (final ink in [bar.unselectedLabelColor!, bar.unselectedIconColor!]) {
        final foreground = Color.alphaBlend(ink, surface).computeLuminance();
        final ratio = (foreground + .05) / (background + .05);
        expect(ratio < 1 ? 1 / ratio : ratio, greaterThanOrEqualTo(4.5));
      }
    });
  }

  testWidgets('bottom tabs update all three glass parameters on the mounted bar', (tester) async {
    NavigationTabId? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: monoTheme(dark: true),
        home: Scaffold(
          extendBody: true,
          bottomNavigationBar: FusionNavigation(
            tabs: NavigationTab.getVisibleTabs(isOffline: false),
            selectedTab: NavigationTabId.discover,
            onSelected: (tab) => selected = tab,
          ),
        ),
      ),
    );
    LiquidGlassSettings material() => tester.widget<GlassTabBar>(find.byType(GlassTabBar)).settings!;
    final initial = material();
    final settings = SettingsService.instance;
    await settings.write(SettingsService.glassOpacity, 40);
    await settings.write(SettingsService.glassBlurSigma, 48);
    await tester.pump();
    expect(material().glassColor.a, lessThan(initial.glassColor.a));
    expect(material().blur, greaterThan(initial.blur));
    await settings.write(SettingsService.glassFrostIntensity, 0);
    await tester.pump();
    final smoothLight = material().lightIntensity;
    await settings.write(SettingsService.glassFrostIntensity, 100);
    await tester.pump();
    expect(material().lightIntensity, greaterThan(smoothLight));
    await tester.tap(find.text(t.common.settings).first);
    expect(selected, NavigationTabId.settings);
  });

  testWidgets('a glass initialization failure keeps navigation labels and actions available', (tester) async {
    AppGlassController.debugSetInitializationFailed(false);
    addTearDown(() => AppGlassController.debugSetInitializationFailed(false));
    await SettingsService.instance.write(SettingsService.glassMode, GlassRenderMode.premium);
    NavigationTabId? selected;
    await tester.pumpWidget(
      MaterialApp(
        theme: monoTheme(dark: true),
        home: Scaffold(
          bottomNavigationBar: FusionNavigation(
            tabs: NavigationTab.getVisibleTabs(isOffline: false),
            selectedTab: NavigationTabId.discover,
            onSelected: (tab) => selected = tab,
          ),
        ),
      ),
    );
    expect(find.byType(GlassTabBar), findsOneWidget);

    AppGlassController.debugSetInitializationFailed(true);
    await tester.pumpAndSettle();

    expect(find.byType(GlassTabBar), findsNothing);
    final settings = find.text(t.common.settings);
    expect(settings.hitTestable(), findsOneWidget);
    await tester.tap(settings);
    expect(selected, NavigationTabId.settings);
  });

  testWidgets('tapping each phone tab places the indicator on the selected destination', (tester) async {
    final tabs = NavigationTab.getVisibleTabs(isOffline: false);
    final destinations = primaryNavigationTabs(tabs);
    var selected = NavigationTabId.discover;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            bottomNavigationBar: FusionNavigation(
              tabs: tabs,
              selectedTab: selected,
              onSelected: (tab) => setState(() => selected = tab),
            ),
          ),
        ),
      ),
    );

    final bar = find.byType(GlassTabBar);
    expect(tester.widget<GlassTabBar>(bar).indicatorSettings!.blur, 0);
    for (final (index, tab) in destinations.indexed) {
      await tester.tap(find.text(tab.getLabel()).hitTestable().first);
      await tester.pumpAndSettle();
      expect(selected, tab.id);
      expect(tester.widget<GlassTabBar>(bar).selectedIndex, index);
      final indicators = tester.widgetList<AnimatedGlassIndicator>(find.byType(AnimatedGlassIndicator));
      expect(
        indicators.singleWhere((indicator) => indicator.paintBackground).alignment,
        Alignment(-1 + 2 * index / 3, 0),
      );
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('phone tabs expose one semantic action and keyboard target per destination', (tester) async {
    final semantics = tester.ensureSemantics();
    final tabs = NavigationTab.getVisibleTabs(isOffline: false);
    final destinations = primaryNavigationTabs(tabs);
    final selections = <NavigationTabId>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: FusionNavigation(
            tabs: tabs,
            selectedTab: NavigationTabId.discover,
            onSelected: selections.add,
          ),
        ),
      ),
    );

    for (final tab in destinations) {
      final target = find.bySemanticsLabel(tab.getLabel());
      expect(target, findsOneWidget);
      expect(tester.getSemantics(target).getSemanticsData().hasAction(ui.SemanticsAction.tap), isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pumpAndSettle();
      final region = find.byWidgetPredicate(
        (widget) =>
            widget is GlassFocusRegion && widget.semanticLabel == tab.getLabel() && widget.onKeyboardActivate != null,
      );
      final label = find.descendant(of: region, matching: find.text(tab.getLabel()));
      expect(Focus.of(tester.element(label)).hasPrimaryFocus, isTrue, reason: '${tab.getLabel()} must be focused');
    }
    expect(selections, isEmpty);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(selections, [NavigationTabId.settings]);

    selections.clear();
    final home = tester.getSemantics(find.bySemanticsLabel(destinations.first.getLabel()));
    home.owner!.performAction(home.id, ui.SemanticsAction.tap);
    expect(selections, [NavigationTabId.discover]);
    semantics.dispose();
  });

  testWidgets('switching destinations while Settings is pressed discards the old tap', (tester) async {
    final selections = <NavigationTabId>[];
    Future<void> pumpBar({required bool offline}) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: FusionNavigation(
            tabs: NavigationTab.getVisibleTabs(isOffline: offline),
            isOffline: offline,
            selectedTab: offline ? NavigationTabId.downloads : NavigationTabId.discover,
            onSelected: selections.add,
          ),
        ),
      ),
    );

    final bar = find.byType(GlassTabBar);
    final settings = find.text(t.common.settings).hitTestable().first;
    await pumpBar(offline: false);
    final onlineBar = tester.element(bar);
    expect(tester.widget<GlassTabBar>(bar).tabs, hasLength(4));
    final gesture = await tester.startGesture(tester.getCenter(settings));
    await tester.pump(const Duration(milliseconds: 150));
    expect(selections, isEmpty);

    await pumpBar(offline: true);
    expect(tester.widget<GlassTabBar>(bar).tabs, hasLength(2));
    expect(tester.element(bar), isNot(same(onlineBar)));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(selections, isEmpty);

    await tester.tap(settings);
    expect(selections, [NavigationTabId.settings]);
  });

  testWidgets('a mounted indicator invalidates a pending tap or drag when its tab count changes', (tester) async {
    final selections = <int>[];
    Future<void> pumpBar(int count) => tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 280,
            child: GlassTabBar.inline(
              tabs: [for (var i = 0; i < count; i++) GlassTab(label: 'Tab $i')],
              selectedIndex: 0,
              quality: GlassQuality.minimal,
              onTabSelected: selections.add,
            ),
          ),
        ),
      ),
    );
    final bar = find.byType(GlassTabBar);
    for (final drag in [false, true]) {
      await pumpBar(4);
      final mountedBar = tester.element(bar);
      final target = find.text(drag ? 'Tab 0' : 'Tab 3').hitTestable().first;
      final gesture = await tester.startGesture(tester.getCenter(target));
      await tester.pump(const Duration(milliseconds: 150));
      if (drag) await gesture.moveBy(const Offset(170, 0));
      await tester.pump();

      await pumpBar(2);
      expect(tester.element(bar), same(mountedBar));
      await gesture.up();
      await tester.pumpAndSettle();
      expect(selections, isEmpty);
      expect(tester.takeException(), isNull);
    }

    final gesture = await tester.startGesture(tester.getCenter(find.text('Tab 0').hitTestable().first));
    await gesture.moveBy(const Offset(75, 0));
    await gesture.moveBy(const Offset(65, 0));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(selections, [1]);
  });

  testWidgets('phone glass bar fits a 320px screen and caps at 336px on a wider screen', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(320, 700);
    addTearDown(tester.view.reset);
    final selections = <NavigationTabId>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: FusionNavigation(
            tabs: NavigationTab.getVisibleTabs(isOffline: false),
            selectedTab: NavigationTabId.discover,
            onSelected: selections.add,
          ),
        ),
      ),
    );

    final bar = find.byType(GlassTabBar);
    expect(tester.getRect(bar).left, 16);
    expect(tester.getSize(bar).width, 288);
    await tester.tap(find.text(t.common.settings).hitTestable().first);
    expect(selections, [NavigationTabId.settings]);

    tester.view.physicalSize = const Size(430, 700);
    await tester.pumpAndSettle();
    expect(tester.getSize(bar).width, 336);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a secondary online route keeps live navigation glass without a selected tab', (tester) async {
    final selections = <NavigationTabId>[];
    final semantics = tester.ensureSemantics();
    final tabs = NavigationTab.getVisibleTabs(isOffline: false, hasLiveTv: true);
    await SettingsService.instance.write(SettingsService.glassOpacity, 48);
    await tester.pumpWidget(
      MaterialApp(
        theme: monoTheme(dark: true),
        home: Scaffold(
          bottomNavigationBar: FusionNavigation(
            tabs: tabs,
            selectedTab: NavigationTabId.liveTv,
            onSelected: selections.add,
          ),
        ),
      ),
    );

    final glass = find.byType(AppGlassSurface);
    final surface = tester.widget<AppGlassSurface>(glass);
    expect(surface.role, GlassSurfaceRole.navigation);
    expect(surface.liveBackdrop, isTrue);
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(find.byType(GlassTabBar), findsNothing);
    final row = find.byKey(const ValueKey('fusion-navigation-surface'));
    expect((tester.widget<AnimatedContainer>(row).decoration! as BoxDecoration).color, Colors.transparent);
    final material = find.ancestor(of: row, matching: find.byType(Material)).first;
    expect(tester.widget<Material>(material).color, MonoPresentation.navigationSurface(Brightness.dark, alpha: .48));
    for (final tab in primaryNavigationTabs(tabs)) {
      final label = tab.getLabel();
      final target = find.bySemanticsLabel(label);
      final data = tester.getSemantics(target).getSemanticsData();
      expect(data.flagsCollection.isSelected, ui.Tristate.isFalse);
      expect(data.hasAction(ui.SemanticsAction.tap), isTrue);
      expect(tester.getSize(target).height, greaterThanOrEqualTo(48));
    }
    await tester.tap(find.text(t.common.settings));
    expect(selections, [NavigationTabId.settings]);
    expect(tester.takeException(), isNull);
    semantics.dispose();
  });

  testWidgets('floating navigation keeps Downloads reachable with or without cached Home', (tester) async {
    final onlineTabs = NavigationTab.getVisibleTabs(isOffline: false);
    final offlineTabs = NavigationTab.getVisibleTabs(isOffline: true);
    final cachedHomeTabs = [onlineTabs.firstWhere((tab) => tab.id == NavigationTabId.discover), ...offlineTabs];
    NavigationTabId? selected;

    for (final (offline, tabs) in [
      (false, onlineTabs),
      (true, cachedHomeTabs),
      (true, offlineTabs),
      (false, onlineTabs),
    ]) {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            bottomNavigationBar: FusionNavigation(
              tabs: tabs,
              isOffline: offline,
              selectedTab: offline ? NavigationTabId.downloads : NavigationTabId.discover,
              onSelected: (tab) => selected = tab,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('fusion-navigation-surface')), findsOneWidget);
      expect(find.text(t.common.settings), findsWidgets);
      expect(find.text(t.navigation.favorites), offline ? findsNothing : findsWidgets);
      expect(
        find.text(t.common.home),
        tabs.any((tab) => tab.id == NavigationTabId.discover) ? findsWidgets : findsNothing,
      );
      final downloads = find.text(t.navigation.downloads);
      expect(downloads, offline ? findsWidgets : findsNothing);
      if (offline) {
        selected = null;
        await tester.tap(downloads.hitTestable().first);
        expect(selected, NavigationTabId.downloads);
      }
    }
  });

  for (final fixture in [
    (dark: false, selected: NavigationTabId.favorites),
    (dark: true, selected: NavigationTabId.favorites),
    (dark: false, selected: NavigationTabId.together),
    (dark: true, selected: NavigationTabId.together),
  ]) {
    final dark = fixture.dark;
    testWidgets(
      '${dark ? 'dark' : 'light'} ${fixture.selected.name} navigation matches the compact unshadowed surface',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: previewFontTheme(monoTheme(dark: dark)),
            home: Scaffold(
              bottomNavigationBar: FusionNavigation(
                tabs: NavigationTab.getVisibleTabs(isOffline: false),
                selectedTab: fixture.selected,
                onSelected: (_) {},
              ),
            ),
          ),
        );
        final surface = find.byKey(const ValueKey('fusion-navigation-surface'));
        expect(tester.getSize(surface).height, MonoPresentation.navigationHeight);
        expect(tester.getSize(surface).width, MonoPresentation.navigationMaxWidth);
        final bar = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
        expect(
          bar.settings!.glassColor.withValues(alpha: 1),
          MonoPresentation.navigationSurface(dark ? Brightness.dark : Brightness.light, alpha: 1),
        );
        expect(bar.tabs.length, 4);
        final labels = tester.widgetList<Text>(
          find.descendant(of: find.byType(FusionNavigation), matching: find.byType(Text)),
        );
        expect(labels.every((label) => label.style!.fontSize == 10), isTrue);
        for (final label in labels) {
          final target = find.ancestor(of: find.text(label.data!).first, matching: find.byType(GestureDetector)).first;
          expect(tester.getSize(target).width, greaterThanOrEqualTo(48));
          expect(tester.getSize(target).height, greaterThanOrEqualTo(48));
        }
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('turning glass off restores navigation with filled icons', (tester) async {
    await SettingsService.instance.write(SettingsService.glassMode, GlassRenderMode.off);
    await tester.pumpWidget(
      MaterialApp(
        theme: previewFontTheme(monoTheme(dark: false)),
        home: Scaffold(
          bottomNavigationBar: FusionNavigation(
            tabs: NavigationTab.getVisibleTabs(isOffline: false),
            selectedTab: NavigationTabId.favorites,
            onSelected: (_) {},
          ),
        ),
      ),
    );

    final icons = tester.widgetList<AppIcon>(
      find.descendant(of: find.byType(FusionNavigation), matching: find.byType(AppIcon)),
    );
    expect(icons.where((icon) => icon.fill == 1), hasLength(1));
    expect(icons.where((icon) => icon.fill == 0), hasLength(greaterThan(1)));
    expect(icons.where((icon) => icon.icon == Symbols.favorite_rounded), hasLength(1));
    expect(icons.where((icon) => icon.icon == Symbols.settings_rounded), hasLength(1));

    final destinations = tester.widgetList<Container>(
      find.descendant(of: find.byType(FusionNavigation), matching: find.byType(Container)),
    );
    final destinationDecorations = destinations
        .map((container) => container.decoration)
        .whereType<BoxDecoration>()
        .where((decoration) => decoration.borderRadius == BorderRadius.circular(26));
    expect(destinationDecorations, isNotEmpty);
    expect(destinationDecorations.every((decoration) => decoration.color == Colors.transparent), isTrue);
  });

  testWidgets('glass navigation keeps library long press and icon-only layout', (tester) async {
    final tabs = NavigationTab.getVisibleTabs(
      isOffline: false,
    ).where((tab) => tab.id == NavigationTabId.discover || tab.id == NavigationTabId.libraries).toList();
    var longPresses = 0;
    NavigationTabId? selected;
    Future<void> pumpBar({required bool labels}) => tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          bottomNavigationBar: FusionNavigation(
            tabs: tabs,
            selectedTab: NavigationTabId.discover,
            showLabels: labels,
            isOffline: true,
            onSelected: (tab) => selected = tab,
            onLibrariesLongPress: () => longPresses++,
          ),
        ),
      ),
    );
    await pumpBar(labels: true);
    await tester.longPress(find.text(t.common.search).hitTestable().first);
    expect(longPresses, 1);
    expect(selected, isNull);
    await pumpBar(labels: false);
    final bar = tester.widget<GlassTabBar>(find.byType(GlassTabBar));
    expect(bar.tabs.every((tab) => tab.label == null && tab.semanticLabel != null), isTrue);
    expect(tester.takeException(), isNull);
  });

  test('four primary destinations do not remove legacy online destinations', () {
    final visible = NavigationTab.getVisibleTabs(isOffline: false, hasLiveTv: true, hasExplore: true);
    expect(primaryNavigationTabs(visible).map((tab) => tab.id), primaryNavigationIds);
    for (final id in [NavigationTabId.downloads, NavigationTabId.liveTv, NavigationTabId.explore]) {
      expect(visible.map((tab) => tab.id), contains(id));
      expect(
        NavigationTab.resolveDefaultTab(isOffline: false, hasLiveTv: true, hasExplore: true, preferredStartup: id),
        id,
      );
    }
    expect(NavigationTab.getVisibleTabs(isOffline: true).map((tab) => tab.id), [
      NavigationTabId.downloads,
      NavigationTabId.settings,
    ]);
    expect(NavigationTabId.values.byName('downloads'), NavigationTabId.downloads);
    expect(NavigationTabId.values.byName('settings'), NavigationTabId.settings);
  });

  testWidgets('TV search and options support keyboard activation and down-to-content', (tester) async {
    final nodes = {for (final id in NavigationTabId.values) id: FocusNode()};
    addTearDown(() {
      for (final node in nodes.values) {
        node.dispose();
      }
    });
    NavigationTabId? selected;
    var down = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: InputModeTracker(
          child: Material(
            child: FusionNavigation(
              tabs: NavigationTab.getVisibleTabs(isOffline: false),
              selectedTab: NavigationTabId.discover,
              isTv: true,
              focusNodes: nodes,
              onSelected: (id) => selected = id,
              onNavigateDown: () => down++,
            ),
          ),
        ),
      ),
    );
    nodes[NavigationTabId.together]!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    expect(selected, NavigationTabId.together);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    expect(down, 1);
    expect(find.byTooltip(t.common.options), findsNothing);
    expect(find.text(t.navigation.favorites), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final fixture in [
    (name: 'phone', size: const Size(390, 844), scale: 1.0, tv: false),
    (name: 'narrow', size: const Size(320, 640), scale: 2.0, tv: false),
    (name: 'tablet-portrait', size: const Size(820, 1180), scale: 1.0, tv: false),
    (name: 'tablet-landscape', size: const Size(1180, 820), scale: 1.0, tv: false),
    (name: 'tablet-large-text', size: const Size(820, 1180), scale: 2.0, tv: false),
    (name: 'tv', size: const Size(960, 540), scale: 1.0, tv: true),
    (name: 'desktop', size: const Size(1280, 800), scale: 1.0, tv: true),
  ]) {
    testWidgets('${fixture.name} missing-artwork hero, safe area and navigation remain playable', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = fixture.size;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      final controller = HomeThemeController();
      addTearDown(controller.dispose);
      final boundary = GlobalKey();
      var plays = 0;
      NavigationTabId? selected;
      final item = testMediaItem(
        title: 'A server title without artwork',
        year: 2026,
        rating: 8.2,
        serverId: 'fixture-server',
      );
      final hero = FusionHomeHero(
        item: item,
        compact: fixture.tv,
        backdrop: const ColoredBox(color: Color(0xff16191d)),
        onPlay: () => plays++,
        playButton: TextButton(onPressed: () => plays++, child: Text(t.common.play)),
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(textTheme: ThemeData.dark().textTheme.apply(fontFamily: 'Go Noto Current')),
          home: MediaQuery(
            data: MediaQueryData(
              size: fixture.size,
              padding: const EdgeInsets.only(top: 24, bottom: 20),
              textScaler: TextScaler.linear(fixture.scale),
              disableAnimations: true,
            ),
            child: HomeThemeScope(
              controller: controller,
              child: RepaintBoundary(
                key: boundary,
                child: Scaffold(
                  extendBody: !fixture.tv,
                  body: Column(
                    children: [
                      if (fixture.tv)
                        FusionNavigation(
                          tabs: NavigationTab.getVisibleTabs(isOffline: false),
                          selectedTab: NavigationTabId.discover,
                          isTv: true,
                          onSelected: (id) => selected = id,
                        ),
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.only(bottom: 120),
                          child: SizedBox(height: fixture.tv ? 370 : 580 + (fixture.scale - 1) * 64, child: hero),
                        ),
                      ),
                    ],
                  ),
                  bottomNavigationBar: fixture.tv
                      ? null
                      : FusionNavigation(
                          tabs: NavigationTab.getVisibleTabs(isOffline: false),
                          selectedTab: NavigationTabId.discover,
                          onSelected: (id) => selected = id,
                        ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(item.displayTitle), findsOneWidget);
      expect(tester.takeException(), isNull);
      if (!fixture.tv) {
        final surface = find.byKey(const ValueKey('fusion-navigation-surface'));
        final bounds = tester.getRect(surface);
        expect(bounds.width, lessThanOrEqualTo(MonoPresentation.navigationMaxWidth));
        expect(bounds.center.dx, closeTo(fixture.size.width / 2, .01));
        expect(bounds.bottom, closeTo(fixture.size.height - 20, .01));
        final body = tester.getRect(find.byType(SingleChildScrollView).first);
        expect(body.left, 0);
        expect(body.width, fixture.size.width);
      }
      await tester.tap(find.text(t.watchTogether.title));
      expect(selected, NavigationTabId.together);
      await tester.ensureVisible(find.text(item.displayTitle));
      await tester.tap(find.text(item.displayTitle));
      expect(plays, 1);
      expect(tester.takeException(), isNull);
      final animations = tester.widgetList<AnimatedContainer>(find.byType(AnimatedContainer));
      expect(animations.where((widget) => widget.duration == Duration.zero), isNotEmpty);
      if (const bool.fromEnvironment('UPDATE_FUSION_SCREENSHOTS')) {
        await tester.pumpAndSettle();
        final render = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        await tester.runAsync(() async {
          final image = await render.toImage(pixelRatio: 1);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File('docs/fixtures/fusion-shell-${fixture.name}.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('hero metadata joins genres with plain rating and year', (tester) async {
    final controller = HomeThemeController();
    addTearDown(controller.dispose);
    Future<void> pumpHero(List<String>? genres) => tester.pumpWidget(
      MaterialApp(
        home: HomeThemeScope(
          controller: controller,
          child: FusionHomeHero(
            item: testMediaItem(title: 'Hero', year: 2026, rating: 9.5, contentRating: 'PG-13', genres: genres),
            backdrop: const SizedBox(),
            onPlay: () {},
          ),
        ),
      ),
    );

    await pumpHero(['Drama', 'Family', 'Romance']);
    expect(find.text('2026'), findsOneWidget);
    expect(find.text('Drama · Family'), findsOneWidget);
    expect(find.textContaining('Romance'), findsNothing);
    expect(find.text('PG-13'), findsNothing);

    await pumpHero(const []);
    expect(find.text('2026'), findsOneWidget);
    expect(find.text('PG-13'), findsNothing);
  });
  testWidgets('hero labels wrap at large text and omit quality and classification', (tester) async {
    tester.view.physicalSize = const Size(320, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: HeroMetadataBadges(
              item: testMediaItem(
                year: 2026,
                contentRating: 'PG-13',
                genres: ['Science Fiction', 'Adventure'],
                mediaVersions: [MediaVersion(id: '4k', videoResolution: '4k')],
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('4K'), findsNothing);
    expect(find.text('HDR'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(MaterialApp(home: HeroMetadataBadges(item: testMediaItem(year: null))));
    expect(find.text('4K'), findsNothing);
    expect(find.text('HDR'), findsNothing);
  });
}
