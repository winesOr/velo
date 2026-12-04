import 'dart:async';
import 'dart:io';

import 'package:background_downloader/background_downloader.dart' show RequireWiFi;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plezy/connection/connection.dart';
import 'package:plezy/connection/connection_registry.dart';
import 'package:plezy/profiles/profile.dart';
import 'package:plezy/profiles/profile_connection.dart';
import 'package:plezy/database/app_database.dart';
import 'package:plezy/focus/input_mode_tracker.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_kind.dart';
import 'package:plezy/media/media_library.dart';
import 'package:plezy/profiles/active_profile_provider.dart';
import 'package:plezy/profiles/plex_home_service.dart';
import 'package:plezy/profiles/profile_connection_registry.dart';
import 'package:plezy/profiles/profile_registry.dart';
import 'package:plezy/providers/account_preferences_controller.dart';
import 'package:plezy/providers/hidden_libraries_provider.dart';
import 'package:plezy/providers/libraries_provider.dart';
import 'package:plezy/providers/download_provider.dart';
import 'package:plezy/providers/seerr_account_provider.dart';
import 'package:plezy/providers/theme_provider.dart';
import 'package:plezy/providers/trackers_provider.dart';
import 'package:plezy/screens/settings/settings_screen.dart';
import 'package:plezy/screens/settings/network_cache_settings_screen.dart';
import 'package:plezy/screens/settings/playback_settings_screen.dart';
import 'package:plezy/services/background_work_diagnostics_service.dart';
import 'package:plezy/services/crash_reporting_config.dart';
import 'package:plezy/services/donation_service.dart';
import 'package:plezy/services/download_storage_service.dart';
import 'package:plezy/services/download_manager_service.dart';
import 'package:plezy/services/file_picker_service.dart';
import 'package:plezy/services/fullscreen_state_manager.dart';
import 'package:plezy/services/settings_export_service.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/services/storage_service.dart';
import 'package:plezy/services/update_service.dart';
import 'package:plezy/theme/mono_theme.dart';
import 'package:plezy/utils/platform_detector.dart';
import 'package:plezy/widgets/app_icon.dart';
import 'package:plezy/widgets/backend_badge.dart';
import 'package:plezy/screens/settings/subtitle_styling_screen.dart';
import 'package:plezy/widgets/dialog_action_button.dart';
import 'package:plezy/widgets/focusable_list_tile.dart';
import 'package:plezy/widgets/loading_indicator_box.dart';
import 'package:plezy/widgets/setting_tile.dart';
import 'package:plezy/widgets/settings_section.dart';
import 'package:provider/provider.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../test_helpers/io_fakes.dart';
import '../../test_helpers/prefs.dart';
import '../../test_helpers/tablet_screenshots.dart';
import 'package:plezy/screens/settings/settings_category_pane.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late PathProviderPlatform originalPathProvider;
  late _FakeDirectoryPicker directoryPicker;
  late Directory temporaryDirectory;

  setUpAll(() {
    originalPathProvider = PathProviderPlatform.instance;
    LocaleSettings.setLocaleSync(AppLocale.en);
    PackageInfo.setMockInitialValues(
      appName: 'Velo',
      packageName: 'com.test.velo',
      version: '9.8.7',
      buildNumber: '42',
      buildSignature: '',
    );
  });

  setUp(() async {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    DownloadStorageService.resetForTesting();
    temporaryDirectory = await Directory.systemTemp.createTemp('plezy_settings_screen_test_');
    PathProviderPlatform.instance = FakePathProvider(temporaryDirectory);
    TvDetectionService.debugSetAppleTVOverride(false);
    PlatformDetector.debugSetIsDesktopOSOverride(false);
    directoryPicker = _FakeDirectoryPicker();
    FilePickerService.setDelegateForTesting(directoryPicker);
  });

  tearDown(() async {
    TvDetectionService.debugSetAppleTVOverride(null);
    PlatformDetector.debugSetIsDesktopOSOverride(null);
    DownloadStorageService.resetForTesting();
    FilePickerService.setDelegateForTesting(null);
    SettingsService.resetForTesting();
    PathProviderPlatform.instance = originalPathProvider;
    if (temporaryDirectory.existsSync()) {
      await temporaryDirectory.delete(recursive: true);
    }
  });

  for (final size in [const Size(820, 1180), const Size(1180, 820)]) {
    testWidgets('tablet settings selects a category beside its real controls at $size', (tester) async {
      await loadTabletFonts();
      await (FontLoader('SettingsFixture')..addFont(rootBundle.load('assets/go-noto-current-regular.ttf'))).load();
      final harness = await _pumpSettingsScreen(tester, size: size, fixtureFont: true);
      addTearDown(() => harness.dispose(tester));
      expect(find.byType(SettingsCategoryPane), findsOneWidget);
      final categories = tester.widget<SettingsCategoryPane>(find.byType(SettingsCategoryPane)).categories;
      expect(categories.map((category) => category.id), [
        'connections',
        'playback',
        'subtitles',
        'danmaku',
        'together',
        'appearance',
        'downloads',
        'services',
        'network',
        'about',
      ]);
      expect(categories[6].title, t.settings.downloadsOffline);
      expect(categories[7].title, t.settings.connectionsIntegrations);
      final category = find.byWidgetPredicate(
        (w) => w is FocusableListTile && w.focusNode?.debugLabel == 'settings_category_subtitles',
      );
      await tester.tap(category);
      await tester.pumpAndSettle();
      expect(find.byType(SubtitleStylingScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
      await captureTablet(
        tester,
        find.ancestor(of: find.byType(SettingsScreen), matching: find.byType(RepaintBoundary)).first,
        'settings-${size.width.toInt()}',
      );
    });
  }
  for (final width in [520.0, 600.0]) {
    testWidgets('tablet split view keeps settings reachable at width $width', (tester) async {
      final harness = await _pumpSettingsScreen(tester, size: Size(width, 1180));
      addTearDown(() => harness.dispose(tester));
      expect(find.byType(SettingsCategoryPane), findsNothing);
      expect(find.byKey(const ValueKey('settings-identity-summary')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('TV category list previews on focus but only enters details on select', (tester) async {
    TvDetectionService.debugSetAppleTVOverride(true);
    final harness = await _pumpSettingsScreen(tester, size: const Size(960, 540));
    addTearDown(() => harness.dispose(tester));
    final pane = tester.state<SettingsCategoryPaneState>(find.byType(SettingsCategoryPane));
    pane.focusCategory();
    await _pumpUi(tester);

    bool focusInDetails() =>
        FocusManager.instance.primaryFocus?.ancestors.any((n) => n.debugLabel == 'settings_category_details') ?? false;
    final visited = <String>[];
    for (var i = 0; i < 6; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await _pumpUi(tester);
      final focused = FocusManager.instance.primaryFocus?.debugLabel ?? '';
      expect(focusInDetails(), isFalse, reason: 'arrow down must stay in the category list');
      expect(focused, startsWith('settings_category_'));
      visited.add(focused);
    }
    expect(visited, contains('settings_category_services'));
    expect(_focusableTileFor(t.settings.services), findsOneWidget);
    expect(find.text(t.settings.companionRemoteServer), findsOneWidget);

    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await _pumpUi(tester);
    expect(focusInDetails(), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await _pumpUi(tester);
    expect(focusInDetails(), isFalse);
    expect(FocusManager.instance.primaryFocus?.debugLabel, visited.last);
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV settings renders every category without layout errors', (tester) async {
    TvDetectionService.debugSetAppleTVOverride(true);
    await loadTabletFonts();
    await (FontLoader('SettingsFixture')..addFont(rootBundle.load('assets/go-noto-current-regular.ttf'))).load();
    final harness = await _pumpSettingsScreen(tester, size: const Size(960, 540), fixtureFont: true);
    addTearDown(() => harness.dispose(tester));
    final pane = tester.state<SettingsCategoryPaneState>(find.byType(SettingsCategoryPane));
    pane.focusCategory();
    await _pumpUi(tester);
    final seen = <String>{};
    while (true) {
      final focused = FocusManager.instance.primaryFocus?.debugLabel ?? '';
      if (!focused.startsWith('settings_category_') || !seen.add(focused)) break;
      expect(tester.takeException(), isNull, reason: focused);
      await captureTv(
        tester,
        find.ancestor(of: find.byType(SettingsScreen), matching: find.byType(RepaintBoundary)).first,
        'settings-${focused.substring('settings_category_'.length)}',
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await _pumpUi(tester);
    }
    expect(seen, {
      'settings_category_connections',
      'settings_category_playback',
      'settings_category_subtitles',
      'settings_category_danmaku',
      'settings_category_together',
      'settings_category_appearance',
      'settings_category_services',
      'settings_category_network',
      'settings_category_about',
    });
    expect(find.text(t.settings.general), findsOneWidget);
    expect(find.text(t.settings.debugLogging), findsOneWidget);
  });

  testWidgets('TV category list enters details with arrow right', (tester) async {
    TvDetectionService.debugSetAppleTVOverride(true);
    final harness = await _pumpSettingsScreen(tester, size: const Size(960, 540));
    addTearDown(() => harness.dispose(tester));
    tester.state<SettingsCategoryPaneState>(find.byType(SettingsCategoryPane)).focusCategory();
    await _pumpUi(tester);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await _pumpUi(tester);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'settings_category_playback');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await _pumpUi(tester);
    expect(
      FocusManager.instance.primaryFocus?.ancestors.any((n) => n.debugLabel == 'settings_category_details'),
      isTrue,
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
    await _pumpUi(tester);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'settings_category_playback');
  });

  testWidgets('tablet settings returns to one column for enlarged text', (tester) async {
    final harness = await _pumpSettingsScreen(tester, size: const Size(820, 1180), textScale: 2);
    addTearDown(() => harness.dispose(tester));
    expect(find.byType(SettingsCategoryPane), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final fixture in [
    (name: 'dark', dark: true, width: 390.0, scale: 1.0),
    (name: 'light', dark: false, width: 390.0, scale: 1.0),
    (name: 'narrow_large', dark: true, width: 320.0, scale: 2.0),
  ]) {
    testWidgets('settings overview visual fixture ${fixture.name}', (tester) async {
      await (FontLoader('SettingsFixture')..addFont(rootBundle.load('assets/go-noto-current-regular.ttf'))).load();
      await (FontLoader(
        'packages/material_symbols_icons/MaterialSymbolsRounded',
      )..addFont(rootBundle.load('packages/material_symbols_icons/lib/fonts/MaterialSymbolsRounded.ttf'))).load();
      await tester.runAsync(() => LocaleSettings.setLocale(AppLocale.zh));
      addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.en));
      final fullscreen = FullscreenStateManager();
      final wasFullscreen = fullscreen.isFullscreen;
      fullscreen.setFullscreen(true);
      addTearDown(() => fullscreen.setFullscreen(wasFullscreen));
      final harness = await _pumpSettingsScreen(
        tester,
        size: Size(fixture.width, 844),
        textScale: fixture.scale,
        dark: fixture.dark,
        fixtureFont: true,
        initialLibraries: const [
          MediaLibrary(
            id: 'movies',
            backend: MediaBackend.emby,
            title: 'Films',
            serverId: 'emby-a',
            kind: MediaKind.movie,
          ),
        ],
      );
      addTearDown(() => harness.dispose(tester));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.byKey(const ValueKey('settings-identity-summary')), findsOneWidget);
      expect(find.text('Emby · 1 台服务器'), findsOneWidget);
      final groups = tester.widgetList<SettingsGroup>(find.byType(SettingsGroup)).toList();
      final delegate =
          tester
                  .widget<SliverList>(
                    find.descendant(of: find.byType(SettingsScreen), matching: find.byType(SliverList)).first,
                  )
                  .delegate
              as SliverChildListDelegate;
      expect(delegate.children.whereType<SettingsGroup>().map((group) => group.title), [
        t.settings.viewingExperience,
        t.settings.personalization,
        t.settings.resourcesServices,
        t.settings.application,
      ]);
      for (var index = 1; index < groups.length; index++) {
        expect(
          tester.getRect(find.byWidget(groups[index])).top,
          greaterThan(tester.getRect(find.byWidget(groups[index - 1])).top),
        );
      }
      if (fixture.scale == 1) {
        final subtitles = find.byWidgetPredicate(
          (widget) => widget is SettingNavigationTile && widget.title == t.settings.subtitles,
        );
        expect(tester.getSize(subtitles).height, 51);
      }
      await expectLater(find.byType(SettingsScreen), matchesGoldenFile('goldens/settings_phone_${fixture.name}.png'));
    });
  }

  testWidgets('settings groups real identity and subtitle shortcut reuses existing parameter page', (tester) async {
    final harness = await _pumpSettingsScreen(
      tester,
      initialLibraries: const [
        MediaLibrary(
          id: 'movies',
          backend: MediaBackend.emby,
          title: 'Films',
          serverId: 'emby-a',
          serverName: 'Emby A',
          kind: MediaKind.movie,
        ),
      ],
    );
    addTearDown(() => harness.dispose(tester));
    expect(find.text(t.settings.viewingExperience), findsOneWidget);
    expect(find.text(t.settings.personalization), findsOneWidget);
    expect(find.text(t.settings.resourcesServices), findsOneWidget);
    final identity = find.byKey(const ValueKey('settings-identity-summary'));
    expect(
      find.descendant(of: identity, matching: find.text('Emby · ${t.settings.serverSummary(count: 1)}')),
      findsOneWidget,
    );
    expect(
      tester.widget<BackendBadge>(find.descendant(of: identity, matching: find.byType(BackendBadge))).backend,
      MediaBackend.emby,
    );
    expect(find.text(t.settings.serverCount(count: 1)), findsOneWidget);
    expect(find.text(t.settings.followPoster), findsOneWidget);
    expect(find.text(t.settings.skipMarkerModeAuto), findsOneWidget);
    expect(find.text('9.8.7'), findsOneWidget);
    expect(find.text(t.settings.playbackBufferAuto), findsOneWidget);
    await SettingsService.instance.write(SettingsService.playbackBufferTier, PlaybackBufferTier.large);
    await _pumpUi(tester);
    expect(find.text(t.settings.playbackBufferLarge), findsOneWidget);
    expect(find.text(t.settings.playbackBufferAuto), findsNothing);
    await tester.tap(find.text(t.settings.subtitles).last);
    await _pumpUi(tester);
    expect(find.byType(SubtitleStylingScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('settings counts two bound accounts on one offline server', (tester) async {
    final harness = await _pumpSettingsScreen(tester, accountNames: ['Alice', 'Bob']);
    addTearDown(() => harness.dispose(tester));
    final counts = t.connections.serverAccountSummary(servers: 1, accounts: 2);
    expect(find.text('Jellyfin · $counts'), findsOneWidget);
    expect(find.text(counts), findsOneWidget);
  });

  for (final dark in [false, true]) {
    testWidgets('settings overview and subpage use readable status icons, dark=$dark', (tester) async {
      final harness = await _pumpSettingsScreen(tester, size: const Size(480, 850), dark: dark);
      addTearDown(() => harness.dispose(tester));
      void expectStatusBar() {
        final view = tester.binding.renderViews.single;
        final overlay = view.debugLayer!.find<SystemUiOverlayStyle>(Offset(tester.view.physicalSize.width / 2, 1));
        expect(overlay?.statusBarIconBrightness, dark ? Brightness.light : Brightness.dark);
        expect(overlay?.statusBarBrightness, dark ? Brightness.dark : Brightness.light);
      }

      expectStatusBar();
      await tester.tap(find.text(t.settings.subtitles));
      await _pumpUi(tester);
      expect(find.byType(SubtitleStylingScreen), findsOneWidget);
      expectStatusBar();
    });
  }

  testWidgets('narrow light settings keeps compact title and large text rows reachable', (tester) async {
    final harness = await _pumpSettingsScreen(
      tester,
      size: const Size(320, 740),
      textScale: 2,
      dark: false,
      initialLibraries: const [
        MediaLibrary(
          id: 'movies',
          backend: MediaBackend.emby,
          title: 'Films',
          serverId: 'emby-a',
          serverName: 'Emby A',
          kind: MediaKind.movie,
        ),
        MediaLibrary(
          id: 'movies',
          backend: MediaBackend.jellyfin,
          title: 'Films',
          serverId: 'jellyfin-a',
          serverName: 'Jellyfin A',
          kind: MediaKind.movie,
        ),
        MediaLibrary(
          id: 'movies',
          backend: MediaBackend.plex,
          title: 'Films',
          serverId: 'plex-a',
          serverName: 'Plex A',
          kind: MediaKind.movie,
        ),
      ],
    );
    addTearDown(() => harness.dispose(tester));
    final title = tester.widget<Text>(find.text(t.settings.title));
    expect(title.style!.fontSize, 21);
    expect(find.text('Emby / Jellyfin / Plex · ${t.settings.serverSummary(count: 3)}'), findsOneWidget);
    final subtitles = find.text(t.settings.subtitles);
    await tester.ensureVisible(subtitles);
    await _pumpUi(tester);
    await tester.tap(subtitles);
    await _pumpUi(tester);
    expect(find.byType(SubtitleStylingScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('system back closes Manage Libraries without popping pushed settings', (tester) async {
    final harness = await _pumpSettingsScreen(
      tester,
      openCategory: t.settings.serverAccounts,
      pushSettingsRoute: true,
      initialLibraries: const [
        MediaLibrary(
          id: 'maestro-movies',
          backend: MediaBackend.jellyfin,
          title: 'Maestro Movies',
          kind: MediaKind.movie,
        ),
      ],
    );
    addTearDown(() => harness.dispose(tester));

    await tester.tap(find.text(t.libraries.manageLibraries));
    await _pumpUi(tester);
    expect(find.text('Maestro Movies'), findsOneWidget);

    // Android can dispatch one physical Back through both the focused key
    // path and Navigator.popRoute. The old modal fallback consumed one path
    // and let the other pop Settings itself.
    await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
    await tester.binding.handlePopRoute();
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
    await _pumpUi(tester);

    expect(find.text('Maestro Movies'), findsNothing, reason: 'system back dismisses the sheet');
    expect(find.text(t.libraries.manageLibraries), findsOneWidget, reason: 'the settings category remains current');
    expect(find.text('Settings launcher'), findsNothing, reason: 'system back must not pop the settings route');
  });

  testWidgets('overview categories keep diagnostics hidden and secondary controls keyboard activatable', (
    tester,
  ) async {
    final harness = await _pumpSettingsScreen(tester);
    addTearDown(() => harness.dispose(tester));
    expect(find.text(t.settings.clearImageCache), findsNothing);
    expect(find.text(t.settings.downloadOnWifiOnly), findsNothing);
    expect(find.text(t.settings.exportSettings), findsNothing);
    expect(DonationService.isEnabled, isFalse);
    expect(find.text(t.settings.supportDeveloper), findsNothing);
    await tester.tap(find.text(t.watchTogether.title));
    await _pumpUi(tester);
    final relay = tester.widget<ListTile>(
      find.descendant(of: _focusableTileFor(t.settings.watchTogetherRelay), matching: find.byType(ListTile)),
    );
    relay.focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await _pumpUi(tester);
    expect(find.byWidgetPredicate((widget) => widget is AlertDialog), findsOneWidget);
    Navigator.of(tester.element(find.byWidgetPredicate((widget) => widget is AlertDialog))).pop();
    await _pumpUi(tester);
    Navigator.of(tester.element(find.text(t.settings.watchTogetherRelay))).pop();
    await _pumpUi(tester);
    await tester.tap(find.text(t.settings.aboutVelo));
    await _pumpUi(tester);
    expect(_navigationTileFor(t.settings.exportSettings), findsOneWidget);
    expect(_navigationTileFor(t.settings.importSettings), findsOneWidget);
    if (!CrashReportingConfig.enabled) {
      expect(find.text(t.settings.crashReporting), findsNothing);
    }
    expect(find.text(t.settings.clearImageCache), findsNothing);
    Navigator.of(tester.element(find.text(t.settings.exportSettings))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.settings.networkCache));
    await _pumpUi(tester);
    expect(find.byType(NetworkCacheSettingsScreen), findsOneWidget);
    final cache = tester.widget<ListTile>(
      find.descendant(of: _focusableTileFor(t.settings.clearImageCache), matching: find.byType(ListTile)),
    );
    expect(cache.focusNode!.canRequestFocus, isTrue);
    await tester.tap(find.text(t.settings.clearImageCache));
    await _pumpUi(tester);
    expect(find.byWidgetPredicate((widget) => widget is AlertDialog), findsOneWidget);
  });

  testWidgets('network cache navigation preserves confirmation, failures and retry', (tester) async {
    final harness = await _pumpSettingsScreen(tester, openCategory: t.settings.networkCache);
    addTearDown(() => harness.dispose(tester));
    expect(find.byType(NetworkCacheSettingsScreen), findsOneWidget);
    expect(find.text(t.settings.homeCacheAutomaticDescription), findsOneWidget);
    expect(find.byType(SettingSwitchTile), findsNothing);
    await tester.tap(find.text(t.settings.videoPlayback));
    await _pumpUi(tester);
    expect(find.byType(PlaybackSettingsScreen), findsOneWidget);
    Navigator.of(tester.element(find.byType(PlaybackSettingsScreen))).pop();
    await tester.pumpAndSettle();

    var calls = 0;
    final clearing = Completer<void>();
    Navigator.of(tester.element(find.byType(NetworkCacheSettingsScreen))).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => NetworkCacheSettingsScreen(
          imageCacheClearer: () {
            calls++;
            if (calls == 1) throw const FileSystemException('test cache failure');
            return clearing.future;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.settings.clearImageCache));
    await _pumpUi(tester);
    await tester.tap(find.text(t.common.cancel));
    await _pumpUi(tester);
    expect(calls, 0);

    await tester.tap(find.text(t.settings.clearImageCache));
    await _pumpUi(tester);
    await tester.tap(find.text(t.common.clear));
    await _pumpUi(tester);
    expect(calls, 1);
    expect(find.text(t.settings.clearImageCacheFailed), findsOneWidget);
    expect(find.text(t.settings.clearImageCacheSuccess), findsNothing);

    await tester.tap(find.text(t.settings.clearImageCache));
    await _pumpUi(tester);
    await tester.tap(find.text(t.common.clear));
    await _pumpUi(tester);
    expect(find.text(t.common.loading), findsOneWidget);
    await tester.tap(find.text(t.settings.clearImageCache));
    await _pumpUi(tester);
    expect(calls, 2);
    expect(find.byType(AlertDialog), findsNothing);
    clearing.complete();
    await _pumpUi(tester);
    expect(find.text(t.settings.clearImageCacheSuccess), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('special download and generic update rows keep rich content on the shared compact row', (tester) async {
    final harness = await _pumpSettingsScreen(tester, openCategory: t.settings.downloadsOffline);
    addTearDown(() => harness.dispose(tester));

    if (Platform.isIOS) {
      expect(find.text(t.settings.downloadLocationDefault), findsNothing);
    } else {
      final downloadTileFinder = _focusableTileFor(t.settings.downloadLocationDefault);
      final materialDownloadTile = tester.widget<ListTile>(
        find.descendant(of: downloadTileFinder, matching: find.byType(ListTile)),
      );
      final downloadTile = tester.widget<FocusableListTile>(downloadTileFinder);
      final subtitle = downloadTile.subtitle! as Text;

      expect(_navigationTileFor(t.settings.downloadLocationDefault), findsNothing);
      expect(materialDownloadTile.dense, isFalse);
      expect(materialDownloadTile.visualDensity, VisualDensity.standard);
      expect(downloadTile.dense, isNull);
      expect(downloadTile.visualDensity, isNull);
      expect(downloadTile.leading, isA<AppIcon>());
      expect(downloadTile.trailing, isA<AppIcon>());
      expect(subtitle.maxLines, 2);
      expect(subtitle.overflow, TextOverflow.ellipsis);
      expect(downloadTile.onTap, isNotNull);

      await tester.tap(find.text(t.settings.downloadLocationDefault));
      await _pumpUi(tester);
      expect(find.byWidgetPredicate((widget) => widget is AlertDialog), findsOneWidget);
      expect(find.text(t.settings.downloadLocationDescription), findsOneWidget);
      Navigator.of(tester.element(find.byWidgetPredicate((widget) => widget is AlertDialog))).pop();
      await _pumpUi(tester);
    }

    Navigator.of(tester.element(find.text(t.settings.downloads))).pop();
    await _pumpUi(tester);
    await tester.tap(find.text(t.settings.aboutVelo));
    await _pumpUi(tester);

    if (!UpdateService.isUpdateCheckAvailable) {
      expect(find.text(t.settings.checkForUpdates), findsNothing);
      return;
    }

    if (UpdateService.useNativeUpdater) {
      expect(_navigationTileFor(t.settings.checkForUpdates), findsOneWidget);
      return;
    }

    final updateTileFinder = _focusableTileFor(t.settings.checkForUpdates);
    final materialUpdateTile = tester.widget<ListTile>(
      find.descendant(of: updateTileFinder, matching: find.byType(ListTile)),
    );
    final updateTile = tester.widget<FocusableListTile>(updateTileFinder);

    expect(_navigationTileFor(t.settings.checkForUpdates), findsNothing);
    expect(updateTile.dense, isNull);
    expect(materialUpdateTile.dense, isFalse);
    expect(materialUpdateTile.visualDensity, VisualDensity.standard);
    expect(updateTile.visualDensity, isNull);
    expect(updateTile.trailing, isA<AppIcon>());
    expect(updateTile.onTap, isNotNull);
    expect(find.descendant(of: updateTileFinder, matching: find.byType(LoadingIndicatorBox)), findsNothing);

    // The generic updater deliberately remains a FocusableListTile: unlike a
    // SettingNavigationTile, its trailing slot can be replaced by the progress
    // indicator and its callback disabled while a request is in flight.
    expect(materialUpdateTile.focusNode, isNotNull);
  });

  testWidgets('background downloads tile renders and opens the injected blocked status', (tester) async {
    const channel = MethodChannel('com.plezy/device.settings-background-test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
      return switch (call.method) {
        'getBackgroundWorkSignals' => {
          'verdict': 'blocked',
          'reasons': ['background_restricted'],
        },
        'openBackgroundSettings' => true,
        _ => null,
      };
    });
    final diagnostics = BackgroundWorkDiagnosticsService.forTesting(channel: channel);
    await diagnostics.refresh();
    final harness = await _pumpSettingsScreen(
      tester,
      openCategory: t.settings.downloadsOffline,
      backgroundWorkDiagnosticsService: diagnostics,
    );
    addTearDown(() async {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
      await harness.dispose(tester);
      diagnostics.dispose();
    });

    expect(find.text(t.downloads.backgroundWarning.statusTile), findsOneWidget);
    expect(find.text(t.downloads.backgroundWarning.statusBlocked), findsOneWidget);

    await tester.tap(find.text(t.downloads.backgroundWarning.statusTile));
    await _pumpUi(tester);

    expect(find.text(t.downloads.backgroundWarning.sheetTitle), findsOneWidget);
  });

  testWidgets('unprobed background diagnostics stay unknown instead of claiming success', (tester) async {
    final diagnostics = BackgroundWorkDiagnosticsService.forTesting();
    final harness = await _pumpSettingsScreen(
      tester,
      openCategory: t.settings.downloadsOffline,
      backgroundWorkDiagnosticsService: diagnostics,
    );
    addTearDown(() async {
      await harness.dispose(tester);
      diagnostics.dispose();
    });

    expect(find.text(t.downloads.backgroundWarning.statusUnknown), findsOneWidget);
    expect(find.text(t.downloads.backgroundWarning.statusOk), findsNothing);
  });

  testWidgets('background downloads tile is absent when diagnostics are unsupported', (tester) async {
    final diagnostics = BackgroundWorkDiagnosticsService.forTesting(supported: false);
    final harness = await _pumpSettingsScreen(
      tester,
      openCategory: t.settings.downloadsOffline,
      backgroundWorkDiagnosticsService: diagnostics,
    );
    addTearDown(() async {
      await harness.dispose(tester);
      diagnostics.dispose();
    });

    expect(find.text(t.downloads.backgroundWarning.statusTile), findsNothing);
  });

  testWidgets('relay dialog rejects invalid bases without persisting them', (tester) async {
    final harness = await _pumpSettingsScreen(tester, openCategory: t.watchTogether.title);
    addTearDown(() => harness.dispose(tester));

    await tester.tap(find.text(t.settings.watchTogetherRelay));
    await _pumpUi(tester);
    await tester.enterText(find.byType(TextField), 'ws://opaque-user@relay.example.test/path?wrong=route');
    await tester.tap(find.text(t.common.save));
    await _pumpUi(tester);

    expect(find.byWidgetPredicate((widget) => widget is AlertDialog), findsOneWidget);
    expect(find.text(t.settings.watchTogetherRelayInvalid), findsOneWidget);
    expect(SettingsService.instance.read(SettingsService.customRelayUrl), isNull);
  });

  testWidgets('relay dialog saves and reopens the canonical base', (tester) async {
    final harness = await _pumpSettingsScreen(tester, openCategory: t.watchTogether.title);
    addTearDown(() => harness.dispose(tester));

    await tester.tap(find.text(t.settings.watchTogetherRelay));
    await _pumpUi(tester);
    await tester.enterText(find.byType(TextField), '  HTTP://Relay.Example.Test:8080/prefix///  ');
    await tester.tap(find.text(t.common.save));
    await _pumpUi(tester);

    expect(find.byWidgetPredicate((widget) => widget is AlertDialog), findsNothing);
    expect(SettingsService.instance.read(SettingsService.customRelayUrl), 'http://relay.example.test:8080/prefix');

    await tester.tap(find.text(t.settings.watchTogetherRelay));
    await _pumpUi(tester);
    expect(find.widgetWithText(TextField, 'http://relay.example.test:8080/prefix'), findsOneWidget);
  });

  testWidgets('selected download folder becomes the persisted location', (tester) async {
    final selectedDirectory = Directory('${temporaryDirectory.path}/selected-downloads');
    directoryPicker.directoryPath = selectedDirectory.path;
    final harness = await _pumpSettingsScreen(tester, openCategory: t.settings.downloadsOffline);
    addTearDown(() => harness.dispose(tester));

    await tester.tap(find.text(t.settings.downloadLocationDefault));
    await _pumpUi(tester);
    await tester.tap(find.text(t.settings.selectFolder));
    await _pumpUi(tester);

    expect(SettingsService.instance.read(SettingsService.customDownloadPath), selectedDirectory.path);
  });

  testWidgets('toggling Wi-Fi only re-evaluates downloads that are already queued', (tester) async {
    final requirements = <RequireWiFi>[];
    final harness = await _pumpSettingsScreen(
      tester,
      openCategory: t.settings.downloadsOffline,
      requireWiFiOverride: (requirement) async {
        requirements.add(requirement);
        return true;
      },
    );
    addTearDown(() => harness.dispose(tester));

    await tester.tap(find.text(t.settings.downloadOnWifiOnly));
    await _pumpUi(tester);
    expect(SettingsService.instance.read(SettingsService.downloadOnWifiOnly), isTrue);

    await tester.tap(find.text(t.settings.downloadOnWifiOnly));
    await _pumpUi(tester);

    expect(requirements, [RequireWiFi.forAllTasks, RequireWiFi.forNoTasks]);
  });

  testWidgets('importing Wi-Fi only applies it to downloads that are already queued', (tester) async {
    final requirements = <RequireWiFi>[];
    final harness = await _pumpSettingsScreen(
      tester,
      openCategory: t.settings.aboutVelo,
      requireWiFiOverride: (requirement) async {
        requirements.add(requirement);
        return true;
      },
      settingsImporter: () async {
        await SettingsService.instance.write(SettingsService.downloadOnWifiOnly, true);
        return const ImportResult(keysImported: 1, keysSkipped: 0);
      },
    );
    addTearDown(() => harness.dispose(tester));

    await tester.tap(find.text(t.settings.importSettings));
    await _pumpUi(tester);
    await tester.tap(find.widgetWithText(DialogActionButton, t.settings.importSettings));
    await _pumpUi(tester);

    expect(SettingsService.instance.read(SettingsService.downloadOnWifiOnly), isTrue);
    expect(requirements, [RequireWiFi.forAllTasks]);
  });

  for (final reset in [false, true]) {
    testWidgets('${reset ? 'reset' : 'import'} applies stored effects after leaving settings', (tester) async {
      final gate = Completer<void>();
      var pickerOpened = false;
      final requirements = <RequireWiFi>[];
      final settings = await SettingsService.getInstance();
      if (reset) await settings.write(SettingsService.downloadOnWifiOnly, true);
      final harness = await _pumpSettingsScreen(
        tester,
        openCategory: t.settings.aboutVelo,
        pushSettingsRoute: true,
        requireWiFiOverride: (requirement) async {
          requirements.add(requirement);
          return true;
        },
        downloadStorageRefreshGate: reset ? gate : null,
        settingsImporter: () async {
          pickerOpened = true;
          await gate.future;
          return const ImportResult(keysImported: 2, keysSkipped: 0);
        },
      );
      addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.en));
      addTearDown(() => harness.dispose(tester));

      await tester.tap(find.text(reset ? t.settings.resetSettings : t.settings.importSettings));
      await _pumpUi(tester);
      await tester.tap(find.widgetWithText(DialogActionButton, reset ? t.common.reset : t.settings.importSettings));
      await tester.pumpAndSettle();
      if (reset) {
        expect(harness.locationEvents, contains('refresh'));
      } else {
        expect(pickerOpened, isTrue);
      }

      final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
      navigator.popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();
      expect(find.byType(SettingsScreen, skipOffstage: false), findsNothing);

      if (!reset) {
        await settings.write(SettingsService.downloadOnWifiOnly, true);
        await settings.write(SettingsService.appLocale, AppLocale.zh);
      }
      gate.complete();
      await tester.pumpAndSettle();
      expect(settings.read(SettingsService.downloadOnWifiOnly), !reset);
      expect(requirements, [reset ? RequireWiFi.forNoTasks : RequireWiFi.forAllTasks]);
      if (!reset) expect(LocaleSettings.currentLocale, AppLocale.zh);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('download location reset uses the provider coordinator', (tester) async {
    final settings = await SettingsService.getInstance();
    await settings.write(SettingsService.customDownloadPath, '${temporaryDirectory.path}/old-downloads');
    await settings.write(SettingsService.customDownloadPathType, 'file');
    final harness = await _pumpSettingsScreen(tester, openCategory: t.settings.downloadsOffline);
    addTearDown(() => harness.dispose(tester));

    await tester.tap(find.text(t.settings.downloadLocationCustom));
    await _pumpUi(tester);
    await tester.tap(find.text(t.settings.resetToDefault));
    await _pumpUi(tester);

    expect(harness.locationEvents, ['path:null', 'type:null', 'refresh']);
    expect(SettingsService.instance.read(SettingsService.customDownloadPath), isNull);
  });

  testWidgets('Reset All resets download location through the provider first', (tester) async {
    final settings = await SettingsService.getInstance();
    await settings.write(SettingsService.customDownloadPath, '${temporaryDirectory.path}/old-downloads');
    await settings.write(SettingsService.customDownloadPathType, 'file');
    final harness = await _pumpSettingsScreen(tester, openCategory: t.settings.aboutVelo);
    addTearDown(() => harness.dispose(tester));

    await tester.tap(find.text(t.settings.resetSettings));
    await _pumpUi(tester);
    await tester.tap(find.text(t.common.reset));
    await _pumpUi(tester);

    expect(harness.locationEvents.take(3), ['path:null', 'type:null', 'refresh']);
    expect(SettingsService.instance.read(SettingsService.customDownloadPath), isNull);
    expect(find.text(t.settings.resetSettingsSuccess), findsOneWidget);
  });

  testWidgets('crash reporting follows the build capability and preserves its privacy preference', (tester) async {
    final settings = await SettingsService.getInstance();
    await settings.write(SettingsService.crashReporting, false);
    final harness = await _pumpSettingsScreen(tester, openCategory: t.settings.aboutVelo);
    addTearDown(() => harness.dispose(tester));
    await tester.scrollUntilVisible(find.text(t.settings.debugLogging), 300, scrollable: find.byType(Scrollable).first);
    await _pumpUi(tester);

    const reportingAvailable = CrashReportingConfig.enabled;
    expect(find.text(t.settings.crashReporting), reportingAvailable ? findsOneWidget : findsNothing);
    expect(SettingsService.instance.read(SettingsService.crashReporting), isFalse);
    if (reportingAvailable) {
      await tester.tap(find.text(t.settings.crashReporting));
      await _pumpUi(tester);
      expect(SettingsService.instance.read(SettingsService.crashReporting), isTrue);
    }
  });

  testWidgets('cancelled directory picker remains silent and leaves the dialog retryable', (tester) async {
    final harness = await _pumpSettingsScreen(tester, openCategory: t.settings.downloadsOffline);
    addTearDown(() => harness.dispose(tester));

    await tester.tap(find.text(t.settings.downloadLocationDefault));
    await _pumpUi(tester);
    await tester.tap(find.text(t.settings.selectFolder));
    await _pumpUi(tester);

    expect(find.byWidgetPredicate((widget) => widget is AlertDialog), findsOneWidget);
    expect(find.text(t.settings.saveFailed), findsNothing);
    expect(find.text(t.settings.downloadLocationChanged), findsNothing);
    expect(harness.locationEvents, isEmpty);
  });

  testWidgets('directory picker platform failure uses shared settings feedback', (tester) async {
    directoryPicker.directoryError = PlatformException(code: 'picker_failed');
    final harness = await _pumpSettingsScreen(tester, openCategory: t.settings.downloadsOffline);
    addTearDown(() => harness.dispose(tester));

    await tester.tap(find.text(t.settings.downloadLocationDefault));
    await _pumpUi(tester);
    await tester.tap(find.text(t.settings.selectFolder));
    await _pumpUi(tester);

    expect(find.byWidgetPredicate((widget) => widget is AlertDialog), findsOneWidget);
    expect(find.text(t.settings.saveFailed), findsOneWidget);
    expect(harness.locationEvents, isEmpty);
  });

  testWidgets('directory filesystem failure uses shared settings feedback', (tester) async {
    directoryPicker.directoryPath = '${temporaryDirectory.path}/selected-downloads';
    final harness = await _pumpSettingsScreen(
      tester,
      openCategory: t.settings.downloadsOffline,
      writableChecker: (_) async => throw const FileSystemException('writable check failed'),
    );
    addTearDown(() => harness.dispose(tester));

    await tester.tap(find.text(t.settings.downloadLocationDefault));
    await _pumpUi(tester);
    await tester.tap(find.text(t.settings.selectFolder));
    await _pumpUi(tester);

    expect(find.byWidgetPredicate((widget) => widget is AlertDialog), findsOneWidget);
    expect(find.text(t.settings.saveFailed), findsOneWidget);
    expect(harness.locationEvents, isEmpty);
  });

  testWidgets('late directory picker completion does not use a disposed context', (tester) async {
    directoryPicker.directoryGate = Completer<String?>();
    final harness = await _pumpSettingsScreen(tester, openCategory: t.settings.downloadsOffline);

    await tester.tap(find.text(t.settings.downloadLocationDefault));
    await _pumpUi(tester);
    await tester.tap(find.text(t.settings.selectFolder));
    await tester.pump();
    await harness.dispose(tester);

    directoryPicker.directoryGate!.complete('${temporaryDirectory.path}/late-downloads');
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(harness.locationEvents, isEmpty);
  });

  testWidgets('late directory picker failure does not use a disposed context', (tester) async {
    directoryPicker.directoryGate = Completer<String?>();
    final harness = await _pumpSettingsScreen(tester, openCategory: t.settings.downloadsOffline);

    await tester.tap(find.text(t.settings.downloadLocationDefault));
    await _pumpUi(tester);
    await tester.tap(find.text(t.settings.selectFolder));
    await tester.pump();
    await harness.dispose(tester);

    directoryPicker.directoryGate!.completeError(PlatformException(code: 'late_picker_failure'));
    await tester.pump();

    expect(tester.takeException(), isNull);
    expect(harness.locationEvents, isEmpty);
  });

  testWidgets('late settings export failure does not use a disposed context', (tester) async {
    final exportGate = Completer<String?>();
    final harness = await _pumpSettingsScreen(
      tester,
      openCategory: t.settings.aboutVelo,
      settingsExporter: () => exportGate.future,
    );

    await tester.tap(find.text(t.settings.exportSettings));
    await tester.pump();
    await harness.dispose(tester);

    exportGate.completeError(PlatformException(code: 'late_export_failure'));
    await tester.pump();

    expect(tester.takeException(), isNull);
  });

  testWidgets('late settings import failure does not use a disposed context', (tester) async {
    final importGate = Completer<ImportResult?>();
    final harness = await _pumpSettingsScreen(
      tester,
      openCategory: t.settings.aboutVelo,
      settingsImporter: () => importGate.future,
    );

    await tester.tap(find.text(t.settings.importSettings));
    await _pumpUi(tester);
    await tester.tap(find.widgetWithText(DialogActionButton, t.settings.importSettings));
    await tester.pump();
    await harness.dispose(tester);

    importGate.completeError(PlatformException(code: 'late_import_failure'));
    await tester.pump();

    expect(tester.takeException(), isNull);
  });

  testWidgets('settings export platform failure uses shared settings feedback', (tester) async {
    final harness = await _pumpSettingsScreen(
      tester,
      openCategory: t.settings.aboutVelo,
      settingsExporter: () async => throw PlatformException(code: 'save_failed'),
    );
    addTearDown(() => harness.dispose(tester));

    await tester.tap(find.text(t.settings.exportSettings));
    await _pumpUi(tester);

    expect(find.text(t.settings.saveFailed), findsOneWidget);
    expect(find.text(t.settings.exportSettingsSuccess), findsNothing);
  });

  testWidgets('settings import platform failure uses shared settings feedback', (tester) async {
    final harness = await _pumpSettingsScreen(
      tester,
      openCategory: t.settings.aboutVelo,
      settingsImporter: () async => throw PlatformException(code: 'pick_failed'),
    );
    addTearDown(() => harness.dispose(tester));

    await tester.tap(find.text(t.settings.importSettings));
    await _pumpUi(tester);
    await tester.tap(find.widgetWithText(DialogActionButton, t.settings.importSettings));
    await _pumpUi(tester);

    expect(find.text(t.settings.saveFailed), findsOneWidget);
    expect(find.text(t.settings.importSettingsSuccess), findsNothing);
  });
}

Finder _navigationTileFor(String title) =>
    find.ancestor(of: find.text(title), matching: find.byType(SettingNavigationTile));

Finder _focusableTileFor(String title) => find.ancestor(of: find.text(title), matching: find.byType(FocusableListTile));
Future<void> _pumpUi(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

class _SettingsHarness {
  _SettingsHarness({
    required this.database,
    required this.plexHome,
    required this.activeProfile,
    required this.libraries,
    required this.hiddenLibraries,
    required this.theme,
    required this.trackers,
    required this.trackerHttpClients,
    required this.seerr,
    required this.downloadManager,
    required this.downloadProvider,
    required this.locationEvents,
    required this.accountPreferences,
  });

  final AppDatabase database;
  final PlexHomeService plexHome;
  final ActiveProfileProvider activeProfile;
  final LibrariesProvider libraries;
  final HiddenLibrariesProvider hiddenLibraries;
  final ThemeProvider theme;
  final TrackersProvider trackers;
  final List<FakeHttpClient> trackerHttpClients;
  final SeerrAccountProvider seerr;
  final DownloadManagerService downloadManager;
  final DownloadProvider downloadProvider;
  final List<String> locationEvents;
  final AccountPreferencesController accountPreferences;

  Future<void> dispose(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
    downloadProvider.dispose();
    downloadManager.dispose();
    hiddenLibraries.dispose();
    libraries.dispose();
    theme.dispose();
    trackers.dispose();
    seerr.dispose();
    activeProfile.dispose();
    accountPreferences.dispose();
    await plexHome.dispose();
    await database.close();
    expect(trackerHttpClients, hasLength(6));
    expect(trackerHttpClients.toSet(), hasLength(6));
    for (final client in trackerHttpClients) {
      expect(client.closeCount, 1);
    }
  }
}

Future<_SettingsHarness> _pumpSettingsScreen(
  WidgetTester tester, {
  Future<bool> Function(Directory directory)? writableChecker,
  Future<String?> Function()? settingsExporter,
  Future<ImportResult?> Function()? settingsImporter,
  BackgroundWorkDiagnosticsService? backgroundWorkDiagnosticsService,
  bool pushSettingsRoute = false,
  Size size = const Size(590, 3200),
  double textScale = 1,
  bool dark = true,
  bool fixtureFont = false,
  String? openCategory,
  List<MediaLibrary> initialLibraries = const [],
  List<String> accountNames = const [],
  Future<bool> Function(RequireWiFi requirement)? requireWiFiOverride,
  Completer<void>? downloadStorageRefreshGate,
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);

  final settingsService = await SettingsService.getInstance();
  final database = AppDatabase.forTesting(NativeDatabase.memory());
  final connections = ConnectionRegistry(database);
  final profileConnections = ProfileConnectionRegistry(database);
  final profiles = ProfileRegistry(database);
  final plexHome = PlexHomeService(
    connections: connections,
    profileConnections: profileConnections,
    plexHomeUserFetcher: (_) async => const [],
  );
  final activeProfile = accountNames.isEmpty
      ? ActiveProfileProvider(
          registry: profiles,
          plexHome: plexHome,
          connections: connections,
          profileConnections: profileConnections,
        )
      : _FixtureAccountProfile(
          accountNames,
          registry: profiles,
          plexHome: plexHome,
          connections: connections,
          profileConnections: profileConnections,
        );
  final libraries = _FixtureLibrariesProvider(initialLibraries);
  final hiddenLibraries = HiddenLibrariesProvider(storageService: _FakeHiddenLibrariesStorage());
  await hiddenLibraries.ensureInitialized();
  final theme = ThemeProvider();
  final trackerHttpClients = <FakeHttpClient>[];
  FakeHttpClient trackerHttpClientFactory() {
    final client = FakeHttpClient(HttpStatus.ok, const <int>[]);
    trackerHttpClients.add(client);
    return client;
  }

  final trackers = TrackersProvider(httpClientFactory: trackerHttpClientFactory);
  final seerr = SeerrAccountProvider();
  // Left unattached: with no registries wired it resolves no accounts, so the
  // Account preferences row stays hidden and these tests keep their existing
  // section list.
  final accountPreferences = AccountPreferencesController();
  final storageService = DownloadStorageService.instance;
  await tester.runAsync(() => storageService.initialize(settingsService));
  final locationEvents = <String>[];
  final downloadManager = DownloadManagerService(
    database: database,
    storageService: _WritableDownloadStorage(),
    clientResolver: (_, {clientScopeId}) => null,
    downloadsSupportedOverride: requireWiFiOverride != null,
    requireWiFiOverride: requireWiFiOverride,
    downloadLocationReader: () => (
      path: settingsService.read(SettingsService.customDownloadPath),
      type: settingsService.read(SettingsService.customDownloadPathType),
    ),
    downloadPathWriter: (value) async {
      locationEvents.add('path:$value');
      await settingsService.write(SettingsService.customDownloadPath, value);
    },
    downloadPathTypeWriter: (value) async {
      locationEvents.add('type:$value');
      await settingsService.write(SettingsService.customDownloadPathType, value);
    },
    downloadStorageRefresher: () async {
      locationEvents.add('refresh');
      if (downloadStorageRefreshGate != null) await downloadStorageRefreshGate.future;
    },
  )..recoveryFuture = Future<void>.value();
  final downloadProvider = DownloadProvider.forTesting(downloadManager: downloadManager, database: database);
  final harness = _SettingsHarness(
    database: database,
    plexHome: plexHome,
    activeProfile: activeProfile,
    libraries: libraries,
    hiddenLibraries: hiddenLibraries,
    theme: theme,
    trackers: trackers,
    trackerHttpClients: trackerHttpClients,
    seerr: seerr,
    downloadManager: downloadManager,
    downloadProvider: downloadProvider,
    locationEvents: locationEvents,
    accountPreferences: accountPreferences,
  );

  await tester.pumpWidget(
    InputModeTracker(
      child: TranslationProvider(
        child: MultiProvider(
          providers: [
            ChangeNotifierProvider<ActiveProfileProvider>.value(value: activeProfile),
            ChangeNotifierProvider<LibrariesProvider>.value(value: libraries),
            ChangeNotifierProvider<HiddenLibrariesProvider>.value(value: hiddenLibraries),
            ChangeNotifierProvider<ThemeProvider>.value(value: theme),
            ChangeNotifierProvider<TrackersProvider>.value(value: trackers),
            ChangeNotifierProvider<SeerrAccountProvider>.value(value: seerr),
            ChangeNotifierProvider<DownloadProvider>.value(value: downloadProvider),
            ChangeNotifierProvider<AccountPreferencesController>.value(value: accountPreferences),
          ],
          child: MaterialApp(
            theme: monoTheme(dark: dark).copyWith(
              platform: TargetPlatform.android,
              textTheme: fixtureFont ? monoTheme(dark: dark).textTheme.apply(fontFamily: 'SettingsFixture') : null,
              primaryTextTheme: fixtureFont
                  ? monoTheme(dark: dark).primaryTextTheme.apply(fontFamily: 'SettingsFixture')
                  : null,
            ),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
              child: child!,
            ),
            home: pushSettingsRoute
                ? Builder(
                    builder: (context) => Scaffold(
                      body: Center(
                        child: ElevatedButton(
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => SettingsScreen(
                                downloadDirectoryWritableChecker: writableChecker ?? (_) async => true,
                                settingsExporter: settingsExporter,
                                settingsImporter: settingsImporter,
                                backgroundWorkDiagnosticsService: backgroundWorkDiagnosticsService,
                              ),
                            ),
                          ),
                          child: const Text('Settings launcher'),
                        ),
                      ),
                    ),
                  )
                : SettingsScreen(
                    downloadDirectoryWritableChecker: writableChecker ?? (_) async => true,
                    settingsExporter: settingsExporter,
                    settingsImporter: settingsImporter,
                    backgroundWorkDiagnosticsService: backgroundWorkDiagnosticsService,
                  ),
          ),
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
  if (pushSettingsRoute) {
    await tester.tap(find.text('Settings launcher'));
    await _pumpUi(tester);
  }
  if (openCategory != null) {
    await tester.ensureVisible(find.text(openCategory).last);
    await tester.tap(find.text(openCategory).last);
    await _pumpUi(tester);
  }
  return harness;
}

class _FixtureAccountProfile extends ActiveProfileProvider {
  _FixtureAccountProfile(
    this.names, {
    required super.registry,
    required super.plexHome,
    required super.connections,
    required super.profileConnections,
  });
  final List<String> names;
  @override
  final Profile active = Profile.local(id: 'family', displayName: 'Family', createdAt: DateTime(2026));
  @override
  String get activeId => active.id;
  @override
  Map<String, Connection> get connectionsById => {
    for (final name in names)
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
      for (final name in names)
        ProfileConnection(profileId: active.id, connectionId: 'machine/$name', userIdentifier: name),
    ],
  };
}

class _FixtureLibrariesProvider extends LibrariesProvider {
  _FixtureLibrariesProvider(this.libraries);

  @override
  final List<MediaLibrary> libraries;

  @override
  bool get hasLibraries => libraries.isNotEmpty;
}

class _WritableDownloadStorage extends Fake implements DownloadStorageService {
  @override
  Future<bool> isDirectoryWritable(Directory dir) async => true;
}

class _FakeHiddenLibrariesStorage implements StorageService {
  @override
  String? getActiveProfileId() => null;

  @override
  Set<String> getHiddenLibraries() => {};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDirectoryPicker implements FilePickerDelegate {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);

  String? directoryPath;
  Object? directoryError;
  Completer<String?>? directoryGate;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    String? initialDirectory,
    bool lockParentWindow = false,
  }) async {
    final gate = directoryGate;
    if (gate != null) return gate.future;
    final error = directoryError;
    if (error != null) throw error;
    return directoryPath;
  }
}
