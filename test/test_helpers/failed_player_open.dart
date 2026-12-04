import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plezy/database/app_database.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_server_client.dart';
import 'package:plezy/media/media_item.dart';
import 'package:plezy/models/transcode_quality_preset.dart';
import 'package:plezy/mpv/models.dart';
import 'package:plezy/mpv/player/player_base.dart';
import 'package:plezy/providers/account_preferences_controller.dart';
import 'package:plezy/providers/companion_remote_provider.dart';
import 'package:plezy/providers/multi_server_provider.dart';
import 'package:plezy/providers/playback_state_provider.dart';
import 'package:plezy/screens/video_player_screen.dart';
import 'package:plezy/services/download_storage_service.dart';
import 'package:plezy/services/multi_server_manager.dart';
import 'package:plezy/services/music/music_playback_service.dart';
import 'package:plezy/services/offline_watch_sync_service.dart';
import 'package:plezy/services/playback_coordinator.dart';
import 'package:plezy/services/playback_launch_observer.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/watch_together/providers/watch_together_provider.dart';
import 'package:provider/provider.dart';

import 'hdr_startup.dart';
import 'io_fakes.dart';
import 'media_items.dart';
import 'mock_player_channels.dart';
import 'multi_server_fixtures.dart';
import 'pump.dart';
import 'stub_music_playback_service.dart';

/// Register one native startup per test file so the mocked video plane has a fresh owner.
void testFailedPlayerOpen(
  String description, {
  required MediaServerClient Function() createClient,
  Future<void> Function(AppDatabase, MultiServerManager, MediaItem)? prepare,
  Future<void> Function()? onStop,
  required Future<void> Function(WidgetTester, PlaybackLaunchObserver) verify,
}) {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tmpRoot;
  late PathProviderPlatform previousPathProvider;
  late AppDatabase db;

  setUp(() async {
    LocaleSettings.setLocaleSync(AppLocale.en);
    await initializeDateFormatting('en');
    tmpRoot = await Directory.systemTemp.createTemp('player_startup_failure_test_');
    previousPathProvider = PathProviderPlatform.instance;
    PathProviderPlatform.instance = FakePathProvider(tmpRoot);
    // Forces the Linux video plane, which is the only thing that lets a
    // headless test reach `initialize` and therefore the start flow at all.
    await installHdrStartupHarness();
    DownloadStorageService.resetForTesting();
    await DownloadStorageService.instance.initialize(SettingsService.instance);
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
    DownloadStorageService.resetForTesting();
    SettingsService.resetForTesting();
    PathProviderPlatform.instance = previousPathProvider;
    if (await tmpRoot.exists()) {
      await tmpRoot.delete(recursive: true);
    }
  });

  testWidgets(description, (tester) async {
    final item = testMediaItem(
      id: 'movie-fatal-start',
      serverId: 'srv-1',
      title: 'Fatal start',
      backend: MediaBackend.jellyfin,
    );
    final multi = testMultiServer(clients: [createClient()]);
    await prepare?.call(db, multi.manager, item);
    final offlineWatch = OfflineWatchSyncService(database: db, serverManager: multi.manager);
    final accountPreferences = AccountPreferencesController();
    // The chrome the cleared spinner reveals is the production one: desktop
    // controls query the real window plugin, and the header renders the clock
    // and the Watch Together indicator.
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const windowChannel = MethodChannel('window_manager');
    messenger.setMockMethodCallHandler(windowChannel, (call) async => call.method.startsWith('is') ? false : null);
    tester.view.physicalSize = const Size(1200, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(() {
      messenger.setMockMethodCallHandler(windowChannel, null);
      tester.view.reset();
      offlineWatch.dispose();
      accountPreferences.dispose();
    });

    final key = GlobalKey<VideoPlayerScreenState>();
    final observer = PlaybackLaunchObserver(isCurrent: () => true);
    var loadfileCalls = 0;

    await withMockPlayerChannels(
      methodChannelName: 'com.plezy/mpv_player',
      eventChannelName: 'com.plezy/mpv_player/events',
      methodHandler: (call) async {
        if (call.method == 'initialize') return true;
        if (call.method != 'command') return null;
        final args = (call.arguments as Map?)?['args'];
        if (args is! List || args.isEmpty) return null;
        if (args.first == 'stop') await onStop?.call();
        if (args.first != 'loadfile') return null;
        loadfileCalls++;
        // The server rejected the stream with HTTP 500, so mpv ends the file
        // with reason=error before the failed `loadfile` reply lands.
        (key.currentState!.player! as PlayerBase).handlePlayerEvent('end-file', {
          'reason': 4,
          'message': 'HTTP 500',
          'cause': PlayerError.serverHttp500,
        });
        throw PlatformException(code: 'COMMAND_FAILED', message: 'loadfile failed');
      },
      testBody: () async {
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider(create: (_) => PlaybackStateProvider()),
              ChangeNotifierProvider<MusicPlaybackService>(create: (_) => StubMusicPlaybackService()),
              ChangeNotifierProvider<MultiServerProvider>.value(value: multi.provider),
              ChangeNotifierProvider<OfflineWatchSyncService>.value(value: offlineWatch),
              ChangeNotifierProvider<AccountPreferencesController>.value(value: accountPreferences),
              ChangeNotifierProvider(create: (_) => CompanionRemoteProvider()),
              ChangeNotifierProvider(create: (_) => WatchTogetherProvider()),
              Provider<AppDatabase>.value(value: db),
            ],
            child: MaterialApp(
              home: VideoPlayerScreen(
                key: key,
                launchObserver: observer,
                metadata: item,
                // Non-null so startup skips the OfflineModeProvider lookup.
                selectedQualityPreset: TranscodeQualityPreset.original,
              ),
            ),
          ),
        );

        await pumpUntil(tester, () => loadfileCalls > 0, describe: () => 'loadfileCalls=$loadfileCalls');
        await verify(tester, observer);

        var shutdownDone = false;
        final shutdown = PlaybackCoordinator.instance.shutdownVideo().whenComplete(() => shutdownDone = true);
        await pumpUntil(tester, () => shutdownDone);
        await shutdown;
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
      },
    );
  });
}
