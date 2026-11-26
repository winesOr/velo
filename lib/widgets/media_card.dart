import 'dart:async';
import 'dart:ui';
import '../media/ids.dart';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:intl/intl.dart';
import 'package:plezy/widgets/app_icon.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';
import '../focus/card_focus_scope.dart';
import '../focus/focus_theme.dart';
import '../focus/input_mode_tracker.dart';
import '../i18n/app_locale_utils.dart';
import '../media/catalog_item_ref.dart';
import '../media/media_item.dart';
import '../media/media_item_types.dart';
import '../media/media_kind.dart';
import '../media/media_playlist.dart';
import '../mixins/context_menu_tap_mixin.dart';
import '../models/catalog/catalog_item.dart';
import '../models/catalog/catalog_labels.dart';
import '../models/catalog/catalog_metadata.dart';
import '../providers/download_provider.dart';
import '../providers/watch_state_store.dart';
import '../services/download_storage_service.dart';
import '../services/settings_service.dart';
import 'catalog_context_menu.dart';
import 'settings_builder.dart';
import 'watched_indicator.dart';
import '../utils/content_utils.dart';
import '../utils/media_image_helper.dart';
import '../utils/media_quality_labels.dart';
import '../utils/platform_detector.dart';
import '../utils/provider_extensions.dart';
import '../utils/formatters.dart';
import '../utils/media_navigation_helper.dart';
import '../utils/snackbar_helper.dart';
import '../theme/mono_tokens.dart';
import '../theme/home_typography.dart';
import '../theme/interaction_tokens.dart';
import '../i18n/strings.g.dart';
import 'media_context_menu.dart';
import 'media_card_list_layout.dart';
import 'media_format_badge.dart';
import 'media_rating_badge.dart';
import 'media_ratings_strip.dart';
import 'backend_badge.dart';
import 'optimized_media_image.dart';
import 'press_feedback.dart';

const _failedPosterUrlCacheLimit = 512;
final _failedPosterUrls = <String>{};

bool _hasFailedPosterUrl(String? url) => url != null && _failedPosterUrls.contains(url);

void _rememberFailedPosterUrl(String? url) {
  if (url == null || url.isEmpty) return;
  _failedPosterUrls.remove(url);
  _failedPosterUrls.add(url);
  if (_failedPosterUrls.length > _failedPosterUrlCacheLimit) {
    _failedPosterUrls.remove(_failedPosterUrls.first);
  }
}

const int _catalogBadgeLimit = 3;
String? _compactNumberLocale;
NumberFormat? _compactNumberFormatter;
String? _percentNumberLocale;
NumberFormat? _percentNumberFormatter;

String _formatCompactCatalogNumber(num value) {
  final locale = LocaleSettings.currentLocale.intlLocaleName;
  if (_compactNumberFormatter == null || _compactNumberLocale != locale) {
    _compactNumberLocale = locale;
    _compactNumberFormatter = NumberFormat.compact(locale: locale);
  }
  return _compactNumberFormatter!.format(value);
}

String _formatCatalogPercent(double value) {
  final locale = LocaleSettings.currentLocale.intlLocaleName;
  if (_percentNumberFormatter == null || _percentNumberLocale != locale) {
    _percentNumberLocale = locale;
    _percentNumberFormatter = NumberFormat.percentPattern(locale);
  }
  return _percentNumberFormatter!.format(value);
}

/// Composes the "PG-13 • 2006 • 2h 10min • 7.7★" line under a card.
///
/// [compact] is for the poster grid, where the line is one ellipsized row a
/// third of the screen wide. Measured on a Pixel 7, the full order spends the
/// whole row on `PG-13 • 2006 • 2h 10mi…` and truncates the rating away —
/// the one value this line exists to show. The compact form therefore leads
/// with the rating and drops certification, edition, genres and studio, all
/// of which the detail screen and the search list still render in full.
String _buildMediaMetadataLine(MediaItem item, {CatalogItem? catalogItem, bool compact = false}) {
  final parts = <String>[];

  if (item.kind == MediaKind.collection) {
    final count = item.childCount ?? item.leafCount;
    if (count != null && count > 0) {
      parts.add(t.playlists.itemCount(count: count));
    }
    return parts.join(' • ');
  }

  String? ratingPart() {
    if (item.rating case final rating?) {
      final votes = compact ? null : catalogItem?.votes;
      final voteSuffix = votes != null && votes > 0 ? ' (${_formatCompactCatalogNumber(votes)})' : '';
      return '${formatRating(rating)}★$voteSuffix';
    }
    return null;
  }

  if (compact) {
    if (ratingPart() case final rating?) parts.add(rating);
    if (item.year case final year?) parts.add('$year');
    if (item.durationMs case final durationMs?) parts.add(formatDurationTextual(durationMs));
    return parts.join(' • ');
  }

  if (item.contentRating case final contentRating? when contentRating.isNotEmpty) {
    final formatted = formatContentRating(contentRating);
    if (formatted.isNotEmpty) parts.add(formatted);
  }
  if (item.year case final year?) parts.add('$year');
  if (item.editionTitle case final editionTitle?) parts.add(editionTitle);
  if (item.durationMs case final durationMs?) parts.add(formatDurationTextual(durationMs));
  if (ratingPart() case final rating?) parts.add(rating);

  if (catalogItem != null) {
    final genres = catalogItem.genres;
    if (genres != null && genres.isNotEmpty) {
      parts.add(genres.length == 1 ? genres.first : '${genres.first}, ${genres[1]}');
    }
  }

  final studio = item.studio ?? catalogItem?.network;
  if (studio != null && studio.isNotEmpty) parts.add(studio);
  return parts.join(' • ');
}

/// The single announcement used for a media card.
///
/// TV browse rails also use this label for their fixed semantic selection
/// proxy, so the accessible description stays identical when the animated
/// card subtree is excluded from semantics.
String mediaCardSemanticLabel(Object item) {
  // Playlists don't expose kind, so build a simple localized label and exit early
  if (item is MediaPlaylist) {
    final count = item.leafCount;
    final countText = count != null ? ', ${t.playlists.itemCount(count: count)}' : '';
    return '${item.displayTitle}, ${t.playlists.playlist}$countText';
  }

  if (item is! MediaItem) {
    return '$item';
  }

  String baseLabel;
  switch (item.kind) {
    case MediaKind.episode:
      final episodeInfo = item.parentIndex != null && item.index != null ? 'S${item.parentIndex} E${item.index}' : '';
      baseLabel = t.accessibility.mediaCardEpisode(title: item.displayTitle, episodeInfo: episodeInfo);
    case MediaKind.season:
      final seasonInfo = item.title?.isNotEmpty == true
          ? item.title!
          : item.index != null
          ? t.common.seasonNumber(number: item.index!)
          : '';
      baseLabel = t.accessibility.mediaCardSeason(title: item.displayTitle, seasonInfo: seasonInfo);
    case MediaKind.movie:
      baseLabel = t.accessibility.mediaCardMovie(title: item.displayTitle);
    // Music reuses the "${title}, ${info}" composite of mediaCardEpisode
    // (no dedicated music keys yet; adding keys is out of scope here).
    case MediaKind.album:
      baseLabel = t.accessibility.mediaCardEpisode(title: item.displayTitle, episodeInfo: item.albumArtistTitle ?? '');
    case MediaKind.track:
      baseLabel = t.accessibility.mediaCardEpisode(title: item.displayTitle, episodeInfo: item.trackArtistTitle ?? '');
    case MediaKind.artist:
      baseLabel = item.displayTitle;
    default:
      baseLabel = t.accessibility.mediaCardShow(title: item.displayTitle);
  }

  // Play-state on an artist is noise — no watched suffix.
  if (item.kind == MediaKind.artist) return baseLabel;

  // Add watched status
  final hasActiveProgress =
      item.viewOffsetMs != null &&
      item.durationMs != null &&
      item.viewOffsetMs! > 0 &&
      item.viewOffsetMs! < item.durationMs!;

  if (hasActiveProgress) {
    final percent = ((item.viewOffsetMs! / item.durationMs!) * 100).round();
    baseLabel = '$baseLabel, ${t.accessibility.mediaCardPartiallyWatched(percent: percent)}';
  } else if (item.isWatched) {
    baseLabel = '$baseLabel, ${t.accessibility.mediaCardWatched}';
  } else {
    baseLabel = '$baseLabel, ${t.accessibility.mediaCardUnwatched}';
  }

  return baseLabel;
}

class MediaCard extends StatefulWidget {
  /// Either a [MediaItem] or a [MediaPlaylist]. Typed as [Object] because Dart
  /// has no nominal union type — runtime `is` checks select the variant.
  final Object item;

  /// Optional collection position announced with the card.
  final String? semanticValue;
  final double? width;
  final double? height;
  final void Function(MediaItem source)? onRefresh;
  final VoidCallback? onRemoveFromContinueWatching;
  final VoidCallback? onListRefresh; // Callback to refresh the entire parent list
  /// Overrides the card's default media navigation for specialized surfaces.
  final VoidCallback? onTap;

  /// Overrides the standard media context menu for every long-press path.
  final VoidCallback? onLongPress;

  /// Pins the card to grid or list layout regardless of the user's
  /// [SettingsService.viewMode]; null follows the setting.
  final ViewMode? viewModeOverride;
  final bool isInContinueWatching;
  final bool usesContinueWatchingAction;
  final String? collectionId; // The collection ID if displaying within a collection
  final bool isOffline; // True for downloaded content without server access
  final bool mixedHubContext; // True when in a hub with mixed content (movies + episodes)
  final bool showServerName; // Show server name in list view (multi-server)

  /// Library name to attribute the item with in list view, resolved by the
  /// caller (see `LibrariesProvider.libraryLabelFor`). Null renders nothing.
  final String? libraryName;
  final EpisodePosterMode? episodePosterModeOverride;
  final bool fullBleedImage;

  /// Whether artwork carries watch-position bars and timestamps.
  final bool showWatchProgress;

  /// Compact score inside recommendation artwork.
  final bool showRatingBadge;

  /// The card sits inside its own show, as in the TV detail rail. The show
  /// name is implied by the page, so an episode's own title is the headline
  /// and the subtitle carries the episode number and runtime instead of
  /// repeating the show on every card (#2217).
  final bool showTitleImplied;
  final bool showMediaKindSubtitle;

  /// Paint-time black tint amount for the artwork, from 0 (clear) to 1 (black).
  final Animation<double>? artworkDim;

  /// Overrides the silhouette inferred from the item itself. Collection and
  /// playlist records do not encode the media-library shape, so their owning
  /// surface supplies this for music libraries.
  final CardShape? cardShapeOverride;

  const MediaCard({
    super.key,
    required this.item,
    this.semanticValue,
    this.width,
    this.height,
    this.onRefresh,
    this.onRemoveFromContinueWatching,
    this.onListRefresh,
    this.onTap,
    this.onLongPress,
    this.viewModeOverride,
    this.isInContinueWatching = false,
    bool? usesContinueWatchingAction,
    this.collectionId,
    this.isOffline = false,
    this.mixedHubContext = false,
    this.showServerName = false,
    this.libraryName,
    this.episodePosterModeOverride,
    this.fullBleedImage = false,
    this.showWatchProgress = true,
    this.showRatingBadge = true,
    this.showTitleImplied = false,
    this.showMediaKindSubtitle = false,
    this.artworkDim,
    this.cardShapeOverride,
  }) : usesContinueWatchingAction = usesContinueWatchingAction ?? isInContinueWatching;

  /// Height of the title and caption band below a fixed-height grid poster,
  /// including the poster gap and card padding. Rails size their rows with it
  /// so the captions are never clipped at small TV resolutions.
  static double gridLabelHeight(BuildContext context) {
    final homeType = Theme.of(context).extension<HomeTypography>();
    final scaler = MediaQuery.textScalerOf(context);
    final title = scaler.scale(13) * (homeType?.cardTitle.height ?? 1.1);
    final caption = scaler.scale(11) * (homeType?.caption.height ?? 1.1);
    // 3 + 1 card padding, then the poster gap used by _buildStandardGridCard.
    return (4 + (homeType != null ? 6 : 2) + title + caption).ceilToDouble();
  }

  @override
  State<MediaCard> createState() => MediaCardState();
}

class MediaCardState extends State<MediaCard> with ContextMenuTapMixin<MediaCard> {
  final _keyboardActivation = ValueNotifier<int>(0);

  /// Public method to trigger tap action (for keyboard/gamepad SELECT)
  void handleTap() {
    _keyboardActivation.value++;
    _handleTap(context, _effectiveItemForAction(context));
  }

  @override
  void dispose() {
    _keyboardActivation.dispose();
    super.dispose();
  }

  CatalogItem? _cachedCatalogItem;
  Color? _catalogAccent;
  String? _cachedSemanticLabel;
  AppLocale? _cachedSemanticLocale;
  bool? _cachedSemanticIsWatched;
  int? _cachedSemanticViewOffsetMs;
  int? _cachedSemanticDurationMs;

  CatalogItem? get _catalogItem => _cachedCatalogItem;

  @override
  void initState() {
    super.initState();
    _cacheCatalogItem(widget.item);
  }

  @override
  void didUpdateWidget(covariant MediaCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.item, widget.item)) {
      _cacheCatalogItem(widget.item);
      _cachedSemanticLabel = null;
    }
  }

  void _cacheCatalogItem(Object item) {
    _cachedCatalogItem = item is MediaItem ? item.catalogItem : null;
    _catalogAccent = _parseCatalogAccent(_cachedCatalogItem?.accentColor);
  }

  String _semanticLabel(Object item) {
    final mediaItem = item is MediaItem ? item : null;
    final isWatched = mediaItem?.isWatched;
    final viewOffsetMs = mediaItem?.viewOffsetMs;
    final durationMs = mediaItem?.durationMs;
    final locale = LocaleSettings.currentLocale;
    final cached = _cachedSemanticLabel;
    if (cached != null &&
        _cachedSemanticLocale == locale &&
        _cachedSemanticIsWatched == isWatched &&
        _cachedSemanticViewOffsetMs == viewOffsetMs &&
        _cachedSemanticDurationMs == durationMs) {
      return cached;
    }

    final label = mediaCardSemanticLabel(item);
    _cachedSemanticLabel = label;
    _cachedSemanticLocale = locale;
    _cachedSemanticIsWatched = isWatched;
    _cachedSemanticViewOffsetMs = viewOffsetMs;
    _cachedSemanticDurationMs = durationMs;
    return label;
  }

  // Catalog stand-ins get the catalog menu at the same seams (long-press,
  // right-click, TV context-menu key) instead of the server-backed
  // MediaContextMenu, which is not in their tree.
  @override
  void showContextMenuFromTap() {
    if (!_showOverridingContextMenu(position: lastTapPosition)) super.showContextMenuFromTap();
  }

  @override
  void showContextMenu() {
    if (!_showOverridingContextMenu()) super.showContextMenu();
  }

  /// True when [MediaCard.onLongPress] or the catalog menu took the gesture.
  bool _showOverridingContextMenu({Offset? position}) {
    if (widget.onLongPress case final onLongPress?) {
      onLongPress();
      return true;
    }
    final catalogItem = _catalogItem;
    if (catalogItem != null) {
      unawaited(showCatalogItemMenu(context, catalogItem, position: position));
      return true;
    }
    return false;
  }

  Object _effectiveItem(BuildContext context) {
    final item = widget.item;
    return item is MediaItem ? context.withFreshWatchState(item) : item;
  }

  Object _effectiveItemForAction(BuildContext context) {
    final item = widget.item;
    return item is MediaItem ? context.readFreshWatchState(item) : item;
  }

  void _handleTap(BuildContext context, Object item) async {
    // Ignore taps while context menu is open to avoid double-activating
    if (contextMenuKey.currentState?.isContextMenuOpen == true) {
      return;
    }
    if (widget.onTap case final onTap?) {
      onTap();
      return;
    }

    final result = await navigateToMediaItem(
      context,
      item,
      onRefresh: widget.onRefresh,
      isOffline: widget.isOffline,
      playDirectly: widget.usesContinueWatchingAction,
    );

    if (!context.mounted) return;

    switch (result) {
      case MediaNavigationResult.unsupported:
        showAppSnackBar(context, t.messages.musicNotSupported);
      case MediaNavigationResult.listRefreshNeeded:
        widget.onListRefresh?.call();
      case MediaNavigationResult.navigated:
      case MediaNavigationResult.librarySelected:
        // Item refresh already handled by onRefresh callback in helper
        break;
    }
  }

  /// Get the local poster path for offline mode
  String? _getLocalPosterPath(BuildContext context, Object item) {
    if (!widget.isOffline) return null;
    if (item is! MediaItem) return null;

    if (item.serverId == null) return null;

    final downloadProvider = context.read<DownloadProvider>();
    final globalKey = item.globalKey;

    // Get artwork reference and resolve to local path using hash (includes serverId)
    final artwork = downloadProvider.getArtworkPaths(globalKey);
    return artwork?.getLocalPath(DownloadStorageService.instance, ServerId(item.serverId!));
  }

  @override
  Widget build(BuildContext context) {
    return SettingsBuilder(
      prefs: const [
        SettingsService.viewMode,
        SettingsService.libraryDensity,
        SettingsService.episodePosterMode,
        SettingsService.showEpisodeNumberOnCards,
        SettingsService.hideSpoilers,
        SettingsService.showUnwatchedCount,
        SettingsService.showWatchedIndicators,
        SettingsService.showRatingBadges,
        ...ratingDisplayPrefs,
      ],
      builder: _buildContent,
    );
  }

  Widget _buildContent(BuildContext context) {
    final item = _effectiveItem(context);
    final viewMode = widget.viewModeOverride ?? SettingsService.instance.read(SettingsService.viewMode);
    final formats = item is MediaItem && viewMode == ViewMode.grid && !widget.isInContinueWatching
        ? mediaPosterFormats(item)
        : const <MediaFormat>[];

    final badgeRating =
        widget.showRatingBadge &&
            !widget.isInContinueWatching &&
            SettingsService.instance.read(SettingsService.showRatingBadges) &&
            item is MediaItem &&
            (item.isMovie || item.isShow || item.isEpisode)
        ? mediaCardRatingFor(item)
        : null;
    final semanticLabel = [
      _semanticLabel(item),
      if (badgeRating != null) ratingsSemanticLabel([badgeRating]),
      if (formats.isNotEmpty) formats.map((format) => format.label).join(', '),
    ].join(', ');
    final accessibleNavigation = MediaQuery.accessibleNavigationOf(context);
    final enableDetailLinks = widget.onTap == null;
    final preservePointerDetailSemantics = !PlatformDetector.isTV() || accessibleNavigation;
    final preserveDetailSemantics =
        preservePointerDetailSemantics && enableDetailLinks && item is MediaItem && _hasPointerDetailLinks(item);
    final localPosterPath = _getLocalPosterPath(context, item);

    Widget cardWidget = viewMode == ViewMode.grid
        ? _buildGridCard(
            context,
            item,
            localPosterPath,
            formats: formats,
            preserveDetailSemantics: preserveDetailSemantics,
          )
        : _MediaCardList(
            item: item,
            keyboardActivation: _keyboardActivation,
            onTap: () => _handleTap(context, item),
            onTapDown: storeTapPosition,
            onLongPress: showContextMenuFromTap,
            onSecondaryTapDown: storeTapPosition,
            onSecondaryTap: showContextMenuFromTap,
            density: SettingsService.instance.read(SettingsService.libraryDensity),
            isOffline: widget.isOffline,
            localPosterPath: localPosterPath,
            showServerName: widget.showServerName,
            libraryName: widget.libraryName,
            episodePosterModeOverride: widget.episodePosterModeOverride,
            cardShapeOverride: widget.cardShapeOverride,
            catalogItem: _catalogItem,
            enableDetailLinks: enableDetailLinks,
          );

    cardWidget = Semantics(
      container: preserveDetailSemantics,
      explicitChildNodes: preserveDetailSemantics,
      label: semanticLabel,
      value: widget.semanticValue,
      button: true,
      onTap: handleTap,
      onLongPress: showContextMenu,
      excludeSemantics: !preserveDetailSemantics,
      child: cardWidget,
    );

    // Catalog stand-ins (Explore tab) have no server-backed actions — every
    // entry in the context menu would break on serverId == null. Long-press
    // no-ops on them; taps route through the catalog branch in
    // navigateToMediaItem.
    if ((item is MediaItem && item.isCatalogItem) || widget.onLongPress != null) return cardWidget;

    // MediaContextMenu as a non-widget helper — only wrap with its key for
    // programmatic context menu access; gesture callbacks are on InkWell directly.
    return MediaContextMenu(
      key: contextMenuKey,
      item: item,
      onRefresh: widget.onRefresh,
      onRemoveFromContinueWatching: widget.onRemoveFromContinueWatching,
      onListRefresh: widget.onListRefresh,
      isInContinueWatching: widget.isInContinueWatching,
      collectionId: widget.collectionId,
      isOffline: widget.isOffline,
      child: cardWidget,
    );
  }

  /// Grid layout — inlined from former _MediaCardGrid, _PosterOverlay, and
  /// flattened Column.
  ///
  /// Cards without detail links retain one merged semantic node. Cards with
  /// pointer detail links leave those specific actions as explicit descendants
  /// of the coherent card announcement.
  Widget _buildGridCard(
    BuildContext context,
    Object item,
    String? localPosterPath, {
    required List<MediaFormat> formats,
    required bool preserveDetailSemantics,
  }) {
    final catalogItem = _catalogItem;
    final now = catalogItem?.nextEpisode == null ? null : DateTime.now();
    final badgeLabels = _buildCatalogBadgeLabels(catalogItem, now);
    final Widget card;
    if (widget.fullBleedImage) {
      card = LayoutBuilder(
        builder: (context, constraints) {
          final cardWidth = widget.width ?? (constraints.hasBoundedWidth ? constraints.maxWidth : null);
          final cardHeight = widget.height ?? (constraints.hasBoundedHeight ? constraints.maxHeight : null);
          if (cardHeight == null) {
            return _buildStandardGridCard(context, item, localPosterPath, badgeLabels: badgeLabels, formats: formats);
          }
          return _buildFullBleedGridCard(
            context,
            item,
            localPosterPath,
            width: cardWidth,
            height: cardHeight,
            badgeLabels: badgeLabels,
            formats: formats,
          );
        },
      );
    } else {
      card = _buildStandardGridCard(context, item, localPosterPath, badgeLabels: badgeLabels, formats: formats);
    }

    return preserveDetailSemantics ? card : MergeSemantics(child: card);
  }

  Widget _buildFullBleedGridCard(
    BuildContext context,
    Object item,
    String? localPosterPath, {
    required double? width,
    required double height,
    required List<String> badgeLabels,
    required List<MediaFormat> formats,
  }) {
    return SizedBox(
      width: width,
      height: height,
      child: _buildTapRegion(
        context,
        item,
        child: _buildPosterStack(
          context,
          item,
          localPosterPath,
          badgeLabels: badgeLabels,
          formats: formats,
          knownWidth: width,
          knownHeight: height,
          fullBleed: true,
        ),
      ),
    );
  }

  /// Activation plus the long-press / right-click context-menu seams.
  Widget _buildTapRegion(BuildContext context, Object item, {required Widget child}) => _CardTapRegion(
    keyboardActivation: _keyboardActivation,
    onTap: () => _handleTap(context, item),
    onTapDown: storeTapPosition,
    onLongPress: showContextMenuFromTap,
    onSecondaryTapDown: storeTapPosition,
    onSecondaryTap: showContextMenuFromTap,
    borderRadius: BorderRadius.circular(MonoTokens.radiusCard),
    child: child,
  );

  /// Focus-bordered artwork with the watched indicator and catalog badges on
  /// top. Full-bleed cards clip the overlays together with the artwork;
  /// standard cards clip only the image so the overlays sit on the poster's
  /// corners.
  Widget _buildPosterStack(
    BuildContext context,
    Object item,
    String? localPosterPath, {
    required List<String> badgeLabels,
    required List<MediaFormat> formats,
    required double? knownWidth,
    required double? knownHeight,
    required bool fullBleed,
  }) {
    final image = _buildPosterImage(
      context,
      item,
      isOffline: widget.isOffline,
      localPosterPath: localPosterPath,
      mixedHubContext: widget.mixedHubContext,
      episodePosterModeOverride: widget.episodePosterModeOverride,
      cardShapeOverride: widget.cardShapeOverride,
      catalogItem: _catalogItem,
      knownWidth: knownWidth,
      knownHeight: knownHeight,
      artworkDim: widget.artworkDim,
      useResumeArtwork: widget.isInContinueWatching,
    );
    final badgeRating = item is MediaItem ? mediaCardRatingFor(item) : null;
    final overlays = <Widget>[
      if (formats.isNotEmpty && badgeLabels.isEmpty)
        Positioned(
          top: 6,
          left: 6,
          // Leaves the top-right corner to the watched / unwatched indicator.
          right: 30,
          child: Align(alignment: Alignment.topLeft, child: MediaFormatPosterBadge(formats)),
        ),
      if (widget.showRatingBadge &&
          !widget.isInContinueWatching &&
          SettingsService.instance.read(SettingsService.showRatingBadges) &&
          item is MediaItem &&
          (item.isMovie || item.isShow || item.isEpisode) &&
          badgeRating != null)
        PositionedDirectional(
          bottom: 4,
          end: 5,
          child: IgnorePointer(
            child: MediaCardRatingBadge(
              key: ValueKey('recommendation-score-${item.globalKey}'),
              rating: badgeRating,
              withUnit: Theme.of(context).extension<HomeTypography>() == null,
            ),
          ),
        ),
      if (item is MediaItem && _showsWatchedIndicator(item))
        WatchedIndicator(
          item: item,
          showUnwatchedCount: false,
          showResumeDetails: widget.isInContinueWatching,
          showProgress: widget.showWatchProgress,
        ),
      if (badgeLabels.isNotEmpty) _CatalogBadges(labels: badgeLabels, formats: formats),
    ];
    return ExcludeSemantics(
      child: _CatalogFocusBorder(
        accentColor: _catalogAccent,
        borderRadius: _posterFocusRadius(context, item),
        child: fullBleed || widget.isInContinueWatching
            ? _clipPosterImage(context, item, Stack(fit: StackFit.expand, children: [image, ...overlays]))
            : Stack(children: [_clipPosterImage(context, item, image), ...overlays]),
      ),
    );
  }

  Widget _buildStandardGridCard(
    BuildContext context,
    Object item,
    String? localPosterPath, {
    required List<String> badgeLabels,
    required List<MediaFormat> formats,
  }) {
    // Compute actual poster dimensions from card dimensions
    final posterWidth = widget.width != null ? widget.width! - 6 : null;
    final posterHeight = widget.height;
    final homeType = Theme.of(context).extension<HomeTypography>();
    final compactHome = homeType != null && !widget.isInContinueWatching && !PlatformDetector.isTV();
    final homeTitle = widget.showMediaKindSubtitle
        ? TextStyle(
            color: Theme.of(context).colorScheme.onSurface,
            fontSize: 12,
            fontWeight: FontWeight.w500,
            height: 1.4,
          )
        : homeType?.cardTitle.copyWith(fontSize: compactHome ? 12 : 13) ??
              const TextStyle(
                fontWeight: FontWeight.w600,
                fontVariations: [FontVariation('wght', 650)],
                fontSize: 14,
                height: 1.1,
              );

    // The focus border hugs the poster (captions stay outside it), matching
    // the full-bleed card treatment.
    final poster = _buildPosterStack(
      context,
      item,
      localPosterPath,
      badgeLabels: badgeLabels,
      formats: formats,
      knownWidth: _catalogItem != null ? posterWidth : (posterHeight != null ? posterWidth : null),
      knownHeight: posterHeight,
      fullBleed: false,
    );

    return SizedBox(
      width: widget.width,
      child: _buildTapRegion(
        context,
        item,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(3, 3, 3, 1),
          child: Column(
            mainAxisSize: .min,
            crossAxisAlignment: .start,
            children: [
              if (posterHeight != null)
                SizedBox(width: double.infinity, height: posterHeight, child: poster)
              else
                Expanded(child: poster),
              // Grid cells (no fixed height; the Expanded poster absorbs the
              // delta) grow the poster→title gap with the grid-spacing
              // setting (#2083). Fixed-height hub-row cards keep 2px — their
              // fixed text band cannot absorb more.
              SizedBox(
                height: posterHeight != null
                    ? (Theme.of(context).extension<HomeTypography>() != null ? 6 : 2)
                    : context.settingsRead(SettingsService.gridSpacing).posterTitleGap,
              ),
              if (widget.onTap == null && item is MediaItem && !_impliesShowTitle(item) && _hasClickableTitle(item))
                _ClickableText(
                  text: item.displayTitle,
                  style: homeTitle,
                  onTap: () => _navigateToFocusedDetail(context, item, isOffline: widget.isOffline),
                )
              else
                ExcludeSemantics(
                  child: Text(
                    switch (item) {
                      MediaPlaylist(:final title) => title,
                      final MediaItem episode when _impliesShowTitle(episode) => episode.title ?? episode.displayTitle,
                      _ => (item as MediaItem).displayTitle,
                    },
                    maxLines: 1,
                    overflow: .ellipsis,
                    style: homeTitle,
                  ),
                ),
              if (item is MediaPlaylist)
                _MediaCardHelpers.buildPlaylistMeta(context, item)
              else if (item is MediaItem)
                _MediaCardHelpers.buildMetadataSubtitle(
                  context,
                  item,
                  isOffline: widget.isOffline,
                  enableDetailLinks: widget.onTap == null,
                  showTitleImplied: _impliesShowTitle(item),
                  catalogItem: _catalogItem,
                  compactHome: compactHome,
                  showMediaKindSubtitle: widget.showMediaKindSubtitle,
                ),
            ],
          ),
        ),
      ),
    );
  }

  bool _impliesShowTitle(MediaItem item) => widget.showTitleImplied && item.isEpisode;
}

class _MediaCardList extends StatelessWidget {
  /// Either a [MediaItem] or a [MediaPlaylist].
  final Object item;
  final ValueListenable<int> keyboardActivation;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final void Function(TapDownDetails)? onTapDown;
  final VoidCallback? onSecondaryTap;
  final void Function(TapDownDetails)? onSecondaryTapDown;
  final int density;
  final bool isOffline;
  final String? localPosterPath;
  final bool showServerName;
  final String? libraryName;
  final EpisodePosterMode? episodePosterModeOverride;
  final CardShape? cardShapeOverride;
  final bool enableDetailLinks;
  final CatalogItem? catalogItem;

  const _MediaCardList({
    required this.item,
    required this.keyboardActivation,
    required this.onTap,
    required this.onLongPress,
    this.onTapDown,
    this.onSecondaryTap,
    this.onSecondaryTapDown,
    required this.density,
    this.isOffline = false,
    this.localPosterPath,
    this.showServerName = false,
    this.libraryName,
    this.episodePosterModeOverride,
    this.cardShapeOverride,
    this.catalogItem,
    required this.enableDetailLinks,
  });

  CardShape _cardShape() {
    if (cardShapeOverride case final shape?) return shape;
    if (item is! MediaItem) return CardShape.poster;
    final EpisodePosterMode mode =
        episodePosterModeOverride ?? SettingsService.instance.read(SettingsService.episodePosterMode);
    return (item as MediaItem).cardShape(mode);
  }

  double _posterWidth() => MediaCardListLayout.posterWidth(density: density, shape: _cardShape());

  double _posterHeight() => MediaCardListLayout.posterHeight(density: density, shape: _cardShape());

  double get _titleFontSize => 13 + LibraryDensity.factor(density) * 3; // 13–16

  double get _metadataFontSize => 10 + LibraryDensity.factor(density) * 3; // 10–13

  double get _subtitleFontSize => 11 + LibraryDensity.factor(density) * 3; // 11–14

  double get _summaryFontSize {
    // Summary uses the same sizing as metadata text
    return _metadataFontSize;
  }

  int get _summaryMaxLines => density <= 2 ? 2 : density; // 2, 2, 3, 4, 5

  /// Whether the row shows its source line. A requested server name (multi-
  /// server surfaces) and a resolved library label both reveal the full
  /// provenance — backend icon, server name, library name — so the reader
  /// never has to guess which part is which (#1970).
  bool get _showsSource {
    final it = item;
    if (it is! MediaItem) return false;
    return (showServerName && it.serverName != null) || libraryName != null;
  }

  String _buildMetadataLine() {
    final current = item;
    if (current is MediaPlaylist) {
      final parts = <String>[];
      if (current.leafCount != null && current.leafCount! > 0) {
        parts.add(t.playlists.itemCount(count: current.leafCount!));
      }
      if (current.durationMs case final durationMs?) {
        parts.add(formatDurationTextual(durationMs));
      }
      if (current.smart) parts.add(t.playlists.smartPlaylist);
      return parts.join(' • ');
    }
    return current is MediaItem ? _buildMediaMetadataLine(current, catalogItem: catalogItem) : '';
  }

  String? _buildSubtitleText() {
    if (item is MediaPlaylist) {
      return null;
    } else if (item is MediaItem) {
      final mi = item as MediaItem;

      // Music: a track's parentIndex/index are disc/track numbers, not S#E#.
      if (mi.kind == MediaKind.album) return mi.albumArtistTitle;
      if (mi.kind == MediaKind.track) return mi.trackArtistTitle;

      if (mi.parentIndex != null && mi.index != null) {
        return 'S${mi.parentIndex}${_episodeNumberSuffix(mi)}';
      }

      if (mi.displaySubtitle != null) {
        return mi.displaySubtitle;
      } else if (mi.parentTitle != null) {
        return mi.parentTitle;
      }
    }

    // Year is now shown in metadata line, so don't show it here
    return null;
  }

  String? _summary() {
    final it = item;
    if (it is MediaItem) return it.summary;
    if (it is MediaPlaylist) return it.summary;
    return null;
  }

  String _displayTitle() {
    final it = item;
    if (it is MediaItem) return it.displayTitle;
    if (it is MediaPlaylist) return it.displayTitle;
    return '';
  }

  TextStyle? _subtitleStyle(BuildContext context) => Theme.of(context).textTheme.bodySmall?.copyWith(
    color: tokens(context).textMuted.withValues(alpha: 0.85),
    fontSize: _subtitleFontSize,
  );

  @override
  Widget build(BuildContext context) {
    final metadataLine = _buildMetadataLine();
    final subtitle = _buildSubtitleText();

    // List rows keep the whole-row border; inside stroke so adjacent rows
    // don't overlap.
    return CardFocusBorder(
      borderRadius: tokens(context).radiusSm,
      strokeAlign: BorderSide.strokeAlignInside,
      child: _CardTapRegion(
        keyboardActivation: keyboardActivation,
        onTap: onTap,
        onTapDown: onTapDown,
        onLongPress: onLongPress,
        onSecondaryTapDown: onSecondaryTapDown,
        onSecondaryTap: onSecondaryTap,
        borderRadius: BorderRadius.circular(tokens(context).radiusSm),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            crossAxisAlignment: .start,
            children: [
              ExcludeSemantics(
                child: SizedBox(
                  width: _posterWidth(),
                  height: _posterHeight(),
                  child: Stack(
                    children: [
                      _clipPosterImage(
                        context,
                        item,
                        _buildPosterImage(
                          context,
                          item,
                          isOffline: isOffline,
                          localPosterPath: localPosterPath,
                          episodePosterModeOverride: episodePosterModeOverride,
                          cardShapeOverride: cardShapeOverride,
                          catalogItem: catalogItem,
                          knownWidth: catalogItem == null ? null : _posterWidth(),
                          knownHeight: catalogItem == null ? null : _posterHeight(),
                        ),
                      ),
                      if (item is MediaItem && _showsWatchedIndicator(item as MediaItem))
                        WatchedIndicator(item: item as MediaItem, showUnwatchedCount: false),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: .start,
                  mainAxisAlignment: .start,
                  children: [
                    if (enableDetailLinks && item is MediaItem && _hasClickableTitle(item as MediaItem))
                      _ClickableText(
                        text: (item as MediaItem).displayTitle,
                        style: TextStyle(fontWeight: .w600, fontSize: _titleFontSize, height: 1.2),
                        onTap: () => _navigateToFocusedDetail(context, item as MediaItem, isOffline: isOffline),
                      )
                    else
                      ExcludeSemantics(
                        child: Text(
                          _displayTitle(),
                          maxLines: 2,
                          overflow: .ellipsis,
                          style: TextStyle(fontWeight: .w600, fontSize: _titleFontSize, height: 1.2),
                        ),
                      ),
                    const SizedBox(height: 4),
                    if (metadataLine.isNotEmpty) ...[
                      ExcludeSemantics(
                        child: Text(
                          metadataLine,
                          maxLines: 1,
                          overflow: .ellipsis,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: tokens(context).textMuted.withValues(alpha: 0.9),
                            fontSize: _metadataFontSize,
                            fontWeight: .w500,
                          ),
                        ),
                      ),
                      const SizedBox(height: 2),
                    ],
                    if (item is MediaItem &&
                        (item as MediaItem).isEpisode &&
                        (item as MediaItem).parentIndex != null &&
                        (item as MediaItem).parentId != null) ...[
                      _buildEpisodeSubtitleRow(
                        context,
                        item as MediaItem,
                        style: _subtitleStyle(context),
                        enableDetailLinks: enableDetailLinks,
                        isOffline: isOffline,
                      ),
                      const SizedBox(height: 4),
                    ] else if (subtitle != null) ...[
                      ExcludeSemantics(
                        child: Text(subtitle, maxLines: 1, overflow: .ellipsis, style: _subtitleStyle(context)),
                      ),
                      const SizedBox(height: 4),
                    ],
                    if (!(item is MediaItem &&
                            SettingsService.instance.read(SettingsService.hideSpoilers) &&
                            (item as MediaItem).shouldHideSpoiler) &&
                        _summary() != null) ...[
                      ExcludeSemantics(
                        child: Text(
                          _summary()!,
                          // The wide episode thumb makes the shortest list
                          // row: the source line below must not grow it, so
                          // it trades the summary's last line instead (#1970).
                          maxLines: _showsSource && _cardShape() == CardShape.wide
                              ? (_summaryMaxLines > 1 ? _summaryMaxLines - 1 : 1)
                              : _summaryMaxLines,
                          overflow: .ellipsis,
                          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                            color: tokens(context).textMuted.withValues(alpha: 0.7),
                            fontSize: _summaryFontSize,
                            height: 1.3,
                          ),
                        ),
                      ),
                    ],
                    if (_showsSource) ...[
                      const SizedBox(height: 4),
                      ExcludeSemantics(
                        child: Row(
                          children: [
                            // The row centers the badge on the text's line
                            // box (~0.38em above baseline), but server and
                            // library names are lowercase-heavy, so their
                            // optical mass is the x-height band centered
                            // ~0.26em above baseline — the badge reads as
                            // floating high. Paint it that ~0.11em lower;
                            // Transform leaves layout (and the episode
                            // summary-line trade) untouched.
                            Transform.translate(
                              offset: Offset(0, _metadataFontSize * 0.115),
                              child: BackendBadge(
                                backend: (item as MediaItem).backend,
                                size: _metadataFontSize + 2,
                                color: tokens(context).textMuted.withValues(alpha: 0.6),
                              ),
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                [?(item as MediaItem).serverName, ?libraryName].join(' • '),
                                maxLines: 1,
                                overflow: .ellipsis,
                                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                                  color: tokens(context).textMuted.withValues(alpha: 0.6),
                                  fontSize: _metadataFontSize,
                                  // Matches the summary line it replaces on
                                  // wide rows, keeping the trade height-neutral.
                                  height: 1.3,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget _buildSquareLoadingPlaceholder(BuildContext context, String _) {
  return ColoredBox(color: Theme.of(context).colorScheme.surfaceContainerHighest, child: const SizedBox.expand());
}

IconData _mediaPosterFallbackIcon(MediaItem item) {
  if (item.kind == MediaKind.artist) return Symbols.artist_rounded;
  if (item.kind == MediaKind.album) return Symbols.album_rounded;
  if (item.kind == MediaKind.track) return Symbols.music_note_rounded;
  if (item.isShow || item.isSeason || item.isEpisode) return Symbols.tv_rounded;
  return Symbols.movie_rounded;
}

/// Oversized radius for circular focus borders: [CardFocusBorder] paints a
/// BoxDecoration border whose corner radii are clamped to the box, so on a
/// square image area this renders a ring hugging the circular artist artwork.
const double _circularFocusRadius = 9999;

bool _isArtist(Object item) => item is MediaItem && item.kind == MediaKind.artist;

/// Artist artwork clips to a circle; everything else keeps the standard
/// rounded rect.
Widget _clipPosterImage(BuildContext context, Object item, Widget image) {
  if (_isArtist(item)) return ClipOval(child: image);
  return ClipRRect(borderRadius: BorderRadius.circular(MonoTokens.radiusCard), child: image);
}

/// Focus border radius matching [_clipPosterImage]'s clip shape.
double _posterFocusRadius(BuildContext context, Object item) =>
    _isArtist(item) ? _circularFocusRadius : MonoTokens.radiusCard;

/// Watched/progress overlays are suppressed for artists: a corner checkmark
/// sits outside the circular artwork and play-state on an artist is noise.
/// Albums/tracks keep the standard treatment (albums have no in-progress
/// state to draw; tracks can show watched/resume state).
bool _showsWatchedIndicator(MediaItem item) => item.kind != MediaKind.artist;

Widget _buildPosterImage(
  BuildContext context,
  Object item, {
  bool isOffline = false,
  String? localPosterPath,
  bool mixedHubContext = false,
  EpisodePosterMode? episodePosterModeOverride,
  CardShape? cardShapeOverride,
  CatalogItem? catalogItem,
  double? knownWidth,
  double? knownHeight,
  Animation<double>? artworkDim,
  bool useResumeArtwork = false,
}) {
  final overrideImageType = switch (cardShapeOverride) {
    CardShape.square => ImageType.square,
    CardShape.wide => ImageType.thumb,
    CardShape.poster => ImageType.poster,
    null => null,
  };
  if (item is MediaPlaylist) {
    return OptimizedMediaImage(
      client: isOffline ? null : context.tryGetMediaClientWithFallback(serverIdOrNull(item.serverId)),
      imagePath: item.displayImagePath,
      width: knownWidth ?? double.infinity,
      height: knownHeight ?? double.infinity,
      fit: BoxFit.cover,
      placeholder: overrideImageType == ImageType.square ? _buildSquareLoadingPlaceholder : null,
      fallbackIcon: Symbols.playlist_play_rounded,
      imageType: overrideImageType ?? ImageType.poster,
      localFilePath: localPosterPath,
      artworkDim: artworkDim,
    );
  } else if (item is MediaItem) {
    final EpisodePosterMode episodePosterMode =
        episodePosterModeOverride ?? SettingsService.instance.read(SettingsService.episodePosterMode);
    final hideSpoilers = SettingsService.instance.read(SettingsService.hideSpoilers);
    final shouldBlur =
        hideSpoilers && item.shouldHideSpoiler && episodePosterMode == EpisodePosterMode.episodeThumbnail;
    final mediaClient = isOffline ? null : context.tryGetMediaClientWithFallback(serverIdOrNull(item.serverId));
    final fallbackIcon = _mediaPosterFallbackIcon(item);
    final imageType =
        overrideImageType ?? MediaImageHelper.cardImageType(item, episodePosterMode, mixedHubContext: mixedHubContext);
    final defaultPosterUrl = item.posterThumb(mode: episodePosterMode, mixedHubContext: mixedHubContext);
    final targetPx = knownWidth != null && knownWidth.isFinite && knownWidth > 0
        ? MediaImageHelper.artworkTargetPx(context, knownWidth, imageType: imageType)
        : null;
    final catalogArtworkUrl = targetPx == null
        ? null
        : imageType == ImageType.thumb
        ? catalogItem?.backdropFor(targetPx)
        : catalogItem?.posterFor(targetPx);
    final fallback = item.posterThumbFallback(mode: episodePosterMode, mixedHubContext: mixedHubContext);
    // Continue Watching can receive stale episode thumbnails and several series
    // backdrops. Try the same wide artwork available to the carousel, then posters.
    final candidates = <String?>{
      catalogArtworkUrl ?? defaultPosterUrl,
      if (useResumeArtwork) ...[
        defaultPosterUrl,
        ...item.heroArtCandidates(containerAspectRatio: 16 / 9),
        item.thumbPath,
        item.grandparentThumbPath,
        item.parentThumbPath,
      ] else if (imageType != ImageType.thumb)
        catalogArtworkUrl != null && catalogArtworkUrl != defaultPosterUrl ? defaultPosterUrl ?? fallback : fallback,
    }.whereType<String>().where((path) => path.isNotEmpty).toList(growable: false);

    OptimizedMediaImage buildImage(int index, {String? localFilePath}) {
      while (index + 1 < candidates.length && _hasFailedPosterUrl(candidates[index])) {
        index++;
      }
      final path = candidates.elementAtOrNull(index);
      return OptimizedMediaImage(
        client: mediaClient,
        imagePath: path,
        width: knownWidth ?? double.infinity,
        height: knownHeight ?? double.infinity,
        fit: BoxFit.cover,
        placeholder: imageType == ImageType.square ? _buildSquareLoadingPlaceholder : null,
        fallbackIcon: fallbackIcon,
        errorWidget: index + 1 < candidates.length
            ? (_, _, error) {
                // Going offline leaves valid URLs temporarily unresolvable.
                if (error is! UnresolvedImageUrl) _rememberFailedPosterUrl(path);
                return buildImage(index + 1);
              }
            : null,
        imageType: imageType,
        localFilePath: localFilePath,
        artworkDim: artworkDim,
      );
    }

    final image = buildImage(0, localFilePath: localPosterPath);
    if (shouldBlur) {
      return ClipRect(
        child: ImageFiltered(imageFilter: ImageFilter.blur(sigmaX: 12, sigmaY: 12), child: image),
      );
    }
    return image;
  }

  return SkeletonLoader(
    child: const Center(child: AppIcon(Symbols.movie_rounded, fill: 1, size: 40, color: Colors.white54)),
  );
}

class _MediaCardHelpers {
  static TextStyle? _captionStyle(BuildContext context, {bool compactHome = false}) =>
      Theme.of(context).extension<HomeTypography>()?.caption.copyWith(fontSize: compactHome ? 10 : 11) ??
      Theme.of(context).textTheme.bodySmall?.copyWith(color: tokens(context).textMuted, fontSize: 11, height: 1.1);

  static Widget _caption(BuildContext context, String text, {bool compactHome = false}) => ExcludeSemantics(
    child: Text(
      text,
      maxLines: 1,
      overflow: .ellipsis,
      style: _captionStyle(context, compactHome: compactHome),
    ),
  );

  static Widget buildPlaylistMeta(BuildContext context, MediaPlaylist playlist) {
    if (playlist.leafCount != null && playlist.leafCount! > 0) {
      return _caption(context, t.playlists.itemCount(count: playlist.leafCount!));
    }
    return const SizedBox.shrink();
  }

  /// Builds metadata subtitle (for collections, episodes, movies, shows)
  static Widget buildMetadataSubtitle(
    BuildContext context,
    MediaItem mi, {
    bool isOffline = false,
    bool enableDetailLinks = true,
    bool showTitleImplied = false,
    bool compactHome = false,
    bool showMediaKindSubtitle = false,
    CatalogItem? catalogItem,
  }) {
    if (showMediaKindSubtitle) {
      return _caption(
        context,
        [
          if (mi.year != null) '${mi.year}',
          mi.isMovie ? t.common.mediaKind.movie : t.common.mediaKind.show,
        ].join(' · '),
      );
    }
    if ((mi.isMovie || mi.isShow) && catalogItem == null) {
      return ExcludeSemantics(
        child: Row(
          children: [
            BackendBadge(backend: mi.backend, size: compactHome ? 10 : 11, color: BackendBadge.brandColor(mi.backend)),
            const SizedBox(width: 3),
            Flexible(
              child: Text(
                mi.isShow && mi.childCount != null
                    ? t.common.seasonCount(count: mi.childCount!)
                    : mi.year?.toString() ?? '',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _captionStyle(context, compactHome: compactHome),
              ),
            ),
          ],
        ),
      );
    }
    final catalogMetadata = catalogItem == null
        ? ''
        : _buildMediaMetadataLine(mi, catalogItem: catalogItem, compact: true);

    // The only subtitle that is not a single caption: the season number links
    // to the season, so it needs its own row.
    if (catalogMetadata.isEmpty &&
        !showTitleImplied &&
        enableDetailLinks &&
        mi.isEpisode &&
        mi.parentIndex != null &&
        mi.parentId != null) {
      return _buildEpisodeSubtitleRow(
        context,
        mi,
        style: _captionStyle(context, compactHome: compactHome),
        enableDetailLinks: true,
        isOffline: isOffline,
      );
    }

    final text = _metadataSubtitleText(mi, catalogMetadata: catalogMetadata, showTitleImplied: showTitleImplied);
    return text == null ? const SizedBox.shrink() : _caption(context, text, compactHome: compactHome);
  }

  static String? _metadataSubtitleText(
    MediaItem mi, {
    required String catalogMetadata,
    required bool showTitleImplied,
  }) {
    if (catalogMetadata.isNotEmpty) return catalogMetadata;

    if (mi.kind == MediaKind.collection) {
      final count = mi.childCount ?? mi.leafCount;
      if (count != null && count > 0) return t.playlists.itemCount(count: count);
    }

    if (mi.kind == MediaKind.album && mi.albumArtistTitle != null) return mi.albumArtistTitle;

    if (mi.kind == MediaKind.track) {
      final parts = [?mi.trackArtistTitle, if (mi.durationMs case final durationMs?) formatDurationTextual(durationMs)];
      if (parts.isNotEmpty) return parts.join(' • ');
    }

    if (mi.isEpisode && mi.parentIndex != null) {
      final number = 'S${mi.parentIndex}${_episodeNumberSuffix(mi)}';
      if (showTitleImplied) {
        // The headline already names the episode; identify it by number and
        // runtime instead of repeating the title.
        return [number, if (mi.durationMs case final durationMs?) formatDurationTextual(durationMs)].join(' · ');
      }
      return '$number · ${mi.displaySubtitle ?? mi.displayTitle}';
    }

    if (mi.displaySubtitle != null) return mi.displaySubtitle;
    if (mi.parentTitle != null) return mi.parentTitle;
    if (mi.year case final year?) {
      final edition = mi.editionTitle;
      return edition != null ? '$year · $edition' : '$year';
    }
    return null;
  }
}

Color? _parseCatalogAccent(String? value) {
  if (value == null || value.length != 7 || value.codeUnitAt(0) != 0x23) return null;
  final rgb = int.tryParse(value.substring(1), radix: 16);
  return rgb == null ? null : Color(0xff000000 | rgb);
}

String? _catalogRankBadge(CatalogItem item) {
  String? allTimeLabel;
  for (final rank in item.ranks ?? const <CatalogRank>[]) {
    final contextual = !rank.allTime;
    if (contextual) {
      final season = rank.season;
      final year = rank.year;
      if (season == null && year == null) continue;
      final window = season == null
          ? '$year'
          : year == null
          ? seasonName(season)
          : t.explore.season.withYear(season: seasonName(season), year: year);
      return t.explore.badge.rankSeasonal(n: rank.rank, season: window);
    }

    // Not contextual means an all-time rank, so rankLabel takes its
    // scope-switch path.
    allTimeLabel ??= rankLabel(rank);
  }
  return allTimeLabel;
}

// Deliberately not availabilityLabel: the card ladder outranks partial with
// the seasons count and maps a partially-available 4k tier to the generic
// partial key, where the detail screen's 4k mapping renders nothing.
String? _catalogAvailabilityBadge(CatalogServerState? state) {
  if (state == null) return null;
  if (state.availability4k == CatalogAvailability.available) return t.explore.badge.availableIn4k;
  if (state.availability == CatalogAvailability.available) return t.explore.badge.available;

  final availableSeasons = state.availableSeasons;
  final totalSeasons = state.totalSeasons;
  if (availableSeasons != null && totalSeasons != null && availableSeasons > 0 && totalSeasons > 0) {
    return t.explore.badge.seasonsAvailable(available: availableSeasons, total: totalSeasons);
  }
  if (state.availability == CatalogAvailability.partiallyAvailable ||
      state.availability4k == CatalogAvailability.partiallyAvailable) {
    return t.explore.badge.partiallyAvailable;
  }
  return null;
}

String? _catalogRequestBadge(CatalogServerState? state) {
  if (state == null) return null;
  final request = state.request4k ?? state.request;
  if (request == null) return null;
  // Narrower 4k wording than requestStateLabel: on cards only an approved 4k
  // request reads as requested4k; pending/processing keep their plain keys.
  if (state.request4k != null && request == CatalogRequestState.approved) return t.explore.badge.requested4k;
  return requestStateLabel(request, is4k: false);
}

String? _catalogNextEpisodeBadge(CatalogItem item, DateTime? now) {
  final nextEpisode = item.nextEpisode;
  if (nextEpisode == null || now == null || !nextEpisode.airsAt.isAfter(now)) return null;
  final duration = formatDurationTextual(nextEpisode.timeUntil(now).inMilliseconds);
  final episode = nextEpisode.episode;
  return episode == null
      ? t.explore.badge.nextAiringIn(duration: duration)
      : t.explore.badge.nextEpisodeIn(episode: episode, duration: duration);
}

String? _catalogViewersBadge(CatalogAudience? audience) {
  final viewers = audience?.viewers;
  final period = audience?.viewersPeriod;
  if (viewers == null || viewers <= 0 || period == null) return null;
  final count = _formatCompactCatalogNumber(viewers);
  return switch (period) {
    CatalogAudiencePeriod.day => t.explore.stats.viewersDay(n: count),
    CatalogAudiencePeriod.week => t.explore.stats.viewersWeek(n: count),
    CatalogAudiencePeriod.month => t.explore.stats.viewersMonth(n: count),
    CatalogAudiencePeriod.year => t.explore.stats.viewersYear(n: count),
    CatalogAudiencePeriod.allTime => t.explore.stats.viewersAllTime(n: count),
  };
}

String? _catalogEpisodeBadge(CatalogItem item) {
  if (item.kind != MediaKind.show) return null;
  final episodeCount = item.episodeCount;
  final runtimeMinutes = item.runtimeMinutes;
  final parts = <String>[
    if (episodeCount != null && episodeCount > 0) t.explore.badge.episodesShort(n: episodeCount),
    if (runtimeMinutes != null && runtimeMinutes > 0) t.explore.badge.minutesPerEpisode(n: runtimeMinutes),
  ];
  return parts.isEmpty ? null : parts.join(' • ');
}

List<String> _buildCatalogBadgeLabels(CatalogItem? item, DateTime? now) {
  if (item == null) return const [];
  final labels = <String>[];

  void add(String? label) {
    if (label != null && label.isNotEmpty && labels.length < _catalogBadgeLimit) labels.add(label);
  }

  // Server availability and request state are independent, so each gets its
  // own high-priority slot. This preserves cases such as HD available plus a
  // pending 4K request instead of collapsing them into one misleading ladder.
  add(_catalogAvailabilityBadge(item.serverState));
  add(_catalogRequestBadge(item.serverState));
  final recommendationCount = item.recommendationCount;
  if (recommendationCount != null && recommendationCount > 0) {
    add(t.explore.detail.recommendedByUsers(n: recommendationCount));
  } else {
    final recommendationPercent = item.recommendationPercent;
    if (recommendationPercent != null && recommendationPercent > 0 && recommendationPercent <= 1) {
      add(t.explore.detail.recommendedByPercent(percent: _formatCatalogPercent(recommendationPercent)));
    }
  }
  // Row-specific provenance follows server state, then safety, airing,
  // leaderboard, live audience, windowed audience, and episodic shape.
  if (item.isAdult == true) add(t.explore.badge.adult);
  add(_catalogNextEpisodeBadge(item, now));
  add(_catalogRankBadge(item));

  final audience = item.audience;
  final watchingNow = audience?.watchingNow;
  if (watchingNow != null && watchingNow > 0) {
    add(t.explore.badge.watchingNow(n: _formatCompactCatalogNumber(watchingNow)));
  }
  add(_catalogViewersBadge(audience));

  add(_catalogEpisodeBadge(item));
  return labels;
}

class _CatalogBadges extends StatelessWidget {
  final List<String> labels;

  /// Poster format badge, stacked under the catalog labels in the same column.
  final List<MediaFormat> formats;

  const _CatalogBadges({required this.labels, this.formats = const []});

  @override
  Widget build(BuildContext context) {
    return Positioned(
      key: const Key('catalog-badges'),
      top: 6,
      left: 6,
      right: 6,
      child: Column(
        crossAxisAlignment: .start,
        children: [
          for (var index = 0; index < labels.length; index++) ...[
            if (index > 0) const SizedBox(height: 3),
            DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.76),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                child: Text(
                  labels[index],
                  maxLines: 1,
                  overflow: .ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: .w700, height: 1),
                ),
              ),
            ),
          ],
          if (formats.isNotEmpty) ...[const SizedBox(height: 3), MediaFormatPosterBadge(formats)],
        ],
      ),
    );
  }
}

class _CatalogFocusBorder extends StatelessWidget {
  final Color? accentColor;
  final double borderRadius;
  final Widget child;

  const _CatalogFocusBorder({required this.accentColor, required this.borderRadius, required this.child});

  @override
  Widget build(BuildContext context) {
    final color = accentColor;
    if (color == null) return CardFocusBorder(borderRadius: borderRadius, child: child);
    final showFocus = CardFocusScope.maybeOf(context);
    if (showFocus == null) return child;
    return AnimatedContainer(
      duration: FocusTheme.getAnimationDuration(context),
      curve: Curves.easeOutCubic,
      foregroundDecoration: FocusTheme.focusDecoration(
        context,
        isFocused: showFocus,
        borderRadius: borderRadius,
        borderStrokeAlign: BorderSide.strokeAlignOutside,
        color: color,
      ),
      child: child,
    );
  }
}

/// "S# E# · Episode title" with the season number linking to the season.
Widget _buildEpisodeSubtitleRow(
  BuildContext context,
  MediaItem mi, {
  required TextStyle? style,
  required bool enableDetailLinks,
  required bool isOffline,
}) {
  final seasonLabel = 'S${mi.parentIndex}';
  return Row(
    children: [
      if (enableDetailLinks)
        _ClickableText(
          text: seasonLabel,
          style: style,
          onTap: () => _navigateToFocusedDetail(context, mi, isOffline: isOffline),
        )
      else
        ExcludeSemantics(child: Text(seasonLabel, style: style)),
      ExcludeSemantics(child: Text('${_episodeNumberSuffix(mi)} · ', style: style)),
      Expanded(
        child: ExcludeSemantics(
          child: Text(mi.displaySubtitle ?? mi.displayTitle, maxLines: 1, overflow: .ellipsis, style: style),
        ),
      ),
    ],
  );
}

/// Empty unless [SettingsService.showEpisodeNumberOnCards] is on.
String _episodeNumberSuffix(MediaItem mi) {
  final showEp = SettingsService.instance.read(SettingsService.showEpisodeNumberOnCards);
  return (showEp && mi.index != null) ? ' E${mi.index}' : '';
}

/// Whether the card renders any pointer detail link for this item.
bool _hasPointerDetailLinks(MediaItem mi) {
  if (_hasClickableTitle(mi)) return true;
  return mi.isEpisode && mi.parentIndex != null && mi.parentId != null;
}

/// Whether this media item has a clickable title that navigates somewhere.
/// Episodes/seasons navigate to their parent show; movies navigate to their detail page.
bool _hasClickableTitle(MediaItem mi) {
  if (mi.isEpisode) return mi.grandparentId != null;
  if (mi.isSeason) return mi.parentId != null;
  if (mi.isMovie) return true;
  return false;
}

void _navigateToFocusedDetail(BuildContext context, MediaItem item, {bool isOffline = false}) {
  navigateToMediaItemDetails(context, item, isOffline: isOffline);
}

/// Text widget that shows hover underline + pointer cursor only in pointer mode.
/// Keyboard/dpad mode keeps plain visual text while screen readers retain the
/// separately invokable detail action.
class _ClickableText extends StatefulWidget {
  final String text;
  final TextStyle? style;
  final VoidCallback onTap;

  const _ClickableText({required this.text, this.style, required this.onTap});

  @override
  State<_ClickableText> createState() => _ClickableTextState();
}

class _ClickableTextState extends State<_ClickableText> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final isKeyboard = InputModeTracker.isKeyboardMode(context);
    final baseStyle = widget.style ?? const TextStyle();
    final text = Semantics(
      label: widget.text,
      hint: t.mediaMenu.viewDetails,
      button: true,
      onTap: widget.onTap,
      excludeSemantics: true,
      child: Text(
        widget.text,
        maxLines: 1,
        overflow: .ellipsis,
        style: isKeyboard
            ? baseStyle
            : baseStyle.copyWith(
                decoration: _isHovered ? TextDecoration.underline : null,
                decorationColor: baseStyle.color,
              ),
      ),
    );

    if (isKeyboard) return text;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: GestureDetector(excludeFromSemantics: true, onTap: widget.onTap, child: text),
    );
  }
}

/// Static skeleton placeholder with a fixed semi-transparent fill.
class SkeletonLoader extends StatelessWidget {
  final Widget? child;
  final BorderRadius? borderRadius;

  const SkeletonLoader({super.key, this.child, this.borderRadius});

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.075),
        borderRadius: borderRadius ?? BorderRadius.circular(tokens(context).radiusSm),
      ),
      child: child,
    );
  }
}

/// Tap surface for a card: a full [InkWell] (ripple, hover, cursor) on
/// desktop where hover feedback matters, a bare [GestureDetector] on TV and
/// touch handhelds — the ripple is invisible under poster art and the
/// per-card ink/hover/focus machinery (~15 elements each) is dead weight
/// that adds up while scrolling card grids.
/// Keyboard focus is handled by the focus wrappers either way
/// (canRequestFocus stays false on the InkWell).
class _CardTapRegion extends StatefulWidget {
  const _CardTapRegion({
    required this.onTap,
    this.onTapDown,
    this.onLongPress,
    this.onSecondaryTap,
    this.onSecondaryTapDown,
    this.borderRadius,
    required this.child,
    this.keyboardActivation,
  });

  final VoidCallback onTap;
  final GestureTapDownCallback? onTapDown;
  final VoidCallback? onLongPress;
  final VoidCallback? onSecondaryTap;
  final GestureTapDownCallback? onSecondaryTapDown;
  final BorderRadius? borderRadius;
  final Widget child;
  final ValueListenable<int>? keyboardActivation;

  @override
  State<_CardTapRegion> createState() => _CardTapRegionState();
}

class _CardTapRegionState extends State<_CardTapRegion> {
  bool _pressed = false;
  Timer? _confirmation;

  @override
  void initState() {
    super.initState();
    widget.keyboardActivation?.addListener(_confirm);
  }

  @override
  void didUpdateWidget(_CardTapRegion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.keyboardActivation != widget.keyboardActivation) {
      oldWidget.keyboardActivation?.removeListener(_confirm);
      widget.keyboardActivation?.addListener(_confirm);
    }
  }

  void _setPressed(bool value) {
    _confirmation?.cancel();
    if (mounted && _pressed != value) setState(() => _pressed = value);
  }

  void _confirm() {
    _setPressed(true);
    _confirmation = Timer(InteractionTokens.pressDuration, () => _setPressed(false));
  }

  @override
  void dispose() {
    widget.keyboardActivation?.removeListener(_confirm);
    _confirmation?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    Widget surface;
    if (!PlatformDetector.isDesktopOS()) {
      surface = GestureDetector(
        excludeFromSemantics: true,
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onTapDown: (details) {
          _setPressed(true);
          widget.onTapDown?.call(details);
        },
        onTapUp: (_) => _setPressed(false),
        onTapCancel: () => _setPressed(false),
        onLongPress: widget.onLongPress,
        onSecondaryTap: widget.onSecondaryTap,
        onSecondaryTapDown: widget.onSecondaryTapDown,
        child: widget.child,
      );
    } else {
      surface = PressFeedbackInkWell(
        excludeFromSemantics: true,
        mouseCursor: SystemMouseCursors.click,
        canRequestFocus: false,
        onTap: widget.onTap,
        onTapDown: widget.onTapDown,
        onHighlightChanged: _setPressed,
        onLongPress: widget.onLongPress,
        onSecondaryTapDown: widget.onSecondaryTapDown,
        onSecondaryTap: widget.onSecondaryTap,
        borderRadius: widget.borderRadius,
        child: widget.child,
      );
    }
    return PressFeedback(
      pressed: _pressed,
      pressedScale: InteractionTokens.cardPressedScale,
      borderRadius: widget.borderRadius ?? const BorderRadius.all(Radius.circular(14)),
      child: surface,
    );
  }
}
