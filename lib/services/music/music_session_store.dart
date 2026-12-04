import 'dart:convert';

import '../../database/app_database.dart';
import '../../media/media_item.dart';
import '../../utils/app_logger.dart';
import '../download_artwork_helpers.dart';
import '../jellyfin_cache_resolver.dart';
import 'music_playback_service.dart';
import 'music_queue_controller.dart';

/// Everything needed to rebuild a parked music session on the next launch:
/// the full queue state plus provenance and the playhead. Volume is excluded —
/// it is already a global preference reapplied to every player.
class MusicSessionSnapshot {
  final MusicQueueState queue;
  final MusicPlayContext? playContext;
  final Duration position;

  final Map<MediaItem, String> accountScopes;

  const MusicSessionSnapshot({
    required this.queue,
    required this.playContext,
    required this.position,
    this.accountScopes = const {},
  });
}

/// Per-profile persistence for the last music session (#2148).
///
/// Serialization boundary between [MusicSessionSnapshot] and the
/// `MusicSessions` Drift row. [save] rewrites the whole row (queue JSON
/// included) and runs only on queue-shape/mode changes; [updateProgress] is
/// the cheap cursor/playhead write-through used on track changes, pauses, and
/// the throttled position tick. Decoding is best-effort: any malformed row is
/// discarded as a whole — restore must never produce a half-valid session.
class MusicSessionStore {
  MusicSessionStore({required this._database, required this._profileId});

  final AppDatabase _database;
  final String _profileId;
  String get profileId => _profileId;

  /// Upper bound on persisted queue length. Oversized queues are windowed
  /// around the cursor in playback order (the permutation is materialized, so
  /// un-shuffling a restored oversized queue keeps the current order rather
  /// than recovering the original one) to bound row size and JSON work.
  static const int maxPersistedTracks = 1000;

  /// How much of an oversized queue's window sits *before* the cursor; the
  /// rest is upcoming tracks, which matter more to a resumed session.
  static const int _historyWindow = maxPersistedTracks ~/ 4;

  /// The last [save]d snapshot (unwindowed) and where its persisted window
  /// starts in playback order. An oversized queue persists a window-relative
  /// cursor, so [updateProgress] maps the live cursor through these instead
  /// of writing it raw.
  MusicSessionSnapshot? _lastSaved;
  int _windowStart = 0;

  Future<void> save(MusicSessionSnapshot snapshot) async {
    final start = _windowStartFor(snapshot.queue);
    _lastSaved = snapshot;
    _windowStart = start;
    final queue = _windowed(snapshot.queue, start);
    await _database.upsertMusicSession(
      MusicSessionRow(
        profileId: _profileId,
        queueJson: jsonEncode([
          for (final track in queue.items)
            {..._cleanTrackJson(track.toJson()), 'clientScopeId': ?snapshot.accountScopes[track]},
        ]),
        orderJson: jsonEncode(queue.order),
        cursor: queue.cursor,
        shuffled: queue.shuffled,
        repeatMode: _repeatModeId(queue.repeatMode),
        contextTitle: snapshot.playContext?.title,
        contextKind: snapshot.playContext != null ? _contextKindId(snapshot.playContext!.kind) : null,
        positionMs: snapshot.position.inMilliseconds.clamp(0, 1 << 62),
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Future<void> updateProgress({required int cursor, required Duration position}) {
    final saved = _lastSaved;
    if (saved != null && saved.queue.items.length > maxPersistedTracks) {
      final windowed = cursor - _windowStart;
      if (windowed < 0 || windowed >= maxPersistedTracks) {
        // The cursor left the persisted window: re-window around it. Only the
        // cursor moved since the last save — shape changes save in full.
        final queue = saved.queue;
        return save(
          MusicSessionSnapshot(
            queue: MusicQueueState(
              items: queue.items,
              order: queue.order,
              cursor: cursor,
              shuffled: queue.shuffled,
              repeatMode: queue.repeatMode,
            ),
            accountScopes: saved.accountScopes,
            playContext: saved.playContext,
            position: position,
          ),
        );
      }
      cursor = windowed;
    }
    return _database.updateMusicSessionProgress(
      profileId: _profileId,
      cursor: cursor,
      positionMs: position.inMilliseconds.clamp(0, 1 << 62),
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    );
  }

  Future<MusicSessionSnapshot?> load({
    MediaItem Function(MediaItem)? restoreArtwork,
    bool verifyAccount = false,
  }) async {
    final row = await _database.getMusicSession(_profileId);
    if (row == null) return null;
    try {
      final itemsJson = jsonDecode(row.queueJson) as List<dynamic>;
      final clean = [for (final json in itemsJson) _cleanTrackJson(json as Map<String, dynamic>)];
      final cleanQueue = jsonEncode(clean);
      if (cleanQueue != row.queueJson) {
        await _database.cleanMusicSessionQueue(_profileId, row.queueJson, cleanQueue);
      }
      final items = <MediaItem>[];
      final scopes = Map<MediaItem, String>.identity();
      final resolver = JellyfinCacheResolver(_database);
      final verified = <(String, String?), String?>{};
      for (final json in clean) {
        final item = MediaItem.fromJson(json);
        var scope = json['clientScopeId'] as String?;
        if (verifyAccount && item.backend.usesMediaBrowserApi) {
          final machine = item.serverId;
          if (machine == null) return null;
          final key = (machine, scope);
          if (!verified.containsKey(key)) {
            final active = await resolver.findProfileScopeId(machine, _profileId, onlyWhenUnique: scope == null);
            verified[key] = scope == null || active == scope ? active : null;
          }
          scope = verified[key];
          if (scope == null) return null;
        }
        final restored = restoreArtwork?.call(item) ?? item;
        if (scope != null) scopes[restored] = scope;
        items.add(restored);
      }
      final order = [for (final index in jsonDecode(row.orderJson) as List<dynamic>) index as int];
      final repeatMode = _repeatModeFromId(row.repeatMode);
      if (repeatMode == null) return null;
      final contextKind = row.contextKind != null ? _contextKindFromId(row.contextKind!) : null;
      return MusicSessionSnapshot(
        accountScopes: scopes,
        queue: MusicQueueState(
          items: items,
          order: order,
          cursor: row.cursor,
          shuffled: row.shuffled,
          repeatMode: repeatMode,
        ),
        playContext: row.contextTitle != null && contextKind != null
            ? MusicPlayContext(title: row.contextTitle!, kind: contextKind)
            : null,
        position: Duration(milliseconds: row.positionMs < 0 ? 0 : row.positionMs),
      );
    } catch (e, st) {
      appLogger.w('Discarding malformed persisted music session', error: e, stackTrace: st);
      return null;
    }
  }

  // The JSON can contain artwork in nested cast entries and raw backend
  // metadata as well as in the top-level paths. Scrub all copies. For known
  // server assets persist the relative route so an endpoint or token change
  // between launches is picked up by the active client.
  static Map<String, dynamic> _cleanTrackJson(Map<String, dynamic> json) {
    final mediaBrowser = json['backend'] == 'jellyfin' || json['backend'] == 'emby';
    Object? clean(Object? value) {
      if (value is Map<String, dynamic>) return value.map((key, child) => MapEntry(key, clean(child)));
      if (value is List) return value.map(clean).toList();
      if (value is! String || !value.contains('?')) return value;
      if (!value.startsWith('/') && !value.toLowerCase().startsWith('http')) return value;
      final safe = artworkStorageKey(value);
      if (safe == value) return value;
      final uri = Uri.tryParse(safe);
      if (uri == null || !uri.hasAuthority) return safe;
      final route = (mediaBrowser ? _mediaBrowserImage : _plexImage).firstMatch(uri.path);
      if (route == null) return safe;
      return '${uri.path.substring(route.start)}${uri.hasQuery ? '?${uri.query}' : ''}';
    }

    return json.map((key, value) => MapEntry(key, clean(value)));
  }

  static final _mediaBrowserImage = RegExp(r'/Items/[^/]+/Images/', caseSensitive: false);
  static final _plexImage = RegExp(r'/(?:library/metadata/|photo/:/transcode)', caseSensitive: false);

  Future<void> clear() {
    _lastSaved = null;
    _windowStart = 0;
    return _database.deleteMusicSessionForProfile(_profileId);
  }

  /// Playback-order index where an oversized queue's persisted window starts
  /// (0 when the whole queue fits).
  static int _windowStartFor(MusicQueueState state) {
    if (state.items.length <= maxPersistedTracks) return 0;
    return (state.cursor - _historyWindow).clamp(0, state.items.length - maxPersistedTracks);
  }

  /// Materialize an oversized queue down to the [maxPersistedTracks]-long
  /// window of the playback order starting at [start] (identity permutation).
  MusicQueueState _windowed(MusicQueueState state, int start) {
    if (state.items.length <= maxPersistedTracks) return state;
    final queue = [for (final index in state.order) state.items[index]];
    return MusicQueueState(
      items: queue.sublist(start, start + maxPersistedTracks),
      order: [for (var i = 0; i < maxPersistedTracks; i++) i],
      cursor: state.cursor - start,
      shuffled: state.shuffled,
      repeatMode: state.repeatMode,
    );
  }

  /// Stable persisted ids — never the enum `.name`, which a rename would
  /// corrupt (same policy as [OfflineActionType.id]).
  static String _repeatModeId(MusicRepeatMode mode) => switch (mode) {
    MusicRepeatMode.off => 'off',
    MusicRepeatMode.all => 'all',
    MusicRepeatMode.one => 'one',
  };

  static MusicRepeatMode? _repeatModeFromId(String id) => switch (id) {
    'off' => MusicRepeatMode.off,
    'all' => MusicRepeatMode.all,
    'one' => MusicRepeatMode.one,
    _ => null,
  };

  static String _contextKindId(MusicPlayContextKind kind) => switch (kind) {
    MusicPlayContextKind.album => 'album',
    MusicPlayContextKind.artist => 'artist',
    MusicPlayContextKind.playlist => 'playlist',
    MusicPlayContextKind.mix => 'mix',
    MusicPlayContextKind.tracks => 'tracks',
  };

  static MusicPlayContextKind? _contextKindFromId(String id) => switch (id) {
    'album' => MusicPlayContextKind.album,
    'artist' => MusicPlayContextKind.artist,
    'playlist' => MusicPlayContextKind.playlist,
    'mix' => MusicPlayContextKind.mix,
    'tracks' => MusicPlayContextKind.tracks,
    _ => null,
  };
}
