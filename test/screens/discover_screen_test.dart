import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:crypto/crypto.dart';
import 'package:flutter/rendering.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:drift/native.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:plezy/media/ids.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:plezy/theme/settings_presentation.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/connection/connection.dart';
import 'package:plezy/focus/input_mode_tracker.dart';
import 'package:plezy/connection/connection_registry.dart';
import 'package:plezy/database/app_database.dart';
import 'package:plezy/focus/focusable_action_bar.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_hub.dart';
import 'package:plezy/media/media_item.dart';
import 'package:plezy/media/media_kind.dart';
import 'package:plezy/media/media_library.dart';
import 'package:plezy/media/media_server_client.dart';
import 'package:plezy/media/server_capabilities.dart';
import 'package:plezy/navigation/fusion_navigation.dart';
import 'package:plezy/navigation/main_screen_scope.dart';
import 'package:plezy/navigation/home_theme.dart';
import 'package:plezy/navigation/navigation_tabs.dart';
import 'package:plezy/mixins/refreshable.dart';
import 'package:plezy/mixins/tab_visibility_aware.dart';
import 'package:plezy/profiles/active_profile_provider.dart';
import 'package:plezy/profiles/active_profile_binder.dart';
import 'package:plezy/profiles/plex_home_service.dart';
import 'package:plezy/profiles/profile.dart';
import 'package:plezy/profiles/profile_connection.dart';
import 'package:plezy/profiles/profile_connection_registry.dart';
import 'package:plezy/profiles/profile_registry.dart';
import 'package:plezy/providers/companion_remote_provider.dart';
import 'package:plezy/providers/discover_provider.dart';
import 'package:plezy/providers/hidden_libraries_provider.dart';
import 'package:plezy/providers/libraries_provider.dart';
import 'package:plezy/providers/multi_server_provider.dart';
import 'package:plezy/screens/discover_loading_skeleton.dart';
import 'package:plezy/screens/discover_screen.dart';
import 'package:plezy/screens/main_screen.dart';
import 'package:plezy/services/data_aggregation_service.dart';
import 'package:plezy/services/image_cache_service.dart';
import 'package:plezy/services/multi_server_manager.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/services/storage_service.dart';
import 'package:plezy/theme/mono_theme.dart';
import 'package:plezy/theme/home_typography.dart';
import 'package:plezy/theme/mono_presentation.dart';
import 'package:plezy/theme/mono_tokens.dart';
import 'package:plezy/utils/layout_constants.dart';
import 'package:plezy/utils/platform_detector.dart';
import 'package:plezy/utils/ambient_palette_extractor.dart';
import 'package:plezy/watch_together/watch_together.dart';
import 'package:plezy/widgets/side_navigation_rail.dart';
import 'package:plezy/widgets/backend_badge.dart';
import 'package:plezy/widgets/fusion_home_hero.dart';
import 'package:plezy/widgets/cycling_media_backdrop.dart';
import 'package:plezy/widgets/hub_section.dart';
import 'package:plezy/widgets/media_card.dart';
import 'package:plezy/widgets/optimized_media_image.dart';
import 'package:plezy/widgets/tv_browse_rail.dart';
import 'package:plezy/widgets/system_clock.dart';
import 'package:plezy/widgets/tv_spotlight_background.dart';
import 'package:provider/provider.dart';

import '../test_helpers/prefs.dart';
import '../test_helpers/tablet_screenshots.dart';
import '../test_helpers/io_fakes.dart';
import '../test_helpers/media_items.dart';
import '../test_helpers/multi_server_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory artworkDirectory;
  late PathProviderPlatform previousPathProvider;

  setUpAll(() async {
    artworkDirectory = Directory.systemTemp.createTempSync('home-visual-audit-');
    previousPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = FakePathProvider(artworkDirectory);
    for (final asset in ['dune', 'interstellar', 'spirited', 'blade', 'interstellar-backdrop']) {
      final url = 'https://home-visual.fixture/$asset.jpg';
      await PlexImageCacheManager.instance.putFile(
        url,
        await File('test/fixtures/artwork/$asset.png').readAsBytes(),
        key: 'plex_optimized_${sha1.convert(utf8.encode(url))}',
        fileExtension: 'png',
      );
    }
    await loadTabletFonts();
    await initializeDateFormatting('en');
    await LocaleSettings.setLocale(AppLocale.zh);
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(const Rect.fromLTWH(8, 8, 128, 18), Paint()..color = Colors.white);
    final picture = recorder.endRecording();
    final image = await picture.toImage(160, 40);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    picture.dispose();
    for (final (name, bytes) in [('ok', png!.buffer.asUint8List()), ('broken', utf8.encode('invalid logo'))]) {
      final url = 'https://home-visual.fixture/title-$name.png';
      await PlexImageCacheManager.instance.putFile(
        url,
        bytes,
        key: 'plex_optimized_${sha1.convert(utf8.encode(url))}',
        fileExtension: 'png',
      );
    }
    await (FontLoader('Go Noto Current')..addFont(rootBundle.load('assets/go-noto-current-regular.ttf'))).load();
    // Stand in for the platform serif face in the deterministic test renderer.
    await (FontLoader('Georgia')..addFont(rootBundle.load('assets/go-noto-current-regular.ttf'))).load();
    await (FontLoader(
      'packages/material_symbols_icons/MaterialSymbolsRounded',
    )..addFont(rootBundle.load('packages/material_symbols_icons/lib/fonts/MaterialSymbolsRounded.ttf'))).load();
  });

  tearDownAll(() async {
    PathProviderPlatform.instance = previousPathProvider;
    await artworkDirectory.delete(recursive: true);
  });

  setUp(() {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    TvDetectionService.debugSetAppleTVOverride(true);
    LocaleSettings.setLocaleSync(AppLocale.en);
  });

  tearDown(() {
    TvDetectionService.debugSetAppleTVOverride(null);
  });

  for (final dark in [true, false]) {
    testWidgets('home visual audit with poster artwork ${dark ? 'dark' : 'light'}', (tester) async {
      LocaleSettings.setLocaleSync(AppLocale.zh);
      tester.view.padding = FakeViewPadding(top: 28);
      addTearDown(tester.view.resetPadding);
      final controller = HomeThemeController();
      addTearDown(controller.dispose);
      const host = 'https://home-visual.fixture/';
      final movie = testMediaItem(
        id: 'home-dune',
        title: '沙丘：第二部',
        originalTitle: 'DUNE · PART TWO',
        year: 2024,
        rating: 8.3,
        genres: ['科幻', '冒险'],
        serverId: 'server_1',
        backend: MediaBackend.emby,
        thumbPath: '${host}dune.jpg',
        artPath: '${host}dune.jpg',
        durationMs: 10003000,
        viewOffsetMs: 2238000,
      );
      final episode = testMediaItem(
        id: 'home-episode',
        kind: MediaKind.episode,
        title: '正片 第2期下',
        grandparentTitle: '现在就出发',
        parentIndex: 4,
        index: 7,
        serverId: 'server_1',
        backend: MediaBackend.emby,
        thumbPath: '${host}interstellar-backdrop.jpg',
        durationMs: 4003000,
        viewOffsetMs: 2238000,
      );
      final posters = [
        movie,
        testMediaItem(
          id: 'spirited',
          title: '千与千寻',
          rating: 9.4,
          year: 2001,
          serverId: 'server_1',
          thumbPath: '${host}spirited.jpg',
        ),
        testMediaItem(
          id: 'interstellar',
          title: '星际穿越',
          rating: 9.4,
          year: 2014,
          serverId: 'server_1',
          thumbPath: '${host}interstellar.jpg',
        ),
        testMediaItem(id: 'blade', title: '银翼杀手 2049', year: 2017, serverId: 'server_1', thumbPath: '${host}blade.jpg'),
      ];
      final boundary = GlobalKey();
      await _pumpDiscoverShell(
        tester,
        isTv: false,
        dark: dark,
        size: const Size(390, 844),
        fixtureFont: true,
        clients: [
          _FakeMediaServerClient(
            name: 'Emby',
            protocol: MediaBackend.emby,
            hubs: [MediaHub(id: 'recent', title: '最近添加', type: 'movie', items: posters, more: true)],
            continueWatching: [movie, episode],
          ),
        ],
        wrap: (child) => HomeThemeScope(
          controller: controller,
          child: Builder(
            builder: (context) => RepaintBoundary(
              key: boundary,
              child: Scaffold(
                backgroundColor: HomeThemeScope.colorOf(context),
                extendBody: true,
                body: child,
                bottomNavigationBar: FusionNavigation(
                  tabs: NavigationTab.getVisibleTabs(isOffline: false),
                  selectedTab: NavigationTabId.discover,
                  onSelected: (_) {},
                ),
              ),
            ),
          ),
        ),
      );
      // The screenshot audits Dune's palette; select it explicitly now that
      // banners are sampled from the complete pool after the initial load.
      await tester.pump(const Duration(milliseconds: 200));
      final duneDot = find.byWidgetPredicate(
        (w) =>
            w is Semantics &&
            w.key is ValueKey<String> &&
            (w.key! as ValueKey<String>).value.startsWith('home-hero-dot-') &&
            w.properties.label == movie.displayTitle,
      );
      await tester.tap(duneDot);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
        if (controller.color != AmbientPaletteExtractor.defaultFallback &&
            find.byType(RawImage).evaluate().any((e) => (e.widget as RawImage).image != null)) {
          break;
        }
      }
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byType(RawImage).evaluate().any((e) => (e.widget as RawImage).image != null), isTrue);
      expect(controller.color, isNot(AmbientPaletteExtractor.defaultFallback));
      expect(find.text('DUNE · PART TWO'), findsOneWidget);
      final allLink = find.text(t.libraries.all).first;
      expect(tester.getRect(allLink).right, greaterThan(350));
      final homeTheme = Theme.of(tester.element(find.byType(FusionHomeHero).first));
      final heroBottom = tester.getRect(find.byType(FusionHomeHero).first).bottom * tester.view.devicePixelRatio;
      expect(
        heroBottom,
        closeTo(heroBottom.roundToDouble(), .000001),
        reason: 'no fractional-pixel seam below the hero',
      );
      expect(
        homeTheme.extension<HomeTypography>()!.caption.color,
        MonoPresentation.artworkTextColors(controller.color, highContrastCaption: true).caption,
      );
      expect(tester.takeException(), isNull);
      if (const bool.fromEnvironment('UPDATE_HOME_SCREENSHOTS')) {
        Future<void> capture(String suffix) async {
          final render = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await render.toImage(pixelRatio: 1);
            final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
            await File(
              'docs/fixtures/home-audit-${dark ? 'dark' : 'light'}$suffix.png',
            ).writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }

        await capture('');
        await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -450));
        await tester.pump(const Duration(milliseconds: 700));
        expect(
          find.byTooltip(t.discover.homeOptions).hitTestable(),
          findsNothing,
          reason: 'the phone artwork toolbar scrolls away with its hero',
        );
        await capture('-scrolled');
      }
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 6));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
      await tester.pump(const Duration(seconds: 1));
    });
  }

  for (final size in [const Size(390, 844), const Size(1024, 768)]) {
    testWidgets('home carousel shows the server title logo and falls back to the right title at $size', (tester) async {
      const logoUrl = 'https://home-visual.fixture/title-ok.png';
      const brokenUrl = 'https://home-visual.fixture/title-broken.png';
      final movie = testMediaItem(id: 'logo-film', title: 'A film title', clearLogoPath: logoUrl, serverId: 'server_1');
      final episode = testMediaItem(
        id: 'logo-episode',
        kind: MediaKind.episode,
        title: 'A pilot',
        grandparentTitle: 'The series',
        clearLogoPath: logoUrl,
        serverId: 'server_1',
      );
      final missing = testMediaItem(id: 'no-logo', title: 'Another title', serverId: 'server_1');
      final broken = testMediaItem(
        id: 'bad-logo',
        kind: MediaKind.episode,
        title: 'Final episode',
        grandparentTitle: 'Different series',
        clearLogoPath: brokenUrl,
        serverId: 'server_1',
      );
      await _pumpDiscoverShell(
        tester,
        isTv: false,
        size: size,
        dark: true,
        fixtureFont: true,
        clients: [
          _FakeMediaServerClient(continueWatching: [movie, episode, missing, broken], hubs: const []),
        ],
      );
      Finder hero(MediaItem item) => find.byWidgetPredicate((w) => w is FusionHomeHero && w.item.id == item.id);
      Future<Finder> select(MediaItem item) async {
        final dot = find.byWidgetPredicate(
          (w) =>
              w is Semantics && w.key.toString().contains('home-hero-dot-') && w.properties.label == item.displayTitle,
        );
        await tester.tap(dot);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 450));
        return hero(item);
      }

      for (final item in [movie, episode]) {
        final page = await select(item);
        final logo = find.descendant(of: page, matching: find.byType(ClearLogoImage));
        expect(tester.widget<ClearLogoImage>(logo).logoPath, logoUrl);
        final decoded = find.descendant(
          of: logo,
          matching: find.byWidgetPredicate((w) => w is RawImage && w.image != null),
        );
        for (var attempt = 0; attempt < 45 && decoded.evaluate().isEmpty; attempt++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(decoded, findsOneWidget);
        final pixels = tester.widget<RawImage>(decoded).image!;
        expect(pixels.width / pixels.height, closeTo(4, .05));
        expect(tester.widget<RawImage>(decoded).fit, BoxFit.contain);
        expect(
          find.descendant(
            of: page,
            matching: find.text(item.kind == MediaKind.episode ? item.grandparentTitle! : item.displayTitle),
          ),
          findsNothing,
        );
      }
      final noLogoPage = await select(missing);
      expect(find.descendant(of: noLogoPage, matching: find.byType(ClearLogoImage)), findsNothing);
      expect(find.descendant(of: noLogoPage, matching: find.text(missing.displayTitle)), findsOneWidget);
      final page = await select(broken);
      final logo = find.descendant(of: page, matching: find.byType(ClearLogoImage));
      final image = tester.widget<Image>(find.descendant(of: logo, matching: find.byType(Image)));
      Object? decodeError;
      final stream = image.image.resolve(createLocalImageConfiguration(tester.element(logo)));
      final listener = ImageStreamListener(
        (frame, _) => frame.dispose(),
        onError: (Object error, StackTrace? _) => decodeError = error,
      );
      stream.addListener(listener);
      try {
        for (var attempt = 0; attempt < 45 && decodeError == null; attempt++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(decodeError, isNotNull);
        expect(find.descendant(of: page, matching: find.text(broken.grandparentTitle!)), findsOneWidget);
      } finally {
        stream.removeListener(listener);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final (name, surface, dark) in const [
    ('dark neutral', Color(0xff202020), false),
    ('light neutral', Color(0xffededed), true),
    ('red poster', Color(0xff622a32), false),
    ('mid-luminance teal poster', Color(0xff58877f), false),
    ('light gold poster', Color(0xffead691), true),
  ]) {
    testWidgets('home resume and recently added captions stand out on $name', (tester) async {
      const artwork = 'https://home-visual.fixture/dune.jpg';
      final episode = testMediaItem(
        id: 'resume',
        kind: MediaKind.episode,
        title: 'The crossing',
        grandparentTitle: 'A series',
        parentIndex: 1,
        index: 3,
        serverId: 'server_1',
        backend: MediaBackend.emby,
        thumbPath: artwork,
        artPath: artwork,
        durationMs: 2500000,
        viewOffsetMs: 1200000,
      );
      final film = testMediaItem(
        id: 'film',
        title: 'Another film',
        genres: const ['Adventure'],
        year: 1998,
        serverId: 'server_1',
        backend: MediaBackend.emby,
        thumbPath: artwork,
        artPath: artwork,
      );
      final series = testMediaItem(
        id: 'series',
        kind: MediaKind.show,
        title: 'Another series',
        childCount: 3,
        serverId: 'server_1',
        backend: MediaBackend.emby,
        thumbPath: artwork,
        artPath: artwork,
      );
      final controller = HomeThemeController(resolve: (_) async => surface);
      addTearDown(controller.dispose);
      await _pumpDiscoverShell(
        tester,
        isTv: false,
        dark: dark,
        size: const Size(390, 844),
        wrap: (child) => HomeThemeScope(controller: controller, child: child),
        clients: [
          _FakeMediaServerClient(
            protocol: MediaBackend.emby,
            continueWatching: [episode],
            hubs: [
              MediaHub(id: 'recent', type: 'movie', title: 'Recently added', items: [film, series]),
            ],
          ),
        ],
      );
      await tester.pump(const Duration(milliseconds: 200));
      final filmDot = find.byWidgetPredicate(
        (w) => w is Semantics && w.key.toString().contains('home-hero-dot-') && w.properties.label == film.displayTitle,
      );
      await tester.tap(filmDot);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      for (var attempt = 0; attempt < 45 && controller.color != surface; attempt++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(controller.color, surface, reason: 'the home carousel delivered its decoded artwork');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      final feed = find.descendant(of: find.byType(CustomScrollView).first, matching: find.byType(Scrollable)).first;
      void checkInk(Finder text) {
        expect(text, findsOneWidget);
        final context = tester.element(text);
        expect(HomeThemeScope.colorOf(context), surface);
        final ink = tester
            .renderObject<RenderParagraph>(find.descendant(of: text, matching: find.byType(RichText)))
            .text
            .style!
            .color!;
        expect(ink, tokens(context).textMuted);
        expect(ink, Theme.of(context).extension<HomeTypography>()!.caption.color);
        final base = surface.computeLuminance() + .05;
        final caption = Color.alphaBlend(ink, surface).computeLuminance() + .05;
        final maxContrast = math.max(1.05 / base, base / .05);
        final contrast = math.max(caption / base, base / caption);
        expect(contrast, greaterThanOrEqualTo(math.min(7, maxContrast) - .000001));
        if (base < .1) expect(ink.computeLuminance(), greaterThan(.70));
        if (base > .6) expect(ink.computeLuminance(), lessThan(.03));
      }

      checkInk(find.descendant(of: find.byType(FusionHomeHero), matching: find.text('Adventure')));
      Future<void> checkCaption(MediaItem item, Finder label) async {
        final card = find.byWidgetPredicate((widget) => widget is MediaCard && widget.item == item);
        await tester.scrollUntilVisible(card, 160, scrollable: feed);
        final text = find.descendant(of: card, matching: label);
        checkInk(text);
      }

      await checkCaption(episode, find.textContaining('S1'));
      await checkCaption(film, find.text('1998'));
      await checkCaption(series, find.text(t.common.seasonCount(count: 3)));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  for (final fixture in [
    (name: 'phone-dark', dark: true, size: const Size(390, 844)),
    (name: 'phone-light', dark: false, size: const Size(390, 844)),
    (name: 'phone-narrow', dark: true, size: const Size(320, 844)),
    (name: 'tv', dark: true, size: const Size(1280, 720)),
  ]) {
    testWidgets('home first-load skeleton ${fixture.name} keeps the feed rhythm', (tester) async {
      LocaleSettings.setLocaleSync(AppLocale.zh);
      tester.view.padding = FakeViewPadding(top: fixture.name == 'tv' ? 0 : 28);
      addTearDown(tester.view.resetPadding);
      final boundary = GlobalKey();
      await _pumpDiscoverShell(
        tester,
        isTv: fixture.name == 'tv',
        dark: fixture.dark,
        size: fixture.size,
        clients: [_SplitLoadingFakeClient(continueWatching: const [], gateContinueWatching: true)],
        wrap: (child) => RepaintBoundary(key: boundary, child: child),
        settle: false,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 120));

      expect(find.byType(DiscoverLoadingSkeleton), findsOneWidget);
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(tester.takeException(), isNull);

      if (const bool.fromEnvironment('UPDATE_HOME_SCREENSHOTS')) {
        await tester.runAsync(() async {
          final render = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await render.toImage(pixelRatio: 1);
          final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
          final file = File('docs/fixtures/home-loading-${fixture.name}.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          image.dispose();
        });
      }
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('home drag blends with the finger and waits until settling to commit its page', (tester) async {
    final controller = HomeThemeController(resolve: (_) async => Colors.blue);
    addTearDown(controller.dispose);
    await _pumpDiscoverShell(
      tester,
      isTv: false,
      size: const Size(390, 844),
      clients: [
        _FakeMediaServerClient(
          hubs: const [],
          continueWatching: [
            testMediaItem(id: 'from', title: 'From', serverId: 'server_1'),
            testMediaItem(
              id: 'next',
              title: 'Next',
              serverId: 'server_1',
              artPath: 'https://home-theme-timing.fixture/next.jpg',
            ),
          ],
        ),
      ],
      wrap: (child) => HomeThemeScope(controller: controller, child: child),
    );
    final fromDot = find.byWidgetPredicate(
      (w) => w is Semantics && w.key.toString().contains('home-hero-dot-') && w.properties.label == 'From',
    );
    await tester.tap(fromDot);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    const provider = AssetImage('predecoded-next-artwork');
    final nextBackdrop = tester.widget<CyclingMediaBackdrop>(
      find
          .descendant(
            of: find.byWidgetPredicate((w) => w is FusionHomeHero && w.item.id == 'next', skipOffstage: false),
            matching: find.byType(CyclingMediaBackdrop, skipOffstage: false),
            skipOffstage: false,
          )
          .first,
    );
    nextBackdrop.onImageReady!(provider);
    await tester.pump();
    expect(controller.mediaKey, isNot('server_1:next'), reason: 'prewarming does not select the neighboring page');
    final context = tester.element(find.byType(DiscoverScreen));
    final fallback = HomeThemeScope.fallbackColorOf(context);
    final pages = tester.widget<PageView>(find.byType(PageView)).controller!;
    final position = pages.position;
    final drag = await tester.startGesture(tester.getCenter(find.byType(PageView)));
    await drag.moveBy(const Offset(-230, 0));
    await tester.pump();
    expect(
      identical(pages.position, position),
      isTrue,
      reason: 'theme updates must not replace the active scroll position',
    );
    expect(controller.mediaKey, 'server_1:from');
    expect(tester.widget<Semantics>(fromDot).properties.selected, isTrue);
    final expected = Color.lerp(fallback, Colors.blue, pages.page! - pages.page!.floor())!;
    final during = HomeThemeScope.colorOf(context);
    expect(during, expected);
    expect(during, isNot(Colors.blue));
    await tester.pump(const Duration(milliseconds: 500));
    expect(HomeThemeScope.colorOf(context), during, reason: 'holding still cannot finish the color transition');
    await drag.moveBy(const Offset(70, 0));
    await tester.pump();
    expect(HomeThemeScope.colorOf(context), Color.lerp(fallback, Colors.blue, pages.page! - pages.page!.floor()));
    expect(controller.mediaKey, 'server_1:from', reason: 'reversing across halfway does not select either page');
    await drag.moveBy(const Offset(-140, 0));
    await tester.pump();
    await drag.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump();
    expect(controller.mediaKey, 'server_1:next');
    expect(controller.color, Colors.blue);
    expect(tester.widget<Semantics>(fromDot).properties.selected, isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('ten home banners rotate, wrap both ways and pause away from Home', (tester) async {
    final items = List.generate(12, (i) => testMediaItem(id: 'banner-$i', title: 'Banner $i', serverId: 'server_1'));
    await _pumpDiscoverShell(
      tester,
      isTv: false,
      size: const Size(320, 844),
      clients: [_FakeMediaServerClient(hubs: const [], continueWatching: items)],
    );
    final pages = find.byType(PageView);
    Finder dot(int index) => find.byKey(ValueKey('home-hero-dot-$index'));
    bool selected(int index) => tester.widget<Semantics>(dot(index)).properties.selected == true;
    Future<void> finish() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
      await tester.pump();
    }

    Future<void> tick() async {
      await tester.pump(const Duration(seconds: 8));
      await finish();
    }

    await finish();
    expect(selected(0), isTrue);
    expect(dot(9), findsOneWidget);
    expect(dot(10), findsNothing);
    expect(tester.getRect(dot(9)).right, lessThanOrEqualTo(320));
    expect(tester.element(pages).read<DiscoverProvider>().onDeck, hasLength(12));

    // The artwork and title must move together within each page.
    final firstHero = find.byType(FusionHomeHero).first;
    final firstArtwork = find.descendant(of: firstHero, matching: find.byType(CyclingMediaBackdrop));
    expect(firstArtwork, findsOneWidget);
    final heroStart = tester.getTopLeft(firstHero);
    final artworkStart = tester.getTopLeft(firstArtwork);
    final swipe = await tester.startGesture(tester.getCenter(pages));
    await swipe.moveBy(const Offset(-100, 0));
    await tester.pump();
    await swipe.moveBy(const Offset(-40, 0));
    await tester.pump();
    final heroMovement = tester.getTopLeft(firstHero) - heroStart;
    final artworkMovement = tester.getTopLeft(firstArtwork) - artworkStart;
    expect(heroMovement.dx, lessThan(-20));
    expect(artworkMovement, heroMovement);
    await swipe.cancel();
    await finish();
    await tester.tap(dot(0));
    await finish();

    await tester.drag(pages, const Offset(300, 0));
    await finish();
    expect(selected(9), isTrue, reason: 'right swipe from the first reaches the last');
    await tester.drag(pages, const Offset(-300, 0));
    await finish();
    expect(selected(0), isTrue, reason: 'left swipe from the last returns to the first');
    final held = await tester.startGesture(tester.getCenter(pages));
    await tick();
    expect(selected(0), isTrue, reason: 'a finger resting on the artwork pauses the clock');
    await held.cancel();
    await finish();
    await tick();
    expect(selected(1), isTrue);
    await tester.tap(dot(9));
    await finish();
    expect(selected(9), isTrue);
    await tick();
    expect(selected(0), isTrue, reason: 'the timer crosses the same seam as a swipe');

    final tab = tester.state(find.byType(DiscoverScreen)) as TabVisibilityAware;
    tab.onTabHidden();
    await tick();
    expect(selected(0), isTrue);
    tab.onTabShown();
    await tick();
    expect(selected(1), isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tick();
    expect(selected(1), isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tick();
    expect(selected(2), isTrue);

    tester.widget<Semantics>(dot(2)).properties.customSemanticsActions!.values.single();
    await finish();
    await tick();
    expect(selected(2), isTrue);
    tester.widget<Semantics>(dot(2)).properties.customSemanticsActions!.values.single();
    await finish();
    await tick();
    expect(selected(3), isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('home prepares the adjacent artwork and logos before the first swipe', (tester) async {
    final items = List.generate(
      4,
      (i) => testMediaItem(
        id: 'prepared-banner-$i',
        title: 'Prepared banner $i',
        serverId: 'server_1',
        artPath: 'https://home-visual.fixture/interstellar-backdrop.jpg',
        clearLogoPath: 'https://home-visual.fixture/title-ok.png',
      ),
    );
    await _pumpDiscoverShell(
      tester,
      isTv: false,
      size: const Size(390, 844),
      clients: [_FakeMediaServerClient(hubs: const [], continueWatching: items)],
    );
    await tester.pump();
    for (final index in [3, 0, 1]) {
      final title = tester.widget<Semantics>(find.byKey(ValueKey('home-hero-dot-$index'))).properties.label;
      final hero = find.byWidgetPredicate(
        (w) => w is FusionHomeHero && w.item.displayTitle == title,
        skipOffstage: false,
      );
      expect(hero, findsOneWidget, reason: 'both swipe destinations are prepared while idle');
      final decoded = find.descendant(
        of: hero,
        matching: find.byWidgetPredicate((w) => w is RawImage && w.image != null, skipOffstage: false),
        skipOffstage: false,
      );
      for (var attempt = 0; attempt < 45 && decoded.evaluate().length < 2; attempt++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(decoded, findsNWidgets(2), reason: 'artwork and title logo decode before dragging');
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('home swipes through the loop boundary without clamping or a page jump', (tester) async {
    final items = List.generate(10, (i) => testMediaItem(id: 'continuous-$i', serverId: 'server_1'));
    await _pumpDiscoverShell(
      tester,
      isTv: false,
      size: const Size(320, 844),
      clients: [_FakeMediaServerClient(hubs: const [], continueWatching: items)],
    );
    await tester.pump();
    final pages = find.byType(PageView);
    final controller = tester.widget<PageView>(pages).controller!;
    final initialPage = controller.page!;
    final positions = <double>[];
    void record() => positions.add(controller.page!);
    controller.addListener(record);
    final drag = await tester.startGesture(tester.getCenter(pages));
    await drag.moveBy(const Offset(30, 0));
    await tester.pump(const Duration(milliseconds: 16));
    for (var i = 0; i < 40; i++) {
      await drag.moveBy(const Offset(16, 0));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(controller.page, lessThan(initialPage - 2), reason: 'the first/last seam has no physical stop');
    await drag.up();
    for (var i = 0; i < 50; i++) {
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(controller.page, closeTo(initialPage - 2, .001));
    expect(tester.widget<Semantics>(find.byKey(const ValueKey('home-hero-dot-8'))).properties.selected, isTrue);
    for (var i = 1; i < positions.length; i++) {
      expect((positions[i] - positions[i - 1]).abs(), lessThan(.25), reason: 'no idle teleport at the seam');
    }
    controller.removeListener(record);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('home auto-slide has intermediate frames and can be taken over by a finger', (tester) async {
    final items = List.generate(
      4,
      (i) => testMediaItem(
        id: 'animated-$i',
        serverId: 'server_1',
        artPath: 'https://home-visual.fixture/${['dune', 'interstellar', 'spirited', 'blade'][i]}.jpg',
        clearLogoPath: 'https://home-visual.fixture/title-ok.png',
      ),
    );
    final boundary = GlobalKey();
    await _pumpDiscoverShell(
      tester,
      isTv: false,
      size: const Size(390, 844),
      clients: [_FakeMediaServerClient(hubs: const [], continueWatching: items)],
      wrap: (child) => RepaintBoundary(key: boundary, child: child),
    );
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
      await tester.pump(const Duration(milliseconds: 16));
    }
    final pages = find.byType(PageView);
    final controller = tester.widget<PageView>(pages).controller!;
    final start = controller.page!;
    await captureTablet(tester, find.byKey(boundary), 'phone-carousel-before');
    await tester.pump(const Duration(seconds: 8));
    await tester.pump(const Duration(milliseconds: 120));
    expect(controller.page, inExclusiveRange(start, start + 1));
    await captureTablet(tester, find.byKey(boundary), 'phone-carousel-moving');
    final drag = await tester.startGesture(tester.getCenter(pages));
    final held = controller.page!;
    await tester.pump(const Duration(milliseconds: 100));
    expect(controller.page, held, reason: 'touch immediately stops automatic motion');
    await drag.moveBy(const Offset(35, 0));
    await tester.pump(const Duration(milliseconds: 16));
    await drag.moveBy(const Offset(80, 0));
    await tester.pump(const Duration(milliseconds: 16));
    expect(controller.page, lessThan(held));
    await drag.up();
    final released = controller.page!;
    await tester.pump(const Duration(milliseconds: 16));
    expect(controller.page, isNot(closeTo(controller.page!.roundToDouble(), .001)));
    expect((controller.page! - released).abs(), lessThan(.2), reason: 'release settles with animation');
    await tester.pump(const Duration(milliseconds: 900));
    expect(controller.page, closeTo(controller.page!.roundToDouble(), .001));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('tapping the selected dot during a transition animates back instead of snapping', (tester) async {
    await _pumpDiscoverShell(
      tester,
      isTv: false,
      size: const Size(390, 844),
      clients: [
        _FakeMediaServerClient(
          hubs: const [],
          continueWatching: List.generate(4, (i) => testMediaItem(id: 'retarget-$i', serverId: 'server_1')),
        ),
      ],
    );
    final controller = tester.widget<PageView>(find.byType(PageView)).controller!;
    final start = controller.page!;
    await tester.pump(const Duration(seconds: 8));
    await tester.pump(const Duration(milliseconds: 120));
    final turning = controller.page!;
    expect(turning, inExclusiveRange(start, start + .5));
    await tester.tap(find.byKey(const ValueKey('home-hero-dot-0')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(controller.page, inExclusiveRange(start, turning));
    await tester.pump(const Duration(milliseconds: 700));
    expect(controller.page, start);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('accessible navigation pauses automatic rotation while manual switches still animate', (tester) async {
    await _pumpDiscoverShell(
      tester,
      isTv: false,
      size: const Size(390, 844),
      clients: [
        _FakeMediaServerClient(
          hubs: const [],
          continueWatching: List.generate(4, (i) => testMediaItem(id: 'accessible-$i', serverId: 'server_1')),
        ),
      ],
      wrap: (child) => Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(accessibleNavigation: true, disableAnimations: false),
          child: child,
        ),
      ),
    );
    final controller = tester.widget<PageView>(find.byType(PageView)).controller!;
    final start = controller.page!;
    await tester.pump(const Duration(seconds: 18));
    expect(controller.page, start);
    await tester.tap(find.byKey(const ValueKey('home-hero-dot-1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    expect(controller.page, inExclusiveRange(start, start + 1));
    await tester.pump(const Duration(milliseconds: 700));
    expect(controller.page, start + 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final single in [false, true]) {
    testWidgets('home carousel stays still for ${single ? 'one banner' : 'reduced motion'}', (tester) async {
      final items = List.generate(
        single ? 1 : 3,
        (i) => testMediaItem(id: 'banner-$i', title: 'Banner $i', serverId: 'server_1'),
      );
      await _pumpDiscoverShell(
        tester,
        isTv: false,
        size: const Size(390, 844),
        clients: [_FakeMediaServerClient(hubs: const [], continueWatching: items)],
        wrap: (child) => Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: !single),
            child: child,
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 18));
      await tester.pump(const Duration(milliseconds: 700));
      Semantics dot(int index) => tester.widget<Semantics>(find.byKey(ValueKey('home-hero-dot-$index')));
      expect(dot(0).properties.selected, isTrue);
      expect(dot(0).properties.customSemanticsActions, isNull);
      if (!single) {
        await tester.tap(find.byKey(const ValueKey('home-hero-dot-2')));
        await tester.pump();
        expect(dot(2).properties.selected, isTrue);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('home options forwards the actual button bounds to its menu', (tester) async {
    Rect? anchor;
    await _pumpDiscoverShell(
      tester,
      isTv: false,
      size: const Size(390, 844),
      openNavigation: ([rect]) => anchor = rect,
    );
    final button = find.widgetWithIcon(IconButton, Symbols.more_horiz_rounded);
    final bounds = tester.getRect(button);
    await tester.tap(button);
    expect(anchor, bounds);
    expect(find.byTooltip(t.discover.homeOptions), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('returning from light settings restores status icons over the home artwork', (tester) async {
    await _pumpDiscoverShell(tester, isTv: false, dark: false, size: const Size(390, 844));
    Brightness? statusIcons() => tester.binding.renderViews.single.debugLayer!
        .find<SystemUiOverlayStyle>(Offset(tester.view.physicalSize.width / 2, 1))
        ?.statusBarIconBrightness;
    expect(statusIcons(), Brightness.light);
    final navigator = Navigator.of(tester.element(find.byType(DiscoverScreen)));
    unawaited(
      navigator.push<void>(MaterialPageRoute(builder: (_) => const SettingsAppearance(child: SizedBox.expand()))),
    );
    await tester.pumpAndSettle();
    expect(statusIcons(), Brightness.dark);
    navigator.pop();
    await tester.pumpAndSettle();
    expect(statusIcons(), Brightness.light);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final dark in [false, true]) {
    testWidgets('home secondary text uses the high-contrast caption on its ${dark ? 'dark' : 'light'} surface', (
      tester,
    ) async {
      await _pumpDiscoverShell(tester, isTv: false, dark: dark, size: const Size(390, 844));
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1600));
      await tester.pump(const Duration(milliseconds: 700));
      final subtitle = tester.widget<Text>(find.text(t.discover.togetherBannerDescription));
      final context = tester.element(find.text(t.discover.togetherBannerDescription));
      expect(subtitle.style!.color, Theme.of(context).extension<HomeTypography>()!.caption.color);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('recommendation banners and page survive re-entry; only manual refresh rerolls', (tester) async {
    final items = List.generate(
      24,
      (i) => testMediaItem(id: 'recommendation-$i', title: 'Recommendation $i', serverId: 'server_1'),
    );
    final client = _FakeMediaServerClient(
      continueWatching: const [],
      hubs: [MediaHub(id: 'recent', title: 'Recent', items: items, type: 'movie')],
    );
    await _pumpDiscoverShell(tester, isTv: false, size: const Size(390, 844), clients: [client]);
    await tester.pump(const Duration(milliseconds: 200));
    List<String> labels() =>
        List.generate(10, (i) => tester.widget<Semantics>(find.byKey(ValueKey('home-hero-dot-$i'))).properties.label!);
    final first = labels();
    final provider = tester.element(find.byType(DiscoverScreen)).read<DiscoverProvider>();
    expect(provider.onDeck, isEmpty, reason: 'recommendations also supply banners when Continue Watching is empty');
    await provider.refreshContinueWatching();
    await tester.pump(const Duration(milliseconds: 100));
    expect(labels(), first);
    await tester.tap(find.byKey(const ValueKey('home-hero-dot-1')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    final calls = (client.hubCalls, client.onDeckCalls);
    final state = tester.state(find.byType(DiscoverScreen)) as TabVisibilityAware;
    state.onTabHidden();
    state.onTabShown();
    await tester.pump(const Duration(milliseconds: 100));
    final second = labels();
    expect(second, first);
    expect(tester.widget<Semantics>(find.byKey(const ValueKey('home-hero-dot-1'))).properties.selected, isTrue);
    (tester.state(find.byType(DiscoverScreen)) as Refreshable).refresh();
    await tester.pump(const Duration(milliseconds: 100));
    expect(labels(), first);
    expect((client.hubCalls, client.onDeckCalls), calls, reason: 'returning or reselecting Home performs no requests');
    (tester.state(find.byType(DiscoverScreen)) as ManualRefreshable).manualRefresh();
    await tester.pump(const Duration(milliseconds: 100));
    expect(labels().toSet().intersection(second.toSet()), isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('background cache updates fill the banner pool after a drag without changing the visible selection', (
    tester,
  ) async {
    final items = List.generate(8, (i) => testMediaItem(id: 'warm-$i', title: 'Warm $i', serverId: 'server_1'));
    final client = _FakeMediaServerClient(continueWatching: items.take(3).toList(), hubs: const []);
    await _pumpDiscoverShell(tester, isTv: false, size: const Size(390, 844), clients: [client]);
    final pages = find.byType(PageView);
    final provider = tester.element(find.byType(DiscoverScreen)).read<DiscoverProvider>();
    final drag = await tester.startGesture(tester.getCenter(pages));
    await drag.moveBy(const Offset(-90, 0));
    await tester.pump(const Duration(milliseconds: 16));
    final controller = tester.widget<PageView>(pages).controller!;
    final held = controller.page!;
    client.continueWatching = items;
    await provider.refreshContinueWatching();
    expect(provider.onDeck, hasLength(8));
    await tester.pump(const Duration(milliseconds: 16));
    expect(
      find.byKey(const ValueKey('home-hero-dot-3')),
      findsNothing,
      reason: 'new data does not remap a page sequence underneath an active finger',
    );
    expect(controller.page, held);
    await drag.moveBy(const Offset(-90, 0));
    await tester.pump(const Duration(milliseconds: 16));
    expect(controller.page, greaterThan(held), reason: 'the original drag remains attached');
    await drag.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.pump();
    expect(find.byKey(const ValueKey('home-hero-dot-7')), findsOneWidget);
    final selected = tester
        .widgetList<Semantics>(
          find.byWidgetPredicate(
            (w) => w is Semantics && w.key.toString().contains('home-hero-dot-') && w.properties.selected == true,
          ),
        )
        .single;
    final visible = tester.widgetList<FusionHomeHero>(find.byType(FusionHomeHero)).single;
    expect(
      visible.item.displayTitle,
      selected.properties.label,
      reason: 'rebasing a longer pool preserves the selected artwork and indicator',
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final navigated in [false, true]) {
    testWidgets(
      'cold-start recommendations ${navigated ? 'preserve an active swipe' : 'supply the final random pool'}',
      (tester) async {
        final resume = List.generate(
          8,
          (i) => testMediaItem(id: 'resume-$i', title: 'Resume $i', serverId: 'server_1'),
        );
        final recommendations = List.generate(
          12,
          (i) => testMediaItem(id: 'fresh-$i', title: 'Fresh $i', serverId: 'server_1'),
        );
        final client = _SplitLoadingFakeClient(continueWatching: resume);
        await _pumpDiscoverShell(
          tester,
          isTv: false,
          size: const Size(390, 844),
          clients: [client],
          settle: false,
          heroRandom: math.Random(9),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        List<String> labels() => List.generate(
          4,
          (i) => tester.widget<Semantics>(find.byKey(ValueKey('home-hero-dot-$i'))).properties.label!,
        );
        final initial = labels();
        if (navigated) {
          await tester.drag(find.byType(PageView), const Offset(-300, 0));
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 600));
          await tester.pump();
        }
        client._hubGate.complete([MediaHub(id: 'recent', title: 'Recent', items: recommendations, type: 'movie')]);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));
        if (navigated) {
          expect(labels(), initial);
          expect(tester.widget<Semantics>(find.byKey(const ValueKey('home-hero-dot-1'))).properties.selected, isTrue);
        } else {
          expect(labels().toSet().intersection(initial.toSet()), isEmpty);
          expect(labels().any((label) => label.startsWith('Fresh')), isTrue);
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }

  for (final tv in [false, true]) {
    testWidgets('prepared ${tv ? 'TV' : 'phone'} home mounts without another fetch or full loading screen', (
      tester,
    ) async {
      final item = testMediaItem(id: 'prepared', title: 'Ready home', serverId: 'server_1');
      final client = _FakeMediaServerClient(
        continueWatching: [item],
        hubs: [
          MediaHub(id: 'ready', title: 'Ready', items: [item], type: 'movie'),
        ],
      );
      await _pumpDiscoverShell(tester, isTv: tv, clients: [client], prepareHomeBeforeMount: true);
      await tester.pump();
      await tester.pump();
      expect(find.byType(DiscoverLoadingSkeleton), findsNothing);
      expect(client.hubCalls, 1);
      expect(client.onDeckCalls, 1);
      final state = tester.state(find.byType(DiscoverScreen)) as FullRefreshable;
      state.primeRefresh();
      await tester.pump();
      expect(client.hubCalls, 1);
      expect(client.onDeckCalls, 1);
      expect(FocusManager.instance.primaryFocus?.debugLabel, tv ? 'tv_browse_rail' : 'hero_section');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('Continue Watching uses alternate series artwork or a wide Velo placeholder for missing thumbnails', (
    tester,
  ) async {
    await (await SettingsService.getInstance()).write(SettingsService.showHeroSection, false);
    final withoutThumb = testMediaItem(
      id: 'no-thumb',
      kind: MediaKind.episode,
      serverId: 'server_1',
      grandparentArtPath: 'https://home-visual.fixture/interstellar-backdrop.jpg',
    );
    final withoutArt = testMediaItem(id: 'no-art', kind: MediaKind.movie, serverId: 'server_1');
    await _pumpDiscoverShell(
      tester,
      isTv: false,
      size: const Size(390, 844),
      clients: [
        _FakeMediaServerClient(hubs: const [], continueWatching: [withoutThumb, withoutArt]),
      ],
    );
    Finder card(MediaItem item) => find.byWidgetPredicate((widget) => widget is MediaCard && widget.item == item);
    expect(
      find.descendant(
        of: card(withoutThumb),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is OptimizedMediaImage &&
              widget.imagePath == 'https://home-visual.fixture/interstellar-backdrop.jpg',
        ),
      ),
      findsOneWidget,
    );
    final artwork = find.descendant(of: card(withoutArt), matching: find.byType(OptimizedMediaImage));
    final placeholder = find.descendant(of: artwork, matching: find.byType(SvgPicture));
    expect(placeholder, findsOneWidget);
    final loader = tester.widget<SvgPicture>(placeholder).bytesLoader as SvgAssetLoader;
    expect(loader.assetName, 'assets/velo_placeholder_wide.svg');
    expect(tester.getSize(placeholder).isEmpty, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final resume in [true, false]) {
    testWidgets('Emby phone carousel leads directly to the ${resume ? 'resume' : 'library'} shelf', (tester) async {
      LocaleSettings.setLocaleSync(AppLocale.zh);
      const library = MediaLibrary(id: 'shows', title: '动漫', backend: MediaBackend.emby, serverId: 'server_1');
      const host = 'https://home-visual.fixture/';
      final episode = testMediaItem(
        backend: MediaBackend.emby,
        serverId: 'server_1',
        id: 'episode',
        kind: MediaKind.episode,
        title: '第 9 集',
        grandparentTitle: '后会友期',
        parentIndex: 1,
        index: 9,
        thumbPath: '${host}unavailable-still.jpg',
        grandparentBackdropPaths: ['${host}unavailable-backdrop.jpg', '${host}interstellar-backdrop.jpg'],
        durationMs: 4121000,
        viewOffsetMs: 1254000,
      );
      final movie = testMediaItem(
        backend: MediaBackend.emby,
        serverId: 'server_1',
        id: 'movie',
        title: '剧场版',
        thumbPath: '${host}spirited.jpg',
        artPath: '${host}dune.jpg',
      );
      final controller = HomeThemeController(resolve: (_) async => const Color(0xff47716b));
      addTearDown(controller.dispose);
      final boundary = GlobalKey();
      await _pumpDiscoverShell(
        tester,
        isTv: false,
        size: const Size(390, 844),
        dark: false,
        fixtureFont: true,
        wrap: (child) => HomeThemeScope(
          controller: controller,
          child: RepaintBoundary(key: boundary, child: child),
        ),
        clients: [
          _FakeMediaServerClient(
            protocol: MediaBackend.emby,
            libraries: [library],
            continueWatching: resume ? [episode] : [],
            hubs: [
              MediaHub(id: 'library.shows.latest', type: 'movie', title: '动漫 中最近添加', items: [movie]),
            ],
          ),
        ],
      );
      final context = tester.element(find.byType(DiscoverScreen));
      final libraries = context.read<LibrariesProvider>()
        ..initialize(context.read<MultiServerProvider>().aggregationService);
      await libraries.loadLibraries();
      await tester.pump();
      expect(find.text('动漫'), findsNothing);
      final firstShelf = find.byType(HubSection).first;
      expect(tester.widget<HubSection>(firstShelf).isInContinueWatching, resume);
      expect(tester.getTopLeft(firstShelf).dy, closeTo(tester.getBottomLeft(find.byType(FusionHomeHero).first).dy, 1));
      if (resume) {
        // Use the scrolled phone viewport where the user sees the carousel tail and both home shelves.
        await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -250));
        final card = find.byWidgetPredicate((w) => w is MediaCard && w.item == episode);
        final artwork = find.descendant(
          of: card,
          matching: find.byWidgetPredicate((w) => w is RawImage && w.image != null),
        );
        for (var attempt = 0; attempt < 45 && artwork.evaluate().isEmpty; attempt++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 25)));
          await tester.pump(const Duration(milliseconds: 100));
        }
        expect(artwork, findsOneWidget, reason: 'the second series backdrop must decode after both stale URLs fail');
        await tester.pump(const Duration(milliseconds: 700));
        const capture = String.fromEnvironment('HOME_FEED_CAPTURE');
        if (capture.isNotEmpty) {
          final render = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          await tester.runAsync(() async {
            final image = await render.toImage();
            final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
            await File(capture).writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('TV source menu opens every visible library including empty custom libraries', (tester) async {
    final settings = await SettingsService.getInstance();
    await settings.write(SettingsService.showHeroSection, false);
    MediaLibrary library(String id, String name, String server, {bool hidden = false}) => MediaLibrary(
      id: id,
      title: name,
      serverId: server,
      serverName: server,
      backend: MediaBackend.plex,
      hidden: hidden,
    );
    final variety = library('1', '综艺', 'server_1');
    final second = library('1', '综艺', 'other');
    final empty = library('2', '空库', 'server_1');
    final unnamed = library('5', '  ', 'server_1');
    final hidden = library('3', '隐藏库', 'server_1', hidden: true);
    final userHidden = library('4', '自定义隐藏', 'server_1');
    final clients = [
      _FakeMediaServerClient(
        libraries: [variety, empty, hidden, userHidden, unnamed],
        hubs: [
          MediaHub(
            id: 'library.1.recent',
            title: '综艺最近添加',
            serverId: 'server_1',
            type: 'mixed',
            items: [testMediaItem(id: 'show', kind: MediaKind.show, serverId: 'server_1')],
          ),
          MediaHub(id: 'empty-shelf', title: '空栏目', type: 'movie', serverId: 'server_1', items: []),
        ],
      ),
      _FakeMediaServerClient(id: 'other', name: 'Other source', libraries: [second], hubs: const []),
    ];
    String? opened;
    await _pumpDiscoverShell(
      tester,
      isTv: true,
      size: const Size(1280, 720),
      clients: clients,
      dark: false,
      wrap: (screen) => MainScreenFocusScope(
        focusSidebar: () {},
        selectLibrary: (key) => opened = key,
        sideNavigationWidth: 0,
        hasTopNavigation: true,
        child: screen,
      ),
    );
    final context = tester.element(find.byType(DiscoverScreen));
    final catalog = context.read<LibrariesProvider>()
      ..initialize(context.read<MultiServerProvider>().aggregationService);
    await context.read<HiddenLibrariesProvider>().hideLibrary(userHidden.globalKey);
    await catalog.loadLibraries();
    await tester.pump();
    await tester.tap(find.byTooltip(t.libraries.allSources));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('${t.libraries.fallbackTitle} · server_1'), findsOneWidget);
    expect(find.text('综艺 · server_1'), findsOneWidget);
    expect(find.text('综艺 · other'), findsOneWidget);
    expect(find.text('空库 · server_1'), findsOneWidget);
    expect(find.textContaining('隐藏'), findsNothing);
    final target = find.text('空库 · server_1');
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pump(const Duration(milliseconds: 300));
    expect(opened, empty.globalKey);
    await tester.tap(find.byTooltip(t.libraries.allSources));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Other source').last);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip(t.libraries.allSources));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('综艺'), findsOneWidget);
    expect(find.textContaining('空库'), findsNothing);
    await tester.tap(find.text('综艺'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(opened, second.globalKey);
    await tester.pumpWidget(const SizedBox());
  });

  for (final tv in [false, true]) {
    testWidgets('home source menu selects a specific same-server account (TV: $tv)', (tester) async {
      final accounts = _MenuAccountFixture();
      final binder = _MenuAccountBinder();
      addTearDown(accounts.dispose);
      await _pumpDiscoverShell(
        tester,
        isTv: tv,
        size: tv ? const Size(1280, 720) : const Size(390, 844),
        wrap: (screen) => MultiProvider(
          providers: [
            ChangeNotifierProvider<ActiveProfileProvider>.value(value: accounts),
            Provider<ActiveProfileBinder>.value(value: binder),
          ],
          child: MainScreenFocusScope(
            focusSidebar: () {},
            sideNavigationWidth: 0,
            hasTopNavigation: true,
            child: screen,
          ),
        ),
      );
      await tester.tap(find.byTooltip(t.libraries.allSources));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.text('Family · Alice'), findsOneWidget);
      final bob = find.text('Family · Bob');
      expect(bob, findsOneWidget);
      if (tv) {
        Focus.of(tester.element(find.text('Family · Alice'))).requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        expect(Focus.of(tester.element(bob)).hasPrimaryFocus, isTrue);
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
      } else {
        final tile = find.ancestor(of: bob, matching: find.byType(GestureDetector)).first;
        await tester.ensureVisible(tile);
        await tester.tap(tile);
      }
      await tester.pump(const Duration(milliseconds: 300));
      expect(binder.selected, ('household', 'machine/Bob'));
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('home source selector uses actual protocol logos and filters the loaded hero', (tester) async {
    final settings = await SettingsService.getInstance();
    await settings.write(SettingsService.showHeroSection, true);
    final plex = _FakeMediaServerClient(
      hubs: const [],
      continueWatching: [testMediaItem(title: 'Plex fixture', serverId: 'server_1')],
    );
    final emby = _FakeMediaServerClient(
      id: 'emby-server',
      name: 'Emby living room',
      protocol: MediaBackend.emby,
      hubs: const [],
      continueWatching: [testMediaItem(title: 'Emby fixture', serverId: 'emby-server', backend: MediaBackend.emby)],
    );
    await _pumpDiscoverShell(tester, isTv: false, clients: [plex, emby], size: const Size(390, 844));
    await tester.tap(find.byTooltip(t.libraries.allSources));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Emby living room'), findsOneWidget);
    expect(
      tester.widgetList<BackendBadge>(find.byType(BackendBadge)).any((b) => b.backend == MediaBackend.emby),
      isTrue,
    );
    await tester.tap(find.text('Emby living room'));
    await tester.pump(const Duration(milliseconds: 300));
    final heroes = tester.widgetList<FusionHomeHero>(find.byType(FusionHomeHero));
    expect(heroes, isNotEmpty);
    expect(heroes.every((hero) => hero.item.serverId == 'emby-server'), isTrue);
    expect(find.text('Emby living room'), findsOneWidget);
    expect(find.byIcon(Symbols.arrow_back_ios_rounded), findsNothing);
    expect(find.byIcon(Symbols.arrow_forward_ios_rounded), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final kind in [MediaKind.show, MediaKind.season]) {
    testWidgets('real home hero $kind exposes one details action and no container playback', (tester) async {
      final settings = await SettingsService.getInstance();
      await settings.write(SettingsService.showHeroSection, true);
      final container = testMediaItem(
        id: 'container-${kind.name}',
        kind: kind,
        title: 'Container hero',
        serverId: 'server_1',
      );
      await _pumpDiscoverShell(
        tester,
        isTv: false,
        size: const Size(390, 844),
        clients: [
          _FakeMediaServerClient(hubs: const [], continueWatching: [container]),
        ],
      );
      final hero = tester.widget<FusionHomeHero>(find.byType(FusionHomeHero).first);
      expect(hero.item.id, container.id);
      expect(hero.detailsButton, isNull, reason: 'container primary already opens details; do not duplicate it');
      final action = find.descendant(
        of: find.byType(FusionHomeHero).first,
        matching: find.byType(HomeHeroPrimaryButton),
      );
      expect(action, findsNothing);
      expect(hero.playButton, isNull);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('on-deck hero replaces the first-load skeleton before hubs finish', (tester) async {
    final item = testMediaItem(
      id: 'early-hero',
      backend: MediaBackend.plex,
      kind: MediaKind.movie,
      title: 'Early hero',
      serverId: 'server_1',
      serverName: 'Server',
    );
    final client = _SplitLoadingFakeClient(continueWatching: [item]);
    await _pumpDiscoverShell(tester, isTv: false, size: const Size(390, 844), clients: [client], settle: false);

    // The first provider pass sets both legs loading, but the on-deck future
    // resolves immediately while the hub future is still gated.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(DiscoverLoadingSkeleton), findsNothing);
    expect(find.byType(FusionHomeHero), findsOneWidget);
    expect(find.byType(HubSection), findsOneWidget);

    await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -600));
    await tester.pump();

    expect(find.byType(DiscoverHubLoadingSkeleton), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('TV keeps Continue Watching visible while recommendation hubs finish', (tester) async {
    final item = testMediaItem(
      id: 'early-tv-hero',
      backend: MediaBackend.plex,
      kind: MediaKind.movie,
      title: 'Early TV hero',
      serverId: 'server_1',
      serverName: 'Server',
    );
    final client = _SplitLoadingFakeClient(continueWatching: [item]);
    await _pumpDiscoverShell(tester, isTv: true, size: const Size(1280, 720), clients: [client], settle: false);

    // The first provider pass sets both legs loading, but the on-deck future
    // resolves immediately while the hub future is still gated.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.byType(DiscoverLoadingSkeleton), findsNothing);
    expect(find.byType(TvBrowseRail), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('TV tab focus returns to discover browse rail instead of reload action', (tester) async {
    final settings = await SettingsService.getInstance();
    await settings.write(SettingsService.libraryDensity, LibraryDensity.max);
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    final item = testMediaItem(
      id: 'movie_1',
      backend: MediaBackend.plex,
      kind: MediaKind.movie,
      title: 'Movie 1',
      serverId: 'server_1',
      serverName: 'Server',
    );
    final hub = MediaHub(
      id: 'hub_1',
      title: 'Recommended',
      type: 'movie',
      items: [
        item,
        item.copyWith(id: 'movie_2', title: 'Movie 2'),
      ],
      size: 2,
    );
    final client = _FakeMediaServerClient(hubs: [hub]);
    final manager = MultiServerManager()..debugRegisterClientForTesting(client);
    final multiServerProvider = testMultiServerProvider(manager);
    final hiddenLibrariesProvider = HiddenLibrariesProvider();
    final librariesProvider = LibrariesProvider();
    final watchTogetherProvider = WatchTogetherProvider();
    final companionRemoteProvider = CompanionRemoteProvider();

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final profileRegistry = _FakeProfileRegistry(db);
    final connectionRegistry = _FakeConnectionRegistry(db);
    final profileConnectionRegistry = _FakeProfileConnectionRegistry(db);
    final storage = await StorageService.getInstance();
    final plexHome = PlexHomeService(
      connections: connectionRegistry,
      profileConnections: profileConnectionRegistry,
      storage: storage,
      plexHomeUserFetcher: (_) async => const [],
    );
    final activeProfileProvider = ActiveProfileProvider(
      registry: profileRegistry,
      plexHome: plexHome,
      connections: connectionRegistry,
      profileConnections: profileConnectionRegistry,
      storage: storage,
    );
    final discoverProvider = DiscoverProvider(
      multiServerProvider,
      hiddenLibrariesProvider,
      librariesProvider,
      profileId: null,
      isProfileBinding: () => activeProfileProvider.isBinding,
    );
    final discoverKey = GlobalKey<State<DiscoverScreen>>();
    const targetSidebarOffset = SideNavigationRailState.expandedWidth;
    const currentForegroundLeft = 120.0;
    const foregroundWidth = 1280 - SideNavigationRailState.tvCollapsedWidth;

    addTearDown(() async {
      discoverProvider.dispose();
      activeProfileProvider.dispose();
      companionRemoteProvider.dispose();
      watchTogetherProvider.dispose();
      librariesProvider.dispose();
      hiddenLibrariesProvider.dispose();
      multiServerProvider.dispose();
      await plexHome.dispose();
      await db.close();
    });

    await tester.pumpWidget(
      TranslationProvider(
        child: MultiProvider(
          providers: [
            ChangeNotifierProvider<MultiServerProvider>.value(value: multiServerProvider),
            ChangeNotifierProvider<HiddenLibrariesProvider>.value(value: hiddenLibrariesProvider),
            ChangeNotifierProvider<LibrariesProvider>.value(value: librariesProvider),
            ChangeNotifierProvider<WatchTogetherProvider>.value(value: watchTogetherProvider),
            ChangeNotifierProvider<CompanionRemoteProvider>.value(value: companionRemoteProvider),
            ChangeNotifierProvider<ActiveProfileProvider>.value(value: activeProfileProvider),
            ChangeNotifierProvider<DiscoverProvider>.value(value: discoverProvider),
          ],
          child: MaterialApp(
            theme: monoTheme(dark: true),
            home: MainScreenFocusScope(
              hasTopNavigation: true,
              focusSidebar: () {},
              sideNavigationWidth: targetSidebarOffset,
              reservedSideNavigationWidth: SideNavigationRailState.tvCollapsedWidth,
              foregroundLeft: currentForegroundLeft,
              foregroundWidth: foregroundWidth,
              viewportWidth: 1280,
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                  width: foregroundWidth,
                  height: 720,
                  child: DiscoverScreen(key: discoverKey),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
    expect(find.byType(TvBrowseRail), findsOneWidget);

    final scale = TvLayoutConstants.scaleForSize(const Size(1280, 720));
    final spotlightLeft = (24 * scale).clamp(18.0, 40.0).toDouble();
    final spotlightBackground = tester.widget<TvSpotlightBackground>(find.byType(TvSpotlightBackground));
    expect(spotlightBackground.contentLeft, closeTo(spotlightLeft + currentForegroundLeft, 0.001));

    final railHeight = TvBrowseRailLayout.estimateHeight(
      size: const Size(foregroundWidth, 720),
      hubs: [hub],
      density: LibraryDensity.max,
      episodePosterMode: settings.read(SettingsService.episodePosterMode),
      fullCardLayout: settings.read(SettingsService.tvFullCardLayout),
      tallPosterScale: TvBrowseRailLayout.compactTallPosterScale,
      minLabelHeight: MediaCard.gridLabelHeight(tester.element(find.byType(TvBrowseRail))),
    );
    final minimumSpotlightBottom = railHeight + (8 * scale);
    final baseSpotlightBottom = (720 * 0.48).clamp(160.0, 820.0).toDouble();
    final desiredSpotlightBottom = minimumSpotlightBottom > baseSpotlightBottom
        ? minimumSpotlightBottom
        : baseSpotlightBottom;
    final maxSpotlightBottom = (720 - ((720 * 0.075).clamp(64.0 * scale, 120.0 * scale)) - (96 * scale))
        .clamp(0.0, double.infinity)
        .toDouble();
    final expectedSpotlightBottom = desiredSpotlightBottom > maxSpotlightBottom
        ? maxSpotlightBottom
        : desiredSpotlightBottom;
    expect(spotlightBackground.contentBottom, closeTo(expectedSpotlightBottom, 0.001));

    // The rail no longer receives the bleed via constructor (a per-flip param
    // would rebuild the whole rail); its bleed layer reads the scope's
    // sideNavigationWidth itself. Assert the rendered bleed position instead.
    final browseRail = tester.widget<TvBrowseRail>(find.byType(TvBrowseRail));
    expect(browseRail.backgroundBleedLeft, isNull);
    final railBleedPositions = tester
        .widgetList<Positioned>(find.descendant(of: find.byType(TvBrowseRail), matching: find.byType(Positioned)))
        .where((p) => p.left == -targetSidebarOffset);
    expect(railBleedPositions, isNotEmpty, reason: 'rail bleed layer positions at -sideNavigationWidth');

    final backgroundPosition = tester.widget<Positioned>(
      find.ancestor(of: find.byType(TvSpotlightBackground), matching: find.byType(Positioned)).first,
    );
    expect(backgroundPosition.left, -currentForegroundLeft);
    expect(backgroundPosition.width, 1280);

    tester.state<FocusableActionBarState>(find.byType(FocusableActionBar)).requestFocusOnFirst();
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'ActionBar[0]');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'home_tv_play');
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    final firstDot = FocusManager.instance.primaryFocus?.debugLabel;
    expect(firstDot, startsWith('home_tv_dot_'));
    final otherDot = firstDot == 'home_tv_dot_0' ? 'home_tv_dot_1' : 'home_tv_dot_0';
    await tester.sendKeyEvent(
      firstDot == 'home_tv_dot_0' ? LogicalKeyboardKey.arrowRight : LogicalKeyboardKey.arrowLeft,
    );
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, otherDot);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, otherDot);
    final tvItem = tester.widget<TvSpotlightBackground>(find.byType(TvSpotlightBackground)).item;
    final focusedDot = FocusManager.instance.primaryFocus;
    await tester.pump(const Duration(seconds: 17));
    expect(tester.widget<TvSpotlightBackground>(find.byType(TvSpotlightBackground)).item?.globalKey, tvItem?.globalKey);
    expect(FocusManager.instance.primaryFocus, same(focusedDot));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_browse_rail');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'home_tv_play');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'ActionBar[0]');

    tester.state<FocusableActionBarState>(find.byType(FocusableActionBar)).requestFocusOnFirst();
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'ActionBar[0]');

    (discoverKey.currentState! as FocusableTab).focusActiveTabIfReady();
    (discoverKey.currentState! as TabVisibilityAware).onTabHidden();
    await tester.pump();
    await tester.pump();

    expect(FocusManager.instance.primaryFocus?.debugLabel, 'ActionBar[0]');

    (discoverKey.currentState! as TabVisibilityAware).onTabShown();
    (discoverKey.currentState! as FocusableTab).focusActiveTabIfReady();
    await tester.pump();
    await tester.pump();

    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_browse_rail');
  });
  testWidgets('startup prime does not duplicate the load DiscoverScreen started in initState', (tester) async {
    // DiscoverScreen.initState fires load(); main_screen._primeOnlineServices
    // then primes the content tabs once libraries land. Asking for a full
    // refresh there queued a trailing pass through CoalescedLoadCoordinator and
    // ran the whole home fan-out twice on every cold start (#1784).
    await SettingsService.getInstance();
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    final hub = MediaHub(id: 'hub_1', title: 'Recommended', type: 'movie', items: const [], size: 0);
    final client = _GatedHubsFakeClient(hubs: [hub]);
    // Disposes both the provider and the manager it wraps; MultiServerProvider
    // does not own the manager, and manager.dispose() is what closes its
    // status/progress controllers and the registered clients.
    final multiServerProvider = testMultiServer(clients: [client]).provider;
    final hiddenLibrariesProvider = HiddenLibrariesProvider();
    final librariesProvider = LibrariesProvider();
    final watchTogetherProvider = WatchTogetherProvider();
    final companionRemoteProvider = CompanionRemoteProvider();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final connectionRegistry = _FakeConnectionRegistry(db);
    final profileConnectionRegistry = _FakeProfileConnectionRegistry(db);
    final storage = await StorageService.getInstance();
    final plexHome = PlexHomeService(
      connections: connectionRegistry,
      profileConnections: profileConnectionRegistry,
      storage: storage,
      plexHomeUserFetcher: (_) async => const [],
    );
    final activeProfileProvider = ActiveProfileProvider(
      registry: _FakeProfileRegistry(db),
      plexHome: plexHome,
      connections: connectionRegistry,
      profileConnections: profileConnectionRegistry,
      storage: storage,
    );
    final discoverProvider = DiscoverProvider(
      multiServerProvider,
      hiddenLibrariesProvider,
      librariesProvider,
      profileId: null,
      isProfileBinding: () => false,
    );
    addTearDown(() async {
      discoverProvider.dispose();
      activeProfileProvider.dispose();
      companionRemoteProvider.dispose();
      watchTogetherProvider.dispose();
      librariesProvider.dispose();
      hiddenLibrariesProvider.dispose();
      // multiServerProvider + its manager are torn down by testMultiServer.
      await plexHome.dispose();
      await db.close();
    });

    await tester.pumpWidget(
      TranslationProvider(
        child: MultiProvider(
          providers: [
            ChangeNotifierProvider<MultiServerProvider>.value(value: multiServerProvider),
            ChangeNotifierProvider<HiddenLibrariesProvider>.value(value: hiddenLibrariesProvider),
            ChangeNotifierProvider<LibrariesProvider>.value(value: librariesProvider),
            ChangeNotifierProvider<DiscoverProvider>.value(value: discoverProvider),
            ChangeNotifierProvider<WatchTogetherProvider>.value(value: watchTogetherProvider),
            ChangeNotifierProvider<CompanionRemoteProvider>.value(value: companionRemoteProvider),
            ChangeNotifierProvider<ActiveProfileProvider>.value(value: activeProfileProvider),
          ],
          child: MaterialApp(
            theme: monoTheme(dark: true),
            home: MainScreenFocusScope(
              focusSidebar: () {},
              sideNavigationWidth: SideNavigationRailState.expandedWidth,
              reservedSideNavigationWidth: SideNavigationRailState.tvCollapsedWidth,
              foregroundLeft: 0,
              foregroundWidth: 1280,
              viewportWidth: 1280,
              child: const SizedBox(width: 1280, height: 720, child: DiscoverScreen()),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // The initState pass is in flight, waiting on the server.
    expect(discoverProvider.isLoadInFlight, isTrue);
    expect(client.hubCalls, 1);

    final screen = tester.state(find.byType(DiscoverScreen)) as FullRefreshable;
    screen.primeRefresh();

    client.release();
    // Bounded pumps, not pumpAndSettle: the hero carousel runs a repeating
    // auto-scroll timer, so the frame loop never goes quiet.
    await tester.pump();
    await tester.pump();
    await tester.pump();

    expect(client.hubCalls, 1, reason: 'the prime rode along with the load already running');
    expect(discoverProvider.isLoadInFlight, isFalse);

    // A completed initial result must also survive the online-entry prime.
    screen.primeRefresh();
    await tester.pump();
    client.release();
    await tester.pump();
    await tester.pump();

    expect(client.hubCalls, 1);
    screen.fullRefresh();
    await tester.pump();
    client.release();
    await tester.pump();
    await tester.pump();
    expect(client.hubCalls, 2, reason: 'an explicit refresh still fetches fresh data');
  });

  testWidgets('Refreshable.refresh refetches hubs only once they are stale (#1646)', (tester) async {
    // The stale-resume gate goes through Refreshable.refresh(). A fresh
    // refresh must stay Continue Watching-only (zero hub calls), but once the
    // hub list is older than DiscoverProvider.staleAfter it must run a full
    // pass — otherwise media added server-side never appears until a restart.
    await SettingsService.getInstance();
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    var currentTime = DateTime(2026, 1, 1, 12);
    final hub = MediaHub(id: 'hub_1', title: 'Recommended', type: 'movie', items: const [], size: 0);
    final client = _GatedHubsFakeClient(hubs: [hub]);
    final multiServerProvider = testMultiServer(clients: [client]).provider;
    final hiddenLibrariesProvider = HiddenLibrariesProvider();
    final librariesProvider = LibrariesProvider();
    final watchTogetherProvider = WatchTogetherProvider();
    final companionRemoteProvider = CompanionRemoteProvider();
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final connectionRegistry = _FakeConnectionRegistry(db);
    final profileConnectionRegistry = _FakeProfileConnectionRegistry(db);
    final storage = await StorageService.getInstance();
    final plexHome = PlexHomeService(
      connections: connectionRegistry,
      profileConnections: profileConnectionRegistry,
      storage: storage,
      plexHomeUserFetcher: (_) async => const [],
    );
    final activeProfileProvider = ActiveProfileProvider(
      registry: _FakeProfileRegistry(db),
      plexHome: plexHome,
      connections: connectionRegistry,
      profileConnections: profileConnectionRegistry,
      storage: storage,
    );
    final discoverProvider = DiscoverProvider(
      multiServerProvider,
      hiddenLibrariesProvider,
      librariesProvider,
      profileId: null,
      isProfileBinding: () => false,
      now: () => currentTime,
    );
    addTearDown(() async {
      discoverProvider.dispose();
      activeProfileProvider.dispose();
      companionRemoteProvider.dispose();
      watchTogetherProvider.dispose();
      librariesProvider.dispose();
      hiddenLibrariesProvider.dispose();
      // multiServerProvider + its manager are torn down by testMultiServer.
      await plexHome.dispose();
      await db.close();
    });

    await tester.pumpWidget(
      TranslationProvider(
        child: MultiProvider(
          providers: [
            ChangeNotifierProvider<MultiServerProvider>.value(value: multiServerProvider),
            ChangeNotifierProvider<HiddenLibrariesProvider>.value(value: hiddenLibrariesProvider),
            ChangeNotifierProvider<LibrariesProvider>.value(value: librariesProvider),
            ChangeNotifierProvider<DiscoverProvider>.value(value: discoverProvider),
            ChangeNotifierProvider<WatchTogetherProvider>.value(value: watchTogetherProvider),
            ChangeNotifierProvider<CompanionRemoteProvider>.value(value: companionRemoteProvider),
            ChangeNotifierProvider<ActiveProfileProvider>.value(value: activeProfileProvider),
          ],
          child: MaterialApp(
            theme: monoTheme(dark: true),
            home: MainScreenFocusScope(
              focusSidebar: () {},
              sideNavigationWidth: SideNavigationRailState.expandedWidth,
              reservedSideNavigationWidth: SideNavigationRailState.tvCollapsedWidth,
              foregroundLeft: 0,
              foregroundWidth: 1280,
              viewportWidth: 1280,
              child: const SizedBox(width: 1280, height: 720, child: DiscoverScreen()),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // Let the initState load pass commit, stamping hub freshness at T0.
    client.release();
    await tester.pump();
    await tester.pump();
    expect(client.hubCalls, 1);
    expect(discoverProvider.isLoadInFlight, isFalse);

    final screen = tester.state(find.byType(DiscoverScreen)) as Refreshable;

    // Fresh: normal navigation keeps all cached rows.
    screen.refresh();
    await tester.pump();
    await tester.pump();
    expect(client.hubCalls, 1, reason: 'a fresh refresh must not refetch hubs');

    // Stale: the same refresh entry point now runs the full pass.
    currentTime = currentTime.add(DiscoverProvider.staleAfter + const Duration(seconds: 1));
    screen.refresh();
    await tester.pump();
    client.release();
    await tester.pump();
    await tester.pump();
    expect(client.hubCalls, 2, reason: 'a stale refresh must refetch the home hubs');
  });

  testWidgets('TV selects Continue Watching when it arrives after recommendation hubs', (tester) async {
    await SettingsService.getInstance();
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    final recommendedItem = testMediaItem(
      id: 'recommended',
      backend: MediaBackend.plex,
      kind: MediaKind.movie,
      title: 'Recommended',
      serverId: 'server_1',
      serverName: 'Server',
    );
    final continueItem = testMediaItem(
      id: 'continue',
      backend: MediaBackend.plex,
      kind: MediaKind.movie,
      title: 'Continue Watching',
      serverId: 'server_1',
      serverName: 'Server',
    );
    final recommendedHub = MediaHub(
      id: 'recommended_hub',
      title: 'Recommended',
      type: 'movie',
      items: [recommendedItem],
      size: 1,
    );
    final client = _FakeMediaServerClient(hubs: [recommendedHub]);
    final manager = MultiServerManager()..debugRegisterClientForTesting(client);
    final multiServerProvider = MultiServerProvider(manager, DataAggregationService(manager));
    final hiddenLibrariesProvider = HiddenLibrariesProvider();
    final librariesProvider = LibrariesProvider();
    final watchTogetherProvider = WatchTogetherProvider();
    final companionRemoteProvider = CompanionRemoteProvider();

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final profileRegistry = _FakeProfileRegistry(db);
    final connectionRegistry = _FakeConnectionRegistry(db);
    final profileConnectionRegistry = _FakeProfileConnectionRegistry(db);
    final storage = await StorageService.getInstance();
    final plexHome = PlexHomeService(
      connections: connectionRegistry,
      profileConnections: profileConnectionRegistry,
      storage: storage,
      plexHomeUserFetcher: (_) async => const [],
    );
    final activeProfileProvider = ActiveProfileProvider(
      registry: profileRegistry,
      plexHome: plexHome,
      connections: connectionRegistry,
      profileConnections: profileConnectionRegistry,
      storage: storage,
    );
    final discoverProvider = DiscoverProvider(
      multiServerProvider,
      hiddenLibrariesProvider,
      librariesProvider,
      profileId: null,
      isProfileBinding: () => activeProfileProvider.isBinding,
    );
    const foregroundWidth = 1280 - SideNavigationRailState.tvCollapsedWidth;

    addTearDown(() async {
      discoverProvider.dispose();
      activeProfileProvider.dispose();
      companionRemoteProvider.dispose();
      watchTogetherProvider.dispose();
      librariesProvider.dispose();
      hiddenLibrariesProvider.dispose();
      multiServerProvider.dispose();
      await plexHome.dispose();
      await db.close();
    });

    await tester.pumpWidget(
      TranslationProvider(
        child: MultiProvider(
          providers: [
            ChangeNotifierProvider<MultiServerProvider>.value(value: multiServerProvider),
            ChangeNotifierProvider<HiddenLibrariesProvider>.value(value: hiddenLibrariesProvider),
            ChangeNotifierProvider<LibrariesProvider>.value(value: librariesProvider),
            ChangeNotifierProvider<WatchTogetherProvider>.value(value: watchTogetherProvider),
            ChangeNotifierProvider<CompanionRemoteProvider>.value(value: companionRemoteProvider),
            ChangeNotifierProvider<ActiveProfileProvider>.value(value: activeProfileProvider),
            ChangeNotifierProvider<DiscoverProvider>.value(value: discoverProvider),
          ],
          child: MaterialApp(
            theme: monoTheme(dark: true),
            home: MainScreenFocusScope(
              focusSidebar: () {},
              sideNavigationWidth: SideNavigationRailState.expandedWidth,
              reservedSideNavigationWidth: SideNavigationRailState.tvCollapsedWidth,
              foregroundLeft: 0,
              foregroundWidth: foregroundWidth,
              viewportWidth: 1280,
              child: const SizedBox(width: foregroundWidth, height: 720, child: DiscoverScreen()),
            ),
          ),
        ),
      ),
    );

    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_browse_rail');
    expect(tester.widget<TvSpotlightBackground>(find.byType(TvSpotlightBackground)).item?.id, recommendedItem.id);

    client.continueWatching = [continueItem];
    await discoverProvider.load();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump();

    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_browse_rail');
    expect(tester.widget<TvSpotlightBackground>(find.byType(TvSpotlightBackground)).item?.id, continueItem.id);
  });

  testWidgets('non-TV hero keeps indicators visible in keyboard mode and fades to solid bg', (tester) async {
    TvDetectionService.debugSetAppleTVOverride(false);
    await SettingsService.getInstance();
    tester.view.devicePixelRatio = 1.0;
    tester.view.physicalSize = const Size(1280, 720);
    addTearDown(() {
      tester.view.resetDevicePixelRatio();
      tester.view.resetPhysicalSize();
    });

    final onDeck = [
      for (var i = 0; i < 3; i++)
        testMediaItem(
          id: 'movie_$i',
          backend: MediaBackend.plex,
          kind: MediaKind.movie,
          title: 'Movie $i',
          serverId: 'server_1',
          serverName: 'Server',
        ),
    ];
    final client = _FakeMediaServerClient(hubs: const [], continueWatching: onDeck);
    final manager = MultiServerManager()..debugRegisterClientForTesting(client);
    final multiServerProvider = testMultiServerProvider(manager);
    final hiddenLibrariesProvider = HiddenLibrariesProvider();
    final librariesProvider = LibrariesProvider();
    final watchTogetherProvider = WatchTogetherProvider();
    final companionRemoteProvider = CompanionRemoteProvider();

    final db = AppDatabase.forTesting(NativeDatabase.memory());
    final profileRegistry = _FakeProfileRegistry(db);
    final connectionRegistry = _FakeConnectionRegistry(db);
    final profileConnectionRegistry = _FakeProfileConnectionRegistry(db);
    final storage = await StorageService.getInstance();
    final plexHome = PlexHomeService(
      connections: connectionRegistry,
      profileConnections: profileConnectionRegistry,
      storage: storage,
      plexHomeUserFetcher: (_) async => const [],
    );
    final activeProfileProvider = ActiveProfileProvider(
      registry: profileRegistry,
      plexHome: plexHome,
      connections: connectionRegistry,
      profileConnections: profileConnectionRegistry,
      storage: storage,
    );
    final discoverProvider = DiscoverProvider(
      multiServerProvider,
      hiddenLibrariesProvider,
      librariesProvider,
      profileId: null,
      isProfileBinding: () => activeProfileProvider.isBinding,
    );

    addTearDown(() async {
      discoverProvider.dispose();
      activeProfileProvider.dispose();
      companionRemoteProvider.dispose();
      watchTogetherProvider.dispose();
      librariesProvider.dispose();
      hiddenLibrariesProvider.dispose();
      multiServerProvider.dispose();
      await plexHome.dispose();
      await db.close();
    });

    await tester.pumpWidget(
      TranslationProvider(
        child: MultiProvider(
          providers: [
            ChangeNotifierProvider<MultiServerProvider>.value(value: multiServerProvider),
            ChangeNotifierProvider<HiddenLibrariesProvider>.value(value: hiddenLibrariesProvider),
            ChangeNotifierProvider<LibrariesProvider>.value(value: librariesProvider),
            ChangeNotifierProvider<WatchTogetherProvider>.value(value: watchTogetherProvider),
            ChangeNotifierProvider<CompanionRemoteProvider>.value(value: companionRemoteProvider),
            ChangeNotifierProvider<ActiveProfileProvider>.value(value: activeProfileProvider),
            ChangeNotifierProvider<DiscoverProvider>.value(value: discoverProvider),
          ],
          child: InputModeTracker(
            child: MaterialApp(
              theme: monoTheme(dark: true).copyWith(platform: TargetPlatform.macOS),
              home: MainScreenFocusScope(
                focusSidebar: () {},
                sideNavigationWidth: SideNavigationRailState.expandedWidth,
                reservedSideNavigationWidth: SideNavigationRailState.tvCollapsedWidth,
                foregroundLeft: 0,
                foregroundWidth: 1280,
                viewportWidth: 1280,
                child: const DiscoverScreen(),
              ),
            ),
          ),
        ),
      ),
    );

    // Wait for initial data and the first hero frame.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.byType(PageView), findsOneWidget);
    final indicators = find.byKey(const ValueKey('home-hero-dot-0'));
    expect(
      find.byWidgetPredicate((w) => w is Semantics && w.properties.customSemanticsActions?.isNotEmpty == true),
      findsOneWidget,
      reason: 'the selected banner exposes a pause action without adding a visible control',
    );
    expect(indicators, findsOneWidget, reason: 'hero indicators render in pointer mode');
    expect(find.byIcon(Symbols.pause_rounded), findsNothing, reason: 'the prototype has no visible pause toggle');

    // Entering keyboard mode must not hide the indicators on non-TV devices
    // (regression: back-key/BT-keyboard events left them permanently hidden).
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(indicators, findsOneWidget, reason: 'hero indicators stay visible in keyboard mode on non-TV');

    // The shared ambient fade must end in solid background at the hero edge.
    final scaffoldBg = monoTheme(dark: true).scaffoldBackgroundColor;
    final heroFades = tester
        .widgetList<DecoratedBox>(
          find.byWidgetPredicate(
            (w) =>
                w is DecoratedBox &&
                w.decoration is BoxDecoration &&
                (w.decoration as BoxDecoration).gradient is LinearGradient,
          ),
        )
        .map((c) => (c.decoration as BoxDecoration).gradient! as LinearGradient)
        .where((g) => g.begin == Alignment.topCenter && g.end == Alignment.bottomCenter && g.colors.length == 5)
        .toList();
    expect(heroFades, isNotEmpty, reason: 'hero bottom fade overlay renders');
    for (final fade in heroFades) {
      expect(fade.stops, const [0.0, 0.45, 0.72, 0.90, 1.0]);
      expect(fade.colors.last, scaffoldBg);
    }

    // Dispose the screen so the hero's periodic timers are cancelled before
    // the binding's pending-timer check.
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in [const Size(820, 1180), const Size(1180, 820), const Size(600, 960)]) {
    testWidgets('tablet home uses the fusion artwork and readable shelves at $size', (tester) async {
      final controller = HomeThemeController();
      addTearDown(controller.dispose);
      final boundary = GlobalKey();
      final movie = testMediaItem(
        id: 'tablet-film',
        title: '沙丘：第二部',
        originalTitle: 'DUNE PART TWO',
        year: 2024,
        rating: 8.3,
        serverId: 'server_1',
        thumbPath: 'https://home-visual.fixture/dune.jpg',
        artPath: 'https://home-visual.fixture/interstellar-backdrop.jpg',
        durationMs: 6000000,
        viewOffsetMs: 1800000,
      );
      await _pumpDiscoverShell(
        tester,
        isTv: false,
        size: size,
        fixtureFont: true,
        clients: [
          _FakeMediaServerClient(
            continueWatching: [movie],
            hubs: [
              MediaHub(id: 'recent', title: 'Recently added', type: 'movie', items: [movie], more: true),
            ],
          ),
        ],
        wrap: (child) => HomeThemeScope(
          controller: controller,
          child: RepaintBoundary(
            key: boundary,
            child: Scaffold(
              extendBody: true,
              body: child,
              bottomNavigationBar: FusionNavigation(
                tabs: NavigationTab.getVisibleTabs(isOffline: false),
                selectedTab: NavigationTabId.discover,
                onSelected: (_) {},
              ),
            ),
          ),
        ),
      );
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump(const Duration(milliseconds: 100));
        if (controller.color != AmbientPaletteExtractor.defaultFallback &&
            find.byType(RawImage).evaluate().any((e) => (e.widget as RawImage).image != null)) {
          break;
        }
      }
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byType(FusionHomeHero), findsWidgets);
      expect(tester.getSize(find.byType(FusionHomeHero).first).height, lessThan(size.height * .75));
      expect(
        find.descendant(of: find.byType(DiscoverScreen), matching: find.byTooltip(t.discover.homeOptions)),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await captureTablet(tester, find.byKey(boundary), 'home-${size.width.toInt()}');
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final size in [const Size(960, 540), const Size(1280, 720)]) {
    testWidgets('TV home renders the fusion hero below the top navigation at $size', (tester) async {
      final controller = HomeThemeController();
      addTearDown(controller.dispose);
      final boundary = GlobalKey();
      final movie = testMediaItem(
        id: 'tv-film',
        title: '沙丘：第二部',
        originalTitle: 'DUNE PART TWO',
        year: 2024,
        rating: 8.3,
        serverId: 'server_1',
        thumbPath: 'https://home-visual.fixture/dune.jpg',
        artPath: 'https://home-visual.fixture/interstellar-backdrop.jpg',
        durationMs: 6000000,
        viewOffsetMs: 1800000,
      );
      await _pumpDiscoverShell(
        tester,
        isTv: true,
        size: size,
        fixtureFont: true,
        clients: [
          _FakeMediaServerClient(
            continueWatching: [movie],
            hubs: [
              MediaHub(id: 'recent', title: 'Recently added', type: 'movie', items: [movie, movie, movie], more: true),
            ],
          ),
        ],
        wrap: (child) => HomeThemeScope(
          controller: controller,
          child: RepaintBoundary(
            key: boundary,
            child: Stack(
              children: [
                Positioned.fill(
                  child: MainScreenFocusScope(
                    focusSidebar: () {},
                    sideNavigationWidth: 0,
                    hasTopNavigation: true,
                    child: child,
                  ),
                ),
                Align(
                  alignment: Alignment.topCenter,
                  child: FusionNavigation(
                    tabs: NavigationTab.getVisibleTabs(isOffline: false),
                    selectedTab: NavigationTabId.discover,
                    isTv: true,
                    onSelected: (_) {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 700));
      expect(tester.takeException(), isNull);
      await captureTv(tester, find.byKey(boundary), 'home-${size.width.toInt()}');
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  }

  testWidgets('home toolbar follows the prototype without an extra clock', (tester) async {
    await _pumpDiscoverShell(tester, isTv: false);
    expect(find.byTooltip(t.discover.homeOptions), findsOneWidget);
    expect(
      find.byType(SystemClock),
      findsNothing,
      reason: 'a phone status bar and a desktop menu bar already show the time',
    );
    await tester.pumpWidget(const SizedBox());

    await _pumpDiscoverShell(tester, isTv: true);
    expect(find.byType(SystemClock), findsNothing);
    expect(find.byTooltip(t.common.search), findsOneWidget);
    expect(find.byTooltip(t.discover.homeOptions), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  for (final tv in [false, true]) {
    testWidgets('${tv ? 'TV' : 'phone'} Home keeps resume overlays and adds recommendation scores', (tester) async {
      final movie = testMediaItem(
        id: 'resume-progress',
        rating: 8.6,
        title: 'Resume Movie',
        serverId: 'server_1',
        durationMs: 4003000,
        viewOffsetMs: 2238000,
      );
      await _pumpDiscoverShell(
        tester,
        isTv: tv,
        size: tv ? const Size(1280, 720) : const Size(390, 844),
        clients: [
          _FakeMediaServerClient(
            continueWatching: [movie],
            hubs: [
              MediaHub(id: 'recent', title: 'Recently added', type: 'movie', items: [movie]),
            ],
          ),
        ],
      );
      final cards = tester.widgetList<MediaCard>(find.byType(MediaCard, skipOffstage: false)).toList();
      expect(cards.where((card) => card.isInContinueWatching), isNotEmpty);
      expect(cards.where((card) => card.isInContinueWatching).every((card) => card.showWatchProgress), isTrue);
      expect(
        find.descendant(
          of: find.byWidgetPredicate((widget) => widget is MediaCard && widget.isInContinueWatching),
          matching: find.byKey(ValueKey('recommendation-score-${movie.globalKey}')),
        ),
        findsNothing,
        reason: 'Continue Watching keeps its original artwork overlays',
      );
      if (tv) {
        final rail = tester.widget<TvBrowseRail>(find.byType(TvBrowseRail));
        expect(rail.showRatingBadges, isTrue);
        expect(find.byKey(ValueKey('recommendation-score-${movie.globalKey}')), findsOneWidget);
        for (final hub in rail.hubs) {
          expect(rail.showWatchProgressForHub!(hub), hub.isContinueWatchingHub);
        }
      } else {
        await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -500));
        await tester.pump(const Duration(milliseconds: 300));
        final recommendations = tester
            .widgetList<MediaCard>(find.byType(MediaCard, skipOffstage: false))
            .where((card) => !card.isInContinueWatching);
        expect(recommendations, isNotEmpty);
        expect(recommendations.every((card) => !card.showWatchProgress), isTrue);
        expect(find.byKey(ValueKey('recommendation-score-${movie.globalKey}')), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(ValueKey('recommendation-score-${movie.globalKey}')),
            matching: find.text('8.6'),
          ),
          findsOneWidget,
        );
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('home toolbar uses its surface ink while retaining the outer light appearance', (tester) async {
    final item = testMediaItem(
      id: 'light-home',
      title: 'Light home movie',
      serverId: 'server_1',
      durationMs: 4003000,
      viewOffsetMs: 2238000,
    );
    await _pumpDiscoverShell(
      tester,
      isTv: false,
      dark: false,
      size: const Size(390, 844),
      clients: [
        _FakeMediaServerClient(hubs: const [], continueWatching: [item]),
      ],
    );
    final toolbarContext = tester.element(find.byTooltip(t.discover.homeOptions));
    expect(Theme.of(toolbarContext).brightness, Brightness.light);
    expect(
      Theme.of(toolbarContext).colorScheme.onSurface,
      MonoPresentation.artworkTextColors(HomeThemeScope.colorOf(toolbarContext), highContrastCaption: true).foreground,
    );
    final heroContext = tester.element(find.byType(FusionHomeHero).first);
    expect(Theme.of(heroContext).brightness, Brightness.light);
    expect(Theme.of(heroContext).extension<HomeTypography>(), isNotNull);
    expect(find.text('37:18 / 1:06:43'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    final cardContext = tester.element(find.byType(HubSection));
    expect(Theme.of(cardContext).brightness, Brightness.light);
    expect(Theme.of(cardContext).extension<HomeTypography>()!.cardTitle.fontWeight, FontWeight.w400);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a pending TV rail focus is dropped once the user has moved to the sidebar', (tester) async {
    // The first load arms "focus the rail when it has hubs"; an empty-items
    // hub keeps it armed because the rail has nothing to render yet. Items
    // landing on a later pass must not pull focus off a sidebar item the
    // user has since navigated to.
    final gated = await _pumpGatedDiscover(tester);
    gated.sidebarItem.requestFocus();
    await tester.pump();

    await gated.landItems(tester);

    expect(find.byType(TvBrowseRail), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus,
      same(gated.sidebarItem),
      reason: 'items landing must not steal the sidebar',
    );
  });

  testWidgets('a pending TV rail focus still claims the rail while focus sits on a bare scope', (tester) async {
    // Startup shape: MainScreen has focused its content scope but nothing
    // below it yet. That is "nowhere", not a destination the user chose, so
    // the rail keeps its initial-focus claim when hubs finally arrive.
    final gated = await _pumpGatedDiscover(tester);
    expect(FocusManager.instance.primaryFocus, isA<FocusScopeNode>());

    await gated.landItems(tester);

    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_browse_rail');
  });

  testWidgets('an explicit tab handoff claims the rail while focus still sits on the sidebar', (tester) async {
    // Sidebar → Home: MainScreen calls focusActiveTabIfReady() without moving
    // focus off the sidebar item that selected the tab. Focus resting there
    // is the handoff in flight, not the user navigating away.
    final gated = await _pumpGatedDiscover(tester);
    await gated.landItems(tester);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_browse_rail');

    gated.sidebarItem.requestFocus();
    await tester.pump();
    (tester.state(find.byType(DiscoverScreen)) as FocusableTab).focusActiveTabIfReady();
    await tester.pump();
    await tester.pump();

    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_browse_rail');
  });

  testWidgets('a handoff made while hubs are still loading claims the rail when they land', (tester) async {
    // Same handoff on a slow server: the rail has nothing to focus yet, so the
    // claim stays armed with focus on the sidebar item. Items landing later
    // must honor it — focus has not moved since the user selected Home.
    final gated = await _pumpGatedDiscover(tester);
    gated.sidebarItem.requestFocus();
    await tester.pump();
    (tester.state(find.byType(DiscoverScreen)) as FocusableTab).focusActiveTabIfReady();
    await tester.pump();
    expect(FocusManager.instance.primaryFocus, same(gated.sidebarItem));

    await gated.landItems(tester);

    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_browse_rail');
  });

  testWidgets('a handoff claim lapses once the user moves to another sidebar item', (tester) async {
    final gated = await _pumpGatedDiscover(tester);
    gated.sidebarItem.requestFocus();
    await tester.pump();
    (tester.state(find.byType(DiscoverScreen)) as FocusableTab).focusActiveTabIfReady();
    await tester.pump();

    gated.otherSidebarItem.requestFocus();
    await tester.pump();

    await gated.landItems(tester);

    expect(find.byType(TvBrowseRail), findsOneWidget);
    expect(
      FocusManager.instance.primaryFocus,
      same(gated.otherSidebarItem),
      reason: 'the user navigated on; do not yank focus',
    );
  });
}

class _GatedDiscover {
  _GatedDiscover({required this.client, required this.sidebarItem, required this.otherSidebarItem});

  final _GatedHubsFakeClient client;
  final FocusNode sidebarItem;
  final FocusNode otherSidebarItem;

  /// Replace the empty-items hub with a populated one and run a full pass.
  Future<void> landItems(WidgetTester tester) async {
    client.hubs
      ..clear()
      ..add(
        MediaHub(
          id: 'hub_1',
          title: 'Recommended',
          type: 'movie',
          serverId: 'server_1',
          items: [
            testMediaItem(
              id: 'movie_1',
              backend: MediaBackend.plex,
              kind: MediaKind.movie,
              title: 'Movie 1',
              serverId: 'server_1',
            ),
          ],
          size: 1,
        ),
      );
    (tester.state(find.byType(DiscoverScreen)) as FullRefreshable).fullRefresh();
    await tester.pump();
    client.release();
    await tester.pump();
    await tester.pump();
  }
}

/// Mounts a TV [DiscoverScreen] beside a sidebar stand-in and completes its
/// first load with a hub that has no items, so the rail has nothing to render
/// and the screen's "focus the rail when ready" request stays armed.
Future<_GatedDiscover> _pumpGatedDiscover(WidgetTester tester) async {
  await SettingsService.getInstance();
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = const Size(1280, 720);
  addTearDown(() {
    tester.view.resetDevicePixelRatio();
    tester.view.resetPhysicalSize();
  });

  final client = _GatedHubsFakeClient(
    hubs: [MediaHub(id: 'hub_1', title: 'Recommended', type: 'movie', serverId: 'server_1', items: const [], size: 0)],
  );
  final multiServerProvider = testMultiServer(clients: [client]).provider;
  final hiddenLibrariesProvider = HiddenLibrariesProvider();
  final librariesProvider = LibrariesProvider();
  final watchTogetherProvider = WatchTogetherProvider();
  final companionRemoteProvider = CompanionRemoteProvider();
  final db = AppDatabase.forTesting(NativeDatabase.memory());
  final connectionRegistry = _FakeConnectionRegistry(db);
  final profileConnectionRegistry = _FakeProfileConnectionRegistry(db);
  final storage = await StorageService.getInstance();
  final plexHome = PlexHomeService(
    connections: connectionRegistry,
    profileConnections: profileConnectionRegistry,
    storage: storage,
    plexHomeUserFetcher: (_) async => const [],
  );
  final activeProfileProvider = ActiveProfileProvider(
    registry: _FakeProfileRegistry(db),
    plexHome: plexHome,
    connections: connectionRegistry,
    profileConnections: profileConnectionRegistry,
    storage: storage,
  );
  final discoverProvider = DiscoverProvider(
    multiServerProvider,
    hiddenLibrariesProvider,
    librariesProvider,
    profileId: null,
    isProfileBinding: () => false,
  );
  final sidebarItem = FocusNode(debugLabel: 'sidebar_item');
  final otherSidebarItem = FocusNode(debugLabel: 'other_sidebar_item');
  addTearDown(() async {
    sidebarItem.dispose();
    otherSidebarItem.dispose();
    discoverProvider.dispose();
    activeProfileProvider.dispose();
    companionRemoteProvider.dispose();
    watchTogetherProvider.dispose();
    librariesProvider.dispose();
    hiddenLibrariesProvider.dispose();
    // multiServerProvider + its manager are torn down by testMultiServer.
    await plexHome.dispose();
    await db.close();
  });

  await tester.pumpWidget(
    TranslationProvider(
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider<MultiServerProvider>.value(value: multiServerProvider),
          ChangeNotifierProvider<HiddenLibrariesProvider>.value(value: hiddenLibrariesProvider),
          ChangeNotifierProvider<LibrariesProvider>.value(value: librariesProvider),
          ChangeNotifierProvider<DiscoverProvider>.value(value: discoverProvider),
          ChangeNotifierProvider<WatchTogetherProvider>.value(value: watchTogetherProvider),
          ChangeNotifierProvider<CompanionRemoteProvider>.value(value: companionRemoteProvider),
          ChangeNotifierProvider<ActiveProfileProvider>.value(value: activeProfileProvider),
        ],
        child: InputModeTracker(
          child: MaterialApp(
            theme: monoTheme(dark: true),
            home: Row(
              children: [
                Column(
                  children: [
                    Focus(focusNode: sidebarItem, child: const SizedBox(width: 80, height: 360)),
                    Focus(focusNode: otherSidebarItem, child: const SizedBox(width: 80, height: 360)),
                  ],
                ),
                MainScreenFocusScope(
                  focusSidebar: () {},
                  sideNavigationWidth: SideNavigationRailState.expandedWidth,
                  reservedSideNavigationWidth: SideNavigationRailState.tvCollapsedWidth,
                  foregroundLeft: 80,
                  foregroundWidth: 1200,
                  viewportWidth: 1280,
                  child: const SizedBox(width: 1200, height: 720, child: DiscoverScreen()),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  client.release();
  await tester.pump();
  await tester.pump();
  expect(find.byType(TvBrowseRail), findsNothing, reason: 'an empty-items hub gives the rail nothing to show');
  return _GatedDiscover(client: client, sidebarItem: sidebarItem, otherSidebarItem: otherSidebarItem);
}

/// Mounts [DiscoverScreen] in the smallest graph both layout branches need, so
/// one test can compare the TV and non-TV chrome without rebuilding it twice.
Future<void> _pumpDiscoverShell(
  WidgetTester tester, {
  required bool isTv,
  bool dark = true,
  List<MediaServerClient>? clients,
  Size size = const Size(1280, 720),
  Widget Function(Widget)? wrap,
  bool fixtureFont = false,
  bool settle = true,
  math.Random? heroRandom,
  bool prepareHomeBeforeMount = false,
  void Function([Rect? anchorRect])? openNavigation,
}) async {
  TvDetectionService.debugSetAppleTVOverride(isTv);
  await SettingsService.getInstance();
  tester.view.devicePixelRatio = 1.0;
  tester.view.physicalSize = size;
  addTearDown(() {
    tester.view.resetDevicePixelRatio();
    tester.view.resetPhysicalSize();
  });

  final manager = MultiServerManager();
  for (final client in clients ?? [_FakeMediaServerClient(hubs: const [])]) {
    manager.debugRegisterClientForTesting(client);
  }
  final multiServerProvider = testMultiServerProvider(manager);
  final hiddenLibrariesProvider = HiddenLibrariesProvider();
  final librariesProvider = LibrariesProvider();
  final watchTogetherProvider = WatchTogetherProvider();
  final companionRemoteProvider = CompanionRemoteProvider();

  final db = AppDatabase.forTesting(NativeDatabase.memory());
  final storage = await StorageService.getInstance();
  final connectionRegistry = _FakeConnectionRegistry(db);
  final profileConnectionRegistry = _FakeProfileConnectionRegistry(db);
  final plexHome = PlexHomeService(
    connections: connectionRegistry,
    profileConnections: profileConnectionRegistry,
    storage: storage,
    plexHomeUserFetcher: (_) async => const [],
  );
  final activeProfileProvider = ActiveProfileProvider(
    registry: _FakeProfileRegistry(db),
    plexHome: plexHome,
    connections: connectionRegistry,
    profileConnections: profileConnectionRegistry,
    storage: storage,
  );
  final discoverProvider = DiscoverProvider(
    multiServerProvider,
    hiddenLibrariesProvider,
    librariesProvider,
    profileId: null,
    isProfileBinding: () => activeProfileProvider.isBinding,
  );

  addTearDown(() async {
    discoverProvider.dispose();
    activeProfileProvider.dispose();
    companionRemoteProvider.dispose();
    watchTogetherProvider.dispose();
    librariesProvider.dispose();
    hiddenLibrariesProvider.dispose();
    multiServerProvider.dispose();
    await plexHome.dispose();
    await db.close();
  });

  if (prepareHomeBeforeMount) await discoverProvider.ensureLoaded();
  final screen = DiscoverScreen(heroRandom: heroRandom ?? _KeepHeroOrder());
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    // Image sampling may still be waiting for the asynchronous decoder when
    // a preloaded page is disposed. Drain its bounded timeout as well.
    await tester.pump(const Duration(seconds: 6));
  });
  await tester.pumpWidget(
    TranslationProvider(
      child: MultiProvider(
        providers: [
          ChangeNotifierProvider<MultiServerProvider>.value(value: multiServerProvider),
          ChangeNotifierProvider<HiddenLibrariesProvider>.value(value: hiddenLibrariesProvider),
          ChangeNotifierProvider<LibrariesProvider>.value(value: librariesProvider),
          ChangeNotifierProvider<WatchTogetherProvider>.value(value: watchTogetherProvider),
          ChangeNotifierProvider<CompanionRemoteProvider>.value(value: companionRemoteProvider),
          ChangeNotifierProvider<ActiveProfileProvider>.value(value: activeProfileProvider),
          ChangeNotifierProvider<DiscoverProvider>.value(value: discoverProvider),
        ],
        child: InputModeTracker(
          child: MaterialApp(
            theme: fixtureFont
                ? monoTheme(dark: dark).copyWith(
                    textTheme: monoTheme(dark: dark).textTheme.apply(fontFamily: 'Go Noto Current'),
                  )
                : monoTheme(dark: dark),
            home: MainScreenFocusScope(
              focusSidebar: () {},
              sideNavigationWidth: SideNavigationRailState.expandedWidth,
              reservedSideNavigationWidth: SideNavigationRailState.tvCollapsedWidth,
              foregroundLeft: 0,
              foregroundWidth: 1280,
              viewportWidth: 1280,
              openNavigation: openNavigation,
              child: wrap?.call(screen) ?? screen,
            ),
          ),
        ),
      ),
    ),
  );

  // Bound pumps while server data and artwork settle.
  if (settle) {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }
}

class _KeepHeroOrder implements math.Random {
  @override
  int nextInt(int max) => max - 1;

  @override
  double nextDouble() => 0;

  @override
  bool nextBool() => false;
}

class _FakeMediaServerClient implements MediaServerClient {
  @override
  final Object authenticationSessionId = Object();

  final List<MediaHub> hubs;
  final List<MediaLibrary> libraries;
  List<MediaItem> continueWatching;
  final String id;
  final String name;
  final MediaBackend protocol;

  _FakeMediaServerClient({
    required this.hubs,
    this.libraries = const [],
    this.continueWatching = const [],
    this.id = 'server_1',
    this.name = 'Server',
    this.protocol = MediaBackend.plex,
  });

  @override
  ServerId get serverId => ServerId(id);

  @override
  String? get serverName => name;

  @override
  MediaBackend get backend => protocol;

  int hubCalls = 0;
  int onDeckCalls = 0;

  @override
  ServerCapabilities get capabilities => ServerCapabilities.plex;

  @override
  String externalImageUrl(String url, {int? width, int? height, bool cover = true}) => url;

  @override
  Future<List<MediaItem>> fetchContinueWatching({int? count = 20, Set<String> excludedLibraryIds = const {}}) async {
    onDeckCalls++;
    return continueWatching;
  }

  @override
  Future<List<MediaLibrary>> fetchLibraries() async => libraries;

  @override
  Future<List<MediaHub>> fetchGlobalHubs({
    int limit = defaultHubPreviewLimit,
    bool includePlaybackHubs = true,
    HubFetchDiagnostics? diagnostics,
  }) async {
    hubCalls++;
    return hubs;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Publishes Continue Watching immediately while holding the hub leg open.
class _SplitLoadingFakeClient implements MediaServerClient {
  @override
  final Object authenticationSessionId = Object();

  _SplitLoadingFakeClient({required this.continueWatching, this.gateContinueWatching = false});

  final List<MediaItem> continueWatching;
  final bool gateContinueWatching;
  final Completer<List<MediaItem>> _continueWatchingGate = Completer<List<MediaItem>>();
  final Completer<List<MediaHub>> _hubGate = Completer<List<MediaHub>>();

  @override
  ServerId get serverId => ServerId('server_1');

  @override
  String? get serverName => 'Server';

  @override
  MediaBackend get backend => MediaBackend.plex;

  @override
  ServerCapabilities get capabilities => ServerCapabilities.plex;

  @override
  Future<List<MediaItem>> fetchContinueWatching({int? count = 20, Set<String> excludedLibraryIds = const {}}) async =>
      gateContinueWatching ? _continueWatchingGate.future : continueWatching;

  @override
  Future<List<MediaLibrary>> fetchLibraries() async => const [];

  @override
  Future<List<MediaHub>> fetchGlobalHubs({
    int limit = defaultHubPreviewLimit,
    bool includePlaybackHubs = true,
    HubFetchDiagnostics? diagnostics,
  }) => _hubGate.future;

  @override
  void close() {
    if (!_hubGate.isCompleted) _hubGate.complete(const []);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// Hub client that holds each fetch open until [release], so a test can act
/// while a Discover load pass is genuinely in flight.
class _GatedHubsFakeClient implements MediaServerClient {
  @override
  final Object authenticationSessionId = Object();

  _GatedHubsFakeClient({required this.hubs});

  final List<MediaHub> hubs;
  int hubCalls = 0;
  final _gates = <Completer<List<MediaHub>>>[];

  void release() {
    for (final gate in _gates.where((g) => !g.isCompleted)) {
      gate.complete(hubs);
    }
  }

  @override
  ServerId get serverId => ServerId('server_1');

  @override
  String? get serverName => 'Server';

  @override
  MediaBackend get backend => MediaBackend.plex;

  @override
  ServerCapabilities get capabilities => ServerCapabilities.plex;

  @override
  Future<List<MediaItem>> fetchContinueWatching({int? count = 20, Set<String> excludedLibraryIds = const {}}) async =>
      const [];

  @override
  Future<List<MediaLibrary>> fetchLibraries() async => const [];

  @override
  Future<List<MediaHub>> fetchGlobalHubs({
    int limit = defaultHubPreviewLimit,
    bool includePlaybackHubs = true,
    HubFetchDiagnostics? diagnostics,
  }) {
    hubCalls++;
    final gate = Completer<List<MediaHub>>();
    _gates.add(gate);
    return gate.future;
  }

  /// Reached by `MultiServerManager.dispose()` via `_closeClientGracefully`.
  /// Releases any gate still open so teardown cannot leave a fetch hanging.
  @override
  void close() => release();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MenuAccountFixture extends ChangeNotifier implements ActiveProfileProvider {
  @override
  final Profile active = Profile.local(id: 'household', displayName: 'Household', createdAt: DateTime(2026));
  @override
  String get activeId => active.id;
  @override
  List<Profile> get profiles => [active];
  @override
  bool get isBinding => false;
  @override
  final Map<String, JellyfinConnection> connectionsById = {
    for (final name in ['Alice', 'Bob'])
      'machine/$name': JellyfinConnection(
        id: 'machine/$name',
        baseUrl: 'https://media.invalid',
        serverName: 'Family',
        serverMachineId: 'machine',
        userId: name,
        userName: name,
        accessToken: '',
        deviceId: 'device-$name',
        createdAt: DateTime(2026),
      ),
  };
  @override
  Map<String, List<ProfileConnection>> get connectionsByProfile => {
    active.id: [
      for (final account in connectionsById.values)
        ProfileConnection(
          profileId: active.id,
          connectionId: account.id,
          userIdentifier: account.userId,
          isSelectedForServer: account.userId == 'Alice',
        ),
    ],
  };
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _MenuAccountBinder implements ActiveProfileBinder {
  (String, String)? selected;
  @override
  Future<void> selectMediaBrowserAccount(String profileId, String connectionId) async {
    selected = (profileId, connectionId);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeProfileRegistry extends ProfileRegistry {
  _FakeProfileRegistry(super.db);

  @override
  Stream<List<Profile>> watchProfiles() => Stream.value(const []);

  @override
  Future<List<Profile>> list() async => const [];
}

class _FakeConnectionRegistry extends ConnectionRegistry {
  _FakeConnectionRegistry(super.db);

  @override
  Stream<List<Connection>> watchConnections() => Stream.value(const []);

  @override
  Future<List<Connection>> list() async => const [];
}

class _FakeProfileConnectionRegistry extends ProfileConnectionRegistry {
  _FakeProfileConnectionRegistry(super.db);

  @override
  Stream<List<ProfileConnection>> watchAll() => Stream.value(const []);
}
