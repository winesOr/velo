import '../../danmaku/danmaku_session.dart';
import '../../database/app_database.dart';
import '../../media/ids.dart';
import '../../media/media_item.dart';
import '../../media/media_kind.dart';
import '../../media/media_server_client.dart';
import '../../media/media_source_info.dart';
import '../../media/skip_behavior_learner.dart';
import '../../media/skip_marker_resolver.dart';
import '../../media/skip_overrides.dart';
import '../../services/aniskip_client.dart';
import '../../services/aniskip_identity.dart';
import '../../services/cached_playback_metadata_service.dart';
import '../../services/settings_service.dart';
import '../../utils/app_logger.dart';
import '../../utils/global_key_utils.dart';

class PlaybackExtrasLoadResult {
  const PlaybackExtrasLoadResult({required this.extras, required this.serverMarkers, required this.aniskipMarkers});

  final PlaybackExtras? extras;
  final List<MediaMarker> serverMarkers;
  final List<MediaMarker> aniskipMarkers;
}

class VideoControlsPlaybackExtrasLoader {
  final MediaItem metadata;
  final MediaServerClient? client;
  final AppDatabase database;

  const VideoControlsPlaybackExtrasLoader({required this.metadata, required this.database, required this.client});

  /// Session-wide singletons: the response cache and the identity session
  /// cache only pay off when they outlive one playback.
  static final AniSkipClient _aniskipClient = AniSkipClient();
  static final AniSkipIdentityResolver aniskipResolver = AniSkipIdentityResolver();

  static String? matchedAnimeTitle(MediaItem metadata, DanmakuSession? session) {
    final context = session?.mediaContext;
    if (context == null || context.itemId != metadata.id || context.serverId != metadata.serverId) return null;
    return session!.presentation.memories[context.memoryKey]?.animeTitle;
  }

  Future<PlaybackExtras?> load({bool forceRefresh = false}) async =>
      (await loadWithSources(forceRefresh: forceRefresh)).extras;

  Future<PlaybackExtrasLoadResult> loadWithSources({bool forceRefresh = false, String? alternateAnimeTitle}) async {
    final settings = await SettingsService.getInstance();
    // Started before the server round trip so the two sources resolve in
    // parallel; AniSkip never throws and never blocks longer than its
    // internal timeout.
    final aniskipFuture = _fetchAniSkipMarkers(settings, alternateAnimeTitle);

    PlaybackExtras? extras;
    if (client == null) {
      extras = await _loadFromCacheOnly(cacheServerId: await _resolveCacheServerId());
    } else {
      try {
        appLogger.d('_loadPlaybackExtras: starting for ${metadata.id} (forceRefresh=$forceRefresh)');
        final result = await client!.fetchPlaybackExtras(
          metadata.id,
          introPattern: settings.read(SettingsService.introPattern),
          creditsPattern: settings.read(SettingsService.creditsPattern),
          forceChapterFallback: settings.read(SettingsService.forceSkipMarkerFallback),
          forceRefresh: forceRefresh,
        );
        appLogger.d('_loadPlaybackExtras: got ${_describe(result)}');
        extras = result;
      } catch (e, stack) {
        appLogger.d('_loadPlaybackExtras: network path failed, trying cache fallback');
        try {
          extras = await client!.fetchPlaybackExtrasFromCacheOnly(
            metadata.id,
            introPattern: settings.read(SettingsService.introPattern),
            creditsPattern: settings.read(SettingsService.creditsPattern),
            forceChapterFallback: settings.read(SettingsService.forceSkipMarkerFallback),
          );
          if (extras != null) {
            appLogger.d('_loadPlaybackExtras: loaded ${_describe(extras)} from cache');
          }
        } catch (cacheError) {
          appLogger.d('_loadPlaybackExtras: cache fallback failed', error: cacheError);
        }
        if (extras == null) {
          appLogger.e('_loadPlaybackExtras failed', error: e, stackTrace: stack);
        }
      }
    }

    final community = await aniskipFuture;
    final server = extras?.markers ?? const <MediaMarker>[];
    final merged = mergeFallbackMarkers(
      metadata: metadata,
      settings: settings,
      serverMarkers: server,
      aniskipMarkers: community,
    );
    return PlaybackExtrasLoadResult(
      extras: extras == null && merged.isEmpty
          ? null
          : PlaybackExtras(chapters: extras?.chapters ?? const [], markers: merged),
      serverMarkers: server,
      aniskipMarkers: community,
    );
  }

  static List<MediaMarker> mergeFallbackMarkers({
    required MediaItem metadata,
    required SettingsService settings,
    required List<MediaMarker> serverMarkers,
    required List<MediaMarker> aniskipMarkers,
    List<MediaMarker> detectedMarkers = const [],
    int? durationMs,
  }) {
    final overrides = SkipOverridesStore.decode(settings.read(SettingsService.skipOverrides));
    final season = seasonBehaviorScopeKey(metadata);
    final duration = durationMs ?? metadata.durationMs;
    return resolveSkipMarkers(
      serverMarkers: serverMarkers,
      aniskipMarkers: aniskipMarkers,
      detectedMarkers: detectedMarkers,
      behaviorMarkers: season == null
          ? const []
          : SkipBehaviorStore.decode(
              settings.read(SettingsService.skipBehaviorRecords),
            ).candidatesForEpisode(seasonKey: season, durationMs: duration),
      itemOverride: overrides.forItem(metadata.globalKey),
      seriesOverride: overrides.forSeries(metadata.seriesGlobalKey),
      customIntroSeconds: settings.read(SettingsService.customSkipIntroSeconds),
      customEndSeconds: settings.read(SettingsService.customSkipEndSeconds),
      durationMs: duration,
      isEpisode: metadata.kind == MediaKind.episode,
    );
  }

  Future<List<MediaMarker>> _fetchAniSkipMarkers(SettingsService settings, String? alternateTitle) async {
    if (!settings.read(SettingsService.aniskipEnabled)) return const [];
    if (metadata.kind != MediaKind.episode) return const [];
    final episode = metadata.index;
    final durationMs = metadata.durationMs;
    final seriesKey = metadata.seriesGlobalKey;
    final title = metadata.grandparentTitle ?? metadata.title ?? '';
    if (episode == null || durationMs == null || durationMs <= 0 || seriesKey == null) {
      return const [];
    }
    try {
      final malId = await aniskipResolver.resolveMalId(
        seriesKey: seriesKey,
        seasonKey: seasonBehaviorScopeKey(metadata),
        title: title,
        alternateTitle: alternateTitle,
      );
      if (malId == null) return const [];
      return await _aniskipClient.fetchSkipTimes(
        malId: malId,
        episodeNumber: episode,
        episodeLengthSeconds: durationMs / 1000,
      );
    } catch (_) {
      return const [];
    }
  }

  Future<PlaybackExtras?> _loadFromCacheOnly({required String? cacheServerId}) async {
    if (cacheServerId == null) {
      appLogger.w('_loadPlaybackExtras: no client or cache scope for server ${metadata.serverId}');
      return null;
    }
    try {
      final settings = await SettingsService.getInstance();
      final extras = await CachedPlaybackMetadataService.fetchPlaybackExtras(
        backend: metadata.backend,
        cacheServerId: cacheServerId,
        itemId: metadata.id,
        introPattern: settings.read(SettingsService.introPattern),
        creditsPattern: settings.read(SettingsService.creditsPattern),
        forceChapterFallback: settings.read(SettingsService.forceSkipMarkerFallback),
      );
      appLogger.d(
        extras == null
            ? '_loadPlaybackExtras: no cached extras for ${metadata.id}'
            : '_loadPlaybackExtras: cache-only ${_describe(extras)}',
      );
      return extras;
    } catch (e) {
      appLogger.d('_loadPlaybackExtras: cache-only path failed', error: e);
      return null;
    }
  }

  /// Marker counts are the difference between "the server has no intro data"
  /// and "auto-skip never fired", which is otherwise indistinguishable in a
  /// user-supplied log.
  static String _describe(PlaybackExtras extras) {
    final markerTypes = extras.markers.map((m) => m.type).join(',');
    return '${extras.chapters.length} chapters, ${extras.markers.length} markers'
        '${markerTypes.isEmpty ? '' : ' ($markerTypes)'}';
  }

  Future<String?> _resolveCacheServerId() async {
    final serverId = metadata.serverId;
    if (serverId == null) return null;
    try {
      final row = await (database.select(
        database.downloadedMedia,
      )..where((tbl) => tbl.globalKey.equals(buildGlobalKey(ServerId(serverId), metadata.id)))).getSingleOrNull();
      return row?.clientScopeId ?? serverId;
    } catch (_) {
      return serverId;
    }
  }
}
