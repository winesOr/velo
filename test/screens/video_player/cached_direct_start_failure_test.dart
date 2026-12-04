import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/services/jellyfin_api_cache.dart';
import 'package:plezy/services/playback_initialization_types.dart';
import 'package:plezy/services/playback_source_resolver.dart';
import '../../test_helpers/backend_client_fixtures.dart';
import '../../test_helpers/pump.dart';
import '../../test_helpers/failed_player_open.dart';

void main() {
  var negotiations = 0;
  var stopPending = false;
  final releaseStop = Completer<void>();
  testFailedPlayerOpen(
    'a stale cached direct open leaves failure reporting to its replacement',
    createClient: () => testJellyfinClient(
      handler: (request) async {
        const sources = [
          {'Id': 'version-a', 'Container': 'mp4', 'MediaStreams': <Object>[]},
        ];
        if (request.url.path.endsWith('/PlaybackInfo')) negotiations++;
        return http.Response(
          jsonEncode({'Id': 'movie-fatal-start', 'Type': 'Movie', 'MediaSources': sources}),
          200,
          headers: {'content-type': 'application/json'},
        );
      },
    ),
    prepare: (db, manager, item) async {
      JellyfinApiCache.initialize(db);
      final resolver = PlaybackSourceResolver(serverManager: manager, database: db);
      final prepared = await resolver.resolve(
        PlaybackInitializationOptions(metadata: item, selectedMediaIndex: 0),
        offlineLibraryMode: false,
      );
      prepared.rememberDirectPlayback!.call();
      expect(negotiations, 1);
    },
    onStop: () async {
      stopPending = true;
      await releaseStop.future;
    },
    verify: (tester, observer) async {
      // The original loadfile has thrown, but the replacement cannot open
      // until stop returns. No verdict from the old open should appear.
      await pumpUntil(tester, () => stopPending);
      await tester.pump();
      try {
        expect(negotiations, 1);
        expect(observer.failure, isNull);
        expect(find.text(t.messages.serverLimitTitle), findsNothing);
        expect(find.textContaining('loadfile failed'), findsNothing);
        expect(find.widgetWithText(FilledButton, t.common.retry), findsNothing);
      } finally {
        releaseStop.complete();
      }
      await pumpUntil(
        tester,
        () => find.text(t.messages.serverLimitTitle).evaluate().isNotEmpty,
        describe: () => 'no server-limit dialog',
      );
      expect(negotiations, 2);
      expect(observer.failure, 'serverLimit');
    },
  );
}
