import 'dart:async';
import '../media/ids.dart';
import '../connection/connection.dart';
import '../profiles/active_profile_binder.dart';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:flutter/services.dart';
import 'package:plezy/widgets/app_icon.dart';
import '../widgets/server_activities_button.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';
import '../focus/focusable_action_bar.dart';
import '../focus/focusable_button.dart';
import '../focus/hub_vertical_navigation.dart';
import '../focus/locked_hub_controller.dart';
import '../focus/input_mode_tracker.dart';
import '../focus/key_event_utils.dart';

import '../media/media_item.dart';
import '../media/media_item_types.dart';
import '../media/media_server_client.dart';
import '../media/media_hub.dart';
import '../utils/home_hero_selection.dart';
import '../media/media_library.dart';
import '../providers/libraries_provider.dart';
import '../providers/hidden_libraries_provider.dart';
import '../utils/media_image_helper.dart';
import '../widgets/cycling_media_backdrop.dart';
import '../widgets/vidhub_ambient_backdrop.dart';
import '../utils/ambient_palette_extractor.dart';
import '../widgets/fusion_home_hero.dart';
import '../widgets/hero_metadata_badges.dart';
import '../widgets/backend_badge.dart';
import '../navigation/home_theme.dart';
import '../navigation/navigation_tabs.dart';
import '../widgets/optimized_media_image.dart' show ClearLogoImage;
import '../widgets/toolbar_scrim.dart';
import '../widgets/system_clock.dart';
import '../providers/discover_provider.dart';
import '../theme/home_typography.dart';
import '../theme/mono_presentation.dart';
import '../providers/multi_server_provider.dart';
import '../providers/watch_state_store.dart';
import '../widgets/hub_section.dart';
import '../widgets/hub_row_error.dart';
import '../widgets/app_menu.dart';
import '../widgets/clickable_cursor.dart';
import '../widgets/profile_switching_overlay.dart';
import 'profile/profile_switch_screen.dart';
import 'profile/profile_teardown.dart';
import '../profiles/active_profile_provider.dart';
import '../profiles/profile.dart';
import '../profiles/profile_activation.dart';
import '../profiles/profile_avatar.dart';
import '../services/settings_service.dart';
import '../widgets/settings_builder.dart';
import '../widgets/fitting_title_text.dart';
import '../widgets/tv_browse_rail.dart';
import '../widgets/tv_spotlight_scaffold.dart';
import '../mixins/refreshable.dart';
import '../mixins/tab_visibility_aware.dart';
import '../i18n/strings.g.dart';
import '../utils/app_logger.dart';
import '../utils/dialogs.dart';
import '../utils/hub_icons.dart';
import '../utils/media_navigation_helper.dart';
import '../utils/provider_extensions.dart';
import '../utils/snackbar_helper.dart';
import '../utils/error_message_utils.dart';
import '../utils/video_player_navigation.dart';
import '../utils/layout_constants.dart';
import '../utils/platform_detector.dart';
import '../utils/tone_mapped_logo_image.dart';
import '../theme/mono_tokens.dart';
import 'libraries/content_state_builder.dart';
import 'libraries/state_messages.dart';
import 'discover_loading_skeleton.dart';
import 'main_screen.dart';
import '../navigation/settings_shortcut.dart';
import '../watch_together/watch_together.dart';
import '../providers/companion_remote_provider.dart';
import '../widgets/companion_remote/remote_session_dialog.dart';
import 'companion_remote/mobile_remote_screen.dart';
import '../widgets/press_feedback.dart';

class DiscoverScreen extends StatefulWidget {
  const DiscoverScreen({super.key, this.heroRandom, this.sourceMenuFocus});

  final FocusNode? sourceMenuFocus;

  @visibleForTesting
  final math.Random? heroRandom;

  @override
  State<DiscoverScreen> createState() => _DiscoverScreenState();
}

class _DiscoverScreenState extends State<DiscoverScreen>
    with Refreshable, ManualRefreshable, FullRefreshable, TabVisibilityAware, FocusableTab, WidgetsBindingObserver {
  ThemeData get _cinemaTheme => HomeTypography.apply(
    Theme.of(context),
    tv: PlatformDetector.isTV(),
    tablet: MonoPresentation.isTablet(context),
    artworkSurface: HomeThemeScope.colorOf(context),
  ).copyWith(scaffoldBackgroundColor: HomeThemeScope.colorOf(context));

  /// Data + refresh policy live in [DiscoverProvider]; this state keeps only
  /// UI concerns (hero carousel, focus, spotlight). The proxy getters keep
  /// the build code reading naturally.
  late final DiscoverProvider _discover;
  int _seenLoadGeneration = 0;
  bool _heroLoadInProgress = false;
  bool _heroStartedEmpty = false;
  bool _heroHasNavigated = false;

  String? _selectedHomeServerId;
  String? _sourceSnapshotId;
  List<MediaItem>? _sourceItemsInput;
  List<MediaHub>? _sourceHubsInput;
  List<MediaItem> _sourceItems = const [];
  List<MediaItem> _sourceHeroItems = const [];
  final Map<String?, HomeHeroSelection> _heroSelections = {};
  HomeHeroSelection get _heroSelection =>
      _heroSelections.putIfAbsent(_selectedHomeServerId, () => HomeHeroSelection(random: widget.heroRandom));
  List<MediaHub> _sourceHubs = const [];
  void _syncSourceLists() {
    if (_discoverChangePending && _heroIsMoving) return;
    if (_sourceSnapshotId == _selectedHomeServerId &&
        identical(_sourceItemsInput, _discover.onDeck) &&
        identical(_sourceHubsInput, _discover.hubs) &&
        !_heroSelection.needsResample) {
      return;
    }
    _sourceSnapshotId = _selectedHomeServerId;
    _sourceItemsInput = _discover.onDeck;
    _sourceHubsInput = _discover.hubs;
    _sourceItems = _selectedHomeServerId == null
        ? _discover.onDeck
        : _discover.onDeck.where((item) => item.serverId == _selectedHomeServerId).toList();
    _sourceHubs = _discover.hubs
        .where(
          (hub) => hub.items.isNotEmpty && (_selectedHomeServerId == null || hub.serverId == _selectedHomeServerId),
        )
        .toList();
    _sourceHeroItems = _heroSelection.update(_sourceItems.followedBy(_sourceHubs.expand((hub) => hub.items)));
  }

  List<MediaItem> get _onDeck {
    _syncSourceLists();
    return _sourceItems;
  }

  List<MediaItem> get _heroItems {
    _syncSourceLists();
    return _sourceHeroItems;
  }

  List<MediaHub> get _hubs {
    _syncSourceLists();
    return _sourceHubs;
  }

  bool get _hasMoreContinueWatching => _discover.hasMoreContinueWatching;
  bool get _isLoading => _discover.isLoading;
  bool get _areHubsLoading => _discover.areHubsLoading;
  String? get _errorMessage => _discover.errorMessage == null ? null : t.errors.unableToLoad(context: t.discover.title);

  bool _switchingProfile = false;
  static const _heroInterval = Duration(seconds: 8);
  // Start well inside the repeating sequence so either swipe direction keeps
  // its scroll position. Sentinel pages required an idle jump and had a hard
  // stop when another drag crossed the seam before that jump ran.
  static const _heroLoopAnchor = 10000;
  late final PageController _heroController = PageController(
    initialPage: _heroPageFor(0),
    keepPage: false,
    onAttach: (_) => _restoreHeroPageAfterLayout(),
    onDetach: (_) {
      _cancelHeroRotation();
      // A theme/physics update can replace just the ScrollPosition while a
      // finger is down. Preserve that gesture through the immediate reattach.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_heroController.hasClients) _heroPointers.clear();
      });
    },
  );
  Timer? _heroTimer;
  int _heroPageItemCount = 0;
  bool _discoverChangePending = false;
  final _heroPointers = <int>{};
  bool _heroRotationPaused = false;
  bool _heroAppActive = true;
  bool _heroRouteVisible = true;
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<int> _heroIndex = ValueNotifier<int>(0);
  bool get _heroIsMoving =>
      _heroPointers.isNotEmpty || (_heroController.hasClients && _heroController.position.isScrollingNotifier.value);

  /// Last decoded hero artwork per item, kept for items not yet selected.
  final Map<String, ImageProvider> _heroReadyImages = {};
  bool _reduceMotion = false;
  bool _heroAccessibleNavigation = false;
  final TvSpotlightController _spotlight = TvSpotlightController();
  final _tvHeroPlayFocus = FocusNode(debugLabel: 'home_tv_play');
  final _tvHeroDetailsFocus = FocusNode(debugLabel: 'home_tv_details');
  final _tvHeroDotFocus = <FocusNode>[];
  bool _isTabVisible = true;

  bool _initialLoadComplete = false;
  bool _pendingTvBrowseRailFocus = false;

  /// Primary focus when the rail claim was armed; see [_railClaimAbandoned].
  FocusNode? _railClaimFocusOrigin;

  GlobalKey<HubSectionState>? _continueWatchingHubKey;
  final Map<String, GlobalKey<HubSectionState>> _hubKeysByIdentity = {};
  List<GlobalKey<HubSectionState>> _orderedHubKeys = const [];
  final _tvBrowseRailKey = GlobalKey<TvBrowseRailState>();
  final Map<String, FocusNode> _errorFocusNodes = {};

  List<String> get _visibleFailedServerIds =>
      _discover.failedServerIds.where((id) => _selectedHomeServerId == null || _selectedHomeServerId == id).toList()
        ..sort();

  FocusNode _errorFocusNode(String id) =>
      _errorFocusNodes.putIfAbsent(id, () => FocusNode(debugLabel: 'home_error_$id'));

  void _focusErrorRow(int index) {
    final ids = _visibleFailedServerIds;
    if (index >= 0 && index < ids.length) _errorFocusNode(ids[index]).requestFocus();
  }

  void _focusPreviousErrorOrContent(int index) {
    if (index > 0) {
      _focusErrorRow(index - 1);
    } else if (PlatformDetector.isTV()) {
      _focusTopActions();
    } else if (_allHubKeys.isNotEmpty) {
      _allHubKeys.last.currentState?.requestFocusFromMemory();
    } else {
      _focusTopBoundary();
    }
  }

  final _hubFocusMemory = HubFocusMemory();

  late FocusNode _heroFocusNode;
  final _actionBarKey = GlobalKey<FocusableActionBarState>();
  final _serverActivitiesButtonKey = GlobalKey<ServerActivitiesButtonState>();
  final _userMenuKey = GlobalKey<AppMenuButtonState<String>>();
  final _homeOptionsKey = GlobalKey();

  /// Backend-neutral hero client lookup. Returns the actual
  /// [MediaServerClient] for the item's server (Plex or Jellyfin) so
  /// [MediaImageHelper] uses the right transcoder for sized URLs.
  MediaServerClient? _getMediaClientForItem(MediaItem? item) {
    final serverId = item?.serverId;
    if (serverId == null) {
      return context.tryGetMediaClientForServer(null);
    }
    return context.tryGetMediaClientForServer(ServerId(serverId));
  }

  String _hubIdentity(MediaHub hub) => '${hub.serverId ?? ''}:${hub.identifier ?? hub.id}';

  /// Rebuild the per-hub focus keys, keyed by hub *identity* rather than
  /// list position so a row's focus memory follows it when the provider
  /// re-sorts hubs (library-order change). Existing keys are reused to avoid
  /// mass deep unmounts (ARM32 stack overflow during finalizeTree);
  /// duplicate identities get positional suffixes so two rows can never
  /// share a GlobalKey.
  void _updateHubKeys() {
    final occurrences = <String, int>{};
    final liveIdentities = <String>{};
    final ordered = <GlobalKey<HubSectionState>>[];
    for (final hub in _hubs) {
      var identity = _hubIdentity(hub);
      final occurrence = occurrences.update(identity, (n) => n + 1, ifAbsent: () => 0);
      if (occurrence > 0) identity = '$identity#$occurrence';
      liveIdentities.add(identity);
      ordered.add(_hubKeysByIdentity.putIfAbsent(identity, GlobalKey<HubSectionState>.new));
    }
    _hubKeysByIdentity.removeWhere((identity, _) => !liveIdentities.contains(identity));
    _orderedHubKeys = ordered;
    _continueWatchingHubKey ??= GlobalKey<HubSectionState>();
  }

  List<GlobalKey<HubSectionState>> get _allHubKeys {
    final keys = <GlobalKey<HubSectionState>>[];
    if (_continueWatchingHubKey != null && _onDeck.isNotEmpty) {
      keys.add(_continueWatchingHubKey!);
    }
    keys.addAll(_orderedHubKeys);
    return keys;
  }

  bool get _isHeroSectionVisible => _heroItems.isNotEmpty && context.settingsRead(SettingsService.showHeroSection);

  // Memoized on provider list identity (the provider always replaces _onDeck/
  // _hubs with fresh instances on change, never mutates in place) so unrelated
  // rebuilds hand TvBrowseRail the same hubs list and its didUpdateWidget
  // fast path — and the cached rail widget below — kick in.
  List<MediaHub>? _tvBrowseHubsCache;
  (List<MediaItem>, List<MediaHub>, bool, String)? _tvBrowseHubsCacheKey;

  List<MediaHub> get _tvBrowseHubs {
    final key = (_onDeck, _hubs, _hasMoreContinueWatching, t.discover.continueWatching);
    if (_tvBrowseHubsCache != null && key == _tvBrowseHubsCacheKey) return _tvBrowseHubsCache!;
    final hubs = <MediaHub>[];
    if (_onDeck.isNotEmpty) {
      hubs.add(_continueWatchingHub);
    }
    hubs.addAll(_hubs.where((hub) => hub.items.isNotEmpty));
    _tvBrowseHubsCache = hubs;
    _tvBrowseHubsCacheKey = key;
    return hubs;
  }

  /// The synthesized Continue Watching row, rendered ahead of the backend hubs
  /// on both the mobile list and the TV rail.
  MediaHub get _continueWatchingHub => MediaHub(
    id: 'continue_watching',
    title: t.discover.continueWatching,
    type: 'mixed',
    identifier: '_continue_watching_',
    size: _onDeck.length + (_hasMoreContinueWatching ? 1 : 0),
    more: _hasMoreContinueWatching,
    items: _onDeck,
  );

  void _setSpotlightItem(MediaItem item) {
    _spotlight.select(item);
  }

  void _syncHomeTheme(MediaItem? item) {
    final controller = HomeThemeScope.read(context);
    if (controller == null) return;
    if (!PlatformDetector.isTV() && _heroIsMoving) {
      _previewHeroTheme();
      return;
    }
    final paths =
        item?.heroArtCandidates(containerAspectRatio: MediaQuery.sizeOf(context).aspectRatio) ?? const <String>[];
    if (item == null || paths.isEmpty) {
      unawaited(controller.select(item?.globalKey, null));
      return;
    }
    controller.prepare(item.globalKey);
    // Neighboring pages prepare both the decoded image and its palette, so
    // the color can follow selection while the swipe is still moving.
    final ready = _heroReadyImages[item.globalKey];
    if (ready != null && _isTabVisible) unawaited(controller.select(item.globalKey, _paletteImage(ready)));
  }

  static ImageProvider _paletteImage(ImageProvider image) => AmbientPaletteExtractor.samplingProvider(image);

  void _previewHeroTheme() {
    if (!_heroController.hasClients || _heroItems.isEmpty) return;
    final controller = HomeThemeScope.read(context);
    if (controller == null) return;
    final page = _heroController.page!;
    final from = _heroItems[_heroIndexFor(page.floor())];
    final to = _heroItems[_heroIndexFor(page.ceil())];
    final fromImage = _heroReadyImages[from.globalKey];
    final toImage = _heroReadyImages[to.globalKey];
    final aspect = MediaQuery.sizeOf(context).aspectRatio;
    if ((fromImage == null && from.heroArtCandidates(containerAspectRatio: aspect).isNotEmpty) ||
        (toImage == null && to.heroArtCandidates(containerAspectRatio: aspect).isNotEmpty)) {
      return;
    }
    controller.blendPreparedPalettes(
      from: fromImage == null ? null : _paletteImage(fromImage),
      to: toImage == null ? null : _paletteImage(toImage),
      progress: page - page.floor(),
      fallback: HomeThemeScope.fallbackColorOf(context),
    );
  }

  void _onHeroImageReady(MediaItem item, ImageProvider image) {
    _heroReadyImages[item.globalKey] = image;
    unawaited(
      HomeThemeScope.read(context)?.precachePalette(_paletteImage(image)).then((_) {
        if (mounted && _heroIsMoving) _previewHeroTheme();
      }),
    );
    final selected = _heroItems.isEmpty ? null : _heroItems[_heroIndex.value.clamp(0, _heroItems.length - 1)];
    if (selected?.globalKey != item.globalKey || !_isTabVisible) return;
    _syncHomeTheme(item);
  }

  void _syncSpotlightTheme() => _syncHomeTheme(_spotlight.resolve(_tvBrowseHubs));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _heroRouteVisible = ModalRoute.isCurrentOf(context) ?? true;
    _reduceMotion = MediaQuery.disableAnimationsOf(context);
    _heroAccessibleNavigation = MediaQuery.accessibleNavigationOf(context);
    _syncHeroRotation();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (PlatformDetector.isTV()) {
        _syncSpotlightTheme();
      } else {
        _syncHomeTheme(_heroItems.isEmpty ? null : _heroItems[_heroIndex.value.clamp(0, _heroItems.length - 1)]);
      }
    });
  }

  int _heroPageFor(int index) =>
      _heroItems.length > 1 ? _heroLoopAnchor - _heroLoopAnchor % _heroItems.length + index : 0;
  int _heroIndexFor(int page) => _heroItems.length > 1 ? page % _heroItems.length : 0;

  void _restoreHeroPageAfterLayout() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_heroController.hasClients || _heroItems.isEmpty) return;
      if (_heroIsMoving) return;
      final page = _heroPageFor(_heroIndex.value.clamp(0, _heroItems.length - 1));
      if (_heroController.page != page.toDouble()) _heroController.jumpToPage(page);
      _syncHeroRotation();
    });
  }

  void _resetHeroPage() {
    _cancelHeroRotation();
    if (_heroController.hasClients && _heroItems.isNotEmpty) {
      _heroController.jumpToPage(_heroPageFor(0));
    }
    _restoreHeroPageAfterLayout();
  }

  void _cancelHeroRotation() {
    _heroTimer?.cancel();
    _heroTimer = null;
  }

  void _syncHeroRotation() {
    if (!_isTabVisible ||
        !_heroRouteVisible ||
        !_heroAppActive ||
        _reduceMotion ||
        _heroAccessibleNavigation ||
        _heroRotationPaused ||
        _heroPointers.isNotEmpty ||
        PlatformDetector.isTV() ||
        !_heroController.hasClients ||
        _heroItems.length < 2 ||
        _heroController.position.isScrollingNotifier.value) {
      _cancelHeroRotation();
      return;
    }
    _heroTimer ??= Timer(_heroInterval, () {
      _heroTimer = null;
      if (_heroController.hasClients && _heroItems.length > 1) {
        _goToHero((_heroIndex.value + 1) % _heroItems.length, duration: const Duration(milliseconds: 500));
      }
    });
  }

  void _goToHero(int index, {Duration? duration}) {
    if (!_heroController.hasClients || _heroItems.length < 2) return;
    _cancelHeroRotation();
    final last = _heroItems.length - 1;
    final currentPage = _heroController.page!.round();
    final currentIndex = _heroIndexFor(currentPage);
    int offset = index - currentIndex;
    if (last > 1 && currentIndex == 0 && index == last) offset = -1;
    if (currentIndex == last && index == 0) offset = 1;
    final page = currentPage + offset;
    if (_reduceMotion) {
      _heroController.jumpToPage(page);
      _heroIndex.value = index;
      _syncHomeTheme(_heroItems[index]);
      _syncHeroRotation();
    } else if (_heroController.page == page.toDouble()) {
      _syncHeroRotation();
    } else {
      _heroController.animateToPage(page, duration: duration ?? tokens(context).slow, curve: Curves.easeInOut);
    }
  }

  void _releaseHeroPointer(PointerEvent event) {
    _heroPointers.remove(event.pointer);
    _flushDiscoverChange();
    if (_heroItems.isNotEmpty) _syncHomeTheme(_heroItems[_heroIndex.value]);
    _syncHeroRotation();
  }

  bool _onHeroScroll(ScrollNotification event) {
    if (event.depth != 0 || event.metrics.axis != Axis.horizontal) return false;
    if (event is ScrollStartNotification) {
      if (event.dragDetails != null) _heroHasNavigated = true;
      _cancelHeroRotation();
    } else if (event is ScrollUpdateNotification) {
      _previewHeroTheme();
    } else if (event is ScrollEndNotification) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !_heroController.hasClients ||
            _heroItems.length < 2 ||
            _heroController.position.isScrollingNotifier.value) {
          return;
        }
        final page = _heroController.page!.round();
        _heroIndex.value = _heroIndexFor(page);
        _flushDiscoverChange();
        if (_heroItems.isNotEmpty) _syncHomeTheme(_heroItems[_heroIndex.value]);
        _syncHeroRotation();
      });
    }
    return false;
  }

  void _scrollToTop() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(0, duration: const Duration(milliseconds: 200), curve: Curves.easeOut);
  }

  void _focusTopActions() {
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    if (!PlatformDetector.isTV() && MainScreenFocusScope.of(context, listen: false)?.hasTopNavigation == true) {
      MainScreenFocusScope.focusSidebarOf(context);
      return;
    }
    final actionBar = _actionBarKey.currentState;
    if (actionBar != null) {
      actionBar.requestFocusOnFirst();
      return;
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
      _actionBarKey.currentState?.requestFocusOnFirst();
    });
  }

  void _focusTopBoundary() {
    if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
    if (PlatformDetector.isTV()) {
      _focusTopActions();
    } else if (_isHeroSectionVisible) {
      _heroFocusNode.requestFocus();
    } else {
      _focusTopActions();
    }
    _scrollToTop();
  }

  void _focusContentFromAppBar() {
    if (PlatformDetector.isTV()) {
      _focusTvBrowseRailWhenReady(immediate: true);
      return;
    }

    if (_isHeroSectionVisible) {
      _heroFocusNode.requestFocus();
      return;
    }

    final keys = _allHubKeys;
    if (keys.isNotEmpty) {
      keys.first.currentState?.requestFocusFromMemory();
    } else if (_visibleFailedServerIds.isNotEmpty) {
      _focusErrorRow(0);
    }
  }

  void _focusTvBrowseRailWhenReady({bool immediate = false}) {
    if (!PlatformDetector.isTV()) return;
    if (!_isTabVisible || !(ModalRoute.of(context)?.isCurrent ?? false)) {
      _pendingTvBrowseRailFocus = false;
      return;
    }

    _pendingTvBrowseRailFocus = true;
    _railClaimFocusOrigin = FocusManager.instance.primaryFocus;
    if (immediate &&
        _tvBrowseHubs.isEmpty &&
        _visibleFailedServerIds.isNotEmpty &&
        !(_errorMessage != null && !_discover.hasDisplayableContent)) {
      final node = _errorFocusNode(_visibleFailedServerIds.first);
      if (node.context != null) {
        _pendingTvBrowseRailFocus = false;
        node.requestFocus();
        return;
      }
    }
    if (immediate && _tvBrowseHubs.isNotEmpty) {
      final rail = _tvBrowseRailKey.currentState;
      if (rail != null) {
        _pendingTvBrowseRailFocus = false;
        rail.requestFocus();
        return;
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (!_isTabVisible || !(ModalRoute.of(context)?.isCurrent ?? false)) {
        _pendingTvBrowseRailFocus = false;
        return;
      }
      if (_railClaimAbandoned) {
        _pendingTvBrowseRailFocus = false;
        return;
      }
      if (_tvBrowseHubs.isEmpty) {
        if (_visibleFailedServerIds.isNotEmpty && !(_errorMessage != null && !_discover.hasDisplayableContent)) {
          final node = _errorFocusNode(_visibleFailedServerIds.first);
          if (node.context != null) {
            _pendingTvBrowseRailFocus = false;
            node.requestFocus();
          }
        }
        return;
      }
      final rail = _tvBrowseRailKey.currentState;
      if (rail == null) return;
      _pendingTvBrowseRailFocus = false;
      rail.requestFocus();
    });
  }

  /// A rail-focus request stays armed while the rail has no hubs to focus
  /// (empty first load), so hubs landing later still receive it. It must not
  /// outlive the user's own navigation: hubs arriving minutes later would
  /// yank the remote off a sidebar item the user has since moved to.
  ///
  /// Where focus *sits* cannot tell those apart — MainScreen hands a tab over
  /// while focus is still on the sidebar item that selected it, and that
  /// request is as live as one made from a bare scope. What distinguishes a
  /// stale claim is that focus *moved* after the request was armed and now
  /// rests on a control off this screen. A bare scope — MainScreen's content
  /// scope before any child has focus — is "nowhere yet", not a destination.
  bool get _railClaimAbandoned {
    final node = FocusManager.instance.primaryFocus;
    if (identical(node, _railClaimFocusOrigin)) return false;
    final focusContext = node?.context;
    if (node == null || node is FocusScopeNode || focusContext == null) return false;
    return !identical(focusContext.findAncestorStateOfType<_DiscoverScreenState>(), this);
  }

  void _applyPendingTvBrowseRailFocus() {
    if (!_pendingTvBrowseRailFocus) return;
    if (_railClaimAbandoned) {
      _pendingTvBrowseRailFocus = false;
      return;
    }
    _focusTvBrowseRailWhenReady();
  }

  /// Handle vertical navigation between hubs
  /// Returns true if the navigation was handled
  bool _handleVerticalNavigation(int hubIndex, bool isUp) {
    final keys = _allHubKeys;
    return navigateVerticalHubRows(
      hubCount: keys.length,
      hubIndex: hubIndex,
      isUp: isUp,
      onTopBoundary: _focusTopBoundary,
      onBottomBoundary: _visibleFailedServerIds.isEmpty ? null : () => _focusErrorRow(0),
      requestFocus: (targetIndex) {
        keys[targetIndex].currentState?.requestFocusFromMemory();
      },
    );
  }

  void _navigateToSidebar() {
    MainScreenFocusScope.focusSidebarOf(context);
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _heroAppActive =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
    _heroFocusNode = FocusNode(debugLabel: 'hero_section');
    _discover = context.read<DiscoverProvider>();
    _seenLoadGeneration = _discover.loadGeneration;
    _discover.addListener(_onDiscoverChanged);
    _spotlight.addListener(_syncSpotlightTheme);
    _updateHubKeys();
    unawaited(_discover.ensureLoaded());
    // Prepared data need not emit a new load event after this screen mounts.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onDiscoverChanged();
    });
  }

  /// Mirror provider changes into this state's UI concerns: rebuild, apply
  /// pending TV-rail focus, and keep the hero carousel index in sync — a
  /// background updates preserve the batch and index, clamping only when
  /// an item actually disappears from the available catalog.
  /// Everything the build reads from the provider (list identities — the
  /// provider replaces lists on change — plus the scalar flags). Notifies
  /// that leave this unchanged (e.g. a watch-state-driven Continue Watching
  /// refresh that found nothing new) skip the setState so the whole screen —
  /// TV rail included — is not rebuilt for nothing.
  (List<MediaItem>, List<MediaHub>, bool, bool, bool, String?, String) get _renderSignature => (
    _onDeck,
    _hubs,
    _hasMoreContinueWatching,
    _isLoading,
    _areHubsLoading,
    _discover.errorMessage,
    _visibleFailedServerIds.map((id) => '$id:${_discover.retryingServerIds.contains(id)}').join('|'),
  );

  (List<MediaItem>, List<MediaHub>, bool, bool, bool, String?, String)? _seenRenderSignature;

  void _onDiscoverChanged() {
    if (!mounted) return;
    // A background cache revalidation must not remap the repeating sequence
    // or cancel the drag that is currently using its old item count.
    if (_heroIsMoving) {
      _discoverChangePending = true;
      return;
    }
    final generation = _discover.loadGeneration;
    final isNewLoad = generation != _seenLoadGeneration;
    _seenLoadGeneration = generation;
    final loading = _isLoading || _areHubsLoading;
    final startingLoad = loading && !_heroLoadInProgress;
    final finishInitialPool = !loading && _heroLoadInProgress && _heroStartedEmpty && !_heroHasNavigated;
    _heroLoadInProgress = loading;
    if (startingLoad) {
      _heroStartedEmpty = _sourceHeroItems.isEmpty;
      _heroHasNavigated = false;
    }
    // Cold-start Continue Watching may arrive first. Once recommendations
    // finish, sample the complete pool unless the user has begun browsing.
    if (finishInitialPool) _heroSelection.reroll();
    final heroOutOfBounds = _heroIndex.value >= _heroItems.length;
    final resetHero = heroOutOfBounds || finishInitialPool;
    final signature = _renderSignature;
    final renderChanged = isNewLoad || heroOutOfBounds || signature != _seenRenderSignature;
    _seenRenderSignature = signature;

    if (renderChanged) {
      setState(() {
        if (resetHero) _heroIndex.value = 0;
        _updateHubKeys();
      });
    }
    _applyPendingTvBrowseRailFocus();
    if (PlatformDetector.isTV()) {
      _syncSpotlightTheme();
    } else {
      _syncHomeTheme(_heroItems.isEmpty ? null : _heroItems[_heroIndex.value.clamp(0, _heroItems.length - 1)]);
    }

    final count = _heroItems.length;
    if (resetHero || _heroPageItemCount != count) {
      _heroPageItemCount = count;
      if (_heroController.hasClients && count > 0) {
        // Rebase before the next paint: a newly filled cache pool changes
        // modulo arithmetic, but must keep the selected artwork on screen.
        _heroController.jumpToPage(_heroPageFor(_heroIndex.value.clamp(0, count - 1)));
      } else {
        _restoreHeroPageAfterLayout();
      }
    }
    _syncHeroRotation();
    // Focus hero when fresh content lands, but only if no modal route is on top
    if (isNewLoad &&
        !_heroHasNavigated &&
        !PlatformDetector.isTV() &&
        _heroItems.isNotEmpty &&
        (ModalRoute.of(context)?.isCurrent ?? false)) {
      _heroFocusNode.requestFocus();
    }

    // On initial load, focus content so the user doesn't start on the toolbar
    if (!_initialLoadComplete) {
      // Arm the initial TV focus as soon as its first response arrives:
      // the first visible row may land after the user moves to the sidebar.
      if (PlatformDetector.isTV() && (_onDeck.isNotEmpty || _discover.hubs.isNotEmpty)) {
        _initialLoadComplete = true;
        _focusTvBrowseRailWhenReady();
      } else if (!PlatformDetector.isTV() && _heroItems.isNotEmpty) {
        _initialLoadComplete = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? false)) return;
          if (_heroFocusNode.canRequestFocus) {
            _heroFocusNode.requestFocus();
          }
        });
      }
    }
  }

  void _flushDiscoverChange() {
    if (!_discoverChangePending || _heroIsMoving) return;
    _discoverChangePending = false;
    _onDiscoverChanged();
  }

  /// Handle key events for the hero section.
  KeyEventResult _handleHeroKeyEvent(FocusNode node, KeyEvent event) {
    final backResult = handleBackKeyAction(event, _navigateToSidebar);
    if (backResult != KeyEventResult.ignored) return backResult;

    return dpadKeyHandler(
      onDown: () {
        final keys = _allHubKeys;
        if (keys.isNotEmpty) keys.first.currentState?.requestFocusFromMemory();
      },
      onUp: _focusTopActions,
      onLeft: () {
        if (_heroIndex.value > 0) {
          _heroHasNavigated = true;
          _goToHero(_heroIndex.value - 1);
        } else {
          _navigateToSidebar();
        }
      },
      onRight: () {
        if (_heroItems.length > 1) {
          _heroHasNavigated = true;
          _goToHero((_heroIndex.value + 1) % _heroItems.length, duration: const Duration(milliseconds: 500));
        }
      },
      onSelect: () {
        final heroIndex = _heroIndex.value;
        if (_heroItems.isNotEmpty && heroIndex < _heroItems.length) {
          _openHero(_heroItems[heroIndex]);
        }
      },
    )(node, event);
  }

  @override
  void dispose() {
    _cancelHeroRotation();
    _discover.removeListener(_onDiscoverChanged);
    WidgetsBinding.instance.removeObserver(this);
    _spotlight.dispose();
    _heroIndex.dispose();
    _heroController.dispose();
    _scrollController.dispose();
    _heroFocusNode.dispose();
    _tvHeroPlayFocus.dispose();
    _tvHeroDetailsFocus.dispose();
    for (final node in _tvHeroDotFocus) {
      node.dispose();
    }
    for (final node in _errorFocusNodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _heroAppActive = state == AppLifecycleState.resumed;
    if (!_heroAppActive) _heroPointers.clear();
    _syncHeroRotation();
    if (state == AppLifecycleState.resumed) {
      // Stale hubs refetch on every resume — cheap timestamp check, and a
      // desktop window-focus gain after hours away should refresh too (#1646).
      final startedFullPass = _discover.refreshIfStale();
      // Refresh continue watching on mobile only
      // (on desktop, "resumed" fires on every window focus gain)
      if (!startedFullPass && (Platform.isIOS || Platform.isAndroid)) {
        unawaited(_discover.refreshContinueWatching());
      }
    }
  }

  @override
  void onTabHidden() {
    _isTabVisible = false;
    _heroPointers.clear();
    _cancelHeroRotation();
    _pendingTvBrowseRailFocus = false;
  }

  @override
  void onTabShown() {
    _isTabVisible = true;
    _flushDiscoverChange();
    _syncHeroRotation();
    // Artwork that decoded while hidden was not applied to the theme.
    if (!PlatformDetector.isTV()) {
      _syncHomeTheme(_heroItems.isEmpty ? null : _heroItems[_heroIndex.value.clamp(0, _heroItems.length - 1)]);
    }
    _discover.refreshIfStale();
  }

  @override
  void focusActiveTabIfReady() {
    if (PlatformDetector.isTV()) {
      _focusTvBrowseRailWhenReady();
      return;
    }
    _focusTopBoundary();
  }

  @override
  void manualRefresh() => unawaited(_refreshFromToolbar());

  Future<void> _refreshFromToolbar() async {
    final outcome = await _discover.refreshNow();
    if (!mounted) return;
    if (outcome == DiscoverRefreshOutcome.refreshed || outcome == DiscoverRefreshOutcome.degraded) {
      setState(() {
        _heroSelection.reroll();
        _syncSourceLists();
        _heroIndex.value = 0;
      });
      _resetHeroPage();
    }
    switch (outcome) {
      case DiscoverRefreshOutcome.failed:
        showErrorSnackBar(context, t.errors.unableToLoad(context: t.discover.title));
      case DiscoverRefreshOutcome.degraded:
        appLogger.w('Discover refresh completed with partial server failures');
      case DiscoverRefreshOutcome.cancelled:
      case DiscoverRefreshOutcome.refreshed:
        break;
    }
  }

  // Public method to refresh content (for normal navigation)
  @override
  void refresh() {
    // Returning to Home reuses its data and artwork. Watch-state events still
    // patch the provider directly; only stale data needs a navigation refresh.
    _discover.refreshIfStale();
  }

  // Public method to fully reload all content (for profile switches)
  @override
  void fullRefresh() {
    unawaited(_discover.load());
  }

  @override
  void primeRefresh() {
    unawaited(_discover.ensureLoaded());
  }

  /// Whether the loaded hubs span more than one connected server.
  bool _hubsSpanMultipleServers() {
    final serverIds = _hubs.where((hub) => hub.serverId != null).map((hub) => hub.serverId).toSet();
    return serverIds.length > 1;
  }

  Future<void> _handleLogout() async {
    final confirm = await showConfirmDialog(
      context,
      title: t.common.logout,
      message: t.messages.logoutConfirm,
      confirmText: t.common.logout,
      isDestructive: true,
    );

    if (confirm && mounted) {
      await logoutAllProfiles(context);
    }
  }

  void _handleSwitchProfile(BuildContext context) {
    Navigator.of(
      context,
      rootNavigator: true,
    ).push(MaterialPageRoute(builder: (context) => const ProfileSwitchScreen()));
  }

  void _handleOpenSettings(BuildContext context) {
    final mainScope = MainScreenFocusScope.of(context, listen: false);
    if (mainScope != null) {
      mainScope.openSettings?.call();
      return;
    }

    Navigator.push(context, buildSettingsRoute());
  }

  /// Build the [FocusableAction] wrapping the user menu.
  /// Pulls live state from [ActiveProfileProvider]; the menu reuses
  /// [_userMenuItems] for the menu contents so d-pad and tap paths
  /// stay in sync.
  FocusableAction _buildUserMenuAction(BuildContext context) {
    final activeProvider = context.watch<ActiveProfileProvider>();
    final active = activeProvider.active;
    final profiles = activeProvider.profiles;

    final servers = context.watch<MultiServerProvider>();
    final currentItem = _heroItems.isEmpty ? null : _heroItems[_heroIndex.value.clamp(0, _heroItems.length - 1)];
    final selectedId = _selectedHomeServerId ?? currentItem?.serverId ?? servers.onlineServerIds.firstOrNull;
    final client = selectedId == null ? null : servers.getClientForServer(ServerId(selectedId));
    final backend = client?.backend ?? currentItem?.backend;
    final label = _selectedHomeServerId == null && servers.onlineServerIds.length > 1
        ? t.libraries.allSources
        : client?.serverName ?? currentItem?.serverName ?? backend?.name ?? t.libraries.allSources;
    return FocusableAction(
      focusNode: widget.sourceMenuFocus,
      onPressed: _switchingProfile ? null : () => _userMenuKey.currentState?.showButtonMenu(focusFirstItem: true),
      child: AppMenuButton<String>(
        key: _userMenuKey,
        enabled: !_switchingProfile,
        tooltip: t.libraries.allSources,
        adaptiveSheet: true,
        anchorAlignment: AppMenuAnchorAlignment.end,
        onSelected: (value) => unawaited(_handleUserMenuAction(context, value)),
        entriesBuilder: (context) =>
            _userMenuItems(context, activeProfile: active, profiles: profiles, activeProvider: activeProvider),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          decoration: BoxDecoration(
            color: const Color(0x8533363c),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: .12)),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (backend != null) ...[
                BackendBadge(backend: backend, size: 24, color: BackendBadge.brandColor(backend)),
                const SizedBox(width: 7),
              ],
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 150),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500),
                ),
              ),
              const SizedBox(width: 5),
              const AppIcon(Symbols.expand_more_rounded, size: 16, color: Colors.white),
            ],
          ),
        ),
      ),
    );
  }

  List<MediaLibrary> _visibleHomeLibraries(
    LibrariesProvider libraries,
    HiddenLibrariesProvider hidden,
    MultiServerProvider servers,
  ) {
    if (!hidden.isInitialized) return const [];
    final hiddenKeys = hidden.hiddenLibraryKeys;
    final online = servers.onlineServerIds.toSet();
    return libraries.libraries
        .where(
          (library) =>
              !library.hidden &&
              !hiddenKeys.contains(library.globalKey) &&
              online.contains(library.serverId) &&
              (_selectedHomeServerId == null || library.serverId == _selectedHomeServerId),
        )
        .toList();
  }

  String _libraryLabel(MediaLibrary library, Set<String> serverIds) {
    final title = library.title.trim();
    final label = title.isEmpty ? t.libraries.fallbackTitle : title;
    if (serverIds.length < 2) return label;
    return '$label · ${library.serverName ?? _serverTitle(library.serverId!)}';
  }

  List<AppMenuEntry<String>> _userMenuItems(
    BuildContext context, {
    required Profile? activeProfile,
    required List<Profile> profiles,
    required ActiveProfileProvider activeProvider,
  }) {
    final theme = _cinemaTheme;
    final switchable = profiles.where((p) => p.id != activeProfile?.id).toList();
    final servers = context.read<MultiServerProvider>();

    final accountsByMachine = <(String, String), List<JellyfinConnection>>{};
    final selectedAccounts = <String>{};
    for (final row in activeProvider.connectionsByProfile[activeProfile?.id] ?? []) {
      final connection = activeProvider.connectionsById[row.connectionId];
      if (connection is! JellyfinConnection) continue;
      (accountsByMachine[(connection.dialect.id, connection.serverMachineId)] ??= []).add(connection);
      if (row.isSelectedForServer) selectedAccounts.add(connection.id);
    }
    final libraries = PlatformDetector.isTV()
        ? _visibleHomeLibraries(context.read<LibrariesProvider>(), context.read<HiddenLibrariesProvider>(), servers)
        : const <MediaLibrary>[];
    final libraryServers = libraries.map((library) => library.serverId!).toSet();
    return [
      AppMenuItem<String>(
        value: 'source:',
        label: t.libraries.allSources,
        icon: Symbols.dns_rounded,
        selected: _selectedHomeServerId == null,
      ),
      for (final id in servers.onlineServerIds)
        if (servers.getClientForServer(ServerId(id)) case final client?)
          AppMenuItem<String>(
            value: 'source:$id',
            label: client.serverName ?? client.backend.name,
            leading: BackendBadge(backend: client.backend, size: 24),
            selected: _selectedHomeServerId == id,
          ),
      const AppMenuDivider(),
      for (final accounts in accountsByMachine.values.where((group) => group.length > 1)) ...[
        AppMenuHeader<String>(label: accounts.first.serverName),
        for (final account in accounts)
          AppMenuItem<String>(
            value: 'account:${account.id}',
            label: account.displayLabel,
            leading: BackendBadge(backend: account.backend, size: 24),
            selected: selectedAccounts.contains(account.id),
          ),
        const AppMenuDivider(),
      ],
      if (libraries.isNotEmpty) ...[
        AppMenuHeader<String>(label: t.libraries.title),
        for (final library in libraries)
          AppMenuItem<String>(value: 'library:${library.globalKey}', label: _libraryLabel(library, libraryServers)),
        const AppMenuDivider(),
      ],
      for (final p in switchable)
        AppMenuItem<String>(
          value: 'profile:${p.id}',
          leading: ProfileAvatar(profile: p, size: 24, avatarUrl: activeProvider.avatarUrlFor(p.id)),
          label: p.displayName,
          trailing: p.isPinProtected
              ? AppIcon(Symbols.lock_rounded, fill: 1, size: 14, color: theme.colorScheme.onSurfaceVariant)
              : null,
        ),
      if (switchable.isNotEmpty) const AppMenuDivider(),
      AppMenuItem<String>(value: 'manage_profiles', icon: Symbols.group_rounded, label: t.profiles.sectionTitle),
      AppMenuItem<String>(value: 'refresh', icon: Symbols.refresh_rounded, label: t.common.refresh),
      AppMenuItem<String>(value: 'remote', icon: Symbols.phone_android_rounded, label: t.companionRemote.title),
      AppMenuItem<String>(value: 'settings', icon: Symbols.settings_rounded, label: t.common.settings),
      AppMenuItem<String>(value: 'logout', icon: Symbols.logout_rounded, label: t.common.logout),
    ];
  }

  Future<void> _handleUserMenuAction(BuildContext context, String value) async {
    if (_switchingProfile) return;
    if (value.startsWith('library:')) {
      MainScreenFocusScope.of(context, listen: false)?.selectLibrary?.call(value.substring('library:'.length));
      return;
    }
    if (value.startsWith('account:')) {
      final profileId = context.read<ActiveProfileProvider>().activeId;
      if (profileId == null) return;
      setState(() => _switchingProfile = true);
      try {
        await context.read<ActiveProfileBinder>().selectMediaBrowserAccount(
          profileId,
          value.substring('account:'.length),
        );
      } catch (_) {
        if (context.mounted) showErrorSnackBar(context, t.connections.switchAccountFailed);
      } finally {
        if (mounted) setState(() => _switchingProfile = false);
      }
      return;
    }
    if (value.startsWith('source:')) {
      setState(() {
        final id = value.substring('source:'.length);
        _selectedHomeServerId = id.isEmpty ? null : id;
        _heroHasNavigated = true;
        _heroIndex.value = 0;
        _updateHubKeys();
      });
      _resetHeroPage();
      _syncHomeTheme(_heroItems.firstOrNull);
      return;
    }
    if (value == 'refresh') {
      manualRefresh();
      return;
    }
    if (value == 'remote') {
      if (PlatformDetector.shouldActAsRemoteHost(context)) {
        unawaited(RemoteSessionDialog.show(context));
      } else {
        Navigator.push(context, MaterialPageRoute(builder: (_) => const MobileRemoteScreen()));
      }
      return;
    }
    if (value == 'logout') {
      unawaited(_handleLogout());
      return;
    }
    if (value == 'manage_profiles') {
      _handleSwitchProfile(context);
      return;
    }
    if (value == 'settings') {
      _handleOpenSettings(context);
      return;
    }
    if (value.startsWith('profile:')) {
      final id = value.substring('profile:'.length);
      final active = context.read<ActiveProfileProvider>();
      final target = active.profiles.where((p) => p.id == id).firstOrNull;
      if (target == null) return;
      await _switchProfileFromMenu(target);
    }
  }

  Future<void> _switchProfileFromMenu(Profile profile) async {
    if (_switchingProfile) return;
    setState(() => _switchingProfile = true);
    try {
      await switchProfileFromUi(context, profile);
    } finally {
      if (mounted) {
        setState(() => _switchingProfile = false);
      }
    }
  }

  /// 40px dark glass circle matching the source pill. It sits over artwork in
  /// both appearances, so the foreground stays white.
  Widget _glassIconButton({required String tooltip, required IconData icon, required VoidCallback? onPressed}) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      constraints: const BoxConstraints.tightFor(width: 40, height: 40),
      padding: EdgeInsets.zero,
      style: IconButton.styleFrom(
        backgroundColor: const Color(0x8533363c),
        side: BorderSide(color: Colors.white.withValues(alpha: .12)),
      ),
      icon: AppIcon(icon, size: 22, color: Colors.white),
    );
  }

  Widget _buildOverlaidAppBar() {
    final mainScope = MainScreenFocusScope.of(context, listen: false);
    void openHomeOptions() {
      final box = _homeOptionsKey.currentContext?.findRenderObject() as RenderBox?;
      if (box == null) return;
      mainScope?.openNavigation?.call(box.localToGlobal(Offset.zero) & box.size);
    }

    if (PlatformDetector.isTV() ||
        mainScope?.hasTopNavigation == true ||
        !PlatformDetector.shouldUseSideNavigation(context)) {
      return ToolbarScrim(
        overArtwork: true,
        child: Row(
          children: [
            _buildUserMenuAction(context).child!,
            const Spacer(),
            FocusableActionBar(
              key: _actionBarKey,
              onNavigateLeft: _navigateToSidebar,
              onNavigateDown: PlatformDetector.isTV() ? _focusTvHero : _focusContentFromAppBar,
              actions: [
                FocusableAction(
                  tooltip: t.common.search,
                  onPressed: () => mainScope?.selectTab?.call(NavigationTabId.search),
                  child: _glassIconButton(
                    tooltip: t.common.search,
                    icon: Symbols.search_rounded,
                    onPressed: () => mainScope?.selectTab?.call(NavigationTabId.search),
                  ),
                ),
                FocusableAction(
                  tooltip: t.discover.homeOptions,
                  onPressed: mainScope?.openNavigation == null ? null : openHomeOptions,
                  child: KeyedSubtree(
                    key: _homeOptionsKey,
                    child: _glassIconButton(
                      tooltip: t.discover.homeOptions,
                      icon: Symbols.more_horiz_rounded,
                      onPressed: mainScope?.openNavigation == null ? null : openHomeOptions,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }
    final colorScheme = _cinemaTheme.colorScheme;
    final foregroundColor = colorScheme.onSurface;
    return ToolbarScrim(
      overArtwork: true,
      child: Row(
        children: [
          if (!PlatformDetector.isTV())
            Text(
              t.discover.title,
              style: _cinemaTheme.textTheme.titleLarge?.copyWith(color: foregroundColor, fontWeight: .bold),
            ),
          const Spacer(),
          // TV only: a fullscreen leanback app hides the system clock, while a
          // phone status bar and a desktop menu bar already show one.
          if (PlatformDetector.isTV()) ...[
            SystemClock(
              style: _cinemaTheme.textTheme.titleMedium?.copyWith(color: foregroundColor, fontWeight: .w500),
            ),
            const SizedBox(width: 12),
          ],
          Consumer2<WatchTogetherProvider, CompanionRemoteProvider>(
            builder: (context, watchTogether, companionRemote, _) {
              final isDesktop = PlatformDetector.shouldActAsRemoteHost(context);
              void openWatchTogether() =>
                  Navigator.push(context, MaterialPageRoute(builder: (_) => const WatchTogetherScreen()));
              void openCompanionRemote() {
                if (isDesktop) {
                  RemoteSessionDialog.show(context);
                } else {
                  Navigator.push(context, MaterialPageRoute(builder: (context) => const MobileRemoteScreen()));
                }
              }

              return FocusableActionBar(
                key: _actionBarKey,
                onNavigateLeft: _navigateToSidebar,
                onNavigateDown: _focusContentFromAppBar,
                actions: [
                  FocusableAction(icon: Symbols.refresh_rounded, iconColor: foregroundColor, onPressed: manualRefresh),
                  // Watch Together
                  FocusableAction(
                    onPressed: openWatchTogether,
                    child: Stack(
                      children: [
                        IconButton(
                          icon: AppIcon(
                            Symbols.group_rounded,
                            fill: watchTogether.isInSession ? 1 : 0,
                            color: watchTogether.isInSession ? colorScheme.primary : foregroundColor,
                          ),
                          onPressed: openWatchTogether,
                          tooltip: t.watchTogether.title,
                        ),
                        if (watchTogether.isInSession && watchTogether.participantCount > 1)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                              decoration: BoxDecoration(
                                color: colorScheme.primary,
                                borderRadius: const BorderRadius.all(Radius.circular(8)),
                              ),
                              child: Text(
                                '${watchTogether.participantCount}',
                                style: TextStyle(color: colorScheme.onPrimary, fontSize: 10, fontWeight: .bold),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  // Companion Remote
                  FocusableAction(
                    onPressed: openCompanionRemote,
                    child: Stack(
                      children: [
                        IconButton(
                          icon: AppIcon(
                            Symbols.phone_android_rounded,
                            fill: companionRemote.isConnected ? 1 : 0,
                            color: companionRemote.isConnected ? colorScheme.primary : foregroundColor,
                          ),
                          onPressed: openCompanionRemote,
                          tooltip: t.companionRemote.title,
                        ),
                        if (companionRemote.isConnected)
                          Positioned(
                            top: 6,
                            right: 6,
                            child: Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                color: Colors.green,
                                shape: BoxShape.circle,
                                border: Border.fromBorderSide(BorderSide(color: foregroundColor, width: 1)),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  // Server Tasks — Plex-only (`/activities` API has no
                  // Jellyfin equivalent), hide the button entirely on
                  // Jellyfin-only profiles so the chrome doesn't show
                  // a permanently empty popover.
                  if (PlatformDetector.isDesktop(context) &&
                      context.select<MultiServerProvider, bool>((p) => p.hasOnlinePlexServers))
                    FocusableAction(
                      onPressed: () => _serverActivitiesButtonKey.currentState?.togglePanel(),
                      child: ServerActivitiesButton(key: _serverActivitiesButtonKey),
                    ),
                  // User menu — profiles + sign out
                  _buildUserMenuAction(context),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Theme.of(context).brightness == Brightness.dark
            ? Brightness.light
            : Brightness.dark,
      ),
      child: Theme(
        data: _cinemaTheme,
        child: Builder(
          builder: (context) => SettingsBuilder(
            prefs: const [
              SettingsService.showServerNameOnHubs,
              SettingsService.showHeroSection,
              SettingsService.hideSpoilers,
              SettingsService.libraryDensity,
              SettingsService.episodePosterMode,
            ],
            builder: (context) => _buildContent(context),
          ),
        ),
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    final svc = SettingsService.instance;
    final showHeroSection = svc.read(SettingsService.showHeroSection);
    // Only the true cold-start frame owns the whole page. On-deck is
    // published independently from hubs, so keeping the full skeleton alive
    // while hubs finish would cover an already-available hero.
    final isInitialLoading = _isLoading && _onDeck.isEmpty && _hubs.isEmpty;
    final showHubLoadingSkeleton = !isInitialLoading && _areHubsLoading && _hubs.isEmpty;
    final showFullError = _errorMessage != null && !_discover.hasDisplayableContent;
    final failedServerIds = _visibleFailedServerIds;

    if (PlatformDetector.isTV()) {
      return _buildTvContent(context, isInitialLoading: isInitialLoading);
    }

    final bottomPadding = MediaQuery.paddingOf(context).bottom + 32;
    final continueWatchingHub = _onDeck.isEmpty ? null : _continueWatchingHub;
    final showServerName = svc.read(SettingsService.showServerNameOnHubs) || _hubsSpanMultipleServers();
    return Material(
      color: HomeThemeScope.colorOf(context),
      child: Stack(
        children: [
          CustomScrollView(
            controller: _scrollController,
            slivers: [
              // Hero Section (Continue Watching) - at top of screen
              Builder(
                builder: (context) {
                  if (_heroItems.isNotEmpty && showHeroSection) {
                    return _buildHeroSection();
                  }
                  if (isInitialLoading) return const SliverToBoxAdapter(child: SizedBox.shrink());
                  // Add top padding when hero is not shown
                  return SliverToBoxAdapter(
                    child: SizedBox(height: kToolbarHeight + MediaQuery.paddingOf(context).top + 16),
                  );
                },
              ),
              if (isInitialLoading)
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: math.max(0, MediaQuery.sizeOf(context).height - MediaQuery.paddingOf(context).top - 8),
                    child: const Padding(
                      padding: EdgeInsets.only(bottom: 76),
                      child: DiscoverLoadingSkeleton(isTv: false),
                    ),
                  ),
                ),
              if (showFullError) SliverErrorState(message: _errorMessage!, onRetry: _discover.load),
              if (!isInitialLoading && !showFullError) ...[
                if (continueWatchingHub != null)
                  SliverToBoxAdapter(
                    child: HubSection(
                      showWatchProgress: true,
                      key: _continueWatchingHubKey,
                      hub: continueWatchingHub,
                      focusMemory: _hubFocusMemory,
                      icon: hubIconFor(continueWatchingHub),
                      onRefresh: _discover.updateItem,
                      onRemoveFromContinueWatching: _discover.refreshContinueWatching,
                      isInContinueWatching: true,
                      episodePosterModeOverride: EpisodePosterMode.episodeThumbnail,
                      cardWidthOverride: MonoPresentation.isTablet(context)
                          ? 280
                          : math.min(224, MediaQuery.sizeOf(context).width * .62),
                      loadMoreItems: _discover.loadAllContinueWatching,
                      onVerticalNavigation: (isUp) => _handleVerticalNavigation(0, isUp),
                      onNavigateUp: _focusTopBoundary,
                      onNavigateToSidebar: _navigateToSidebar,
                    ),
                  ),
                if (showHubLoadingSkeleton)
                  SliverToBoxAdapter(child: DiscoverHubLoadingSkeleton(rows: _onDeck.isEmpty ? 3 : 2)),

                // Recommendation Hubs (Trending, Top in Genre, etc.)
                for (int i = 0; i < _hubs.length; i++)
                  SliverToBoxAdapter(
                    child: HubSection(
                      showWatchProgress: false,
                      showRatingBadge: true,
                      key: i < _orderedHubKeys.length ? _orderedHubKeys[i] : null,
                      hub: _hubs[i],
                      cardWidthOverride: PlatformDetector.isMobile(context)
                          ? 105
                          : MediaQuery.sizeOf(context).width < 600 &&
                                _hubs[i].items.every((item) => item.isMovie || item.isShow)
                          ? 105
                          : null,
                      focusMemory: _hubFocusMemory,
                      icon: hubIconFor(_hubs[i]),
                      showServerName: showServerName,
                      episodePosterModeOverride:
                          _hubs[i].type == 'show' ||
                              (_hubs[i].items.isNotEmpty &&
                                  _hubs[i].items.every((item) => item.isShow || item.isSeason || item.isEpisode))
                          ? EpisodePosterMode.seriesPoster
                          : null,
                      onRefresh: _discover.updateItem,
                      // Hub index is i + 1 if continue watching exists, otherwise i
                      onVerticalNavigation: (isUp) => _handleVerticalNavigation(_onDeck.isNotEmpty ? i + 1 : i, isUp),
                      onNavigateUp: (i == 0 && _onDeck.isEmpty) ? _focusTopBoundary : null,
                      onNavigateToSidebar: _navigateToSidebar,
                    ),
                  ),

                for (var i = 0; i < failedServerIds.length; i++)
                  SliverToBoxAdapter(child: _buildHubRowError(failedServerIds[i], i)),

                if (_onDeck.isEmpty && _hubs.isEmpty && failedServerIds.isEmpty && !_areHubsLoading && !_isLoading)
                  SliverEmptyState(
                    message: t.discover.noContentAvailable,
                    subtitle: t.discover.addMediaToLibraries,
                    icon: Symbols.movie_rounded,
                  ),

                SliverToBoxAdapter(child: _buildTogetherBanner()),

                SliverToBoxAdapter(child: SizedBox(height: 24 + bottomPadding)),
              ],
            ],
          ),
          // Overlaid app bar — excluded from default focus traversal so that
          // initial/tab-switch focus lands on content (hero/hubs), not the toolbar.
          // Toolbar buttons are still reachable via explicit UP from hero section.
          if (_heroItems.isEmpty || !showHeroSection || PlatformDetector.shouldUseSideNavigation(context))
            Positioned(top: 0, left: 0, right: 0, child: ExcludeFocusTraversal(child: _buildOverlaidAppBar())),
          if (_switchingProfile) const ProfileSwitchingOverlay(),
        ],
      ),
    );
  }

  Widget _buildTogetherBanner() {
    void openTogether() {
      final scope = MainScreenFocusScope.of(context, listen: false);
      if (scope?.selectTab != null) {
        scope!.selectTab!(NavigationTabId.together);
      } else {
        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const WatchTogetherScreen()));
      }
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(17, 20, 17, 0),
      child: Align(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 340),
          child: FocusableButton(
            onPressed: openTogether,
            dimWhenUnfocused: false,
            child: Material(
              color: Colors.white.withValues(alpha: .045),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: BorderSide(color: Colors.white.withValues(alpha: .08)),
              ),
              child: PressFeedbackInkWell(
                onTap: openTogether,
                canRequestFocus: false,
                borderRadius: BorderRadius.circular(16),
                child: SizedBox(
                  height: 80,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Row(
                      children: [
                        const AppIcon(Symbols.group, size: 28),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                t.discover.togetherBannerTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                t.discover.togetherBannerDescription,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: _cinemaTheme.extension<HomeTypography>()!.caption,
                              ),
                            ],
                          ),
                        ),
                        const AppIcon(Symbols.chevron_right, size: 18),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // Cached so unrelated _buildTvContent rebuilds (loading flags, spotlight
  // geometry) hand Element.updateChild the identical widget instance and the
  // whole rail subtree is skipped. Rebuilt only when its actual inputs change.
  TvBrowseRail? _tvBrowseRailWidget;
  (List<MediaHub>, bool, String)? _tvBrowseRailWidgetKey;

  String _serverTitle(String id) {
    final client = context.read<MultiServerProvider>().getClientForServer(ServerId(id));
    return client?.serverName ?? client?.backend.name ?? t.common.unknown;
  }

  Widget _buildHubRowError(String id, int index) => HubRowError(
    key: ValueKey('home-error-$id'),
    focusNode: _errorFocusNode(id),
    onNavigateUp: () => _focusPreviousErrorOrContent(index),
    onNavigateDown: () => _focusErrorRow(index + 1),
    title: _serverTitle(id),
    retrying: _discover.retryingServerIds.contains(id),
    onRetry: () => unawaited(_discover.retryServer(id)),
  );

  Widget _cachedTvBrowseRail(
    List<MediaHub> browseHubs, {
    required bool showServerName,
    required List<String> failedServerIds,
  }) {
    final key = (
      browseHubs,
      showServerName,
      failedServerIds.map((id) => '$id:${_discover.retryingServerIds.contains(id)}').join('|'),
    );
    if (_tvBrowseRailWidget != null && key == _tvBrowseRailWidgetKey) return _tvBrowseRailWidget!;
    _tvBrowseRailWidgetKey = key;
    return _tvBrowseRailWidget = TvBrowseRail(
      showWatchProgressForHub: (hub) => hub.isContinueWatchingHub,
      showRatingBadges: true,
      key: _tvBrowseRailKey,
      hubs: browseHubs,
      errors: [
        for (final id in failedServerIds)
          TvBrowseRailError(
            id: id,
            title: _serverTitle(id),
            retrying: _discover.retryingServerIds.contains(id),
            onRetry: () => unawaited(_discover.retryServer(id)),
          ),
      ],
      initialHubId: 'continue_watching',
      focusMemory: _hubFocusMemory,
      showServerName: showServerName,
      iconForHub: (hub, _) => hubIconFor(hub),
      onFocusedItemChanged: _setSpotlightItem,
      onRefresh: _discover.updateItem,
      onRemoveFromContinueWatching: _discover.refreshContinueWatching,
      isContinueWatchingHub: (hub) => hub.isContinueWatchingHub,
      usesContinueWatchingAction: (hub) => hub.usesContinueWatchingAction,
      // Every other hub pages from its server in View All, as on phones; handing
      // it the preview items only showed that preview again.
      loadMoreItems: (hub) => hub.id == 'continue_watching' ? _discover.loadAllContinueWatching : null,
      onNavigateUp: _focusTvHero,
      onNavigateToSidebar: _navigateToSidebar,
      tallPosterScale: TvBrowseRailLayout.compactTallPosterScale,
      homeHeader: true,
    );
  }

  void _focusTvHero() {
    if (_tvHeroPlayFocus.context != null) {
      _tvHeroPlayFocus.requestFocus();
    } else {
      _focusTopActions();
    }
  }

  Widget _buildTvHeroActions(BuildContext context, MediaItem item) {
    final candidates = _heroItems.toList();
    while (_tvHeroDotFocus.length < candidates.length) {
      _tvHeroDotFocus.add(FocusNode(debugLabel: 'home_tv_dot_${_tvHeroDotFocus.length}'));
    }
    if (candidates.isNotEmpty && !candidates.any((candidate) => candidate.globalKey == item.globalKey)) {
      candidates[0] = item;
    }
    final selected = candidates.indexWhere((candidate) => candidate.globalKey == item.globalKey);
    void focusDot() {
      if (candidates.isEmpty) {
        _tvBrowseRailKey.currentState?.requestFocus();
      } else {
        _tvHeroDotFocus[selected < 0 ? 0 : selected].requestFocus();
      }
    }

    void selectDot(int index) {
      final restore = _tvHeroDotFocus[index].hasFocus;
      _spotlight.value = candidates[index];
      if (restore) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) _tvHeroDotFocus[index].requestFocus();
        });
      }
    }

    Widget action({
      required FocusNode focus,
      required String label,
      required bool primary,
      required VoidCallback onPressed,
      required VoidCallback horizontal,
    }) => FocusableButton(
      focusNode: focus,
      onPressed: onPressed,
      dimWhenUnfocused: false,
      onNavigateUp: _focusTopActions,
      onNavigateDown: focusDot,
      onNavigateLeft: primary ? _navigateToSidebar : horizontal,
      onNavigateRight: primary ? horizontal : null,
      child: Material(
        color: primary ? Colors.white : Colors.white.withValues(alpha: .12),
        borderRadius: BorderRadius.circular(24),
        child: PressFeedbackInkWell(
          onTap: onPressed,
          canRequestFocus: false,
          borderRadius: BorderRadius.circular(24),
          child: SizedBox(
            height: 44,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (primary) ...[
                    const AppIcon(Symbols.play_arrow_rounded, fill: 1, size: 20, color: Color(0xff121212)),
                    const SizedBox(width: 7),
                  ],
                  Text(
                    label,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: primary ? const Color(0xff121212) : Colors.white,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          children: [
            action(
              focus: _tvHeroPlayFocus,
              label: t.discover.continueWatching,
              primary: true,
              onPressed: () => _openHero(item, play: canPlayHomeHeroDirectly(item)),
              horizontal: _tvHeroDetailsFocus.requestFocus,
            ),
            const SizedBox(width: 9),
            action(
              focus: _tvHeroDetailsFocus,
              label: t.mediaMenu.viewDetails,
              primary: false,
              onPressed: () => _openHero(item),
              horizontal: _tvHeroPlayFocus.requestFocus,
            ),
          ],
        ),
        const SizedBox(height: 19),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < candidates.length; i++)
              Semantics(
                button: true,
                selected: i == (selected < 0 ? 0 : selected),
                label: candidates[i].displayTitle,
                child: FocusableButton(
                  dimWhenUnfocused: false,
                  focusNode: _tvHeroDotFocus[i],
                  onPressed: () => selectDot(i),
                  onNavigateLeft: i == 0 ? _navigateToSidebar : () => _tvHeroDotFocus[i - 1].requestFocus(),
                  onNavigateRight: i + 1 < candidates.length ? () => _tvHeroDotFocus[i + 1].requestFocus() : null,
                  onNavigateUp: _tvHeroPlayFocus.requestFocus,
                  onNavigateDown: () => _tvBrowseRailKey.currentState?.requestFocus(),
                  child: GestureDetector(
                    onTap: () => selectDot(i),
                    behavior: HitTestBehavior.opaque,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3.5, vertical: 10),
                      child: Container(
                        width: i == (selected < 0 ? 0 : selected) ? 15 : 6,
                        height: 6,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: i == (selected < 0 ? 0 : selected) ? 1 : .29),
                          borderRadius: BorderRadius.circular(9),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildTvContent(BuildContext context, {required bool isInitialLoading}) {
    final svc = SettingsService.instance;
    final hideSpoilers = svc.read(SettingsService.hideSpoilers);
    final showServerNameOnHubs = svc.read(SettingsService.showServerNameOnHubs);
    final hubsSpanMultipleServers = _hubsSpanMultipleServers();
    final browseHubs = _tvBrowseHubs;
    final showFullError = _errorMessage != null && !_discover.hasDisplayableContent;
    final failedServerIds = _visibleFailedServerIds;

    return TvSpotlightScaffold(
      hubs: browseHubs,
      spotlightListenable: _spotlight,
      resolveSpotlight: () => _spotlight.resolve(browseHubs),
      resolveClient: _getMediaClientForItem,
      hideSpoilers: hideSpoilers,
      homeActionsBuilder: _buildTvHeroActions,
      foreground: Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          if (isInitialLoading) const DiscoverLoadingSkeleton(isTv: true),
          if (!isInitialLoading && _areHubsLoading && _hubs.isEmpty && browseHubs.isEmpty)
            const Positioned.fill(child: TvDiscoverHubLoadingSkeleton()),
          if (showFullError)
            ErrorStateWidget(
              message: _errorMessage!,
              icon: Symbols.error_outline_rounded,
              onRetry: _discover.load,
              actionAutofocus: true,
              actionUseBackgroundFocus: true,
            ),
          if (!_isLoading && !showFullError && browseHubs.isEmpty && failedServerIds.isEmpty && !_areHubsLoading)
            EmptyStateWidget(
              message: t.discover.noContentAvailable,
              subtitle: t.discover.addMediaToLibraries,
              icon: Symbols.movie_rounded,
            ),
          if (browseHubs.isNotEmpty)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: _cachedTvBrowseRail(
                browseHubs,
                showServerName: showServerNameOnHubs || hubsSpanMultipleServers,
                failedServerIds: failedServerIds,
              ),
            ),
          if (browseHubs.isEmpty && !showFullError && failedServerIds.isNotEmpty)
            Positioned.fill(
              child: ListView(
                children: [for (var i = 0; i < failedServerIds.length; i++) _buildHubRowError(failedServerIds[i], i)],
              ),
            ),
          TvToolbarOverlay(child: _buildOverlaidAppBar()),
          if (_switchingProfile) const ProfileSwitchingOverlay(),
        ],
      ),
    );
  }

  Widget _buildHeroSection() {
    final useSideNav = PlatformDetector.shouldUseSideNavigation(context);
    final isTv = PlatformDetector.isTV();
    final viewportHeight = MediaQuery.sizeOf(context).height;

    final preferredHeroHeight = isTv
        ? viewportHeight * 0.82
        : useSideNav
        ? viewportHeight * 0.75
        : MonoPresentation.touchHeroHeight(context);
    // Keep the artwork/page boundary on a physical pixel; a fractional clip
    // otherwise leaves a thin dark line even when both surfaces match.
    final pixelRatio = MediaQuery.devicePixelRatioOf(context);
    final heroHeight = (preferredHeroHeight * pixelRatio).ceilToDouble() / pixelRatio;
    return SliverToBoxAdapter(
      child: Focus(
        focusNode: _heroFocusNode,
        onKeyEvent: _handleHeroKeyEvent,
        child: SizedBox(
          height: heroHeight,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              NotificationListener<ScrollNotification>(
                onNotification: _onHeroScroll,
                child: Listener(
                  onPointerDown: (event) {
                    _heroPointers.add(event.pointer);
                    _cancelHeroRotation();
                  },
                  onPointerUp: _releaseHeroPointer,
                  onPointerCancel: _releaseHeroPointer,
                  child: PageView.builder(
                    controller: _heroController,
                    // Scrollable must not observe the changing artwork Theme.
                    // MaterialScrollBehavior reads it for physics and replaces
                    // its ScrollPosition during an otherwise continuous drag.
                    scrollBehavior: const ScrollBehavior().copyWith(
                      platform: Theme.of(context).platform,
                      dragDevices: ScrollConfiguration.of(context).dragDevices,
                      scrollbars: false,
                      overscroll: false,
                    ),
                    itemCount: _heroItems.length > 1 ? null : _heroItems.length,
                    // Decode artwork and logos on both sides before dragging.
                    // The viewport retains only the current and nearby pages.
                    allowImplicitScrolling: _heroItems.length > 1,
                    dragStartBehavior: DragStartBehavior.down,
                    itemBuilder: (context, page) => _buildHeroItem(_heroItems[_heroIndexFor(page)], heroHeight),
                  ),
                ),
              ),
              // Indicators always refer to the real banners, including at the wraparound pages.
              // Hidden on TV only (issue #600: pointer-only control unreachable
              // via d-pad) — never gated on transient input mode, which back-key
              // events, BT keyboards, and gamepads can flip on phones/desktop.
              if (!isTv)
                Positioned(
                  bottom: 5,
                  left: 0,
                  right: 0,
                  child: Row(
                    mainAxisAlignment: .center,
                    children: [
                      ValueListenableBuilder<int>(
                        valueListenable: _heroIndex,
                        builder: (context, heroIndex, _) {
                          return Row(
                            mainAxisSize: MainAxisSize.min,
                            children: List.generate(_heroItems.length, (index) {
                              final isActive = heroIndex == index;
                              // One widget type for every state so the selected pill
                              // animates its width instead of swapping in a new box.
                              const dotColor = Colors.white;
                              final dot = AnimatedContainer(
                                key: ValueKey(index),
                                duration: _reduceMotion ? Duration.zero : tokens(context).slow,
                                curve: Curves.easeOutCubic,
                                margin: const EdgeInsets.symmetric(horizontal: 3.5),
                                width: isActive ? 15 : 6,
                                height: 6,
                                clipBehavior: Clip.antiAlias,
                                decoration: BoxDecoration(
                                  color: dotColor.withValues(alpha: isActive ? 1 : .29),
                                  borderRadius: BorderRadius.circular(3),
                                ),
                              );
                              return Semantics(
                                key: ValueKey('home-hero-dot-$index'),
                                button: true,
                                selected: isActive,
                                label: _heroItems[index].displayTitle,
                                customSemanticsActions:
                                    isActive && !_reduceMotion && !_heroAccessibleNavigation && _heroItems.length > 1
                                    ? {
                                        CustomSemanticsAction(
                                          label: _heroRotationPaused
                                              ? t.accessibility.autoScrollPlay
                                              : t.accessibility.autoScrollPause,
                                        ): () {
                                          setState(() => _heroRotationPaused = !_heroRotationPaused);
                                          _syncHeroRotation();
                                        },
                                      }
                                    : null,
                                child: GestureDetector(
                                  behavior: HitTestBehavior.opaque,
                                  onTap: () {
                                    _heroHasNavigated = true;
                                    _goToHero(index);
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 2),
                                    child: dot,
                                  ),
                                ),
                              );
                            }),
                          );
                        },
                      ),
                    ],
                  ),
                ),
              if (!useSideNav)
                Positioned(top: 0, left: 0, right: 0, child: ExcludeFocusTraversal(child: _buildOverlaidAppBar())),
            ],
          ),
        ),
      ),
    );
  }

  bool _heroNavigationPending = false;

  Future<void> _openHero(MediaItem item, {bool play = false}) async {
    if (_heroNavigationPending) return;
    setState(() => _heroNavigationPending = true);
    try {
      if (play && canPlayHomeHeroDirectly(item)) {
        await navigateToVideoPlayer(context, metadata: item);
      } else {
        await navigateToMediaItemDetails(context, item);
      }
    } catch (error, stackTrace) {
      appLogger.w('Failed to open the home hero', error: error, stackTrace: stackTrace);
      if (mounted) showErrorSnackBar(context, t.messages.errorLoading(error: localizedErrorReason(error)));
    } finally {
      if (mounted) setState(() => _heroNavigationPending = false);
    }
  }

  Widget _buildHeroItem(MediaItem heroItem, double heroHeight) {
    final heroClient = _getMediaClientForItem(heroItem);
    final isEpisode = heroItem.isEpisode;
    final showName = heroItem.grandparentTitle ?? heroItem.displayTitle;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final heroAspectRatio = screenWidth / heroHeight;
    final heroArtPaths = heroItem.heroArtCandidates(containerAspectRatio: heroAspectRatio);
    final isLargeScreen = ScreenBreakpoints.isWideTabletOrLarger(screenWidth);
    final isTv = PlatformDetector.isTV();
    final alignLeft = isTv || isLargeScreen;
    if (!alignLeft || MonoPresentation.isTablet(context)) {
      return FusionHomeHero(
        item: heroItem,
        client: heroClient,
        compact: heroHeight < 450,
        onPlay: () => _openHero(heroItem),
        backdrop: CyclingMediaBackdrop(
          mediaKey: heroItem.globalKey,
          imagePaths: heroArtPaths.take(1).toList(),
          fallbackImagePaths: heroArtPaths,
          client: heroClient,
          active: false,
          width: screenWidth,
          height: heroHeight,
          alignment: const Alignment(0, -.76),
          fallbackColor: HomeThemeScope.colorOf(context),
          onImageReady: (image) => _onHeroImageReady(heroItem, image),
        ),
      );
    }
    final theme = _cinemaTheme;
    final colorScheme = theme.colorScheme;
    // A landscape phone hands the hero the whole ~400dp viewport; the usual
    // logo and bottom offset would push the content up into the top bar.
    final compact = !isTv && heroHeight < 450;
    final heroLogoWidth = isTv ? TvLayoutConstants.heroLogoWidth : 400.0;
    final heroLogoHeight = isTv
        ? TvLayoutConstants.heroLogoHeight
        : compact
        ? 80.0
        : 120.0;
    final heroTitleStyle = (theme.extension<HomeTypography>()?.heroTitle ?? theme.textTheme.displaySmall)?.copyWith(
      color: colorScheme.onSurface,
      shadows: [Shadow(color: colorScheme.surface.withValues(alpha: 0.8), blurRadius: 8)],
    );

    final hideSpoilers = SettingsService.instance.read(SettingsService.hideSpoilers);
    final shouldHideSpoiler = hideSpoilers && heroItem.shouldHideSpoiler;

    final heroLabel = isEpisode ? "${heroItem.grandparentTitle}, ${heroItem.title}" : heroItem.title;

    return Semantics(
      label: heroLabel,
      button: true,
      hint: t.accessibility.tapToPlay,
      child: ClickableCursor(
        child: GestureDetector(
          onTap: () {
            appLogger.d('Activating hero item: ${heroItem.title}');
            _openHero(heroItem, play: true);
          },
          child: Stack(
            fit: StackFit.expand,
            clipBehavior: Clip.none,
            children: [
              // Background Image with VidHub ambient glow and glass
              if (heroArtPaths.isNotEmpty)
                ClipRect(
                  child: AnimatedBuilder(
                    animation: _scrollController,
                    builder: (context, child) {
                      final scrollOffset = _scrollController.hasClients ? _scrollController.offset : 0.0;
                      return Transform.translate(offset: Offset(0, scrollOffset * 0.3), child: child);
                    },
                    child: VidHubAmbientBackdrop(
                      preserveArtwork: true,
                      blurSigma: 0,
                      glowIntensity: isTv ? 0.24 : 0.28,
                      accentColor: HomeThemeScope.colorOf(context),
                      backgroundColor: HomeThemeScope.colorOf(context),
                      animateColor: false,
                      backdropChild: CyclingMediaBackdrop(
                        mediaKey: heroItem.globalKey,
                        imagePaths: heroArtPaths.take(1).toList(),
                        fallbackImagePaths: heroArtPaths,
                        client: heroClient,
                        active: false,
                        width: screenWidth,
                        height: heroHeight,
                        fallbackColor: _cinemaTheme.colorScheme.surfaceContainerHighest,
                        onImageReady: (image) => _onHeroImageReady(heroItem, image),
                      ),
                    ),
                  ),
                )
              else
                ColoredBox(color: colorScheme.surfaceContainerHighest),
              if (heroArtPaths.isEmpty)
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.transparent,
                        theme.scaffoldBackgroundColor.withValues(alpha: .4),
                        theme.scaffoldBackgroundColor.withValues(alpha: .85),
                        theme.scaffoldBackgroundColor,
                      ],
                      stops: const [0, .45, .72, .90, 1],
                    ),
                  ),
                ),

              // Content with responsive alignment
              Positioned(
                bottom: isTv
                    ? 88
                    : compact
                    ? 24
                    : isLargeScreen
                    ? 80
                    : 50,
                left: 0,
                right: isTv
                    ? screenWidth * 0.36
                    : isLargeScreen
                    ? 200
                    : 0,
                // Horizontal-only SafeArea: the PageView artwork behind stays
                // full-bleed; the foreground text/buttons clear the landscape
                // notch. Vertical placement is handled by `bottom` above.
                child: SafeArea(
                  top: false,
                  bottom: false,
                  child: Padding(
                    padding: .symmetric(
                      horizontal: isTv
                          ? TvLayoutConstants.horizontalInset
                          : isLargeScreen
                          ? 40
                          : 24,
                    ),
                    child: Align(
                      alignment: alignLeft ? Alignment.centerLeft : Alignment.center,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                          maxWidth: isTv ? TvLayoutConstants.heroContentMaxWidth : double.infinity,
                        ),
                        child: Column(
                          crossAxisAlignment: alignLeft ? CrossAxisAlignment.start : CrossAxisAlignment.center,
                          mainAxisSize: .min,
                          children: [
                            // Show logo, falling back to the name/title. The
                            // logo keeps its slot; the title gets a wider one.
                            LayoutBuilder(
                              builder: (context, constraints) => ClearLogoImage(
                                client: heroClient,
                                logoPath: heroItem.clearLogoPath,
                                width: math.min(heroLogoWidth, constraints.maxWidth),
                                height: heroLogoHeight,
                                fallbackWidth: ClearLogoImage.fallbackWidthFor(
                                  logoWidth: heroLogoWidth,
                                  available: constraints.maxWidth,
                                ),
                                alignment: alignLeft ? Alignment.bottomLeft : Alignment.bottomCenter,
                                // The hero scrim washes artwork toward the scaffold
                                // background; light themes recolor light-toned logos.
                                logoToneTarget: logoToneTargetFor(
                                  surface: theme.scaffoldBackgroundColor,
                                  foreground: colorScheme.onSurface,
                                ),
                                fallbackBuilder: (context) => FittingTitleText(
                                  showName,
                                  style: heroTitleStyle,
                                  textAlign: alignLeft ? TextAlign.left : TextAlign.center,
                                  alignment: alignLeft ? Alignment.centerLeft : Alignment.center,
                                ),
                              ),
                            ),

                            const SizedBox(height: 16),
                            HeroMetadataBadges(
                              item: heroItem,
                              foreground: colorScheme.onSurface,
                              alignment: alignLeft ? WrapAlignment.start : WrapAlignment.center,
                              fontSize: isTv ? 16 : 12,
                            ),

                            if (!alignLeft) ...[const SizedBox(height: 20), _buildSmartPlayButton(heroItem)],

                            if (heroItem.summary != null && !shouldHideSpoiler) ...[
                              const SizedBox(height: 12),
                              RichText(
                                maxLines: isTv ? 3 : 2,
                                overflow: .ellipsis,
                                textAlign: alignLeft ? TextAlign.left : TextAlign.center,
                                text: TextSpan(
                                  style: TextStyle(
                                    color: colorScheme.onSurface.withValues(alpha: 0.7),
                                    fontSize: isTv ? 18 : 14,
                                    height: isTv ? 1.45 : 1.4,
                                  ),
                                  children: [
                                    if (isEpisode && heroItem.parentIndex != null && heroItem.index != null)
                                      TextSpan(
                                        text: 'S${heroItem.parentIndex}, E${heroItem.index}: ',
                                        style: TextStyle(fontWeight: .bold, color: colorScheme.onSurface),
                                      ),
                                    TextSpan(
                                      text: heroItem.summary?.isNotEmpty == true
                                          ? heroItem.summary!
                                          : t.messages.noDescriptionAvailable,
                                    ),
                                  ],
                                ),
                              ),
                            ] else if (shouldHideSpoiler &&
                                isEpisode &&
                                heroItem.parentIndex != null &&
                                heroItem.index != null) ...[
                              const SizedBox(height: 12),
                              Text(
                                'S${heroItem.parentIndex}, E${heroItem.index}: ${heroItem.title}',
                                maxLines: 2,
                                overflow: .ellipsis,
                                textAlign: alignLeft ? TextAlign.left : TextAlign.center,
                                style: TextStyle(
                                  color: colorScheme.onSurface.withValues(alpha: 0.7),
                                  fontSize: isTv ? 18 : 14,
                                  height: isTv ? 1.45 : 1.4,
                                ),
                              ),
                            ],

                            if (alignLeft) ...[SizedBox(height: isTv ? 28 : 20), _buildSmartPlayButton(heroItem)],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSmartPlayButton(MediaItem rawHeroItem) {
    return Builder(
      builder: (context) {
        final item = context.withFreshWatchState(rawHeroItem);
        final isTv = PlatformDetector.isTV();
        return ListenableBuilder(
          listenable: _heroFocusNode,
          builder: (context, _) => HomeHeroPrimaryButton(
            item: item,
            busy: _heroNavigationPending,
            isTv: isTv,
            showFocus: isTv && _heroFocusNode.hasFocus && InputModeTracker.isKeyboardMode(context),
            onPlay: () => _openHero(item, play: true),
            onDetails: () => _openHero(item),
          ),
        );
      },
    );
  }
}
