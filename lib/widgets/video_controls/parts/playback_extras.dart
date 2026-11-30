part of '../video_controls.dart';

extension _PlexVideoControlsPlaybackExtrasMethods on _PlexVideoControlsState {
  void _updateCustomSkipMarkers() {
    if (widget.isLive) return;
    final duration = widget.player.state.duration.inMilliseconds;
    final markers = VideoControlsPlaybackExtrasLoader.mergeFallbackMarkers(
      metadata: widget.metadata,
      settings: _settings,
      serverMarkers: _rawServerMarkers,
      aniskipMarkers: _rawAniskipMarkers,
      durationMs: duration > 0 ? duration : null,
    );
    _applyPlaybackExtras(PlaybackExtras(chapters: _chapters, markers: markers));
  }

  void _reloadAniSkipMarkers() {
    if (widget.isLive) return;
    _extrasLoadKey = null;
    _rawAniskipMarkers = const [];
    _updateCustomSkipMarkers();
    unawaited(_loadPlaybackExtras());
  }

  void _recordSkipBehavior(SkipBehaviorStore Function(SkipBehaviorStore, String, String) record) {
    final season = seasonBehaviorScopeKey(widget.metadata);
    if (widget.isLive || !widget.canControl || !_hasRenderedFirstFrame || season == null) return;
    final item = widget.metadata.globalKey;
    final settings = _settings;
    unawaited(
      _PlexVideoControlsState._skipBehaviorWrites
          .run(() async {
            final current = SkipBehaviorStore.decode(settings.read(SettingsService.skipBehaviorRecords));
            final updated = record(current, season, item);
            if (!identical(current, updated)) {
              await settings.write(SettingsService.skipBehaviorRecords, updated.encode());
            }
          })
          .catchError((Object error, StackTrace stack) {
            appLogger.w('Skip behavior persist failed', error: error, stackTrace: stack);
          }),
    );
  }

  VoidCallback? _userNextEpisode() {
    final next = _abandoningBurst(widget.onNext);
    if (next == null) return null;
    return () {
      final position = widget.player.state.position.inMilliseconds;
      final duration = widget.player.state.duration.inMilliseconds;
      _recordSkipBehavior(
        (store, season, item) =>
            store.recordCreditsExit(seasonKey: season, episodeKey: item, positionMs: position, durationMs: duration),
      );
      next();
    };
  }

  Future<void> _loadPlaybackExtras({bool forceRefresh = false}) async {
    // Live TV metadata uses EPG rating keys, not library items
    if (widget.isLive) return;
    final loadKey = widget.metadata.globalKey;
    // Re-entrancy guard is per item: an in-place episode swap may start the
    // new item's load while the old item's is still in flight.
    if (_isLoadingExtras && _extrasLoadKey == loadKey) return;
    _isLoadingExtras = true;
    _extrasLoadKey = loadKey;
    final generation = ++_extrasLoadGeneration;

    final metadata = widget.metadata;
    final serverId = metadata.serverId;
    // Read providers before any await — `context` after an async gap is
    // a lint trigger and can crash if the widget unmounts mid-load.
    final client = serverId != null ? context.tryGetMediaClientForServer(ServerId(serverId)) : null;
    final database = context.read<AppDatabase>();

    try {
      final result = await VideoControlsPlaybackExtrasLoader(metadata: metadata, database: database, client: client)
          .loadWithSources(
            forceRefresh: forceRefresh,
            alternateAnimeTitle: VideoControlsPlaybackExtrasLoader.matchedAnimeTitle(metadata, DanmakuSession.instance),
          );
      if (!mounted || generation != _extrasLoadGeneration || widget.metadata.globalKey != loadKey) return;
      final extras = result.extras;
      if (result.serverMarkers.isNotEmpty || widget.initialMarkers == null) _rawServerMarkers = result.serverMarkers;
      _rawAniskipMarkers = result.aniskipMarkers;
      if (extras != null) _chapters = extras.chapters;
      _updateCustomSkipMarkers();
    } finally {
      if (_extrasLoadGeneration == generation) _isLoadingExtras = false;
    }
  }

  void _applyPlaybackExtras(PlaybackExtras extras) {
    if (!mounted) return;
    _setControlsState(() {
      _chapters = extras.chapters;
      _markers = [
        for (final marker in extras.markers)
          _markers.firstWhere(
            (previous) =>
                previous.type == marker.type &&
                previous.id == marker.id &&
                previous.source == marker.source &&
                previous.startTimeOffset == marker.startTimeOffset &&
                previous.endTimeOffset == marker.endTimeOffset &&
                previous.autoSkipAllowed == marker.autoSkipAllowed,
            orElse: () => marker,
          ),
      ];
      _chaptersLoaded = true;
      _markersLoaded = true;
    });
    _syncCurrentMarkerForCurrentPosition();
  }
}
