import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/media/ids.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_server_client.dart';
import 'package:plezy/media/media_source_info.dart';
import 'package:plezy/media/server_capabilities.dart';
import 'package:plezy/services/playback_initialization_types.dart';
import 'package:plezy/widgets/app_toast.dart';

import '../../test_helpers/failed_player_open.dart';
import '../../test_helpers/playback_report_fakes.dart';
import '../../test_helpers/pump.dart';

void main() {
  testFailedPlayerOpen(
    'a fatal player error during the initial start clears the loading spinner and reports the failure',
    createClient: _FailingStreamClient.new,
    verify: (tester, observer) async {
      await pumpUntil(
        tester,
        () => find.text(t.messages.serverLimitTitle).evaluate().isNotEmpty,
        describe: () => 'no server-limit dialog',
      );

      expect(
        find.byType(CircularProgressIndicator),
        findsNothing,
        reason: 'the loading spinner must not survive behind the error dialog',
      );
      // The thrown open no longer lands in a snackbar behind the dialog:
      // the failure view carries it, so it survives the dialog's close and
      // is where Back/Retry live once the route stays.
      expect(find.byType(AppToast), findsNothing);
      expect(
        find.textContaining('loadfile failed'),
        findsOneWidget,
        reason: 'the failed start owes the user the error it failed on',
      );
      expect(find.widgetWithText(FilledButton, t.common.retry), findsOneWidget);
      expect(observer.failure, 'serverLimit');
    },
  );
}

/// Resolves to a stream URL the mocked mpv plane then refuses.
class _FailingStreamClient with PlaybackReportRecorder implements MediaServerClient {
  @override
  ServerId get serverId => ServerId('srv-1');
  @override
  String get serverName => 'Server';
  @override
  MediaBackend get backend => MediaBackend.jellyfin;
  @override
  ServerCapabilities get capabilities => ServerCapabilities.jellyfin;
  @override
  double get watchedThreshold => 0.9;
  @override
  bool get marksWatchedOnPlaybackStopped => true;
  @override
  Map<String, String> get streamHeaders => const {};

  @override
  Future<PlaybackInitializationResult> getPlaybackInitialization(PlaybackInitializationOptions options) async =>
      PlaybackInitializationResult(
        availableVersions: const [],
        videoUrl: 'https://example.invalid/${options.metadata.id}',
      );

  // Nothing under test reads these, but the screen's extras load runs anyway
  // and a noSuchMethod miss would surface as an unrelated logged error.
  @override
  Future<PlaybackExtras> fetchPlaybackExtras(
    String itemId, {
    String? introPattern,
    String? creditsPattern,
    bool forceChapterFallback = false,
    bool forceRefresh = false,
  }) async => PlaybackExtras(chapters: const [], markers: const []);

  @override
  Future<PlaybackExtras?> fetchPlaybackExtrasFromCacheOnly(
    String itemId, {
    String? introPattern,
    String? creditsPattern,
    bool forceChapterFallback = false,
  }) async => null;

  @override
  Future<void> onPlaybackReport(PlaybackReportCall call) async {}

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
