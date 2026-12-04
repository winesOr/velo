import 'dart:convert';

import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/database/app_database.dart';
import 'package:plezy/media/media_item.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_kind.dart';
import 'package:plezy/services/music/music_playback_service.dart';
import 'package:plezy/services/music/music_queue_controller.dart';
import 'package:plezy/services/music/music_session_store.dart';
import '../../test_helpers/media_items.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
  });

  tearDown(() async {
    await db.close();
  });

  MusicSessionStore store({String profileId = 'p1'}) => MusicSessionStore(database: db, profileId: profileId);

  MediaItem track(String id) =>
      testMediaItem(id: id, kind: MediaKind.track, title: 'Track $id', serverId: 'srv', durationMs: 180000);

  MusicQueueState state({
    required List<MediaItem> items,
    List<int>? order,
    int cursor = 0,
    bool shuffled = false,
    MusicRepeatMode repeatMode = MusicRepeatMode.off,
  }) => MusicQueueState(
    items: items,
    order: order ?? [for (var i = 0; i < items.length; i++) i],
    cursor: cursor,
    shuffled: shuffled,
    repeatMode: repeatMode,
  );

  test('round-trips queue state, provenance, and position', () async {
    final items = [track('a'), track('b'), track('c')];
    await store().save(
      MusicSessionSnapshot(
        queue: state(items: items, order: [2, 0, 1], cursor: 1, shuffled: true, repeatMode: MusicRepeatMode.all),
        playContext: const MusicPlayContext(title: 'Mixtape', kind: MusicPlayContextKind.playlist),
        position: const Duration(seconds: 93),
      ),
    );

    final loaded = await store().load();

    expect(loaded, isNotNull);
    expect([for (final t in loaded!.queue.items) t.id], ['a', 'b', 'c']);
    expect(loaded.queue.order, [2, 0, 1]);
    expect(loaded.queue.cursor, 1);
    expect(loaded.queue.shuffled, isTrue);
    expect(loaded.queue.repeatMode, MusicRepeatMode.all);
    expect(loaded.playContext?.title, 'Mixtape');
    expect(loaded.playContext?.kind, MusicPlayContextKind.playlist);
    expect(loaded.position, const Duration(seconds: 93));
    // The tracks must stay playable after the round trip.
    expect(loaded.queue.items.first.serverId, 'srv');
    expect(loaded.queue.items.first.durationMs, 180000);
  });

  test('a saved music queue only restores for its selected account, including offline startup', () async {
    for (final user in ['a', 'b']) {
      await db
          .into(db.connections)
          .insert(
            ConnectionsCompanion.insert(
              id: 'srv/$user',
              kind: 'emby',
              displayName: user,
              configJson: '{}',
              createdAt: 0,
            ),
          );
      await db
          .into(db.profileConnections)
          .insert(
            ProfileConnectionsCompanion.insert(
              profileId: 'p1',
              connectionId: 'srv/$user',
              userIdentifier: user,
              selectedServerKey: Value(user == 'b' ? 'emby/srv' : null),
            ),
          );
    }
    final item = testMediaItem(id: 'song', kind: MediaKind.track, backend: MediaBackend.emby, serverId: 'srv');
    Future<void> save(String? scope) => store().save(
      MusicSessionSnapshot(
        queue: state(items: [item]),
        playContext: null,
        position: Duration.zero,
        accountScopes: {item: ?scope},
      ),
    );
    await save('srv/a');
    expect(await store().load(verifyAccount: true), isNull);
    await save(null);
    expect(await store().load(verifyAccount: true), isNull);
    await save('srv/b');
    final restored = await store().load(verifyAccount: true);
    expect(restored!.accountScopes[restored.queue.items.single], 'srv/b');
  });

  test('stores credential-free artwork and cleans legacy queue copies before restoring', () async {
    for (final backend in [MediaBackend.jellyfin, MediaBackend.emby, MediaBackend.plex]) {
      final route = backend.usesMediaBrowserApi ? '/Items/42/Images/Primary' : '/library/metadata/42/thumb';
      final url = 'https://old.example/proxy$route?tag=keep&X-Plex-Token=old-secret&api_key=old-secret';
      final item = testMediaItem(
        id: '42',
        backend: backend,
        kind: MediaKind.track,
        serverId: 'srv',
      ).copyWith(thumbPath: url, backdropPaths: [url], raw: {'nestedImage': url});
      final session = store();
      await session.save(
        MusicSessionSnapshot(
          queue: state(items: [item]),
          playContext: null,
          position: Duration.zero,
        ),
      );
      final row = (await db.getMusicSession('p1'))!;
      expect(row.queueJson, isNot(contains('old-secret')));
      expect(jsonDecode(row.queueJson)[0]['thumbPath'], '$route?tag=keep');

      await db.upsertMusicSession(row.copyWith(queueJson: jsonEncode([item.toJson()])));
      final restored = await session.load(
        restoreArtwork: (track) {
          expect(track.thumbPath, '$route?tag=keep');
          return track.copyWith(thumbPath: 'https://active.example${track.thumbPath}&ApiKey=current-secret');
        },
      );
      expect(restored!.queue.items.single.thumbPath, endsWith('&ApiKey=current-secret'));
      final persisted = (await db.getMusicSession('p1'))!.queueJson;
      expect(persisted, row.queueJson);
    }
  });

  test('a loaded shuffled state un-shuffles back to canonical order through the controller', () async {
    final items = [track('a'), track('b'), track('c')];
    await store().save(
      MusicSessionSnapshot(
        queue: state(items: items, order: [2, 0, 1], cursor: 0, shuffled: true),
        playContext: null,
        position: Duration.zero,
      ),
    );

    final loaded = await store().load();
    final controller = MusicQueueController();
    expect(controller.restoreState(loaded!.queue), isTrue);
    expect([for (final t in controller.queue) t.id], ['c', 'a', 'b']);

    controller.toggleShuffle();
    expect([for (final t in controller.queue) t.id], ['a', 'b', 'c']);
    expect(controller.current!.id, 'c');
  });

  test('updateProgress rewrites cursor and position without touching the queue', () async {
    final items = [track('a'), track('b')];
    await store().save(
      MusicSessionSnapshot(
        queue: state(items: items),
        playContext: null,
        position: Duration.zero,
      ),
    );

    await store().updateProgress(cursor: 1, position: const Duration(seconds: 30));

    final loaded = await store().load();
    expect(loaded!.queue.cursor, 1);
    expect(loaded.position, const Duration(seconds: 30));
    expect([for (final t in loaded.queue.items) t.id], ['a', 'b']);
  });

  test('updateProgress without a snapshot row is a no-op', () async {
    await store().updateProgress(cursor: 3, position: const Duration(seconds: 5));
    expect(await store().load(), isNull);
  });

  test('clear removes the row', () async {
    await store().save(
      MusicSessionSnapshot(
        queue: state(items: [track('a')]),
        playContext: null,
        position: Duration.zero,
      ),
    );
    await store().clear();
    expect(await store().load(), isNull);
  });

  test('profiles are isolated', () async {
    await store().save(
      MusicSessionSnapshot(
        queue: state(items: [track('a')]),
        playContext: null,
        position: Duration.zero,
      ),
    );
    expect(await store(profileId: 'p2').load(), isNull);
    expect(await store().load(), isNotNull);
  });

  test('malformed queue JSON discards the whole snapshot', () async {
    await db.upsertMusicSession(
      MusicSessionRow(
        profileId: 'p1',
        queueJson: 'not json',
        orderJson: '[0]',
        cursor: 0,
        shuffled: false,
        repeatMode: 'off',
        contextTitle: null,
        contextKind: null,
        positionMs: 0,
        updatedAt: 0,
      ),
    );
    expect(await store().load(), isNull);
  });

  test('an unknown repeat-mode id discards the snapshot', () async {
    await db.upsertMusicSession(
      MusicSessionRow(
        profileId: 'p1',
        queueJson: '[]',
        orderJson: '[]',
        cursor: 0,
        shuffled: false,
        repeatMode: 'bogus',
        contextTitle: null,
        contextKind: null,
        positionMs: 0,
        updatedAt: 0,
      ),
    );
    expect(await store().load(), isNull);
  });

  test('oversized queues persist a playback-order window around the cursor', () async {
    final items = [for (var i = 0; i < 1050; i++) track('i$i')];
    await store().save(
      MusicSessionSnapshot(
        queue: state(items: items, cursor: 700),
        playContext: null,
        position: Duration.zero,
      ),
    );

    final loaded = await store().load();
    expect(loaded!.queue.items, hasLength(MusicSessionStore.maxPersistedTracks));
    // Window start = (700 - 250) clamped to [0, 50] = 50; identity permutation.
    expect(loaded.queue.items.first.id, 'i50');
    expect(loaded.queue.items.last.id, 'i1049');
    expect(loaded.queue.cursor, 650);
    expect(loaded.queue.order.first, 0);
    expect(loaded.queue.order.last, MusicSessionStore.maxPersistedTracks - 1);
    // The windowed state must satisfy controller invariants.
    expect(MusicQueueController().restoreState(loaded.queue), isTrue);
  });

  test('progress on an oversized queue stays window-relative and re-windows when the cursor leaves', () async {
    final items = [for (var i = 0; i < 2000; i++) track('i$i')];
    final session = store();
    await session.save(
      MusicSessionSnapshot(
        queue: state(items: items, cursor: 700),
        playContext: null,
        position: Duration.zero,
      ),
    );

    // Window start = 700 - 250 = 450.
    await session.updateProgress(cursor: 701, position: const Duration(seconds: 5));
    var loaded = await store().load();
    expect(loaded!.queue.items[loaded.queue.cursor].id, 'i701');
    expect(loaded.position, const Duration(seconds: 5));

    // Past the window's end (450 + 1000): re-windowed around the cursor.
    await session.updateProgress(cursor: 1600, position: const Duration(seconds: 1));
    loaded = await store().load();
    expect(loaded!.queue.items, hasLength(MusicSessionStore.maxPersistedTracks));
    expect(loaded.queue.items[loaded.queue.cursor].id, 'i1600');
    expect(loaded.position, const Duration(seconds: 1));
    expect(MusicQueueController().restoreState(loaded.queue), isTrue);

    await session.updateProgress(cursor: 1601, position: Duration.zero);
    loaded = await store().load();
    expect(loaded!.queue.items[loaded.queue.cursor].id, 'i1601');
  });
}
