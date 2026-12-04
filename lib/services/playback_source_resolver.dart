import 'dart:async';

import '../database/app_database.dart';
import '../media/ids.dart';
import '../media/media_backend.dart';
import '../media/media_kind.dart';
import '../media/media_server_client.dart';
import 'jellyfin_client.dart';
import 'multi_server_manager.dart';
import 'playback_context.dart';
import 'playback_initialization_service.dart';
import 'playback_preparation_cache.dart';
import 'plex_client.dart';
import 'video_decode_capabilities.dart';

class PlaybackSourceResolver {
  final MultiServerManager serverManager;
  final AppDatabase database;

  final String? activeProfileId;
  final String? clientScopeId;

  const PlaybackSourceResolver({
    required this.serverManager,
    required this.database,
    this.activeProfileId,
    this.clientScopeId,
  });

  static final _recentDirectPlayback = Expando<PlaybackPreparationCache<Object, PlaybackInitializationResult>>();

  Object? _directPlaybackKey(MediaServerClient? client, PlaybackInitializationOptions options) {
    final endpoint = switch (client) {
      PlexClient() => client.config.baseUrl,
      JellyfinClient() => client.connection.baseUrl,
      _ => null,
    };
    if (client == null ||
        endpoint == null ||
        client.isOfflineMode ||
        !options.qualityPreset.isOriginal ||
        (options.metadata.kind != MediaKind.movie && options.metadata.kind != MediaKind.episode)) {
      return null;
    }
    return (
      client.authenticationSessionId,
      endpoint,
      options.metadata.id,
      options.selectedMediaIndex,
      options.selectedMediaSourceId,
      options.preferredVersionSignature,
      options.selectedAudioStreamId,
      options.preferredAudioTrack,
      options.preferredSubtitleTrack,
      VideoDecodeCapabilities.accepts(RankedVideoCodec.hevc),
      VideoDecodeCapabilities.accepts(RankedVideoCodec.av1),
      VideoDecodeCapabilities.isRefusedByUser(RankedVideoCodec.hevc),
      VideoDecodeCapabilities.isRefusedByUser(RankedVideoCodec.av1),
    );
  }

  /// Prefers a downloaded copy when in offline library mode, when the
  /// requested quality preset is original (an omitted preset keeps it on), or
  /// when [downloadOutranksQuality] says the preset carries no user intent a
  /// local copy would violate — the saved startup default rather than a
  /// quality picked for this playback (issue #2466).
  Future<PlaybackContext> resolve(
    PlaybackInitializationOptions options, {
    required bool offlineLibraryMode,
    bool downloadOutranksQuality = false,
    bool reuseRecentDirectPlayback = false,
  }) async {
    final metadata = options.metadata;
    final reportingClient = _playbackClient(serverIdOrNull(metadata.serverId), offlineLibraryMode: offlineLibraryMode);
    var reusedDirectPlayback = false;
    Future<PlaybackInitializationResult>? takeRecentDirectPlayback() {
      if (reportingClient == null) return null;
      final cache = _recentDirectPlayback[reportingClient];
      if (cache == null) return null;
      final key = _directPlaybackKey(reportingClient, options);
      if (key == null) return null;
      final previous = cache.take(key);
      if (previous == null) return null;
      reusedDirectPlayback = true;
      return previous.then(
        (result) => PlaybackInitializationResult(
          availableVersions: result.availableVersions,
          videoUrl: result.videoUrl,
          mediaInfo: result.mediaInfo,
          subtitleSidecars: result.subtitleSidecars,
          activeAudioStreamId: result.activeAudioStreamId,
          playSessionId: reportingClient.backend == MediaBackend.plex ? options.sessionIdentifier : null,
          playMethod: result.playMethod,
          selectedMediaIndex: result.selectedMediaIndex,
          selectedMediaSourceId: result.selectedMediaSourceId,
          reusableDirectStream: true,
        ),
      );
    }

    final service = PlaybackInitializationService(
      client: reportingClient,
      database: database,
      activeProfileId: activeProfileId,
      clientScopeId: clientScopeId,
    );
    final result = await service.getPlaybackData(
      options,
      preferOffline: offlineLibraryMode || options.qualityPreset.isOriginal || downloadOutranksQuality,
      requireOffline: offlineLibraryMode,
      takeRecentDirectPlayback: reuseRecentDirectPlayback ? takeRecentDirectPlayback : null,
    );
    final reopenKey = result.reusableDirectStream && result.videoUrl != null
        ? _directPlaybackKey(reportingClient, options)
        : null;
    void rememberDirectPlayback() {
      if (_directPlaybackKey(reportingClient, options) != reopenKey) return;
      final cache = _recentDirectPlayback[reportingClient!] ??=
          PlaybackPreparationCache<Object, PlaybackInitializationResult>();
      unawaited(cache.warm(reopenKey!, () async => result));
    }

    final sourceKind = result.usesLocalMedia
        ? PlaybackSourceKind.localFile
        : result.isTranscoding
        ? PlaybackSourceKind.remoteTranscode
        : PlaybackSourceKind.remoteDirect;
    final reportingMode = _reportingMode(
      sourceKind: sourceKind,
      client: reportingClient,
      offlineLibraryMode: offlineLibraryMode,
    );
    return PlaybackContext(
      metadata: metadata,
      result: result,
      sourceKind: sourceKind,
      reportingMode: reportingMode,
      reportingClient: reportingClient,
      reusedDirectPlayback: reusedDirectPlayback,
      rememberDirectPlayback: reopenKey == null ? null : rememberDirectPlayback,
      streamHeaders: _streamHeaders(
        client: reportingClient,
        sourceKind: sourceKind,
        sessionIdentifier: options.sessionIdentifier,
        trackStreamUrl: metadata.kind == MediaKind.track ? result.videoUrl : null,
      ),
    );
  }

  /// [trackStreamUrl] is the stream URL when it plays a track. A track that
  /// names its Plex session in that URL gets no session header: gapless
  /// playback opens the next track with the playing track's headers, so the
  /// header would reach the next track's stream naming the wrong session
  /// (PMS refuses a music transcode start for that with HTTP 400), and it
  /// would make every track's headers differ from the rest of its server's.
  Map<String, String>? _streamHeaders({
    required MediaServerClient? client,
    required PlaybackSourceKind sourceKind,
    String? sessionIdentifier,
    String? trackStreamUrl,
  }) {
    if (client == null || sourceKind == PlaybackSourceKind.localFile) return null;

    final headers = Map<String, String>.from(client.streamHeaders);
    if (client.backend == MediaBackend.plex &&
        sessionIdentifier != null &&
        Uri.tryParse(trackStreamUrl ?? '')?.queryParameters['X-Plex-Session-Identifier'] != sessionIdentifier) {
      headers['X-Plex-Session-Identifier'] = sessionIdentifier;
    }
    return headers;
  }

  MediaServerClient? _playbackClient(ServerId? serverId, {required bool offlineLibraryMode}) {
    if (serverId == null) return null;
    if (clientScopeId != null) {
      final client = serverManager.getClientByScope(clientScopeId!);
      if (client == null || client.serverId != serverId || serverManager.isClientRefused(client)) return null;
      if (offlineLibraryMode && !serverManager.isClientOnline(serverId, clientScopeId: clientScopeId)) return null;
      return client;
    }
    if (!serverManager.isServerVisible(serverId) || serverManager.refusedServerIds.contains(serverId)) {
      return null;
    }
    final client = serverManager.getClient(serverId);
    if (offlineLibraryMode && !serverManager.isClientOnline(serverId)) return null;
    return client;
  }

  PlaybackReportingMode _reportingMode({
    required PlaybackSourceKind sourceKind,
    required MediaServerClient? client,
    required bool offlineLibraryMode,
  }) {
    if (client != null) {
      return sourceKind == PlaybackSourceKind.localFile
          ? PlaybackReportingMode.onlineWithOfflineFallback
          : PlaybackReportingMode.online;
    }
    if (sourceKind == PlaybackSourceKind.localFile || offlineLibraryMode) return PlaybackReportingMode.offlineQueue;
    return PlaybackReportingMode.disabled;
  }
}
