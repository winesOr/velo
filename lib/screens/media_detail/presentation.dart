part of '../media_detail_screen.dart';

extension _MediaDetailPresentation on _MediaDetailScreenState {
  String _seasonLabel(MediaItem season) {
    final number = season.index;
    final title = season.title?.trim();
    if (number == 0 &&
        title != null &&
        title.isNotEmpty &&
        title != season.parentTitle &&
        title != season.grandparentTitle) {
      return title;
    }
    if (number != null) return t.videoControls.seasonNumber(n: number);
    if (title != null && title.isNotEmpty) return title;
    return season.displaySubtitle ?? season.displayTitle;
  }

  Future<void> _chooseCompactDetailSeason(BuildContext context) async {
    final selected = await OverlaySheetController.showAdaptive<int>(
      context,
      builder: (sheetContext) => ListView(
        shrinkWrap: true,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
            child: Text(t.detailPlayback.selectSeason, style: Theme.of(sheetContext).textTheme.titleMedium),
          ),
          for (var index = 0; index < _seasons.length; index++) _buildDetailSeasonChoice(sheetContext, index),
        ],
      ),
    );
    if (selected != null && mounted && _canUseDetail && selected != _selectedSeasonIndex) {
      _selectSeason(selected, selectPlaybackTarget: true);
    }
  }

  Widget _buildDetailSeasonChoice(BuildContext context, int index) {
    final menuKey = GlobalKey<MediaContextMenuState>();
    return MediaContextMenu(
      key: menuKey,
      item: _fresh(_seasons[index]),
      onRefresh: widget.isOffline ? null : _refreshItemInPlace,
      onListRefresh: widget.isOffline ? null : _loadSeasons,
      child: FocusableWrapper(
        autofocus: index == _selectedSeasonIndex,
        disableScale: true,
        onSelect: () => OverlaySheetController.closeAdaptive(context, index),
        enableLongPress: true,
        onLongPress: () => menuKey.currentState?.showContextMenu(context),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => OverlaySheetController.closeAdaptive(context, index),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(_seasonLabel(_seasons[index])),
                      if ((_seasons[index].leafCount ?? _seasons[index].childCount) case final count? when count > 0)
                        Text(
                          detailSeasonHasEnded(_seasons[index], show: _metadata, seasons: _seasons)
                              ? t.detailPlayback.episodesCompleted(n: count)
                              : t.detailPlayback.episodesAvailable(n: count),
                          style: Theme.of(
                            context,
                          ).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
                        ),
                    ],
                  ),
                ),
                if (index == _selectedSeasonIndex) const AppIcon(Symbols.check_rounded, size: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCompactDetailEpisodeHeader(BuildContext context, MediaItem metadata, {bool chooseSeason = false}) {
    final season = chooseSeason ? _seasons[_selectedSeasonIndex] : null;
    final label =
        (season != null ? _seasonLabel(season) : null) ??
        (metadata.isSeason
            ? _seasonLabel(metadata)
            : _seasons.length == 1
            ? _seasonLabel(_seasons.first)
            : t.libraries.groupings.episodes);
    return MediaContextMenu(
      key: chooseSeason
          ? _seasonContextMenuKeys.putIfAbsent(_selectedSeasonIndex, () => GlobalKey<MediaContextMenuState>())
          : null,
      item: season ?? metadata,
      onRefresh: widget.isOffline ? null : _refreshItemInPlace,
      onListRefresh: widget.isOffline ? null : _loadSeasons,
      child: Row(
        key: _seasonsSectionKey,
        children: [
          Expanded(
            child: Align(
              alignment: Alignment.centerLeft,
              child: FocusableWrapper(
                key: const ValueKey('detail_season_picker'),
                focusNode: chooseSeason ? _seasonTabFocusNodes[_selectedSeasonIndex] : null,
                canRequestFocus: chooseSeason,
                disableScale: true,
                onSelect: chooseSeason ? () => unawaited(_chooseCompactDetailSeason(context)) : null,
                enableLongPress: chooseSeason,
                onLongPress: chooseSeason ? () => _showSeasonTabContextMenu(_selectedSeasonIndex) : null,
                onNavigateUp: () => _playButtonFocusNode.requestFocus(),
                onNavigateDown: () => _firstEpisodeFocusNode.requestFocus(),
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: chooseSeason ? () => unawaited(_chooseCompactDetailSeason(context)) : null,
                  onLongPress: chooseSeason ? () => _showSeasonTabContextMenu(_selectedSeasonIndex) : null,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text(
                          label,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (chooseSeason) ...[
                        const SizedBox(width: 5),
                        const DetailActionIcon(DetailActionGlyph.down, size: 13),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (_episodes.isNotEmpty)
            TextButton(
              onPressed: () => unawaited(_openAllEpisodes(context)),
              style: TextButton.styleFrom(
                padding: EdgeInsets.zero,
                minimumSize: const Size(0, 32),
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                textStyle: Theme.of(context).textTheme.labelSmall?.copyWith(fontSize: 11, fontWeight: FontWeight.w500),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(t.common.viewAll),
                  const SizedBox(width: 4),
                  const DetailActionIcon(DetailActionGlyph.next, size: 13),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _toggleDetailFavorite(MediaItem metadata, {bool? favorite}) async {
    final client = _getMediaClientForMetadata(context);
    if (!_canUseDetail ||
        widget.isOffline ||
        client?.capabilities.userFavorites != true ||
        _favoriteTarget == metadata.globalKey) {
      return;
    }
    final request = Object();
    final target = metadata.globalKey;
    final next = favorite ?? metadata.isFavorite != true;
    if (favorite != null && (metadata.isFavorite == true) == next) return;
    _favoriteToast?.dismiss();
    _favoriteRequest = request;
    _favoriteTarget = target;
    final toast = AppToast.pending(context);
    _favoriteToast = toast;
    setStateIfMounted(() {});
    try {
      await client!.setFavorite(metadata, next);
      if (!_canUseDetail || _metadata.globalKey != target) {
        toast.dismiss();
        return;
      }
      setStateIfMounted(() => _fullMetadata = _metadata.copyWith(isFavorite: next));
      toast.update(next ? t.messages.addedToFavorites : t.messages.removedFromFavorites);
    } catch (error) {
      if (_canUseDetail && _metadata.globalKey == target) {
        toast.update(
          t.messages.errorLoading(error: localizedErrorReason(error)),
          type: AppToastType.error,
          actionLabel: t.common.retry,
          onAction: () {
            if (_canUseDetail && _metadata.globalKey == target) {
              unawaited(_toggleDetailFavorite(_metadata, favorite: next));
            }
          },
        );
      } else {
        toast.dismiss();
      }
    } finally {
      if (identical(_favoriteRequest, request)) {
        _favoriteRequest = null;
        _favoriteTarget = null;
        if (identical(_favoriteToast, toast)) _favoriteToast = null;
        setStateIfMounted(() {});
      }
    }
  }

  Widget _buildDetailSectionHeader(BuildContext context, String title, {Key? titleKey, Widget? trailing}) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Text(
            title,
            key: titleKey,
            style: theme.textTheme.titleLarge?.copyWith(
              fontSize: PlatformDetector.isTV() ? 20 : 18,
              fontWeight: FontWeight.w600,
              height: 1.2,
            ),
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 12), trailing],
      ],
    );
  }

  /// Soft shadow that keeps title and metadata legible over bright artwork in
  /// dark appearance; light appearance already blends into a pale surface.
  List<Shadow>? _detailTextShadows(BuildContext context) => Theme.of(context).brightness == Brightness.dark
      ? const [Shadow(color: Color(0x66000000), blurRadius: 10, offset: Offset(0, 1))]
      : null;

  /// Resolution label ("4K", "1080P") of the selected version, mirroring the
  /// first entry of [buildMediaVideoLabels] so it can be shown as a badge.
  String? _detailResolutionLabel(MediaItem item, int versionIndex) {
    final versions = item.mediaVersions;
    if (versions == null || versions.isEmpty) return null;
    final version = versionIndex >= 0 && versionIndex < versions.length ? versions[versionIndex] : versions.first;
    final raw = version.videoResolution?.trim();
    if (raw != null && raw.isNotEmpty) return resolutionDisplayLabel(raw);
    final fallback = resolutionLabelFromDimensions(version.width, version.height);
    return fallback == null ? null : resolutionDisplayLabel(fallback);
  }

  Widget _buildNaturalDetailTitle(
    BuildContext context,
    MediaItem metadata, {
    required bool centered,
    bool tv = false,
    double scale = 1,
  }) {
    final narrow = MediaQuery.sizeOf(context).width < ScreenBreakpoints.mobile;
    final phone = PlatformDetector.isMobile(context) && !MonoPresentation.isTablet(context);
    final fontSize = tv
        ? 34 * scale
        : MonoPresentation.isTablet(context)
        ? (centered ? 36.0 : 40.0)
        : narrow || phone
        ? 28.0
        : 32.0;
    final shadows = _detailTextShadows(context);
    Widget title(BuildContext context, String text) => Text(
      text,
      key: const ValueKey('detail_natural_title'),
      textAlign: centered ? TextAlign.center : TextAlign.start,
      style: Theme.of(context).textTheme.displaySmall?.copyWith(
        fontSize: fontSize,
        fontWeight: FontWeight.w500,
        height: 1.15,
        letterSpacing: -.2,
        color: Theme.of(context).colorScheme.onSurface,
        shadows: shadows,
      ),
    );
    // A text title has no height budget: accessibility text must be allowed
    // to wrap. Logos keep their aspect-ratio slot; large text uses the title.
    if (metadata.clearLogoPath == null || MediaQuery.textScalerOf(context).scale(1) > 1.3) {
      return title(context, metadata.displayTitle);
    }
    return LayoutBuilder(
      builder: (context, constraints) => _buildDetailLogoOrTitle(
        context,
        metadata,
        width: math.min(constraints.maxWidth, tv ? 640 * scale : 400),
        height: fontSize * 2,
        availableWidth: constraints.maxWidth,
        alignment: centered ? Alignment.center : Alignment.centerLeft,
        titleBuilder: (context, text) => FittedBox(fit: BoxFit.scaleDown, child: title(context, text)),
      ),
    );
  }

  Widget _buildCompactDetailHeader(BuildContext context, MediaItem metadata) {
    final ratingMetadata = _withPublicRatings(metadata);
    final tv = PlatformDetector.isTV();
    final portraitPhone = _isPortraitPhone(context);
    final tablet = MonoPresentation.isTablet(context);
    final centered =
        !tv && (tablet ? !MonoPresentation.isLandscapeTablet(context) : MediaQuery.sizeOf(context).width < 720);
    final firstLine = <String>[
      if (metadata.isShow || metadata.isSeason) ...[
        if (metadata.studio?.isNotEmpty == true) metadata.studio!,
      ] else if (metadata.year != null)
        '${metadata.year}',
      ...?metadata.genres?.take(2),
    ];
    final seasonCount = metadata.childCount ?? (_seasons.isEmpty ? null : _seasons.length);
    final metadataStyle = Theme.of(context).textTheme.bodySmall?.copyWith(
      fontSize: 12,
      height: 1.6,
      color: portraitPhone ? Theme.of(context).colorScheme.onSurfaceVariant : null,
      shadows: _detailTextShadows(context),
    );
    final tvScale = TvLayoutConstants.scaleOf(context);
    final textAlign = centered ? TextAlign.center : TextAlign.start;
    void openDetails() => _openTvDetailsSheet(
      context,
      metadata,
      hideSpoilers: SettingsService.instance.read(SettingsService.hideSpoilers),
    );
    final ratings = Column(
      key: tv ? _tvDetailRatingsGroupKey : null,
      children: [
        if (!PlatformDetector.isPhone(context) && _hasReceivedDetailMetadata && lacksPublicTitleRating(ratingMetadata))
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(t.ratingDetails.noPublicRating, style: Theme.of(context).textTheme.bodySmall),
          ),
        MediaRatingsStrip(
          item: ratingMetadata,
          compact: portraitPhone || tablet,
          showSourceLabels: !centered && !tablet,
          alignment: centered ? WrapAlignment.center : WrapAlignment.start,
          firstFocusNode: _detailRatingSourceFocusNode,
          onNavigateUp: tv
              ? _focusTvDetailActionRow
              : (tablet ? _backButtonFocusNode.requestFocus : _playButtonFocusNode.requestFocus),
          onNavigateDown: tablet ? _playButtonFocusNode.requestFocus : _focusBelowRatings,
          padding: EdgeInsets.only(top: tablet ? 4 : (portraitPhone || !centered ? 14 : 12)),
        ),
      ],
    );
    return Column(
      crossAxisAlignment: centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
      children: [
        ValueListenableBuilder<int>(
          valueListenable: _playbackStatusRevision,
          builder: (context, _, _) {
            final target = _playbackTargetItem(metadata);
            final probed = _playbackSources[target?.globalKey];
            final item = probed?.item ?? target ?? metadata;
            final versionIndex = probed?.mediaIndex ?? 0;
            final partIndex = probed?.source?.partIndex;
            final formats = mediaFormatsFor(item, versionIndex: versionIndex, partIndex: partIndex);
            final resolution = _detailResolutionLabel(item, versionIndex);
            final quality = buildMediaDetailTechnicalLabels(item, versionIndex: versionIndex, partIndex: partIndex);
            final secondLine = [
              if (metadata.isShow && seasonCount != null) t.explore.detail.seasonCount(n: seasonCount),
              if ((target?.durationMs ?? metadata.durationMs) case final int duration) formatDurationTextual(duration),
              ...quality,
            ];
            final information = Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: centered ? CrossAxisAlignment.center : CrossAxisAlignment.start,
              children: [
                _buildNaturalDetailTitle(
                  context,
                  metadata,
                  centered: centered,
                  tv: tv,
                  scale: TvLayoutConstants.scaleOf(context),
                ),
                const SizedBox(height: 7),
                if (firstLine.isNotEmpty)
                  Text(
                    firstLine.join(' · '),
                    key: const ValueKey('detail_plain_metadata'),
                    textAlign: textAlign,
                    style: metadataStyle,
                  ),
                if (resolution != null || formats.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: 6 * (tv ? tvScale : 1)),
                    child: Wrap(
                      key: const ValueKey('detail_format_badges'),
                      alignment: centered ? WrapAlignment.center : WrapAlignment.start,
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (resolution != null)
                          MediaResolutionBadge(
                            resolution,
                            size: tv ? MediaFormatBadgeSize.large : MediaFormatBadgeSize.medium,
                            scale: tv ? tvScale : 1,
                          ),
                        for (final format in formats)
                          MediaFormatBadge(
                            format,
                            size: tv ? MediaFormatBadgeSize.large : MediaFormatBadgeSize.medium,
                            scale: tv ? tvScale : 1,
                          ),
                      ],
                    ),
                  ),
                if (secondLine.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(top: portraitPhone ? 4 : 0),
                    child: Text(
                      secondLine.join(' · '),
                      key: const ValueKey('detail_secondary_metadata'),
                      textAlign: textAlign,
                      style: metadataStyle?.copyWith(fontSize: portraitPhone ? 11 : null),
                    ),
                  ),
              ],
            );
            if (!tv) return information;
            return Semantics(
              key: const ValueKey('tv_detail_information_semantics'),
              identifier: 'tv_detail_information',
              container: true,
              button: true,
              label: [
                _tvDetailInformationSemanticLabel(
                  metadata,
                  description: _tvDetailItemDescription(
                    metadata,
                    hideSpoilers: SettingsService.instance.read(SettingsService.hideSpoilers),
                  ),
                  genres: metadata.genres ?? const [],
                ),
                for (final format in formats) format.label,
              ].join(', '),
              hint: t.mediaMenu.viewDetails,
              onTap: openDetails,
              child: ExcludeSemantics(
                child: FocusableWrapper(
                  focusNode: _tvDetailInfoFocusNode,
                  onSelect: openDetails,
                  onNavigateUp: _backButtonFocusNode.requestFocus,
                  onNavigateDown: _focusTvDetailActionRow,
                  disableScale: true,
                  child: GestureDetector(onTap: openDetails, child: information),
                ),
              ),
            );
          },
        ),
        if (tablet) ratings,
        SizedBox(height: tablet ? 8 : (portraitPhone ? 20 : 16)),
        KeyedSubtree(key: tv ? _tvDetailActionGroupKey : null, child: _buildActionButtons(metadata)),
        if (!tablet) ratings,
      ],
    );
  }

  Widget _buildDetailTechnicalInfo(BuildContext context, MediaItem metadata) {
    return ValueListenableBuilder<int>(
      valueListenable: _playbackStatusRevision,
      builder: (context, _, _) {
        final target = _playbackTargetItem(metadata);
        if (target == null) return const SizedBox.shrink();
        final probed = _playbackSources[target.globalKey];
        final client = widget.isOffline ? null : _getMediaClientForMetadata(context);
        return MediaDetailTechnicalInfo(
          key: _technicalInfoKey,
          onNavigateUp: _focusSectionAboveInfoRows,
          targetKey: target.globalKey,
          title: [
            target.isEpisode ? target.grandparentTitle ?? metadata.displayTitle : target.displayTitle,
            if (target.isEpisode)
              [
                if (target.parentIndex != null) t.videoControls.seasonNumber(n: target.parentIndex!),
                if (effectiveEpisodeIndex(target) case final episode?) t.videoControls.episodeNumber(n: episode),
              ].join(' '),
          ].join(' · '),
          offline: widget.isOffline,
          revision: _playbackProbeGeneration,
          sourceId: probed?.source?.mediaSourceId,
          versionIndex: probed?.mediaIndex,
          showHeading: false,
          // Wait for the preference probe: do not briefly show version zero
          // while the actual selected version is still resolving.
          load: client == null || probed == null ? null : () => client.getFileInfo(probed.item),
        );
      },
    );
  }

  void _selectDetailEpisode(MediaItem episode) {
    setStateIfMounted(() {
      _detailSelectedEpisode = episode;
      _detailEpisodeSelectionRevision++;
    });
    _playbackStatusRevision.value++;
  }

  int get _detailEpisodeCount {
    final season = _metadata.isSeason
        ? _metadata
        : _seasons.isNotEmpty
        ? _seasons[_selectedSeasonIndex]
        : null;
    final reported = _isFlattenEpisodeList ? _allEpisodesTotal : _selectedSeasonEpisodeState.totalCount;
    return math.max(_episodes.length, math.max(reported, season?.leafCount ?? season?.childCount ?? 0));
  }

  Future<bool> _ensureDetailEpisodeIndex(int index, {bool Function()? isRequestCurrent}) async {
    final generation = _episodesLoadGeneration;
    final seasonId = _seasons.isEmpty ? null : _seasons[_selectedSeasonIndex].id;
    bool current() =>
        _canUseDetail &&
        (isRequestCurrent?.call() ?? true) &&
        generation == _episodesLoadGeneration &&
        seasonId == (_seasons.isEmpty ? null : _seasons[_selectedSeasonIndex].id);
    while (current() && index >= _episodes.length && _episodeListHasMore) {
      while (current() && _episodeListLoadingMore) {
        await Future<void>.delayed(const Duration(milliseconds: 16));
      }
      if (!current() || index < _episodes.length) break;
      final before = _episodes.length;
      await _loadMoreEpisodeList();
      if (_episodes.length <= before) break;
    }
    return current() && index >= 0 && index < _episodes.length;
  }

  Future<void> _openAllEpisodes(BuildContext context) async {
    final revision = _detailEpisodeRailRevision;
    final generation = _episodesLoadGeneration;
    final selectionRevision = ++_detailEpisodeSelectionRevision;
    bool requestCurrent() =>
        _canUseDetail &&
        revision == _detailEpisodeRailRevision &&
        generation == _episodesLoadGeneration &&
        selectionRevision == _detailEpisodeSelectionRevision;
    final selected = _playbackTargetItem(_metadata)?.globalKey;
    final season = _metadata.isSeason
        ? _metadata
        : _seasons.isNotEmpty
        ? _seasons[_selectedSeasonIndex]
        : null;
    final title = [if (season != null) _seasonLabel(season), t.detailPlayback.allEpisodes].join(' · ');
    final theme = Theme.of(context);
    final client = widget.isOffline ? null : _getArtworkMediaClient(context);
    _EpisodePageData pageData() =>
        (episodes: List.of(_episodes), count: _detailEpisodeCount, hasMore: _episodeListHasMore);
    final initial = pageData();
    final index = await Navigator.of(context).push<int>(
      MaterialPageRoute<int>(
        settings: const RouteSettings(name: 'detail/all-episodes'),
        builder: (routeContext) => Theme(
          data: theme,
          child: _AllEpisodesPage(
            title: title,
            initial: initial,
            selected: selected,
            thumbnail: (episode) => OptimizedMediaImage.thumb(
              client: client,
              imagePath: widget.isOffline ? null : episode.thumbPath,
              localFilePath: widget.isOffline ? _offlineArtworkCandidatePath(routeContext, episode.thumbPath) : null,
            ),
            loadNext: (index) async {
              if (!requestCurrent()) return null;
              await _ensureDetailEpisodeIndex(index, isRequestCurrent: requestCurrent);
              return requestCurrent() ? pageData() : null;
            },
          ),
        ),
      ),
    );
    if (index == null || !requestCurrent()) return;
    final loaded = await _ensureDetailEpisodeIndex(index, isRequestCurrent: requestCurrent);
    // Paging can complete after the episode page has closed. A newer card selection,
    // grid request or season change owns the target even if the old page lands.
    if (!loaded || !requestCurrent()) return;
    _selectDetailEpisode(_fresh(_episodes[index]));
    setStateIfMounted(() {
      _detailEpisodeRailIndex = index;
      _detailEpisodeRailRevision++;
    });
  }

  Widget _buildDetailEpisodeRail() {
    final tv = PlatformDetector.isTV();
    final cardWidth = tv ? 210.0 : 202.0;
    const thumbHeight = 112.0;
    final selected = _playbackTargetItem(_metadata)?.globalKey;
    final textScale = MediaQuery.textScalerOf(context).scale(1);
    return DetailEpisodeRail(
      key: _detailEpisodesKey,
      episodeCount: _episodes.length,
      height: thumbHeight + 46 + math.max(0, textScale - 1) * 50,
      itemWidth: cardWidth,
      initialIndex: _detailEpisodeRailIndex,
      resetToken: _detailEpisodeRailRevision,
      onPositionChanged: (index) => _detailEpisodeRailIndex = index,
      hasTail: _episodeListHasMore || _episodeListLoadingMore || _episodeListPageError,
      canLoadMore: _episodeListHasMore && !_episodeListLoadingMore && !_episodeListPageError,
      onLoadMore: () => unawaited(_loadMoreEpisodeList()),
      onRequestIndex: _ensureDetailEpisodeIndex,
      groupsBuilder: _buildDetailEpisodeGroups,
      itemBuilder: (context, index) {
        if (index == _episodes.length) return _buildEpisodeListTail();
        final episode = _fresh(_episodes[index]);
        final active = selected == episode.globalKey;
        final theme = Theme.of(context);
        final episodeNumber = effectiveEpisodeIndex(episode);
        final status = _episodeWatchLabel(episode);
        final local = widget.isOffline && episode.thumbPath != null
            ? _offlineArtworkCandidatePath(context, episode.thumbPath!)
            : null;
        return SizedBox(
          width: cardWidth,
          child: MediaContextMenu(
            item: episode,
            onRefresh: widget.isOffline ? null : _refreshItemInPlace,
            onListRefresh: widget.isOffline ? null : _refreshCurrentEpisodes,
            child: FocusableWrapper(
              key: ValueKey('detail_episode_${episode.id}'),
              delegateFocusBorder: true,
              enableLongPress: true,
              focusNode: _episodeListFocusNode(
                episode: episode,
                index: index,
                hasPinnedLastEpisode: _hasPinnedLastEpisodeInList,
              ),
              onSelect: () => _selectDetailEpisode(episode),
              onLongPress: () => unawaited(
                navigateToVideoPlayerWithRefresh(
                  context,
                  metadata: episode,
                  isOffline: widget.isOffline,
                  onRefresh: _refreshWatchState,
                  isLaunchCurrent: () => _canUseDetail,
                ),
              ),
              onNavigateDown: PlatformDetector.isTV() ? _focusEpisodeGroups : null,
              onFocusChange: (focused) {
                if (focused && PlatformDetector.isTV()) {
                  _scrollSectionIntoView(_seasonsSectionKey);
                }
              },
              onNavigateUp: () {
                if (_metadata.isShow && !_showEpisodesDirectly && _seasonTabFocusNodes.isNotEmpty) {
                  _focusSelectedSeasonTab();
                } else if (!PlatformDetector.isTV() && _metadata.summary?.isNotEmpty == true) {
                  _overviewFocusNode.requestFocus();
                  _scrollSectionIntoView(_overviewSectionKey);
                } else {
                  _playButtonFocusNode.requestFocus();
                }
              },
              disableScale: true,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _selectDetailEpisode(episode),
                onLongPress: () => unawaited(
                  navigateToVideoPlayerWithRefresh(
                    context,
                    metadata: episode,
                    isOffline: widget.isOffline,
                    onRefresh: _refreshWatchState,
                    isLaunchCurrent: () => _canUseDetail,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _DetailEpisodeFrame(
                      episodeId: episode.id,
                      episode: episode,
                      height: thumbHeight,
                      selected: active,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          OptimizedMediaImage.thumb(
                            client: widget.isOffline ? null : _getArtworkMediaClient(context),
                            imagePath: episode.thumbPath,
                            localFilePath: local,
                            width: cardWidth,
                            height: thumbHeight,
                          ),
                          if (episodeNumber != null)
                            Positioned(
                              right: 8,
                              bottom: episode.hasActiveProgress ? 18 : 6,
                              child: DecoratedBox(
                                key: ValueKey('detail_episode_number_${episode.id}'),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: .56),
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                  child: Text(
                                    padNumber(episodeNumber, 2),
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: Colors.white,
                                      fontSize: 10,
                                      height: 1.2,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      episodeDisplayTitle(episode),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        fontSize: 12,
                        color: theme.colorScheme.onSurface,
                        height: 1.5,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      [if (episode.durationMs != null) formatDurationTextual(episode.durationMs!), status].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                        fontSize: 10,
                        height: 1.5,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDetailEpisodeGroups(BuildContext context, int group, ValueChanged<int> scrollToGroup) {
    final scheme = Theme.of(context).colorScheme;
    final activeSurface = Color.alphaBlend(scheme.onSurface.withValues(alpha: .125), scheme.surface);
    final inactiveSurface = Color.alphaBlend(scheme.onSurface.withValues(alpha: .035), scheme.surface);
    final activeInk = MonoPresentation.artworkTextColors(activeSurface).foreground;
    final inactiveInk = MonoPresentation.artworkTextColors(inactiveSurface).foreground;
    return Focus(
      focusNode: _episodeGroupsFocus,
      canRequestFocus: false,
      child: Align(
        alignment: Alignment.centerLeft,
        child: TabChipStrip(
          children: [
            for (var index = 0; index < (_detailEpisodeCount + 9) ~/ 10; index++)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Semantics(
                  selected: index == group,
                  child: FocusableWrapper(
                    disableScale: true,
                    onSelect: () => scrollToGroup(index),
                    onNavigateUp: PlatformDetector.isTV() ? _focusVisibleDetailEpisode : null,
                    onNavigateDown: PlatformDetector.isTV()
                        ? () {
                            if (_metadata.roles?.isNotEmpty == true) {
                              _castStripKey.currentState?.requestFocus();
                            } else {
                              _focusSectionBelowCast();
                            }
                          }
                        : null,
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => scrollToGroup(index),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                        decoration: BoxDecoration(
                          color: index == group ? activeSurface : inactiveSurface,
                          border: Border.all(color: scheme.onSurface.withValues(alpha: index == group ? .375 : .125)),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          episodeGroupLabel(index, _detailEpisodeCount),
                          style: TextStyle(color: index == group ? activeInk : inactiveInk, fontSize: 11, height: 1.5),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

String _episodeWatchLabel(MediaItem episode) {
  if (episode.hasActiveProgress) {
    final percent = (episode.viewOffsetMs! * 100 / episode.durationMs!).floor();
    return t.accessibility.mediaCardPartiallyWatched(percent: percent);
  }
  return episode.isWatched ? t.libraries.watched : t.libraries.filterCategories.unwatched;
}

class _DetailEpisodeFrame extends StatelessWidget {
  const _DetailEpisodeFrame({
    required this.episodeId,
    required this.episode,
    required this.height,
    required this.selected,
    required this.child,
  });

  final String episodeId;
  final MediaItem? episode;
  final double height;
  final bool selected;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final focused = CardFocusScope.maybeOf(context) ?? false;
    return SizedBox(
      height: height,
      child: DecoratedBox(
        key: ValueKey('detail_episode_outline_$episodeId'),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(15),
          border: selected || focused
              ? Border.all(color: Theme.of(context).colorScheme.onSurface, width: focused ? 3 : 2)
              : null,
        ),
        child: Padding(
          padding: const EdgeInsets.all(5),
          child: ClipRRect(
            key: ValueKey('detail_episode_thumb_$episodeId'),
            borderRadius: BorderRadius.circular(10),
            child: Stack(
              fit: StackFit.expand,
              children: [
                child,
                if (episode case final item?)
                  WatchedIndicator(item: item, size: WatchedIndicatorSize.compact, insetProgressBar: true),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
