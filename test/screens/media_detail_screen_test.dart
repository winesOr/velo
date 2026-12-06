import 'package:plezy/widgets/media_context_menu.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:cached_network_image_ce/cached_network_image.dart' show CachedNetworkImageProvider;
import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:plezy/media/ids.dart';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:plezy/database/app_database.dart';
import 'package:plezy/focus/focusable_action_bar.dart';
import 'package:plezy/focus/input_mode_tracker.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/media/library_query.dart';
import 'package:plezy/media/library_change_event.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_file_info.dart';
import 'package:plezy/media/media_hub.dart';
import 'package:plezy/media/media_item.dart';
import 'package:plezy/media/media_kind.dart';
import 'package:plezy/media/media_part.dart';
import 'package:plezy/media/media_rating.dart';
import 'package:plezy/widgets/media_format_badge.dart';
import 'package:plezy/widgets/media_ratings_strip.dart';
import 'package:plezy/widgets/cast_member_strip.dart';
import 'package:plezy/media/media_role.dart';
import 'package:plezy/media/media_stream.dart';
import 'package:plezy/media/media_version.dart';
import 'package:plezy/media/media_source_info.dart';
import 'package:plezy/media/media_server_client.dart';
import 'package:plezy/media/server_capabilities.dart';
import 'package:plezy/mixins/deletion_aware.dart';
import 'package:plezy/providers/download_provider.dart';
import 'package:plezy/providers/multi_server_provider.dart';
import 'package:plezy/providers/watch_state_store.dart';
import 'package:plezy/screens/media_detail_screen.dart';
import 'package:plezy/screens/media_detail_loading_skeleton.dart';
import 'package:plezy/models/download_models.dart';
import 'package:plezy/navigation/profile_navigation_scope.dart';
import 'package:plezy/navigation/home_theme.dart';
import 'package:plezy/services/plex_mappers.dart';

import '../test_helpers/download_fixtures.dart';
import '../test_helpers/io_fakes.dart';
import '../test_helpers/paged_fakes.dart';
import 'package:plezy/services/download_manager_service.dart';
import 'package:plezy/services/download_storage_service.dart';
import 'package:plezy/services/jellyfin_api_cache.dart';
import 'package:plezy/services/image_cache_service.dart';
import 'package:plezy/services/multi_server_manager.dart';
import 'package:plezy/services/offline_watch_sync_service.dart';
import 'package:plezy/services/plex_api_cache.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/services/trackers/mdblist/mdblist_client.dart';
import 'package:plezy/services/trackers/tracker_session.dart';
import 'package:plezy/theme/mono_theme.dart';
import 'package:plezy/utils/ambient_palette_extractor.dart';
import 'package:plezy/utils/layout_constants.dart';
import 'package:plezy/utils/media_quality_labels.dart';
import 'package:plezy/utils/media_server_http_client.dart';
import 'package:plezy/utils/platform_detector.dart';
import 'package:plezy/utils/watch_state_notifier.dart';
import 'package:plezy/utils/deletion_notifier.dart';
import 'package:plezy/utils/library_content_notifier.dart';
import 'package:plezy/utils/video_player_navigation.dart';
import 'package:plezy/widgets/collapsible_text.dart';
import 'package:plezy/widgets/cycling_media_backdrop.dart';
import 'package:plezy/widgets/episode_card.dart';
import 'package:plezy/widgets/detail_action_icon.dart';
import 'package:plezy/utils/episode_titles.dart';
import 'package:plezy/widgets/backend_badge.dart';
import 'package:plezy/widgets/app_select_field.dart';
import 'package:plezy/widgets/app_glass_surface.dart';
import 'package:plezy/widgets/ambient_skeleton.dart';
import 'package:plezy/screens/video_player_screen.dart';
import 'package:plezy/screens/media_detail/episode_rail.dart';
import 'package:plezy/focus/focusable_wrapper.dart';
import 'package:plezy/widgets/media_card.dart';
import 'package:plezy/widgets/media_details_sheet.dart';
import 'package:plezy/widgets/media_detail_technical_info.dart';
import 'package:plezy/providers/trackers_provider.dart';
import 'package:provider/provider.dart';

import '../test_helpers/prefs.dart';
import '../test_helpers/tablet_screenshots.dart';
import '../test_helpers/preview_fonts.dart';
import '../test_helpers/profile_navigation.dart';
import '../test_helpers/profile_stack.dart';
import 'package:plezy/profiles/active_profile_provider.dart';
import '../test_helpers/media_items.dart';
import '../test_helpers/multi_server_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    TvDetectionService.debugSetAppleTVOverride(true);
    LocaleSettings.setLocaleSync(AppLocale.en);
  });

  tearDown(() {
    TvDetectionService.debugSetAppleTVOverride(null);
  });

  testWidgets('TV detail keeps natural title size and wraps within a scrollable foreground', (tester) async {
    await SettingsService.getInstance();
    tester.view.physicalSize = const Size(800, 480);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const title = 'The Surprisingly Long Movie Title That Needs Two Whole Lines';
    final movie = testMediaItem(
      id: 'movie_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.movie,
      title: title,
      summary: 'A compact viewport scrolls natural title and information instead of shrinking the text.',
    );

    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: monoTheme(dark: true),
          home: withProfileNavigationScope(child: MediaDetailScreen(metadata: movie)),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();

    final titleText = tester.widget<Text>(find.text(title));
    final baseFontSize = 34 * TvLayoutConstants.scaleForSize(const Size(800, 480));
    expect(titleText.style?.fontSize, baseFontSize);
    expect(titleText.maxLines, isNull);
    expect(find.byKey(const ValueKey('tv_detail_content_scroll')), findsOneWidget);
    expect(tester.getRect(find.text(title)).right, lessThanOrEqualTo(800));
    expect(tester.takeException(), isNull);
  });

  testWidgets('TV detail exposes hero information as one semantic node', (tester) async {
    final semantics = tester.ensureSemantics();
    await SettingsService.getInstance();
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final movie = testMediaItem(
      id: 'semantic_movie',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.movie,
      title: 'Semantic Movie',
      summary: 'One concise detail announcement.',
      year: 2025,
      genres: ['Drama', 'Mystery'],
    );

    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: monoTheme(dark: true),
          home: withProfileNavigationScope(child: MediaDetailScreen(metadata: movie)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final information = find.bySemanticsIdentifier('tv_detail_information');
    expect(information, findsOneWidget);
    final node = tester.getSemantics(information);
    expect(node.label, contains('Semantic Movie'));
    // The year follows the title directly: the line leads with it instead of
    // the redundant "Movie" type label.
    expect(node.label, contains('Semantic Movie, 2025'));
    expect(node.label, contains('Drama, Mystery'));
    expect(node.label, contains('One concise detail announcement.'));
    // The block is activatable: select/tap opens the full details sheet
    // showing everything the fitted line and truncated summary omit (#2042).
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isTrue);
    expect(tester.widget<Semantics>(information).properties.onTap, isNotNull);

    // Visual content and the separate action row remain present.
    expect(find.text('Semantic Movie'), findsOneWidget);
    expect(find.text('One concise detail announcement.'), findsNothing);
    expect(find.byType(FocusableActionBar), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('TV detail hero info block opens the full details sheet on select', (tester) async {
    await SettingsService.getInstance();
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const summary =
        'A cybersecurity expert becomes a whistleblower after uncovering secrets about aliens, putting him on '
        'the run from a corporation. Meanwhile, a meteorologist tracks a storm that never ends, and every '
        'agency denies any connection between the two events.';
    const movie = MediaItem.plex(
      id: 'movie_details_sheet',
      kind: MediaKind.movie,
      title: 'Disclosure Day',
      summary: summary,
      year: 2026,
      contentRating: 'PG-13',
      durationMs: 8700000,
      genres: ['Science Fiction', 'Mystery', 'Action'],
      ratings: [
        MediaRatingSource(source: 'rottenTomatoesCritic', value: 8.0),
        MediaRatingSource(source: 'rottenTomatoesAudience', value: 6.9),
        MediaRatingSource(source: 'imdb', value: 7.4),
      ],
    );

    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: monoTheme(dark: true),
          home: withProfileNavigationScope(child: MediaDetailScreen(metadata: movie)),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // No connected server means unavailable options, never a perpetual
    // background spinner while the details sheet is open.
    expect(tester.widget<AppSelectField<String>>(find.byKey(const ValueKey('detail_source_version'))).busy, isFalse);
    expect(find.byKey(const ValueKey('detail_audio_selector')), findsNothing);
    expect(find.byKey(const ValueKey('detail_subtitle_selector')), findsNothing);

    // The external scores sit below the actions, so UP reaches the information block directly.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_detail_info');

    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();

    final sheet = find.byType(MediaDetailsSheet);
    expect(sheet, findsOneWidget);
    // Full description, not the hero's line-capped copy.
    final sheetSummary = tester.widget<Text>(find.descendant(of: sheet, matching: find.text(summary)));
    expect(sheetSummary.maxLines, isNull);
    // Every rating badge and metadata field the fitted hero line may shed.
    expect(find.descendant(of: sheet, matching: find.text('80%')), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text('69%')), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text('7.4')), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.textContaining('2026  •  PG-13  •  2h 25min')), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.text('Science Fiction  •  Mystery  •  Action')), findsOneWidget);

    // D-pad back closes the sheet and restores focus to the hero block.
    await tester.sendKeyEvent(LogicalKeyboardKey.gameButtonB);
    await tester.pumpAndSettle();
    expect(find.byType(MediaDetailsSheet), findsNothing);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_detail_info');
  });

  testWidgets('TV detail reveals without waiting for directional input', (tester) async {
    await SettingsService.getInstance();

    final movie = testMediaItem(
      id: 'movie_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.movie,
      title: 'Idle Reveal Movie',
      summary: 'The detail foreground should appear without needing a D-pad frame.',
    );

    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: monoTheme(dark: true),
          home: withProfileNavigationScope(child: MediaDetailScreen(metadata: movie)),
        ),
      ),
    );

    final revealGate = find.byWidgetPredicate(
      (widget) => widget is AnimatedOpacity && widget.duration == const Duration(milliseconds: 160),
      description: 'TV detail reveal AnimatedOpacity',
    );
    expect(revealGate, findsOneWidget);
    expect(tester.widget<AnimatedOpacity>(revealGate).opacity, 0);

    await tester.pump();

    expect(tester.widget<AnimatedOpacity>(revealGate).opacity, 1);
  });

  testWidgets('TV detail shows independent source-labeled ratings', (tester) async {
    final semantics = tester.ensureSemantics();
    await SettingsService.getInstance();
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const movie = MediaItem.plex(
      id: 'movie_1',
      kind: MediaKind.movie,
      title: 'Multi Source Movie',
      summary: 'The TV detail metadata line should badge each attributed score.',
      rating: 6.2,
      ratings: [
        MediaRatingSource(source: 'rottenTomatoesCritic', value: 6.2),
        MediaRatingSource(source: 'rottenTomatoesAudience', value: 8.7),
        MediaRatingSource(source: 'imdb', value: 7.4),
      ],
    );

    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: monoTheme(dark: true),
          home: withProfileNavigationScope(child: MediaDetailScreen(metadata: movie)),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('62%'), findsOneWidget);
    expect(find.text('87%'), findsOneWidget);
    expect(find.text('7.4'), findsOneWidget);
    expect(find.byType(MediaRatingsStrip), findsOneWidget);
    expect(find.bySemanticsLabel('${t.common.ratingSource.rottenTomatoesCritic} 62%'), findsOneWidget);
    expect(find.bySemanticsLabel('${t.common.ratingSource.rottenTomatoesAudience} 87%'), findsOneWidget);
    expect(find.bySemanticsLabel('${t.common.ratingSource.imdb} 7.4'), findsOneWidget);
    expect(find.textContaining('★ 6.2', findRichText: true), findsNothing);
    // The redundant type label no longer opens the line.
    expect(find.text('Movie'), findsNothing);
    semantics.dispose();
  });

  testWidgets('TV detail independent ratings still render a single available score', (tester) async {
    final semantics = tester.ensureSemantics();
    await SettingsService.getInstance();
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // What a hub listing yields when the server sent only the audience scalar.
    const movie = MediaItem.plex(
      id: 'movie_1',
      kind: MediaKind.movie,
      title: 'Audience Rating Movie',
      summary: 'The TV detail metadata line should use the available audience source badge.',
      ratings: [MediaRatingSource(source: 'rottenTomatoesAudience', value: 8.7)],
    );

    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: monoTheme(dark: true),
          home: withProfileNavigationScope(child: MediaDetailScreen(metadata: movie)),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('87%'), findsOneWidget);
    expect(find.byType(MediaRatingsStrip), findsOneWidget);
    expect(find.bySemanticsLabel('${t.common.ratingSource.rottenTomatoesAudience} 87%'), findsOneWidget);
    semantics.dispose();
  });

  testWidgets('TV detail metadata line keeps quality labels for the sheet and every field on screen', (tester) async {
    await SettingsService.getInstance();
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // The #1893 shape: a Plex detail response with all four attributed scores
    // used to push the quality labels past the right edge of the line.
    final movie = MediaItem.plex(
      id: 'movie_1',
      serverId: ServerId('server_1'),
      kind: MediaKind.movie,
      title: 'Quality Movie',
      summary: 'The quality labels stay visible next to the scores.',
      year: 2017,
      genres: const ['Drama', 'Mystery'],
      contentRating: 'PG-13',
      durationMs: 6360000,
      mediaVersions: const [
        MediaVersion(
          id: 'v1',
          videoResolution: '1080',
          parts: [
            MediaPart(
              id: 'v1-part',
              streams: [
                MediaStream(
                  id: 'video',
                  kind: MediaStreamKind.video,
                  codec: 'hevc',
                  hdr: true,
                  hdr10Plus: true,
                  dolbyVision: true,
                  dolbyVisionProfile: 8,
                ),
                MediaStream(
                  id: 'audio',
                  kind: MediaStreamKind.audio,
                  codec: 'truehd',
                  displayTitle: 'Dolby Atmos',
                  channels: 8,
                ),
              ],
            ),
          ],
        ),
      ],
      ratings: const [
        MediaRatingSource(source: 'rottenTomatoesCritic', value: 9.2),
        MediaRatingSource(source: 'rottenTomatoesAudience', value: 8.1),
        MediaRatingSource(source: 'imdb', value: 7.4),
        MediaRatingSource(source: 'tmdb', value: 6.4),
      ],
    );

    final client = _FakeMediaServerClient(
      show: movie,
      childrenByParent: {},
      fileInfo: const MediaFileInfo(
        versions: [MediaFileVersion(id: 'v1', videoResolutionLabel: '1080', videoCodec: 'h264')],
      ),
      mediaSourcesById: {
        movie.id: MediaSourceInfo(
          videoUrl: '',
          audioTracks: [],
          subtitleTracks: [],
          chapters: [],
          mediaSourceId: 'v1',
          mediaIndex: 0,
        ),
      },
    );
    client.pendingExtras = Future.value([
      testMediaItem(
        id: 'quality-trailer',
        backend: MediaBackend.plex,
        kind: MediaKind.clip,
        title: 'Quality Movie Trailer',
        raw: {'ExtraType': 'Trailer'},
      ),
      testMediaItem(
        id: 'quality-behind-scenes',
        backend: MediaBackend.plex,
        kind: MediaKind.clip,
        title: 'Making Quality Movie',
        raw: {'ExtraType': 'BehindTheScenes'},
      ),
    ]);
    final provider = testMultiServer(clients: [client]).provider;

    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: monoTheme(dark: true),
          home: ChangeNotifierProvider<MultiServerProvider>.value(
            value: provider,
            child: withProfileNavigationScope(child: MediaDetailScreen(metadata: movie)),
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();

    // Year opens the line; the type label is gone.
    expect(find.text('Movie'), findsNothing);
    expect(tester.widget<Text>(find.byKey(const ValueKey('detail_plain_metadata'))).data, startsWith('2017'));
    final information = find.byKey(const ValueKey('tv_detail_information_semantics'));
    final formatBadges = find.descendant(of: information, matching: find.byType(MediaFormatBadge));
    expect(formatBadges, findsNWidgets(3));
    expect(tester.widgetList<MediaFormatBadge>(formatBadges).map((badge) => badge.format), [
      MediaFormat.dolbyVision,
      MediaFormat.hdr10Plus,
      MediaFormat.dolbyAtmos,
    ]);
    final resolutionBadge = find.descendant(of: information, matching: find.byType(MediaResolutionBadge));
    expect(resolutionBadge, findsOneWidget);
    expect(tester.widget<MediaResolutionBadge>(resolutionBadge).label.toLowerCase(), '1080p');
    expect(tester.getBottomRight(resolutionBadge).dx, lessThanOrEqualTo(1280));
    final resolutionRect = tester.getRect(resolutionBadge);
    final firstFormatRect = tester.getRect(formatBadges.first);
    expect(firstFormatRect.left, greaterThan(resolutionRect.right));
    expect(firstFormatRect.center.dy, closeTo(resolutionRect.center.dy, 1));
    expect(
      find.descendant(of: find.byKey(const ValueKey('detail_source_version')), matching: find.textContaining('1080p')),
      findsOneWidget,
    );

    // The hero has two plain metadata lines; certification stays in details.
    expect(find.text('PG-13'), findsNothing);
    final secondary = find.byKey(const ValueKey('detail_secondary_metadata'));
    expect(tester.widget<Text>(secondary).data, '1h 46min · HEVC · DV P8 · TrueHD 7.1');
    expect(tester.getTopLeft(secondary).dy, greaterThanOrEqualTo(resolutionRect.bottom));
    expect(tester.widget<Text>(secondary).data!.toLowerCase(), isNot(contains('1080p')));
    expect(tester.getBottomRight(secondary).dx, lessThanOrEqualTo(1280));

    // The test font's 1 em/char advance roughly doubles text width, so at this
    // viewport most of the ratings slot legitimately gives way — shed as the
    // least useful part instead of shoving the quality label off the line. Any
    // score that does fit must sit fully on screen, never past the right edge.
    for (final rating in find.byType(SvgPicture).evaluate()) {
      expect(tester.getBottomRight(find.byWidget(rating.widget)).dx, lessThanOrEqualTo(1280));
    }

    // With neither cast nor episodes, the version field still reaches genres
    // and genres return to Play rather than cycling back into themselves.
    final versionFocus = tester
        .widget<AppSelectField<String>>(find.byKey(const ValueKey('detail_source_version')))
        .focusNode!;
    versionFocus.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final genresFocus = tester
        .widget<Focus>(
          find.byWidgetPredicate((widget) => widget is Focus && widget.focusNode?.debugLabel == 'detail_genres'),
        )
        .focusNode!;
    expect(genresFocus.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'play_button');

    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'detail_rating_source');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'play_button');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_detail_info');
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(MediaDetailsSheet), findsOneWidget);
    expect(find.descendant(of: find.byType(MediaDetailsSheet), matching: find.textContaining('1080p')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await _openTvMoreActions(tester);
    expect(find.text(t.tooltips.playTrailer), findsOneWidget);
    expect(find.text(t.discover.extras), findsOneWidget);
    await tester.tap(find.text(t.discover.extras));
    await tester.pumpAndSettle();
    expect(find.text('Making Quality Movie'), findsOneWidget);
    expect(find.text('Quality Movie Trailer'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await _openTvMoreActions(tester);
    await tester.tap(find.text(t.explore.detail.viewMediaInfo));
    await tester.pumpAndSettle();
    expect(find.byType(MediaDetailTechnicalInfo), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'detail_technical_video');
    expect(tester.takeException(), isNull, reason: 'the page owns the only technical-info GlobalKey');
  });

  testWidgets('TV detail defaults to first regular season when specials precede it', (tester) async {
    await SettingsService.getInstance();

    final show = testMediaItem(
      id: 'show_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.show,
      title: 'The Show',
      serverId: 'server_1',
      serverName: 'Server',
    );
    final specials = testMediaItem(
      id: 'season_0',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.season,
      title: 'Specials',
      index: 0,
      parentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final season1 = testMediaItem(
      id: 'season_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.season,
      title: 'Season 1',
      index: 1,
      parentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final specialEpisode = testMediaItem(
      id: 'episode_special_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.episode,
      title: 'Special 1',
      index: 1,
      parentId: specials.id,
      parentIndex: specials.index,
      grandparentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final episode1 = testMediaItem(
      id: 'episode_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.episode,
      title: 'Episode 1',
      index: 1,
      parentId: season1.id,
      parentIndex: season1.index,
      grandparentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );

    final descendantsCompleter = Completer<List<MediaItem>>();
    final client = _FakeMediaServerClient(
      show: show,
      childrenByParent: {
        show.id: [specials, season1],
        specials.id: [specialEpisode],
        season1.id: [episode1],
      },
      pendingPlayableDescendants: descendantsCompleter.future,
    );
    final provider = testMultiServer(clients: [client]).provider;

    await tester.pumpWidget(
      TranslationProvider(
        child: ChangeNotifierProvider<MultiServerProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: monoTheme(dark: true),
            home: withProfileNavigationScope(
              child: SizedBox(width: 1280, height: 720, child: MediaDetailScreen(metadata: show)),
            ),
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('Season 1'), findsOneWidget);
    expect(find.text('Specials'), findsNothing);
    expect(find.text('${t.common.play} ${t.common.episodeNumber(number: 1)}'), findsOneWidget);
  });

  testWidgets('TV detail season dropdown retains each season and its options path', (tester) async {
    await SettingsService.getInstance();
    final stack = await ProfileStack.create(withStorage: false);
    addTearDown(stack.dispose);

    final show = testMediaItem(
      id: 'show_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.show,
      title: 'The Show',
      serverId: 'server_1',
      serverName: 'Server',
    );
    final season1 = testMediaItem(
      id: 'season_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.season,
      title: 'Season 1',
      index: 1,
      leafCount: 12,
      raw: {'Status': 'Ended'},
      parentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final season2 = testMediaItem(
      id: 'season_2',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.season,
      title: 'Season 2',
      index: 2,
      leafCount: 6,
      raw: {'Status': 'Continuing'},
      parentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final episode1 = testMediaItem(
      id: 'episode_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.episode,
      title: 'Episode 1',
      index: 1,
      parentId: season1.id,
      parentIndex: season1.index,
      grandparentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final episode2 = testMediaItem(
      id: 'episode_2',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.episode,
      title: 'Episode 2',
      index: 1,
      parentId: season2.id,
      parentIndex: season2.index,
      grandparentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );

    final client = _FakeMediaServerClient(
      show: show,
      childrenByParent: {
        show.id: [season1, season2],
        season1.id: [episode1],
        season2.id: [episode2],
      },
    );
    final provider = testMultiServer(clients: [client]).provider;

    await tester.pumpWidget(
      TranslationProvider(
        child: MultiProvider(
          providers: [
            ChangeNotifierProvider<MultiServerProvider>.value(value: provider),
            ChangeNotifierProvider<ActiveProfileProvider>.value(value: stack.active),
          ],
          child: MaterialApp(
            theme: monoTheme(dark: true),
            home: withProfileNavigationScope(
              child: SizedBox(width: 1280, height: 720, child: MediaDetailScreen(metadata: show)),
            ),
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // The selected season is the compact dropdown; each season remains
    // reachable inside the sheet, including its long-press options path.
    await _openTvSeasonPicker(tester);
    expect(find.text('Season 1'), findsNWidgets(2));
    expect(find.text('Season 2'), findsOneWidget);
    expect(find.text(t.detailPlayback.episodesCompleted(n: 12)), findsOneWidget);
    expect(find.text(t.detailPlayback.episodesAvailable(n: 6)), findsOneWidget);
    expect(find.text(t.detailPlayback.episodesAvailable(n: 12)), findsNothing);
    final second = find.ancestor(of: find.text('Season 2'), matching: find.byType(FocusableWrapper)).first;
    expect(tester.widget<FocusableWrapper>(second).onLongPress, isNotNull);
    expect(tester.widget<FocusableWrapper>(second).enableLongPress, isTrue);
    final secondFocus = tester
        .widget<Focus>(find.descendant(of: second, matching: find.byType(Focus)).first)
        .focusNode!;
    secondFocus.requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text(t.mediaMenu.markAsWatched), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Season 2'));
    await tester.pumpAndSettle();
    expect(find.text('Season 2'), findsOneWidget);
    expect(find.byType(DetailEpisodeRail), findsOneWidget);
    expect(find.text('1–6'), findsOneWidget);
  });
  testWidgets('TV shows public scores without moving focus while metadata and supplemental rows load', (tester) async {
    await SettingsService.getInstance();
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final row = testMediaItem(
      id: 'rated-movie',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.movie,
      title: 'Rated Movie',
      serverId: 'server_1',
    ).copyWith(ratings: const [MediaRatingSource(source: 'imdb', value: 8.1)], userRating: 9.9);
    final detail = row.copyWith(ratings: const [MediaRatingSource(source: 'audience', value: 7.2)]);
    final related = Completer<List<MediaHub>>();
    final client = _FakeMediaServerClient(show: detail, childrenByParent: {})
      ..metadataGate = Completer<void>()
      ..pendingRelated = related.future;
    final provider = testMultiServer(clients: [client]).provider;
    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: monoTheme(dark: true),
          home: ChangeNotifierProvider<MultiServerProvider>.value(
            value: provider,
            child: withProfileNavigationScope(child: MediaDetailScreen(metadata: row)),
          ),
        ),
      ),
    );
    await tester.pump();
    final preview = find.byKey(const ValueKey('tv_detail_loading_scores'));
    Finder previewText(String text) => find.descendant(of: preview, matching: find.textContaining(text));
    void expectReadOnlyPreview() {
      expect(previewText('IMDb 8.1').hitTestable(), findsOneWidget);
      expect(previewText('9.9'), findsNothing);
      expect(find.descendant(of: preview, matching: find.byType(Focus)), findsNothing);
      expect(tester.widget<AnimatedOpacity>(find.byKey(tvDetailRevealGateKey)).opacity, 0);
      expect(FocusManager.instance.primaryFocus?.debugLabel, isNot('play_button'));
    }

    expectReadOnlyPreview();
    client.metadataGate!.complete();
    await tester.pump();
    await tester.pump();
    expectReadOnlyPreview();
    expect(previewText('7.2'), findsOneWidget);
    related.complete(const []);
    await tester.pumpAndSettle();
    expect(preview, findsNothing);
    expect(tester.widget<AnimatedOpacity>(find.byKey(tvDetailRevealGateKey)).opacity, 1);
    expect(find.descendant(of: find.byType(MediaRatingsStrip), matching: find.text('8.1')), findsOneWidget);
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'play_button');
  });

  testWidgets('TV detail reveal still waits for the supplemental sections', (tester) async {
    // Counterpart to the test above: the early paint does NOT move the TV
    // reveal. `_isTvDetailReadyToReveal` additionally requires extras, related
    // hubs, seasons and the first episode page, and those deliberately start
    // only once the on-deck lookup settles — starting them at the early paint
    // measured worse, because they contend with it rather than overlap.
    // Pinned so the phone/desktop win is never restated as an all-platform one.
    await SettingsService.getInstance();
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final show = testMediaItem(
      id: 'show_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.show,
      title: 'The Show',
      serverId: 'server_1',
      serverName: 'Server',
    );
    final season1 = testMediaItem(
      id: 'season_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.season,
      title: 'Season 1',
      index: 1,
      parentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final episode1 = testMediaItem(
      id: 'episode_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.episode,
      title: 'Episode 1',
      index: 1,
      parentIndex: season1.index,
      parentId: season1.id,
      grandparentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );

    final client = _FakeMediaServerClient(
      show: show,
      childrenByParent: {
        show.id: [season1],
        season1.id: [episode1],
      },
    )..onDeckGate = Completer<void>();
    final provider = testMultiServer(clients: [client]).provider;

    await tester.pumpWidget(
      TranslationProvider(
        child: ChangeNotifierProvider<MultiServerProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: monoTheme(dark: true),
            home: withProfileNavigationScope(
              child: SizedBox(width: 1280, height: 720, child: MediaDetailScreen(metadata: show)),
            ),
          ),
        ),
      ),
    );

    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 200));

    // Target the reveal gate specifically: the detail tree also builds a
    // scroll-linked app-bar scrim whose opacity is 0 at rest, so matching on
    // AnimatedOpacity by type would pass no matter what the gate does.
    double revealOpacity() => tester.widget<AnimatedOpacity>(find.byKey(tvDetailRevealGateKey)).opacity;

    // The item was published early and the metadata phase is over...
    expect(client.earlyPaints, hasLength(1));
    expect(find.byType(CircularProgressIndicator), findsNothing);
    // ...yet TV shows nothing but the backdrop, because the reveal gate also
    // waits on extras, related hubs, seasons and the first episode page — none
    // of which have started, since they run after the on-deck lookup settles.
    expect(revealOpacity(), 0, reason: 'the early paint must not be claimed as a TV win');

    // Let the held lookup finish so teardown is not left holding a suspended
    // future and a client mid-request.
    client.onDeckGate!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  });

  testWidgets('TV detail title uses the accessible page foreground in light appearance', (tester) async {
    await SettingsService.getInstance();
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    const summary = 'Light theme detail text should stay readable.';
    final movie = testMediaItem(
      id: 'movie_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.movie,
      title: 'Readable Movie',
      summary: summary,
    );
    final theme = monoTheme(dark: false);

    await tester.pumpWidget(
      TranslationProvider(
        child: MaterialApp(
          theme: theme,
          home: withProfileNavigationScope(child: MediaDetailScreen(metadata: movie)),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text(summary), findsNothing);
    final title = find.byKey(const ValueKey('detail_natural_title'));
    final summaryText = tester.widget<Text>(title);
    final summaryContext = tester.element(title);
    final foreground = Theme.of(summaryContext).colorScheme.onSurface;
    expect(summaryText.style?.color, foreground);
    final ink = foreground.computeLuminance();
    final surface = HomeThemeScope.colorOf(summaryContext).computeLuminance();
    final contrast = ink > surface ? (ink + .05) / (surface + .05) : (surface + .05) / (ink + .05);
    expect(contrast, greaterThanOrEqualTo(4.5));
  });

  testWidgets('TV detail season picker lists every season and prefetches adjacent first page', (tester) async {
    await SettingsService.getInstance();

    final show = testMediaItem(
      id: 'show_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.show,
      title: 'The Show',
      serverId: 'server_1',
      serverName: 'Server',
    );
    final season1 = testMediaItem(
      id: 'season_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.season,
      title: 'Season 1',
      index: 1,
      parentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final season2 = testMediaItem(
      id: 'season_2',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.season,
      title: 'Season 2',
      index: 2,
      parentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final episode1 = testMediaItem(
      id: 'episode_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.episode,
      title: 'Episode 1',
      index: 1,
      parentId: season1.id,
      parentIndex: season1.index,
      grandparentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final episode2 = testMediaItem(
      id: 'episode_2',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.episode,
      title: 'Episode 2',
      index: 1,
      parentId: season2.id,
      parentIndex: season2.index,
      grandparentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );

    final client = _FakeMediaServerClient(
      show: show,
      childrenByParent: {
        show.id: [season1, season2],
        season1.id: [episode1],
        season2.id: [episode2],
      },
    );
    final provider = testMultiServer(clients: [client]).provider;

    await tester.pumpWidget(
      TranslationProvider(
        child: ChangeNotifierProvider<MultiServerProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: monoTheme(dark: true),
            home: withProfileNavigationScope(
              child: SizedBox(width: 1280, height: 720, child: MediaDetailScreen(metadata: show)),
            ),
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    // The dropdown is derived from the season list. TV warms only the
    // selected first page plus its adjacent first page, without fetching
    // later pages or walking the whole show.
    await _openTvSeasonPicker(tester);
    expect(find.text('Season 1'), findsNWidgets(2));
    expect(find.text('Season 2'), findsOneWidget);
    expect(client.childrenPageCalls.map((call) => call.parentId), containsAll([season1.id, season2.id]));
    expect(client.childrenPageCalls.every((call) => call.start == 0 && call.size == 200), isTrue);
  });

  testWidgets('TV detail keeps every season choice when a season episode load fails', (tester) async {
    await SettingsService.getInstance();

    final show = testMediaItem(
      id: 'show_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.show,
      title: 'The Show',
      serverId: 'server_1',
      serverName: 'Server',
    );
    final season1 = testMediaItem(
      id: 'season_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.season,
      title: 'Season 1',
      index: 1,
      parentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final season2 = testMediaItem(
      id: 'season_2',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.season,
      title: 'Season 2',
      index: 2,
      parentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final episode1 = testMediaItem(
      id: 'episode_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.episode,
      title: 'Episode 1',
      index: 1,
      parentId: season1.id,
      parentIndex: season1.index,
      grandparentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final episode2 = testMediaItem(
      id: 'episode_2',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.episode,
      title: 'Episode 2',
      index: 1,
      parentId: season2.id,
      parentIndex: season2.index,
      grandparentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );

    final client = _FakeMediaServerClient(
      show: show,
      childrenByParent: {
        show.id: [season1, season2],
        season1.id: [episode1],
        season2.id: [episode2],
      },
      childrenPageErrors: {season1.id: Exception('season cache failed')},
    );
    final provider = testMultiServer(clients: [client]).provider;

    await tester.pumpWidget(
      TranslationProvider(
        child: ChangeNotifierProvider<MultiServerProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: monoTheme(dark: true),
            home: withProfileNavigationScope(
              child: SizedBox(width: 1280, height: 720, child: MediaDetailScreen(metadata: show)),
            ),
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    await _openTvSeasonPicker(tester);
    expect(find.text('Season 1'), findsNWidgets(2));
    expect(find.text('Season 2'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text(t.messages.episodesLoadFailed), findsOneWidget);
    client.childrenPageErrors.clear();
    final retry = find.widgetWithText(FilledButton, t.common.retry);
    await _revealTvSection(tester, retry);
    await tester.tap(retry);
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey('detail_episode_${episode1.id}')), findsOneWidget);
    expect(client.childrenPageCalls.where((call) => call.parentId == season1.id), hasLength(2));
  });

  testWidgets('TV detail completes adjacent prefetch after focus moves to that season', (tester) async {
    await SettingsService.getInstance();

    final show = testMediaItem(
      id: 'show_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.show,
      title: 'The Show',
      serverId: 'server_1',
      serverName: 'Server',
    );
    final season1 = testMediaItem(
      id: 'season_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.season,
      title: 'Season 1',
      index: 1,
      parentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final season2 = testMediaItem(
      id: 'season_2',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.season,
      title: 'Season 2',
      index: 2,
      parentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final episode1 = testMediaItem(
      id: 'episode_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.episode,
      title: 'Episode 1',
      index: 1,
      parentId: season1.id,
      parentIndex: season1.index,
      grandparentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final episode2 = testMediaItem(
      id: 'episode_2',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.episode,
      title: 'Episode 2',
      index: 1,
      parentId: season2.id,
      parentIndex: season2.index,
      grandparentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final season2Completer = Completer<List<MediaItem>>();
    final client = _FakeMediaServerClient(
      show: show,
      childrenByParent: {
        show.id: [season1, season2],
        season1.id: [episode1],
      },
      childrenPageFutures: {season2.id: season2Completer.future},
    );
    final provider = testMultiServer(clients: [client]).provider;

    await tester.pumpWidget(
      TranslationProvider(
        child: ChangeNotifierProvider<MultiServerProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: monoTheme(dark: true),
            home: withProfileNavigationScope(
              child: SizedBox(width: 1280, height: 720, child: MediaDetailScreen(metadata: show)),
            ),
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await _openTvSeasonPicker(tester);
    await tester.tap(find.text('Season 2'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(ValueKey('detail_episode_${episode2.id}')), findsNothing);

    season2Completer.complete([episode2]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    await _revealTvSection(tester, find.byKey(ValueKey('detail_episode_${episode2.id}')));
    expect(find.byKey(ValueKey('detail_episode_${episode2.id}')), findsOneWidget);
  });

  testWidgets('TV detail cards select Play explicitly while hero information stays at show level', (tester) async {
    final semantics = tester.ensureSemantics();
    await SettingsService.getInstance();
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final show = testMediaItem(
      id: 'show_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.show,
      title: 'The Show',
      summary: 'The show summary.',
      genres: ['Drama', 'Mystery'],
      serverId: 'server_1',
      serverName: 'Server',
    );
    final season = testMediaItem(
      id: 'season_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.season,
      title: 'Season 1',
      index: 1,
      parentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final episode = testMediaItem(
      id: 'episode_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.episode,
      title: 'The One Where the Title Matters',
      summary: 'The episode summary.',
      index: 1,
      durationMs: 1380000,
      parentId: season.id,
      parentIndex: season.index,
      grandparentId: show.id,
      grandparentTitle: show.title,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final episode2 = testMediaItem(
      id: 'episode_2',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.episode,
      title: 'The One After',
      index: 2,
      durationMs: 1500000,
      parentId: season.id,
      parentIndex: season.index,
      grandparentId: show.id,
      grandparentTitle: show.title,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final client = _FakeMediaServerClient(
      show: show,
      childrenByParent: {
        show.id: [season],
        season.id: [episode, episode2],
      },
    );
    final provider = testMultiServer(clients: [client]).provider;

    await tester.pumpWidget(
      TranslationProvider(
        child: ChangeNotifierProvider<MultiServerProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: monoTheme(dark: true),
            home: InputModeTracker(
              child: withProfileNavigationScope(
                child: SizedBox(width: 1280, height: 720, child: MediaDetailScreen(metadata: show)),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    await _focusTvEpisode(tester, episode.id);
    final information = find.bySemanticsIdentifier('tv_detail_information');
    expect(find.byKey(const ValueKey('tv_detail_episode_title')), findsNothing);
    expect(find.text('The episode summary.'), findsNothing);
    expect(tester.widget<Text>(find.byKey(const ValueKey('detail_natural_title'))).data, show.title);
    expect(tester.getSemantics(information).label, contains('Drama, Mystery'));
    final cards = find.byType(DetailEpisodeRail);
    expect(find.descendant(of: cards, matching: find.text(episodeDisplayTitle(episode))), findsOneWidget);
    expect(find.descendant(of: cards, matching: find.text(episodeDisplayTitle(episode2))), findsOneWidget);
    expect(find.byKey(ValueKey('detail_episode_number_${episode.id}')), findsOneWidget);
    expect(find.text('1–2'), findsOneWidget);
    expect(find.text('${t.common.play} ${t.common.episodeNumber(number: 1)}'), findsOneWidget);

    Border? outline(MediaItem item) {
      final box = tester.widget<DecoratedBox>(find.byKey(ValueKey('detail_episode_outline_${item.id}')));
      return (box.decoration as BoxDecoration).border as Border?;
    }

    // Browsing focuses a card; Enter explicitly selects the pending target.
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('${t.common.play} ${t.common.episodeNumber(number: 1)}'), findsOneWidget);
    expect(outline(episode)!.top.width, 2, reason: 'the pending episode retains the selection frame');
    expect(outline(episode2)!.top.width, 3, reason: 'the remote focus is visible on the second thumbnail');
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('${t.common.play} ${t.common.episodeNumber(number: 2)}'), findsOneWidget);
    expect(outline(episode), isNull);
    expect(outline(episode2)!.top.width, 3);
    expect(tester.widget<Text>(find.byKey(const ValueKey('detail_natural_title'))).data, show.title);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final groups = tester.widget<Focus>(
      find.byWidgetPredicate((widget) => widget is Focus && widget.focusNode?.debugLabel == 'detail_episode_groups'),
    );
    expect(groups.focusNode!.hasFocus, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(FocusManager.instance.primaryFocus?.context?.findAncestorWidgetOfExactType<DetailEpisodeRail>(), isNotNull);
    await _openTvMoreActions(tester);
    expect(find.text(t.tooltips.shufflePlay), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    semantics.dispose();
  });

  testWidgets('TV detail hero keeps show scores when selecting episodes with their own scores', (tester) async {
    final semantics = tester.ensureSemantics();
    await SettingsService.getInstance();
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final show = testMediaItem(
      id: 'show_1',
      backend: MediaBackend.plex,
      kind: MediaKind.show,
      title: 'The Show',
      serverId: 'server_1',
      serverName: 'Server',
    ).copyWith(ratings: const [MediaRatingSource(source: 'imdb', value: 8.4)]);
    final season = testMediaItem(
      id: 'season_1',
      backend: MediaBackend.plex,
      kind: MediaKind.season,
      title: 'Season 1',
      index: 1,
      parentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    // Rail entries as a Plex children listing sends them: the scalar TMDB
    // pair only.
    MediaItem episode(String id, int index, double tmdb) =>
        testMediaItem(
          id: id,
          backend: MediaBackend.plex,
          kind: MediaKind.episode,
          title: 'Episode $index',
          index: index,
          parentId: season.id,
          parentIndex: season.index,
          grandparentId: show.id,
          grandparentTitle: show.title,
          serverId: show.serverId,
          serverName: show.serverName,
        ).copyWith(
          ratings: [MediaRatingSource(source: 'tmdb', value: tmdb)],
        );
    final client = _FakeMediaServerClient(
      show: show,
      childrenByParent: {
        show.id: [season],
        season.id: [episode('ep1', 1, 7.7), episode('ep2', 2, 7.1), episode('ep3', 3, 0).copyWith(ratings: null)],
      },
      // Episode 1's own `/library/metadata/{id}` adds the `Rating[]` array;
      // episode 2's fetch returns its listing entry unchanged.
      rawItems: {
        'ep1': {
          'ratingKey': 'ep1',
          'type': 'episode',
          'title': 'Episode 1',
          'parentRatingKey': season.id,
          'grandparentRatingKey': show.id,
          'parentIndex': 1,
          'index': 1,
          'audienceRating': 7.7,
          'audienceRatingImage': 'themoviedb://image.rating',
          'Rating': [
            {'image': 'imdb://image.rating', 'value': 7.8, 'type': 'audience'},
            {'image': 'themoviedb://image.rating', 'value': 7.7, 'type': 'audience'},
          ],
        },
      },
    );
    final provider = testMultiServer(clients: [client]).provider;

    await tester.pumpWidget(
      TranslationProvider(
        child: ChangeNotifierProvider<MultiServerProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: monoTheme(dark: true),
            home: withProfileNavigationScope(
              child: SizedBox(width: 1920, height: 1080, child: MediaDetailScreen(metadata: show)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    final information = find.bySemanticsIdentifier('tv_detail_information');
    String announced() => tester.getSemantics(information).label;

    await _focusTvEpisode(tester, 'ep1');
    expect(announced(), contains('IMDb 8.4'));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(announced(), contains('IMDb 8.4'));
    expect(find.descendant(of: find.byType(MediaRatingsStrip), matching: find.text('8.4')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    expect(find.text('${t.common.play} ${t.common.episodeNumber(number: 2)}'), findsOneWidget);
    expect(announced(), contains('IMDb 8.4'));
    expect(announced(), isNot(contains('TMDB 71%')));
    semantics.dispose();
  });

  testWidgets('TV detail action row ends with the tracks Play will use, off the focus path', (tester) async {
    await SettingsService.getInstance();
    tester.view.physicalSize = const Size(1920, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    // The episode's cached media source, as the item's own fetch leaves it:
    // Plex-selected English audio, no subtitle row selected.
    final source = MediaSourceInfo(
      videoUrl: '',
      audioTracks: [
        MediaAudioTrack(id: 101, index: 1, codec: 'truehd', languageCode: 'eng', channels: 8, selected: true),
        MediaAudioTrack(id: 102, index: 2, codec: 'aac', languageCode: 'jpn', channels: 2, selected: false),
      ],
      subtitleTracks: [
        MediaSubtitleTrack(id: 201, index: 3, codec: 'srt', languageCode: 'eng', selected: false, forced: false),
      ],
      chapters: const [],
    );
    const version = MediaVersion(id: 'v1', videoResolution: '1080', videoCodec: 'hevc');
    final show = testMediaItem(
      id: 'show_1',
      backend: MediaBackend.plex,
      kind: MediaKind.show,
      title: 'The Show',
      serverId: 'server_1',
      serverName: 'Server',
    );
    final season = testMediaItem(
      id: 'season_1',
      backend: MediaBackend.plex,
      kind: MediaKind.season,
      title: 'Season 1',
      index: 1,
      parentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final episode = testMediaItem(
      id: 'episode_1',
      backend: MediaBackend.plex,
      kind: MediaKind.episode,
      title: 'Pilot',
      index: 1,
      parentId: season.id,
      parentIndex: season.index,
      grandparentId: show.id,
      grandparentTitle: show.title,
      serverId: show.serverId,
      serverName: show.serverName,
      mediaVersions: const [version],
    );
    final client = _FakeMediaServerClient(
      show: show,
      childrenByParent: {
        show.id: [season],
        season.id: [episode],
      },
      mediaSourcesById: {episode.id: source},
    );
    final provider = testMultiServer(clients: [client]).provider;

    await tester.pumpWidget(
      TranslationProvider(
        child: ChangeNotifierProvider<MultiServerProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: monoTheme(dark: true),
            home: withProfileNavigationScope(
              child: SizedBox(width: 1920, height: 1080, child: MediaDetailScreen(metadata: show)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();
    // Past the track probe's debounce: the hero's episode is fetched and its
    // media source read from the cache.
    await tester.pump(const Duration(milliseconds: 400));

    // The row's trailing status is the player's own ladder run over the
    // source rows Play will use: Plex-selected English audio, subtitles off
    // (no row selected).
    final status = find.byKey(const ValueKey('detail_playback_tracks'));
    expect(status, findsOneWidget);
    expect(
      tester.widget<Semantics>(status).properties.label,
      'Audio & Subtitles: 1080p, HEVC, English · TrueHD · 7.1, Off',
    );
    // The test font's 1 em/char advance sheds the codec detail at this width; the
    // track itself stays.
    expect(find.textContaining('English'), findsNothing);

    final selectors = find.byKey(const ValueKey('detail_playback_selectors'));
    expect(selectors, findsOneWidget);
    expect(find.byKey(const ValueKey('detail_audio_selector')), findsNothing);
    expect(find.byKey(const ValueKey('detail_subtitle_selector')), findsNothing);
    expect(tester.takeException(), isNull);

    final watched = tester.widget<Focus>(
      find.byWidgetPredicate((widget) => widget is Focus && widget.focusNode?.debugLabel == 'detail_watched'),
    );
    watched.focusNode!.requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(FocusManager.instance.primaryFocus?.debugLabel, 'detail_watched');
    expect(
      find.byWidgetPredicate((widget) => widget is Focus && widget.focusNode?.debugLabel == 'detail_more'),
      findsOneWidget,
    );
  });

  group('saved-source detail prediction', () {
    Future<GlobalKey<NavigatorState>> pumpDetail(
      WidgetTester tester,
      _FakeMediaServerClient client, {
      DownloadProvider? downloads,
    }) async {
      await SettingsService.getInstance();
      tester.view.physicalSize = const Size(1920, 1080);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final provider = testMultiServer(clients: [client]).provider;
      final navigator = GlobalKey<NavigatorState>();
      final observer = RouteObserver<PageRoute<dynamic>>();
      await tester.pumpWidget(
        TranslationProvider(
          child: MultiProvider(
            providers: [
              ChangeNotifierProvider<MultiServerProvider>.value(value: provider),
              if (downloads != null) ChangeNotifierProvider<DownloadProvider>.value(value: downloads),
            ],
            child: MaterialApp(
              navigatorKey: navigator,
              navigatorObservers: [observer],
              theme: monoTheme(dark: true),
              home: ProfileNavigationScope(
                navigatorKey: navigator,
                routeObserver: observer,
                mainScaffoldMessengerKey: GlobalKey<ScaffoldMessengerState>(),
                child: MediaDetailScreen(metadata: client.show, isOffline: downloads != null),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      return navigator;
    }

    String status(WidgetTester tester) =>
        tester.widget<Semantics>(find.byKey(const ValueKey('detail_playback_tracks'))).properties.label!;

    Future<void> settleSelection(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
    }

    testWidgets('nonzero movie selection changes both picture and tracks, including reverse and removed preference', (
      tester,
    ) async {
      final raw = _previewItem('movie');
      final movie = PlexMappers.mediaItemFromCacheJson(raw, serverId: ServerId('server_1'));
      final client = _FakeMediaServerClient(show: movie, childrenByParent: {}, rawItems: {'movie': raw});
      await saveMediaVersionPreferenceFor(movie, index: 1, versions: movie.mediaVersions!);
      await pumpDetail(tester, client);
      expect(status(tester), contains('4K'));
      expect(status(tester), contains('Japanese'));
      expect(status(tester), isNot(contains('English')));
      final itemReads = client.itemReads;

      await saveMediaVersionPreferenceFor(movie, index: 0, versions: movie.mediaVersions!);
      await settleSelection(tester);
      expect(status(tester), contains('1080p'));
      expect(status(tester), contains('English'));
      expect(status(tester), isNot(contains('Japanese')));
      await saveMediaVersionPreferenceFor(movie, index: 1, versions: movie.mediaVersions!);
      await settleSelection(tester);
      expect(status(tester), contains('Japanese'));
      final settings = await SettingsService.getInstance();
      await settings.write(
        SettingsService.mediaVersionPreferences,
        SettingsService.mediaVersionPreferences.defaultValue,
      );
      await settleSelection(tester);
      expect(status(tester), contains('English'));
      expect(client.itemReads, itemReads, reason: 'selection changes reuse item metadata, not its derived source');
    });

    testWidgets('return refresh resolves reordered and removed sources instead of reusing the old probe', (
      tester,
    ) async {
      final raw = _previewItem('movie');
      final movie = PlexMappers.mediaItemFromCacheJson(raw, serverId: ServerId('server_1'));
      final client = _FakeMediaServerClient(show: movie, childrenByParent: {}, rawItems: {'movie': raw});
      await saveMediaVersionPreferenceFor(movie, index: 1, versions: movie.mediaVersions!);
      final navigator = await pumpDetail(tester, client);
      expect(status(tester), contains('Japanese'));
      Future<void> returnAfterChanging(List<dynamic> media) async {
        unawaited(navigator.currentState!.push(MaterialPageRoute<void>(builder: (_) => const SizedBox())));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        client.rawItems['movie'] = {...raw, 'Media': media};
        navigator.currentState!.pop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await settleSelection(tester);
      }

      final versions = raw['Media'] as List;
      await returnAfterChanging(versions.reversed.toList());
      expect(status(tester), contains('4K'));
      expect(status(tester), contains('Japanese'));
      await returnAfterChanging([versions.first]);
      expect(status(tester), contains('1080p'));
      expect(status(tester), contains('English'));
      expect(status(tester), isNot(contains('Japanese')));
    });

    testWidgets('unavailable saved source falls back to the same playable version and part as Play', (tester) async {
      final raw = _previewItem('movie', alternateAccessible: false, firstPartAccessible: false);
      final movie = PlexMappers.mediaItemFromCacheJson(raw, serverId: ServerId('server_1'));
      final client = _FakeMediaServerClient(show: movie, childrenByParent: {}, rawItems: {'movie': raw});
      await saveMediaVersionPreferenceFor(movie, index: 1, versions: movie.mediaVersions!);
      await pumpDetail(tester, client);
      expect(status(tester), contains('1080p'));
      expect(status(tester), contains('English'));
      expect(status(tester), isNot(contains('French')));
      expect(status(tester), isNot(contains('Japanese')));
    });

    testWidgets('old selection probe cannot publish after preference change or screen disposal', (tester) async {
      final raw = _previewItem('movie');
      final movie = PlexMappers.mediaItemFromCacheJson(raw, serverId: ServerId('server_1'));
      final gate = Completer<void>();
      final client = _FakeMediaServerClient(show: movie, childrenByParent: {}, rawItems: {'movie': raw})
        ..sourceGate = gate;
      await saveMediaVersionPreferenceFor(movie, index: 1, versions: movie.mediaVersions!);
      await pumpDetail(tester, client);
      client.sourceGate = null;
      await saveMediaVersionPreferenceFor(movie, index: 0, versions: movie.mediaVersions!);
      await settleSelection(tester);
      expect(status(tester), contains('English'));
      gate.complete();
      await tester.pump();
      expect(status(tester), isNot(contains('Japanese')));
      final disposedGate = Completer<void>();
      client.sourceGate = disposedGate;
      await saveMediaVersionPreferenceFor(movie, index: 1, versions: movie.mediaVersions!);
      await settleSelection(tester);
      await tester.pumpWidget(const SizedBox());
      disposedGate.complete();
      await tester.pump();
      expect(tester.takeException(), isNull);
    });

    testWidgets('sibling episode focus rematches the series signature against its own reordered sources', (
      tester,
    ) async {
      final rawFirst = _previewItem('ep1', episode: true);
      final rawSecond = _previewItem('ep2', episode: true, reverseVersions: true, sourceIdBase: 200);
      final first = PlexMappers.mediaItemFromCacheJson(rawFirst, serverId: ServerId('server_1'));
      final second = PlexMappers.mediaItemFromCacheJson(rawSecond, serverId: ServerId('server_1'));
      final show = testMediaItem(id: 'show', backend: MediaBackend.plex, kind: MediaKind.show, serverId: 'server_1');
      final season = testMediaItem(
        id: 'season',
        backend: MediaBackend.plex,
        kind: MediaKind.season,
        parentId: 'show',
        index: 1,
        serverId: 'server_1',
      );
      final client = _FakeMediaServerClient(
        show: show,
        childrenByParent: {
          'show': [season],
          'season': [first, second],
        },
        rawItems: {'ep1': rawFirst, 'ep2': rawSecond},
      )..onDeckEpisode = first;
      await saveMediaVersionPreferenceFor(first, index: 1, versions: first.mediaVersions!);
      await pumpDetail(tester, client);
      expect(status(tester), contains('Japanese'));
      await _focusTvEpisode(tester, first.id);
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await settleSelection(tester);
      expect(find.text('${t.common.play} ${t.common.episodeNumber(number: 2)}'), findsOneWidget);
      expect(status(tester), contains('4K'));
      expect(status(tester), contains('Japanese'));
      expect(status(tester), isNot(contains('English')));
    });

    testWidgets('offline picture labels use the completed nonzero download without probing server tracks', (
      tester,
    ) async {
      final raw = _previewItem('offline-movie');
      final movie = PlexMappers.mediaItemFromCacheJson(raw, serverId: ServerId('server_1'));
      final client = _FakeMediaServerClient(show: movie, childrenByParent: {}, rawItems: {'offline-movie': raw});
      await saveMediaVersionPreferenceFor(movie, index: 0, versions: movie.mediaVersions!);
      final database = AppDatabase.forTesting(NativeDatabase.memory());
      PlexApiCache.initialize(database);
      JellyfinApiCache.initialize(database);
      await tester.runAsync(
        () => database.insertDownload(
          serverId: ServerId('server_1'),
          ratingKey: movie.id,
          globalKey: movie.globalKey,
          type: 'movie',
          status: DownloadStatus.completed.index,
          mediaIndex: 1,
          mediaSourceId: movie.mediaVersions![1].id,
        ),
      );
      final manager = DownloadManagerService(
        database: database,
        storageService: DownloadStorageService.instance,
        clientResolver: (serverId, {clientScopeId}) => null,
      )..recoveryFuture = Future<void>.value();
      final downloads = DownloadProvider.forTesting(downloadManager: manager, database: database);
      await tester.runAsync(downloads.ensureInitialized);
      downloads.debugSeedState(
        ownedDownloadKeys: {movie.globalKey},
        metadata: {movie.globalKey: movie},
        downloads: {movie.globalKey: DownloadProgress(globalKey: movie.globalKey, status: DownloadStatus.completed)},
      );
      addTearDown(() async {
        downloads.dispose();
        manager.dispose();
        await database.close();
      });
      await pumpDetail(tester, client, downloads: downloads);
      expect(status(tester), contains('4K'));
      expect(status(tester), isNot(contains('1080p')));
      expect(status(tester), isNot(contains('Japanese')));
      expect(status(tester), isNot(contains('Off')));
      expect(client.itemReads, 0);
      expect(client.sourceReads, 0);
      expect(client.earlyPaints, isEmpty);
    });
  });

  testWidgets('TV detail episode long press plays directly despite the open-details preference', (tester) async {
    final settings = await SettingsService.getInstance();
    await settings.write(SettingsService.episodeAction, EpisodeAction.details);
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final show = testMediaItem(
      id: 'show_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.show,
      title: 'The Show',
      serverId: 'server_1',
      serverName: 'Server',
    );
    final season = testMediaItem(
      id: 'season_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.season,
      title: 'Season 1',
      index: 1,
      parentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final episode = testMediaItem(
      id: 'episode_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.episode,
      title: 'Episode 1',
      index: 1,
      parentId: season.id,
      parentIndex: season.index,
      grandparentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final client = _FakeMediaServerClient(
      show: show,
      childrenByParent: {
        show.id: [season],
        season.id: [episode],
      },
    );
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    PlexApiCache.initialize(database);
    JellyfinApiCache.initialize(database);
    final manager = MultiServerManager()..debugRegisterClientForTesting(client);
    final multiServerProvider = testMultiServerProvider(manager);
    final offlineWatch = OfflineWatchSyncService(database: database, serverManager: manager);
    final downloadManager = DownloadManagerService(
      database: database,
      storageService: DownloadStorageService.instance,
      clientResolver: (serverId, {clientScopeId}) => null,
    )..recoveryFuture = Future<void>.value();
    final downloadProvider = DownloadProvider.forTesting(downloadManager: downloadManager, database: database);
    await downloadProvider.ensureInitialized();
    addTearDown(() async {
      downloadProvider.dispose();
      downloadManager.dispose();
      offlineWatch.dispose();
      multiServerProvider.dispose();
      manager.dispose();
      await database.close();
    });

    final navigatorKey = GlobalKey<NavigatorState>();
    final observer = _RecordingNavigatorObserver(popVideoPlayerImmediately: true);
    await tester.pumpWidget(
      TranslationProvider(
        child: MultiProvider(
          providers: [
            ChangeNotifierProvider<MultiServerProvider>.value(value: multiServerProvider),
            ChangeNotifierProvider<DownloadProvider>.value(value: downloadProvider),
            ChangeNotifierProvider<OfflineWatchSyncService>.value(value: offlineWatch),
          ],
          child: MaterialApp(
            navigatorKey: navigatorKey,
            navigatorObservers: [observer],
            theme: monoTheme(dark: true),
            home: withProfileNavigationScope(
              child: SizedBox(width: 1280, height: 720, child: MediaDetailScreen(metadata: show)),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    await _revealTvSection(tester, find.byKey(ValueKey('detail_episode_${episode.id}')));
    expect(find.byKey(ValueKey('detail_episode_${episode.id}')), findsOneWidget);
    observer.pushedRouteNames.clear();
    await _focusTvEpisode(tester, episode.id);
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.enter);
    await tester.pump();

    expect(observer.pushedRouteNames, contains(kVideoPlayerRouteName));
  });

  group('phone layout', () {
    const artworkUrl = 'https://detail-artwork.fixture/dune.jpg';
    const captureFolder = String.fromEnvironment('DETAIL_VISUAL_FIXTURE_DIR');
    const artworkContrastCases = [
      ('dark', Color(0xff48345c), false),
      ('midtone', Color(0xffa79190), false),
      ('light', Color(0xfff5debe), true),
    ];
    late Directory artworkDirectory;
    late PathProviderPlatform previousPathProvider;

    setUpAll(() async {
      await loadTabletFonts();
      await (FontLoader('DetailFixture')..addFont(rootBundle.load('assets/go-noto-current-regular.ttf'))).load();
      // Deliver font notifications before any phone-layout widget fixture
      // takes ownership of the frame scheduler.
      await Future<void>.delayed(Duration.zero);
      artworkDirectory = Directory.systemTemp.createTempSync('detail-artwork-audit-');
      previousPathProvider = PathProviderPlatform.instance;
      PathProviderPlatform.instance = FakePathProvider(artworkDirectory);
      await PlexImageCacheManager.instance.putFile(
        artworkUrl,
        await File('test/fixtures/artwork/dune.png').readAsBytes(),
        key: 'plex_optimized_${sha1.convert(utf8.encode(artworkUrl))}',
        fileExtension: 'png',
      );
      for (final (tone, artwork, _) in artworkContrastCases) {
        final url = 'https://detail-artwork.fixture/contrast-$tone.png';
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(artwork, BlendMode.src);
        final picture = recorder.endRecording();
        final image = await picture.toImage(16, 16);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        picture.dispose();
        await PlexImageCacheManager.instance.putFile(
          url,
          png!.buffer.asUint8List(),
          key: 'plex_optimized_${sha1.convert(utf8.encode(url))}',
          fileExtension: 'png',
        );
      }
      for (final kind in ['series', 'movie']) {
        final url = 'https://detail-artwork.fixture/$kind.png';
        final source = File(captureFolder.isEmpty ? 'test/fixtures/artwork/dune.png' : '$captureFolder/$kind-art.png');
        await PlexImageCacheManager.instance.putFile(
          url,
          await source.readAsBytes(),
          key: 'plex_optimized_${sha1.convert(utf8.encode(url))}',
          fileExtension: 'png',
        );
      }
      await LocaleSettings.setLocale(AppLocale.zh);
    });

    tearDownAll(() async {
      PathProviderPlatform.instance = previousPathProvider;
      await artworkDirectory.delete(recursive: true);
    });

    MediaItem buildShow({String? summary}) => testMediaItem(
      id: 'show_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.show,
      title: 'The Show',
      summary: summary,
      leafCount: 4,
      viewedLeafCount: 0,
      serverId: 'server_1',
      serverName: 'Server',
    );

    MediaItem buildSeason(MediaItem show, int index) => testMediaItem(
      id: 'season_$index',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.season,
      title: 'Season $index',
      index: index,
      leafCount: 2,
      viewedLeafCount: 0,
      parentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );

    MediaItem buildEpisode(MediaItem show, MediaItem season, int index, {List<MediaVersion>? mediaVersions}) =>
        testMediaItem(
          id: '${season.id}_episode_$index',
          backend: MediaBackend.jellyfin,
          kind: MediaKind.episode,
          title: 'Episode S${season.index}E$index',
          index: index,
          durationMs: 30 * 60 * 1000,
          parentId: season.id,
          parentIndex: season.index,
          grandparentId: show.id,
          serverId: show.serverId,
          serverName: show.serverName,
          mediaVersions: mediaVersions,
        );

    const phoneMediaVersions = [
      MediaVersion(
        id: 'source-1080',
        width: 1920,
        height: 1080,
        videoResolution: '1080',
        videoCodec: 'h264',
        container: 'mkv',
        bitrate: 8000,
        parts: [
          MediaPart(
            id: 'part-1080',
            file: '/media/shows/the-show/S01E01-1080p.mkv',
            sizeBytes: 238_000_000,
            container: 'mkv',
            durationMs: 30 * 60 * 1000,
            streams: [
              MediaStream(id: 'video-1080', kind: MediaStreamKind.video, codec: 'h264'),
              MediaStream(id: 'audio-1080', kind: MediaStreamKind.audio, codec: 'aac', channels: 2),
            ],
          ),
        ],
      ),
      MediaVersion(
        id: 'source-4k',
        width: 3840,
        height: 2160,
        videoResolution: '4k',
        videoCodec: 'hevc',
        container: 'mkv',
        bitrate: 24000,
        parts: [
          MediaPart(
            id: 'part-4k',
            file: '/media/shows/the-show/S01E01-2160p.mkv',
            sizeBytes: 1_820_000_000,
            container: 'mkv',
            durationMs: 30 * 60 * 1000,
            streams: [
              MediaStream(id: 'video-4k', kind: MediaStreamKind.video, codec: 'hevc'),
              MediaStream(id: 'audio-4k', kind: MediaStreamKind.audio, codec: 'eac3', channels: 6),
            ],
          ),
        ],
      ),
    ];

    const phoneFileInfo = MediaFileInfo(
      versions: [
        MediaFileVersion(
          id: 'source-1080',
          container: 'mkv',
          bitrateKbps: 8000,
          durationMs: 30 * 60 * 1000,
          width: 1920,
          height: 1080,
          videoResolutionLabel: '1080',
          videoCodec: 'h264',
          audioCodec: 'aac',
          audioChannels: 2,
          parts: [
            MediaFilePart(
              id: 'part-1080',
              filePath: '/media/shows/the-show/S01E01-1080p.mkv',
              fileSize: 238_000_000,
              container: 'mkv',
              durationMs: 30 * 60 * 1000,
              streams: [
                MediaStreamDetails(
                  kind: MediaStreamKind.video,
                  ordinal: 1,
                  codec: 'h264',
                  width: 1920,
                  height: 1080,
                  frameRate: 25,
                  aspectRatio: '16:9',
                  bitDepth: 8,
                  pixelFormat: 'yuv420p',
                  videoRange: MediaVideoRange.sdr,
                  colorSpace: 'bt709',
                ),
                MediaStreamDetails(
                  kind: MediaStreamKind.audio,
                  ordinal: 1,
                  codec: 'aac',
                  language: 'Mandarin',
                  channels: 2,
                  channelLayout: 'stereo',
                  sampleRate: 48000,
                  bitrateKbps: 128,
                  isDefault: true,
                ),
                MediaStreamDetails(
                  kind: MediaStreamKind.subtitle,
                  ordinal: 1,
                  codec: 'ass',
                  language: 'Simplified Chinese',
                  subtitleFormat: 'ass',
                  isDefault: true,
                ),
              ],
            ),
          ],
        ),
      ],
    );

    Future<void> pumpPhoneDetail(
      WidgetTester tester,
      _FakeMediaServerClient client,
      MediaItem show, {
      String? initialSeasonId,
      int? initialSeasonIndex,
      String? initialEpisodeId,
      NavigatorObserver? observer,
      ThemeData? theme,
      Size viewport = const Size(1100, 2400),
      double textScale = 1,
      GlobalKey? screenshotKey,
      bool tv = false,
      TrackersProvider? trackers,
    }) async {
      TvDetectionService.debugSetAppleTVOverride(tv);
      await SettingsService.getInstance();
      tester.view.physicalSize = viewport;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final db = AppDatabase.forTesting(NativeDatabase.memory());
      PlexApiCache.initialize(db);
      JellyfinApiCache.initialize(db);
      final downloadManager = DownloadManagerService(
        database: db,
        storageService: DownloadStorageService.instance,
        clientResolver: (serverId, {clientScopeId}) => null,
      );
      downloadManager.recoveryFuture = Future<void>.value();
      final downloadProvider = DownloadProvider.forTesting(downloadManager: downloadManager, database: db);
      await downloadProvider.ensureInitialized();

      // testMultiServer disposes the manager as well as its provider;
      // MultiServerProvider does not own the manager, and manager.dispose() is
      // what closes its status/progress controllers and the registered client.
      final multi = testMultiServer(clients: [client]);
      final multiServerProvider = multi.provider;
      final watchStateOverlay = WatchStateStore();
      final offlineWatch = OfflineWatchSyncService(database: db, serverManager: multi.manager);

      addTearDown(() async {
        watchStateOverlay.dispose();
        offlineWatch.dispose();
        downloadProvider.dispose();
        downloadManager.dispose();
        await db.close();
      });

      await tester.pumpWidget(
        TranslationProvider(
          child: MultiProvider(
            providers: [
              if (trackers == null)
                ChangeNotifierProvider<TrackersProvider>(create: (_) => TrackersProvider())
              else
                ChangeNotifierProvider<TrackersProvider>.value(value: trackers),
              ChangeNotifierProvider<MultiServerProvider>.value(value: multiServerProvider),
              ChangeNotifierProvider<DownloadProvider>.value(value: downloadProvider),
              ChangeNotifierProvider<WatchStateStore>.value(value: watchStateOverlay),
              ChangeNotifierProvider<OfflineWatchSyncService>.value(value: offlineWatch),
            ],
            child: MaterialApp(
              navigatorObservers: [?observer],
              theme: theme ?? monoTheme(dark: true).copyWith(platform: TargetPlatform.windows),
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(textScale)),
                child: RepaintBoundary(key: screenshotKey, child: child!),
              ),
              home: withProfileNavigationScope(
                child: MediaDetailScreen(
                  metadata: show,
                  initialSeasonId: initialSeasonId,
                  initialSeasonIndex: initialSeasonIndex,
                  initialEpisodeId: initialEpisodeId,
                ),
              ),
            ),
          ),
        ),
      );

      await tester.pump();
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    testWidgets('failed favorite retries the same desired state from the toast', (tester) async {
      final movie = testMediaItem(
        id: 'favorite-retry',
        title: 'Retry favorite',
        kind: MediaKind.movie,
        backend: MediaBackend.jellyfin,
        serverId: 'server_1',
      );
      final client = _FakeMediaServerClient(show: movie, childrenByParent: {})..favoriteGate = Completer<void>();
      await pumpPhoneDetail(tester, client, movie, viewport: const Size(390, 844));
      await tester.tap(find.byTooltip(t.rateSheet.favorite));
      await tester.pump();
      client.favoriteGate!.completeError(StateError('offline'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(client.favoriteCalls, 1);
      client.favoriteGate = null;
      await tester.tap(find.text(t.common.retry));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(client.favoriteCalls, 2);
      expect(find.byTooltip(t.rateSheet.favorited), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('favorite stays busy and ignores repeat activation until the server responds', (tester) async {
      final movie = testMediaItem(
        id: 'favorite-busy',
        title: 'Favorite',
        kind: MediaKind.movie,
        backend: MediaBackend.jellyfin,
        serverId: 'server_1',
      );
      final client = _FakeMediaServerClient(show: movie, childrenByParent: {})..favoriteGate = Completer<void>();
      await pumpPhoneDetail(tester, client, movie, viewport: const Size(390, 844));
      final button = find.byTooltip(t.rateSheet.favorite);
      expect(button, findsOneWidget);
      await tester.tap(button);
      await tester.pump();
      expect(find.descendant(of: button, matching: find.byType(CircularProgressIndicator)), findsOneWidget);
      await tester.tap(button);
      await tester.pump();
      expect(client.favoriteCalls, 1);
      client.favoriteGate!.complete();
      await tester.pump();
      await tester.pump();
      expect(find.byTooltip(t.rateSheet.favorited), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    });

    testWidgets('detail capsule keeps tracks in the player and passes the selected source once', (tester) async {
      final raw = _previewItem('selected-tracks');
      final movie = PlexMappers.mediaItemFromCacheJson(raw, serverId: ServerId('server_1'));
      final client = _FakeMediaServerClient(show: movie, childrenByParent: {}, rawItems: {movie.id: raw});
      final observer = _RecordingNavigatorObserver(popVideoPlayerImmediately: true);
      await pumpPhoneDetail(tester, client, movie, observer: observer);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(find.byKey(const ValueKey('detail_audio_selector')), findsNothing);
      expect(find.byKey(const ValueKey('detail_subtitle_selector')), findsNothing);
      final play = find
          .descendant(of: find.byType(FocusableActionBar).first, matching: find.byType(FilledButton))
          .first;
      final activate = tester.widget<FilledButton>(play).onPressed!;
      activate();
      activate();
      await tester.pumpAndSettle();
      expect(observer.players, hasLength(1));
      expect(observer.players.single.preferredAudioTrack, isNull);
      expect(observer.players.single.preferredSubtitleTrack, isNull);
      expect(observer.players.single.selectedMediaSourceId, isNull);
      expect(tester.takeException(), isNull);
    });

    for (final dark in [false, true]) {
      testWidgets('detail selector surfaces and open state preserve ${dark ? 'dark' : 'light'} contrast', (
        tester,
      ) async {
        final raw = _previewItem('selector-contrast');
        final movie = PlexMappers.mediaItemFromCacheJson(raw, serverId: ServerId('server_1'));
        final client = _FakeMediaServerClient(show: movie, childrenByParent: {}, rawItems: {movie.id: raw});
        final base = monoTheme(dark: dark);
        await pumpPhoneDetail(tester, client, movie, theme: base, viewport: const Size(390, 844));
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pump();

        double contrast(Color ink, Color background) {
          final a = Color.alphaBlend(ink, background).computeLuminance();
          final b = background.computeLuminance();
          return a > b ? (a + .05) / (b + .05) : (b + .05) / (a + .05);
        }

        void expectFieldContrast(Finder field) {
          final theme = Theme.of(tester.element(field));
          final material = tester.widget<Material>(find.descendant(of: field, matching: find.byType(Material)).first);
          final background = Color.alphaBlend(material.color!, theme.colorScheme.surface);
          expect(material.color!.a, inExclusiveRange(0, 1));
          final brand = tester.widget<AppSelectField<String>>(field).leading as BackendBadge;
          expect(brand.color, BackendBadge.brandColor(MediaBackend.plex));
          expect(contrast(theme.colorScheme.onSurface, background), greaterThanOrEqualTo(4.5));
          expect(contrast(theme.colorScheme.onSurfaceVariant, background), greaterThanOrEqualTo(4.5));
          expect(contrast(IconTheme.of(tester.element(field)).color!, background), greaterThanOrEqualTo(3));
        }

        for (final key in ['detail_source_version']) {
          expectFieldContrast(find.byKey(ValueKey(key)));
        }
        final version = find.byKey(const ValueKey('detail_source_version'));
        final option = tester.widget<AppSelectField<String>>(version).options.last;
        await tester.ensureVisible(version);
        await tester.tap(version);
        await tester.pumpAndSettle();
        expectFieldContrast(version);
        final menuLabel = find.descendant(of: find.byType(AppGlassSurface), matching: find.text(option.label));
        expect(menuLabel, findsOneWidget);
        final menuTheme = Theme.of(tester.element(menuLabel));
        expect(menuTheme.brightness, base.brightness);
        expect(contrast(menuTheme.colorScheme.onSurface, menuTheme.colorScheme.surface), greaterThanOrEqualTo(4.5));
        Navigator.of(tester.element(menuLabel)).pop();
        await tester.pumpAndSettle();
        expectFieldContrast(version);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('TV 200 percent capsule reaches Play with Up', (tester) async {
      final raw = _previewItem('tv-stacked-selectors');
      final movie = PlexMappers.mediaItemFromCacheJson(raw, serverId: ServerId('server_1'));
      final client = _FakeMediaServerClient(show: movie, childrenByParent: {}, rawItems: {movie.id: raw});
      await pumpPhoneDetail(tester, client, movie, viewport: const Size(1280, 720), textScale: 2, tv: true);
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump();
      final field = find.byKey(const ValueKey('detail_source_version'));
      final node = tester.widget<AppSelectField<String>>(field).focusNode!;
      node.requestFocus();
      await tester.pump();
      expect(node.hasFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'play_button');
      expect(find.byKey(const ValueKey('detail_audio_selector')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('TV 200 percent focus scrolls controls and related cards inside one page', (tester) async {
      await tester.runAsync(loadPreviewFonts);
      final raw = _previewItem('tv-with-rail');
      final movie = PlexMappers.mediaItemFromCacheJson(raw, serverId: ServerId('server_1')).copyWith(
        title: 'Movie',
        summary: 'A focused overview keeps the selected film and its playback choices together.',
        userRating: 8,
        ratings: const [
          MediaRatingSource(source: 'rottenTomatoesCritic', value: 9.2),
          MediaRatingSource(source: 'rottenTomatoesAudience', value: 9.5),
          MediaRatingSource(source: 'imdb', value: 8.5),
          MediaRatingSource(source: 'tmdb', value: 8.2),
        ],
      );
      final recommendation = testMediaItem(
        id: 'related-film',
        backend: MediaBackend.plex,
        kind: MediaKind.movie,
        title: 'Related film',
        serverId: 'server_1',
      );
      final client =
          _FakeMediaServerClient(
              show: movie,
              childrenByParent: {},
              serverBackend: MediaBackend.plex,
              rawItems: {movie.id: raw},
            )
            ..pendingRelated = Future.value([
              MediaHub(id: 'related', title: 'Related', type: 'movie', items: [recommendation]),
              MediaHub(
                id: 'other-server',
                title: 'Other recommendations',
                type: 'movie',
                items: [recommendation.copyWith(serverId: 'server_2', title: 'Other server film')],
              ),
            ]);
      await pumpPhoneDetail(
        tester,
        client,
        movie,
        viewport: const Size(1280, 720),
        textScale: 2,
        tv: true,
        theme: previewFontTheme(monoTheme(dark: true)),
      );
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(DetailEpisodeRail), findsNothing);
      expect(find.text(t.explore.detail.relatedMedia), findsOneWidget);
      expect(find.text('Other recommendations'), findsNothing);
      expect(find.byType(MediaCard), findsNWidgets(2));
      expect(find.text('Other server film'), findsOneWidget);
      final foreground = find.byKey(const ValueKey('tv_detail_content_scroll'));
      final scrollable = find.descendant(of: foreground, matching: find.byType(Scrollable)).first;
      final position = tester.state<ScrollableState>(scrollable).position;
      FocusNode focus(String label) => tester
          .widget<Focus>(find.byWidgetPredicate((widget) => widget is Focus && widget.focusNode?.debugLabel == label))
          .focusNode!;
      void expectVisibleAboveRail(Finder control) {
        final rect = tester.getRect(control);
        final viewport = tester.getRect(foreground);
        expect(rect.top, greaterThanOrEqualTo(viewport.top));
        expect(rect.bottom, lessThanOrEqualTo(viewport.bottom));
      }

      focus('tv_detail_info').requestFocus();
      await tester.pump();
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      final initialOffset = position.pixels;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      expect(focus('play_button').hasFocus, isTrue);
      final play = find
          .descendant(of: find.byType(FocusableActionBar).first, matching: find.byType(FilledButton))
          .first;
      expectVisibleAboveRail(play);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      expect(focus('detail_rating_source').hasFocus, isTrue);
      expectVisibleAboveRail(find.byType(MediaRatingsStrip));
      for (final key in ['detail_source_version']) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
        await tester.pump();
        await tester.pumpAndSettle(const Duration(milliseconds: 50));
        final field = find.byKey(ValueKey(key));
        final node = tester.widget<AppSelectField<String>>(field).focusNode;
        expect(node!.hasFocus, isTrue);
        expectVisibleAboveRail(field);
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'hub_detail.related');
      final relatedCard = find.byType(MediaCard).first;
      expectVisibleAboveRail(relatedCard);
      expect(position.pixels, greaterThan(initialOffset), reason: 'focus reaches and reveals content below the hero');
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      await tester.pumpAndSettle(const Duration(milliseconds: 50));
      expect(focus('play_button').hasFocus, isTrue);
      expectVisibleAboveRail(play);
      expect(tester.takeException(), isNull);
    });

    testWidgets('TV cast removal shrinks content without reserving a fixed bottom band', (tester) async {
      final raw = _previewItem('tv-rail-removal');
      final movie = PlexMappers.mediaItemFromCacheJson(raw, serverId: ServerId('server_1')).copyWith(
        title: 'Movie',
        roles: const [MediaRole(id: 'actor-one', tag: 'Actor One')],
      );
      final client = _FakeMediaServerClient(
        show: movie,
        childrenByParent: {},
        serverBackend: MediaBackend.plex,
        rawItems: {movie.id: raw},
      );
      final observer = _RecordingNavigatorObserver(popVideoPlayerImmediately: true);
      await pumpPhoneDetail(
        tester,
        client,
        movie,
        viewport: const Size(1280, 720),
        textScale: 2,
        tv: true,
        observer: observer,
      );
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byType(CastMemberStrip), findsOneWidget);
      final detailState = tester.state(find.byType(MediaDetailScreen));
      final foreground = find.byKey(const ValueKey('tv_detail_content_scroll'));
      final before = tester.getRect(foreground);
      ScrollPosition currentPosition() => tester
          .state<ScrollableState>(find.descendant(of: foreground, matching: find.byType(Scrollable)).first)
          .position;
      final oldExtent = currentPosition().maxScrollExtent;
      final itemReads = client.onDeckReads;
      // Playback return refreshes the item in the existing detail state.
      client.show = movie.copyWith(roles: const []);
      tester
          .widget<FilledButton>(
            find.descendant(of: find.byType(FocusableActionBar).first, matching: find.byType(FilledButton)).first,
          )
          .onPressed!();
      await tester.pumpAndSettle();
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(client.onDeckReads, greaterThan(itemReads));
      expect(tester.state(find.byType(MediaDetailScreen)), same(detailState));
      expect(find.byType(DetailEpisodeRail), findsNothing);
      final after = tester.getRect(foreground);
      expect(find.byType(CastMemberStrip), findsNothing);
      expect(after, before);
      expect(currentPosition().maxScrollExtent, lessThan(oldExtent));
      expect(
        after.bottom,
        greaterThan(720 * .9),
        reason: 'the vanished rail must not leave a stable-height empty band',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('version capsule follows a changed source preference', (tester) async {
      final raw = _previewItem('menu-source-race');
      final movie = PlexMappers.mediaItemFromCacheJson(raw, serverId: ServerId('server_1'));
      final client = _FakeMediaServerClient(show: movie, childrenByParent: {}, rawItems: {movie.id: raw});
      await pumpPhoneDetail(tester, client, movie);
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump();
      final version = find.byKey(const ValueKey('detail_source_version'));
      expect(tester.widget<AppSelectField<String>>(version).value, '100');
      await saveMediaVersionPreferenceFor(movie, index: 1, versions: movie.mediaVersions!);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump();
      expect(tester.widget<AppSelectField<String>>(version).value, '101');
      expect(find.byKey(const ValueKey('detail_audio_selector')), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('failed playback probe stays failed until explicit retry and then restores choices', (tester) async {
      final raw = _previewItem('retry-source');
      final movie = PlexMappers.mediaItemFromCacheJson(raw, serverId: ServerId('server_1'));
      final client = _FakeMediaServerClient(show: movie, childrenByParent: {}, rawItems: {movie.id: raw})
        ..sourceError = StateError('fixture probe failed');
      await pumpPhoneDetail(tester, client, movie);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      final reads = client.sourceReads;
      final retry = find.byKey(const ValueKey('detail_playback_retry'));
      expect(retry, findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(client.sourceReads, reads);
      client.sourceError = null;
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
      expect(retry, findsNothing);
      expect(client.sourceReads, reads + 1);
      expect(
        tester.widget<AppSelectField<String>>(find.byKey(const ValueKey('detail_source_version'))).options,
        isNotEmpty,
      );
    });

    for (final backend in [MediaBackend.plex, MediaBackend.jellyfin]) {
      testWidgets('supplemental request start respects $backend metadata ordering', (tester) async {
        final movie = testMediaItem(
          id: 'loading-order',
          backend: backend,
          kind: MediaKind.movie,
          title: 'Visible primary content',
          serverId: 'server_1',
        );
        final gate = Completer<void>();
        final client = _FakeMediaServerClient(show: movie, childrenByParent: {}, serverBackend: backend)
          ..metadataGate = gate;
        await pumpPhoneDetail(tester, client, movie);
        expect(client.onDeckReads, 1);
        expect(client.extrasReads, backend == MediaBackend.plex ? 1 : 0);
        expect(client.relatedReads, backend == MediaBackend.plex ? 1 : 0);
        if (backend == MediaBackend.plex) expect(find.byKey(const ValueKey('detail_natural_title')), findsOneWidget);
        gate.complete();
        await tester.pump();
        await tester.pump();
        expect(client.extrasReads, 1);
        expect(client.relatedReads, 1);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('Plex metadata failure keeps the route item while independent sections complete', (tester) async {
      final movie = testMediaItem(
        id: 'plex-failure',
        backend: MediaBackend.plex,
        kind: MediaKind.movie,
        title: 'Available route metadata',
        serverId: 'server_1',
      );
      final related = Completer<List<MediaHub>>();
      final client = _FakeMediaServerClient(show: movie, childrenByParent: {}, serverBackend: MediaBackend.plex)
        ..onDeckError = StateError('fixture metadata failure')
        ..pendingRelated = related.future;
      await pumpPhoneDetail(tester, client, movie);
      final title = find.byKey(const ValueKey('detail_natural_title'));
      expect(tester.widget<Text>(title).data, 'Available route metadata');
      expect(client.relatedReads, 1);
      related.complete([
        MediaHub(id: 'independent', title: 'Independent related result', type: 'movie', items: [movie]),
      ]);
      await tester.pump();
      await tester.pump();
      expect(find.text(t.explore.detail.relatedMedia), findsOneWidget);
      expect(tester.widget<Text>(title).data, 'Available route metadata');
      expect(tester.takeException(), isNull);
    });

    testWidgets('Plex supplemental completion after leaving detail cannot mutate its successor', (tester) async {
      final movie = testMediaItem(
        id: 'old-target',
        backend: MediaBackend.plex,
        kind: MediaKind.movie,
        title: 'Old target',
        serverId: 'server_1',
      );
      final related = Completer<List<MediaHub>>();
      final client = _FakeMediaServerClient(show: movie, childrenByParent: {}, serverBackend: MediaBackend.plex)
        ..pendingRelated = related.future;
      await pumpPhoneDetail(tester, client, movie);
      await tester.pumpWidget(const MaterialApp(home: Scaffold(body: Text('New target'))));
      related.complete([
        MediaHub(id: 'late', title: 'Old late related', type: 'movie', items: [movie]),
      ]);
      await tester.pump();
      await tester.pump();
      expect(find.text('New target'), findsOneWidget);
      expect(find.text('Old late related'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    Future<void> waitForFixtureArtwork(WidgetTester tester) async {
      final backdrop = find.byType(CyclingMediaBackdrop).first;
      expect(tester.widget<CyclingMediaBackdrop>(backdrop).imagePaths, contains(artworkUrl));
      final images = tester.widgetList<Image>(find.descendant(of: backdrop, matching: find.byType(Image))).toList();
      expect(images, isNotEmpty, reason: 'the real detail backdrop must request the controlled local fixture');
      final diskKey = 'plex_optimized_${sha1.convert(utf8.encode(artworkUrl))}';
      final cached = await tester.runAsync(() => PlexImageCacheManager.instance.getFileFromCache(diskKey));
      expect(cached?.file.existsSync(), isTrue);
      expect(cached?.file.lengthSync(), greaterThan(0));
      final context = tester.element(backdrop);
      final config = createLocalImageConfiguration(context);
      final palette = HomeThemeScope.read(context)!;
      final errors = <Object>[];
      var decoded = 0;
      final listeners = <(ImageStream, ImageStreamListener)>[];
      for (final image in images) {
        expect(image.image, isA<ResizeImage>());
        final provider = (image.image as ResizeImage).imageProvider;
        expect(provider, isA<CachedNetworkImageProvider>());
        final serverProvider = provider as CachedNetworkImageProvider;
        expect(serverProvider.url, artworkUrl);
        expect(serverProvider.cacheKey, diskKey);
        final stream = image.image.resolve(config);
        final listener = ImageStreamListener((info, _) {
          if (info.image.width > 1 && info.image.height > 1) decoded++;
          info.dispose();
        }, onError: (error, _) => errors.add(error));
        stream.addListener(listener);
        listeners.add((stream, listener));
      }
      try {
        // The product starts these streams while pumping its frame. Awaiting
        // the same pending stream only inside runAsync prevents its fake-zone
        // continuations from progressing. Alternate real file/codec work with
        // fake frames until both the image and its real palette have arrived.
        // The finite budget is below the former five-second real wait; it is
        // not extended when a provider fails or never produces an image.
        for (
          var turn = 0;
          turn < 100 && errors.isEmpty && (decoded == 0 || palette.color == AmbientPaletteExtractor.defaultFallback);
          turn++
        ) {
          await tester.runAsync(() async => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump(const Duration(milliseconds: 25));
        }
      } finally {
        for (final (stream, listener) in listeners) {
          stream.removeListener(listener);
        }
      }
      expect(errors, isEmpty, reason: 'a failed fixture image must fail instead of producing a dark screenshot');
      expect(decoded, greaterThan(0));
      expect(
        palette.color,
        isNot(AmbientPaletteExtractor.defaultFallback),
        reason: 'the actual artwork palette must settle too',
      );
      await tester.pump(const Duration(milliseconds: 500));
      final frames = tester.widgetList<RawImage>(find.descendant(of: backdrop, matching: find.byType(RawImage)));
      expect(
        frames.any((frame) => frame.image != null && frame.image!.width > 1 && frame.image!.height > 1),
        isTrue,
        reason: 'at least one actual decoded artwork frame must be painted before export',
      );
    }

    for (final initial in [
      (rail: false, scale: 1.0, size: const Size(1920, 1080)),
      (rail: true, scale: 1.0, size: const Size(1920, 1080)),
      (rail: false, scale: 2.0, size: const Size(1280, 720)),
      (rail: true, scale: 2.0, size: const Size(1280, 720)),
    ]) {
      final name = 'tv-initial-${initial.rail ? 'rail' : 'no-rail'}-${(initial.scale * 100).round()}';
      testWidgets('$name preserves visible content during automatic Play focus', (tester) async {
        await tester.runAsync(loadPreviewFonts);
        final raw = _previewItem(name);
        final movie = PlexMappers.mediaItemFromCacheJson(raw, serverId: ServerId('server_1')).copyWith(
          title: 'Movie',
          year: 2024,
          durationMs: 9960000,
          summary: 'An overview of this movie.',
          thumbPath: artworkUrl,
          artPath: artworkUrl,
          userRating: 8,
          roles: initial.rail ? const [MediaRole(id: 'actor-one', tag: 'Actor One')] : const [],
          ratings: const [
            MediaRatingSource(source: 'rottenTomatoesCritic', value: 9.2),
            MediaRatingSource(source: 'rottenTomatoesAudience', value: 9.5),
            MediaRatingSource(source: 'imdb', value: 8.5),
            MediaRatingSource(source: 'tmdb', value: 8.2),
          ],
        );
        final related = Completer<List<MediaHub>>();
        final client = _FakeMediaServerClient(
          show: movie,
          childrenByParent: {},
          serverBackend: MediaBackend.plex,
          rawItems: {movie.id: raw},
          artworkUrl: artworkUrl,
        )..pendingRelated = related.future;
        final boundary = GlobalKey();
        await pumpPhoneDetail(
          tester,
          client,
          movie,
          viewport: initial.size,
          textScale: initial.scale,
          tv: true,
          screenshotKey: boundary,
          theme: previewFontTheme(monoTheme(dark: true).copyWith(platform: TargetPlatform.android)),
        );
        await tester.pump(const Duration(milliseconds: 450));
        await waitForFixtureArtwork(tester);
        final foreground = find.byKey(const ValueKey('tv_detail_content_scroll'));
        final scrollable = find.descendant(of: foreground, matching: find.byType(Scrollable)).first;
        final position = tester.state<ScrollableState>(scrollable).position;
        final actions = find.byType(FocusableActionBar).first;
        final viewport = tester.getRect(foreground);
        expect(
          tester.getRect(scrollable),
          viewport,
          reason: 'the scroll helper must use the clipped foreground viewport, not the full screen',
        );
        expect(find.byType(CastMemberStrip), initial.rail ? findsOneWidget : findsNothing);
        final before = tester.getRect(actions);
        final wasFullyVisible = before.top >= viewport.top && before.bottom <= viewport.bottom;
        expect(position.pixels, 0, reason: 'capture the unscrolled layout before the real reveal autofocus');
        expect(FocusManager.instance.primaryFocus?.debugLabel, isNot('play_button'));
        expect(
          wasFullyVisible,
          isTrue,
          reason: 'the finalized 36px title leaves Play visible before autofocus, including the 200% rail fixture',
        );
        expect(tester.widget<AnimatedOpacity>(find.byKey(tvDetailRevealGateKey)).opacity, 0);
        related.complete(const []);
        await tester.pump();
        await tester.pump();
        await tester.pumpAndSettle(const Duration(milliseconds: 50));
        expect(tester.widget<AnimatedOpacity>(find.byKey(tvDetailRevealGateKey)).opacity, 1);
        expect(FocusManager.instance.primaryFocus?.debugLabel, 'play_button');
        // The actor rail is present before this gate; the supplemental result
        // is empty, so the comparison never uses a pending empty-rail viewport.
        expect(tester.getRect(foreground), viewport);
        final after = tester.getRect(actions);
        expect(after.top, greaterThanOrEqualTo(viewport.top));
        expect(after.bottom, lessThanOrEqualTo(viewport.bottom));
        if (wasFullyVisible) {
          expect(position.pixels, 0, reason: 'already visible Play must not recenter the initial screen');
          for (final visible in [find.byKey(const ValueKey('detail_natural_title')), find.byType(MediaRatingsStrip)]) {
            final rect = tester.getRect(visible);
            expect(rect.top, greaterThanOrEqualTo(viewport.top));
            expect(rect.bottom, lessThanOrEqualTo(viewport.bottom));
          }
        } else {
          expect(position.pixels, greaterThan(0), reason: 'initially clipped controls still require a real reveal');
          expect(after.bottom, lessThanOrEqualTo(viewport.bottom));
        }
        expect(tester.takeException(), isNull);
        if (const bool.fromEnvironment('EXPORT_DETAIL_COMPLETE_FIXTURES')) {
          await tester.runAsync(() async {
            final render = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
            final image = await render.toImage(pixelRatio: 1);
            final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
            final output = File('build/detail-fixtures/phase2/$name.png');
            await output.parent.create(recursive: true);
            await output.writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
      });
    }

    for (final fixture in [
      (name: 'phone-dark', size: const Size(390, 844), scale: 1.0, dark: true, oled: false, tv: false),
      (name: 'phone-light', size: const Size(390, 844), scale: 1.0, dark: false, oled: false, tv: false),
      (name: 'phone-oled', size: const Size(390, 844), scale: 1.0, dark: true, oled: true, tv: false),
      (name: 'narrow-200', size: const Size(320, 844), scale: 2.0, dark: true, oled: false, tv: false),
      (name: 'tablet-portrait', size: const Size(768, 1024), scale: 1.0, dark: true, oled: false, tv: false),
      (name: 'tablet-landscape', size: const Size(1024, 768), scale: 1.0, dark: true, oled: false, tv: false),
      (name: 'desktop', size: const Size(1440, 900), scale: 1.0, dark: true, oled: false, tv: false),
      (name: 'tv', size: const Size(1920, 1080), scale: 1.0, dark: true, oled: false, tv: true),
      (name: 'tv-200', size: const Size(1280, 720), scale: 2.0, dark: true, oled: false, tv: true),
      (name: 'phone-no-art', size: const Size(390, 844), scale: 1.0, dark: true, oled: false, tv: false),
    ]) {
      testWidgets('complete detail matrix ${fixture.name}', (tester) async {
        await tester.runAsync(loadPreviewFonts);
        final previousPlatform = debugDefaultTargetPlatformOverride;
        try {
          debugDefaultTargetPlatformOverride = fixture.name == 'desktop'
              ? TargetPlatform.windows
              : TargetPlatform.android;
          TvDetectionService.debugSetAppleTVOverride(fixture.tv);
          final hasArtwork = fixture.name != 'phone-no-art';
          final raw = _previewItem('fixture-movie');
          final movie = PlexMappers.mediaItemFromCacheJson(raw, serverId: ServerId('server_1')).copyWith(
            title: '沙丘：第二部',
            year: 2024,
            durationMs: 9960000,
            thumbPath: hasArtwork ? artworkUrl : null,
            artPath: hasArtwork ? artworkUrl : null,
            summary: '保罗与契妮及弗雷曼人共同面对命运的选择。这个简介用于检验详情内容、文字缩放与滚动布局。',
            ratings: const [
              MediaRatingSource(source: 'rottenTomatoesCritic', value: 9.2),
              MediaRatingSource(source: 'rottenTomatoesAudience', value: 9.5),
              MediaRatingSource(source: 'imdb', value: 8.5),
              MediaRatingSource(source: 'tmdb', value: 8.2),
            ],
            userRating: 8,
          );
          final client = _FakeMediaServerClient(
            show: movie,
            childrenByParent: {},
            serverBackend: MediaBackend.plex,
            rawItems: {movie.id: raw},
            artworkUrl: hasArtwork ? artworkUrl : null,
          );
          final boundary = GlobalKey();
          final base = previewFontTheme(monoTheme(dark: fixture.dark, oled: fixture.oled));
          await pumpPhoneDetail(
            tester,
            client,
            movie,
            viewport: fixture.size,
            textScale: fixture.scale,
            screenshotKey: boundary,
            tv: fixture.tv,
            theme: base,
          );
          await tester.pump(const Duration(seconds: 1));
          if (hasArtwork) {
            await waitForFixtureArtwork(tester);
          } else {
            expect(find.byType(CyclingMediaBackdrop), findsNothing);
          }
          expect(find.byKey(const ValueKey('detail_natural_title')), findsOneWidget);
          expect(find.byType(MediaRatingsStrip), findsOneWidget);
          expect(
            find.byTooltip(t.explore.detail.moreActions),
            findsOneWidget,
            reason: 'one detail More action opens the centered dialog',
          );
          if (!fixture.tv) {
            final favorite = find.byWidgetPredicate(
              (widget) => widget is DetailActionIcon && widget.glyph == DetailActionGlyph.favorite,
            );
            expect(favorite, findsOneWidget);
            final button = find.ancestor(of: favorite, matching: find.byType(IconButton)).first;
            expect(
              tester.widget<IconButton>(button).onPressed,
              isNull,
              reason: 'Plex without a connected watchlist keeps the heart disabled',
            );
          }
          expect(tester.takeException(), isNull);
          if (fixture.name == 'desktop') {
            final pageScroll = find
                .descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable))
                .first;
            expect(tester.state<ScrollableState>(pageScroll).position.pixels, 0);
            final play = find
                .descendant(of: find.byType(FocusableActionBar).first, matching: find.byType(FilledButton))
                .first;
            for (final visible in [
              find.byKey(const ValueKey('detail_natural_title')),
              find.byType(MediaRatingsStrip),
              play,
            ]) {
              final rect = tester.getRect(visible);
              expect(rect.top, greaterThanOrEqualTo(0));
              expect(
                rect.bottom,
                lessThanOrEqualTo(fixture.size.height),
                reason: 'desktop hero essentials must be visible before scrolling',
              );
            }
          }
          if (fixture.name == 'tv-200') {
            expect(find.byType(DetailEpisodeRail), findsNothing);
            final viewport = tester.getRect(find.byKey(const ValueKey('tv_detail_content_scroll')));
            final ratings = tester.getRect(find.byType(MediaRatingsStrip));
            expect(ratings.top, greaterThanOrEqualTo(viewport.top));
            expect(
              ratings.bottom,
              lessThanOrEqualTo(viewport.bottom),
              reason: 'absent rails must not reserve space that clips the large-text score strip',
            );
          }
          Future<void> capture(String suffix) async {
            if (!const bool.fromEnvironment('EXPORT_DETAIL_COMPLETE_FIXTURES')) return;
            await tester.runAsync(() async {
              final render = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
              final image = await render.toImage(pixelRatio: 1);
              final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
              final output = File('build/detail-fixtures/phase2/${fixture.name}-$suffix.png');
              await output.parent.create(recursive: true);
              await output.writeAsBytes(bytes!.buffer.asUint8List());
              image.dispose();
            });
          }

          await capture('hero');
          if (fixture.name.startsWith('tablet-')) {
            final landscape = fixture.size.width > fixture.size.height;
            final play = tester.getRect(find.byKey(const ValueKey('detail_primary_play')));
            final version = tester.getRect(find.byKey(const ValueKey('detail_source_version')));
            expect(play.width, landscape ? inInclusiveRange(180, 240) : inInclusiveRange(240, 296));
            expect(play.center.dy, greaterThan(fixture.size.height * .50));
            if (landscape) {
              final favorite = find.byWidgetPredicate(
                (w) => w is DetailActionIcon && w.glyph == DetailActionGlyph.favorite,
              );
              expect(tester.getCenter(favorite).dy, closeTo(play.center.dy, 1));
              expect(version.left, closeTo(play.left, 1));
            } else {
              expect(version.center.dx, closeTo(play.center.dx, 1));
            }
            await captureTablet(tester, find.byKey(boundary), '${fixture.name}-movie');
          }
          final selectors = find.byKey(const ValueKey('detail_playback_selectors'));
          if (fixture.tv) {
            await tester.ensureVisible(selectors);
          } else {
            // A natural-height hero can extend past the viewport/cache area.
            // Scroll the actual page until the section is built and reached;
            // ensureVisible alone requires the element to already exist.
            await tester.scrollUntilVisible(
              selectors,
              fixture.size.height * .4,
              scrollable: find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first,
              maxScrolls: 20,
            );
          }
          await tester.pumpAndSettle();
          for (final key in ['detail_source_version']) {
            expect(tester.getSize(find.byKey(ValueKey(key))).height, greaterThanOrEqualTo(38));
          }
          expect(tester.takeException(), isNull);
          await capture('selectors');
        } finally {
          debugDefaultTargetPlatformOverride = previousPlatform;
        }
      });
    }

    Future<void> tapSeason(WidgetTester tester, String title) async {
      final header = find.byKey(const ValueKey('detail_season_picker'));
      await tester.ensureVisible(header);
      await tester.tap(header);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text(title));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
    }

    Finder episodeCardFor(String title) => find.byWidgetPredicate(
      (w) => w is MediaContextMenu && w.item is MediaItem && episodeDisplayTitle(w.item as MediaItem) == title,
    );

    bool episodeRowWatched(WidgetTester tester, String title) {
      final card = episodeCardFor(title);
      expect(card, findsOneWidget, reason: 'episode row "$title" should be visible');
      return (tester.widget<MediaContextMenu>(card).item as MediaItem).isWatched;
    }

    bool episodeRowHasProgress(WidgetTester tester, String title) {
      final card = episodeCardFor(title);
      expect(card, findsOneWidget, reason: 'episode row "$title" should be visible');
      return ((tester.widget<MediaContextMenu>(card).item as MediaItem).viewOffsetMs ?? 0) > 0;
    }

    Future<void> emit(WidgetTester tester, void Function() send) async {
      send();
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
    }

    _FakeMediaServerClient singleSeasonClient(
      MediaItem show, {
      int episodeCount = 1,
      List<MediaVersion>? mediaVersions,
      MediaFileInfo? fileInfo,
      String? artworkUrl,
    }) {
      final season = buildSeason(show, 1);
      return _FakeMediaServerClient(
        show: show,
        artworkUrl: artworkUrl,
        childrenByParent: {
          show.id: [season],
          season.id: [
            for (var index = 1; index <= episodeCount; index++)
              buildEpisode(show, season, index, mediaVersions: mediaVersions),
          ],
        },
        fileInfo: fileInfo,
      );
    }

    for (final size in [const Size(820, 1180), const Size(1180, 820), const Size(600, 960)]) {
      testWidgets('tablet detail aligns the artwork, controls and episode selection at $size', (tester) async {
        final landscape = size.width > size.height;
        final show = buildShow(summary: 'An overview of the series.').copyWith(
          thumbPath: artworkUrl,
          artPath: artworkUrl,
          ratings: const [MediaRatingSource(source: 'imdb', value: 8.2)],
        );
        final boundary = GlobalKey();
        await pumpPhoneDetail(
          tester,
          singleSeasonClient(
            show,
            episodeCount: 3,
            mediaVersions: phoneMediaVersions,
            fileInfo: phoneFileInfo,
            artworkUrl: artworkUrl,
          ),
          show,
          viewport: size,
          screenshotKey: boundary,
          theme: tabletFixtureTheme(monoTheme(dark: landscape)),
        );
        await tester.pumpAndSettle();
        final play = tester.getRect(find.byKey(const ValueKey('detail_primary_play')));
        final hero = tester.getRect(find.byKey(const ValueKey('detail_hero')));
        final title = tester.getRect(find.byKey(const ValueKey('detail_natural_title')));
        final back = tester.getRect(find.byTooltip(t.common.back));
        final version = tester.getRect(find.byKey(const ValueKey('detail_source_version')));
        final favorite = tester.getRect(
          find.byWidgetPredicate((w) => w is DetailActionIcon && w.glyph == DetailActionGlyph.favorite),
        );
        final watched = tester.getRect(
          find.byWidgetPredicate((w) => w is DetailActionIcon && w.glyph == DetailActionGlyph.watched),
        );
        final scores = tester.getRect(find.byType(MediaRatingsStrip));
        final backdrop = tester.widget<CyclingMediaBackdrop>(find.byType(CyclingMediaBackdrop));
        expect(hero.height, closeTo(size.height * (landscape ? .70 : .73), 1));
        expect(backdrop.width, size.width);
        expect(backdrop.height, closeTo(hero.height, 1));
        expect(backdrop.fit, BoxFit.cover);
        expect(title.top, greaterThan(back.bottom));
        expect(title.center.dy, greaterThan(landscape ? hero.center.dy : hero.height * .60));
        expect(play.center.dy, greaterThan(hero.height * .75));
        expect(scores.bottom, lessThan(play.top));
        expect(version.top, greaterThan(hero.bottom));
        if (landscape) {
          expect(play.width, inInclusiveRange(180, 240));
          expect(favorite.center.dy, closeTo(play.center.dy, 1));
          expect(watched.center.dy, closeTo(play.center.dy, 1));
          expect(version.left, closeTo(play.left, 1));
          expect(tester.getRect(find.byType(CollapsibleText).first).left, closeTo(version.left, 1));
        } else {
          expect(play.width, inInclusiveRange(240, 296));
          expect(favorite.top, greaterThan(play.bottom));
          expect(watched.center.dy, closeTo(favorite.center.dy, 1));
          expect((favorite.center.dx + watched.center.dx) / 2, closeTo(play.center.dx, 1));
          expect(version.width, 384);
          expect(version.center.dx, closeTo(play.center.dx, 1));
          expect(title.center.dx, closeTo(play.center.dx, 1));
        }
        expect(tester.takeException(), isNull);
        if (const bool.fromEnvironment('CAPTURE_TABLET')) await waitForFixtureArtwork(tester);
        await captureTablet(tester, find.byKey(boundary), 'detail-${size.width.toInt()}');
        await tester.drag(find.byType(CustomScrollView).first, const Offset(0, -350));
        await tester.pump(const Duration(milliseconds: 300));
        expect(
          find.byKey(ValueKey('detail_episode_number_${buildEpisode(show, buildSeason(show, 1), 1).id}')),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
        if (landscape) {
          final actions = tester.widget<FocusableActionBar>(find.byType(FocusableActionBar).first).actions;
          actions.first.focusNode!.requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pump();
          expect(FocusManager.instance.primaryFocus?.debugLabel, 'detail_favorite');
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
          await tester.pump();
          expect(FocusManager.instance.primaryFocus?.debugLabel, 'detail_watched');
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
          await tester.pump();
          expect(FocusManager.instance.primaryFocus?.debugLabel, 'detail_rating_source');
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pump();
          expect(FocusManager.instance.primaryFocus?.debugLabel, 'play_button');
          await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
          await tester.pump();
          expect(FocusManager.instance.primaryFocus?.debugLabel, 'detail_version');
        }
      });
    }

    for (final (size, scale) in [
      (const Size(1024, 768), 2.0),
      (const Size(768, 1024), 1.5),
      (const Size(599, 960), 2.0),
    ]) {
      testWidgets('tablet detail keeps large text and split-view controls reachable at $size, scale $scale', (
        tester,
      ) async {
        final show = buildShow().copyWith(
          title: 'A Long Series Title That Wraps With Larger Text',
          thumbPath: artworkUrl,
          artPath: artworkUrl,
        );
        await pumpPhoneDetail(
          tester,
          singleSeasonClient(show, artworkUrl: artworkUrl),
          show,
          viewport: size,
          textScale: scale,
          theme: tabletFixtureTheme(monoTheme(dark: false)),
        );
        final play = find.byKey(const ValueKey('detail_primary_play'));
        await tester.ensureVisible(play);
        await tester.pumpAndSettle();
        expect(play.hitTestable(), findsOneWidget);
        final version = find.byKey(const ValueKey('detail_source_version'));
        await tester.ensureVisible(version);
        await tester.pumpAndSettle();
        expect(version.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('tablet detail without artwork keeps the header compact through loading', (tester) async {
      final show = buildShow();
      final client = singleSeasonClient(show)..metadataGate = Completer<void>();
      const size = Size(820, 1180);
      await pumpPhoneDetail(tester, client, show, viewport: size, theme: tabletFixtureTheme(monoTheme(dark: true)));
      final hero = find.byKey(const ValueKey('detail_hero'));
      expect(find.byType(MediaDetailLoadingSkeleton), findsOneWidget);
      expect(tester.getSize(hero).height, lessThan(size.height * .40));
      client.metadataGate!.complete();
      await tester.pumpAndSettle();
      expect(find.byType(MediaDetailLoadingSkeleton), findsNothing);
      expect(find.byType(CyclingMediaBackdrop), findsNothing);
      expect(tester.getSize(hero).height, lessThan(size.height * .40));
      expect(tester.takeException(), isNull);
    });

    for (final size in [const Size(960, 540), const Size(1280, 720)]) {
      testWidgets('TV detail lays out the hero and episode rail at $size', (tester) async {
        final show = buildShow();
        final boundary = GlobalKey();
        await pumpPhoneDetail(
          tester,
          singleSeasonClient(show, episodeCount: 6),
          show,
          viewport: size,
          screenshotKey: boundary,
          theme: tabletFixtureTheme(monoTheme(dark: true)),
          tv: true,
        );
        await tester.pump(const Duration(seconds: 1));
        expect(tester.takeException(), isNull);
        await captureTv(tester, find.byKey(boundary), 'detail-${size.width.toInt()}');
      });
    }

    for (final fixture in [
      (name: 'phone-dark', dark: true, width: 390.0, scale: 1.0),
      (name: 'phone-light', dark: false, width: 390.0, scale: 1.0),
      (name: 'narrow-large', dark: false, width: 320.0, scale: 2.0),
    ]) {
      testWidgets('actual detail fixture ${fixture.name} keeps title and play reachable', (tester) async {
        final show = buildShow();
        final boundary = GlobalKey();
        final theme = monoTheme(dark: fixture.dark);
        await pumpPhoneDetail(
          tester,
          singleSeasonClient(show),
          show,
          viewport: Size(fixture.width, 844),
          textScale: fixture.scale,
          screenshotKey: boundary,
          theme: theme.copyWith(textTheme: theme.textTheme.apply(fontFamily: 'DetailFixture')),
        );
        await tester.pump(const Duration(seconds: 1));
        expect(find.byKey(const ValueKey('detail_primary_play')), findsOneWidget);
        expect(tester.takeException(), isNull);
        if (const bool.fromEnvironment('UPDATE_FUSION_SCREENSHOTS')) {
          await tester.runAsync(() async {
            final render = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
            final picture = await render.toImage(pixelRatio: 1);
            final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
            final file = File('docs/fixtures/detail-${fixture.name}.png');
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes!.buffer.asUint8List());
            picture.dispose();
          });
        }
      });
    }

    testWidgets('episode watch labels and artwork follow each episode even when selection changes', (tester) async {
      final show = buildShow();
      final season = buildSeason(show, 1);
      final watched = buildEpisode(show, season, 1).copyWith(viewCount: 1);
      final partial = buildEpisode(show, season, 2).copyWith(viewOffsetMs: 900000);
      final unseen = buildEpisode(show, season, 3);
      final client = _FakeMediaServerClient(
        show: show,
        childrenByParent: {
          show.id: [season],
          season.id: [watched, partial, unseen],
        },
      );
      await pumpPhoneDetail(tester, client, show, viewport: const Size(820, 1180));
      final first = find.byKey(ValueKey('detail_episode_${watched.id}'));
      await tester.ensureVisible(first);
      expect(find.descendant(of: first, matching: find.textContaining(t.libraries.watched)), findsOneWidget);
      expect(find.descendant(of: first, matching: find.byIcon(Symbols.check_rounded)), findsOneWidget);
      await tester.tap(first);
      await tester.pumpAndSettle();
      expect(find.descendant(of: first, matching: find.textContaining(t.libraries.watched)), findsOneWidget);
      final watchedAction = find.byWidgetPredicate(
        (w) => w is DetailActionIcon && w.glyph == DetailActionGlyph.watched,
      );
      expect(tester.widget<DetailActionIcon>(watchedAction).selected, isTrue);
      final second = find.byKey(ValueKey('detail_episode_${partial.id}'));
      expect(
        find.descendant(
          of: second,
          matching: find.textContaining(t.accessibility.mediaCardPartiallyWatched(percent: 50)),
        ),
        findsOneWidget,
      );
      final secondProgressBar = find.descendant(of: second, matching: find.byType(LinearProgressIndicator));
      expect(secondProgressBar, findsOneWidget);
      final progressWidget = tester.widget<LinearProgressIndicator>(secondProgressBar);
      expect(progressWidget.backgroundColor, const Color(0x60FFFFFF));
      expect(progressWidget.valueColor?.value, Colors.white);
      final numberBadge = find.byKey(ValueKey('detail_episode_number_${partial.id}'));
      expect(tester.getRect(numberBadge).bottom, lessThanOrEqualTo(tester.getRect(secondProgressBar).top));
      final third = find.byKey(ValueKey('detail_episode_${unseen.id}'));
      expect(
        find.descendant(of: third, matching: find.textContaining(t.libraries.filterCategories.unwatched)),
        findsOneWidget,
      );
      await tester.tap(second);
      await tester.pumpAndSettle();
      expect(tester.widget<DetailActionIcon>(watchedAction).selected, isFalse);
      await emit(tester, () => WatchStateNotifier().notifyWatched(item: partial, isNowWatched: true));
      expect(tester.widget<DetailActionIcon>(watchedAction).selected, isTrue);
      await tester.ensureVisible(watchedAction);
      await tester.tap(find.ancestor(of: watchedAction, matching: find.byType(IconButton)).first);
      await tester.pumpAndSettle();
      expect(client.unwatchedItems, [partial.id]);
      expect(tester.widget<DetailActionIcon>(watchedAction).selected, isFalse);
      await tester.tap(find.text(t.common.viewAll));
      await tester.pumpAndSettle();
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('all_episodes_item_0')),
          matching: find.byIcon(Symbols.check_rounded),
        ),
        findsOneWidget,
      );
    });

    testWidgets('compact season picker updates the episode rail and primary playback target', (tester) async {
      final show = buildShow();
      final first = buildSeason(show, 1).copyWith(parentTitle: show.title);
      final second = buildSeason(show, 2).copyWith(parentTitle: show.title);
      final specials = testMediaItem(
        id: 'specials',
        kind: MediaKind.season,
        title: 'Specials',
        index: 0,
        parentId: show.id,
        parentTitle: show.title,
        serverId: show.serverId,
      );
      final unnumbered = testMediaItem(
        id: 'unnumbered',
        kind: MediaKind.season,
        title: 'Bonus collection',
        parentId: show.id,
        parentTitle: show.title,
        serverId: show.serverId,
      );
      final firstEpisode = buildEpisode(show, first, 1);
      final secondEpisode = buildEpisode(show, second, 2);
      final client = _FakeMediaServerClient(
        show: show,
        childrenByParent: {
          show.id: [specials, first, second, unnumbered],
          first.id: [firstEpisode],
          second.id: [secondEpisode],
        },
      );
      await pumpPhoneDetail(tester, client, show, viewport: const Size(390, 844));
      await tester.ensureVisible(find.text('Season 1'));
      await tester.tap(find.text('Season 1'));
      await tester.pumpAndSettle();
      expect(find.text('Specials'), findsOneWidget);
      expect(find.text('Bonus collection'), findsOneWidget);
      await tester.tap(find.text('Season 2'));
      await tester.pumpAndSettle();
      expect(find.text('Season 2'), findsOneWidget);
      expect(find.text(episodeDisplayTitle(secondEpisode)), findsOneWidget);
      expect(find.text('${t.common.play} ${t.common.episodeNumber(number: 2)}'), findsOneWidget);
      expect(find.text(episodeDisplayTitle(firstEpisode)), findsNothing);
      expect(tester.takeException(), isNull);
    });

    group('view all fixture', () {
      setUpAll(() async {
        await loadTabletFonts();
        // Complete font notifications in real async before a widget test owns
        // the frame scheduler, rather than leaving callbacks at test teardown.
        await Future<void>.delayed(Duration.zero);
      });
      for (final dark in [false, true]) {
        testWidgets('view all episodes shares the detail palette and returns to the selected episode ($dark)', (
          tester,
        ) async {
          final show = buildShow();
          final boundary = GlobalKey();
          await pumpPhoneDetail(
            tester,
            singleSeasonClient(show, episodeCount: 12),
            show,
            viewport: const Size(390, 844),
            screenshotKey: boundary,
            theme: tabletFixtureTheme(monoTheme(dark: dark)),
          );
          await tester.ensureVisible(find.text(t.common.viewAll));
          final before = tester.getTopLeft(find.text(t.common.viewAll));
          await tester.tap(find.text(t.common.viewAll));
          await tester.pumpAndSettle();
          await tester.pageBack();
          await tester.pumpAndSettle();
          expect(tester.getTopLeft(find.text(t.common.viewAll)), before);
          expect(find.text('${t.common.play} ${t.common.episodeNumber(number: 1)}'), findsOneWidget);
          await tester.tap(find.text(t.common.viewAll));
          await tester.pumpAndSettle();
          final grid = find.byKey(const ValueKey('detail_episode_grid'));
          expect(grid, findsOneWidget);
          expect(tester.widget<GridView>(grid).childrenDelegate.estimatedChildCount, 12);
          final route = ModalRoute.of(tester.element(grid))!;
          expect(route, isA<MaterialPageRoute<int>>());
          expect(route.settings.name, 'detail/all-episodes');
          expect(tester.getRect(find.byType(Scaffold).last).size, const Size(390, 844));
          expect(find.byType(AppBar), findsOneWidget);
          final third = find.byKey(const ValueKey('all_episodes_item_2'));
          await tester.tap(third);
          await tester.pumpAndSettle();
          expect(grid, findsNothing);
          expect(find.text('${t.common.play} ${t.common.episodeNumber(number: 3)}'), findsOneWidget);
          final rail = tester.widget<ListView>(find.byKey(const ValueKey('detail_episode_rail_scroll')));
          expect(rail.controller!.offset, 428);
          expect(tester.takeException(), isNull);
        });
      }
    });

    for (final switchSeason in [false, true]) {
      testWidgets('pending episode grid jump cannot replace a newer ${switchSeason ? 'season' : 'card'} selection', (
        tester,
      ) async {
        final show = buildShow();
        final first = buildSeason(show, 1).copyWith(leafCount: 250);
        final second = buildSeason(show, 2);
        final episodes = [for (var number = 1; number <= 250; number++) buildEpisode(show, first, number)];
        final continuation = Completer<List<MediaItem>>();
        final client = _FakeMediaServerClient(
          show: show,
          childrenByParent: {
            show.id: [first, second],
            first.id: episodes,
            second.id: [buildEpisode(show, second, 1)],
          },
          childrenPageFuturesByStart: {'${first.id}@200': continuation.future},
        );
        await pumpPhoneDetail(tester, client, show, viewport: const Size(390, 844));
        await tester.ensureVisible(find.text(t.common.viewAll));
        await tester.tap(find.text(t.common.viewAll));
        await tester.pumpAndSettle();
        final grid = find.byKey(const ValueKey('detail_episode_grid'));
        final distant = find.byKey(const ValueKey('all_episodes_item_220'));
        await tester.scrollUntilVisible(
          distant,
          1000,
          maxScrolls: 60,
          scrollable: find.descendant(of: grid, matching: find.byType(Scrollable)).first,
        );
        await tester.pumpAndSettle();
        expect(distant.hitTestable(), findsOneWidget);
        await tester.tap(distant);
        await tester.pumpAndSettle();
        expect(grid, findsNothing);
        expect(client.childrenPageCalls.any((call) => call.parentId == first.id && call.start == 200), isTrue);

        if (switchSeason) {
          await tapSeason(tester, 'Season 2');
          await tapSeason(tester, 'Season 1');
        } else {
          final card = find.byKey(ValueKey('detail_episode_${episodes[1].id}'));
          await tester.ensureVisible(card);
          await tester.tap(card);
          await tester.pump();
        }
        final selectedNumber = switchSeason ? 1 : 2;
        expect(find.text('${t.common.play} ${t.common.episodeNumber(number: selectedNumber)}'), findsOneWidget);
        continuation.complete(episodes);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump();
        expect(find.text('${t.common.play} ${t.common.episodeNumber(number: selectedNumber)}'), findsOneWidget);
        expect(find.text('${t.common.play} ${t.common.episodeNumber(number: 221)}'), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }

    for (final (tone, artwork, dark) in artworkContrastCases) {
      testWidgets(
        'detail episode, group, cast and related text meets contrast on $tone artwork in ${dark ? 'dark' : 'light'} appearance',
        (tester) async {
          final url = 'https://detail-artwork.fixture/contrast-$tone.png';
          final show = buildShow().copyWith(
            thumbPath: url,
            artPath: url,
            roles: const [MediaRole(tag: 'First Actor', role: 'Lead')],
            genres: const ['Fantasy'],
          );
          final related = testMediaItem(
            id: 'related',
            kind: MediaKind.movie,
            title: 'Related film',
            serverId: 'server_1',
          ).copyWith(year: 1999);
          final client = singleSeasonClient(show, episodeCount: 12, artworkUrl: url)
            ..pendingRelated = Future.value([
              MediaHub(id: 'related', title: 'Related', type: 'movie', items: [related]),
            ]);
          await pumpPhoneDetail(
            tester,
            client,
            show,
            viewport: const Size(390, 844),
            theme: monoTheme(dark: dark),
          );
          final hero = find.byKey(const ValueKey('detail_hero'));
          for (var attempt = 0; attempt < 50; attempt++) {
            await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
            await tester.pump(const Duration(milliseconds: 100));
            if (HomeThemeScope.read(tester.element(hero))?.color != AmbientPaletteExtractor.defaultFallback) break;
          }
          await tester.pump(const Duration(milliseconds: 700));
          final surface = HomeThemeScope.colorOf(tester.element(hero));
          final sampled = Color.lerp(AmbientPaletteExtractor.defaultFallback, artwork, .76)!;
          expect(
            surface.computeLuminance(),
            closeTo(sampled.computeLuminance(), .01),
            reason: 'the actual page must use the decoded $tone poster',
          );
          void checkInk(Finder label, {Color? background}) {
            final paragraph = tester.renderObject<RenderParagraph>(
              find.descendant(of: label, matching: find.byType(RichText)).first,
            );
            final ink = paragraph.text.style!.color!;
            final base = background ?? surface;
            final a = Color.alphaBlend(ink, base).computeLuminance() + .05;
            final b = base.computeLuminance() + .05;
            expect(
              a > b ? a / b : b / a,
              greaterThanOrEqualTo(4.5),
              reason: '${paragraph.text.toPlainText()} uses $ink on $base',
            );
          }

          for (final key in ['detail_plain_metadata', 'detail_secondary_metadata']) {
            final metadata = find.byKey(ValueKey(key));
            if (metadata.evaluate().isNotEmpty) checkInk(metadata);
          }
          for (final card in [
            'detail_season_picker',
            'detail_episode_season_1_episode_1',
            'detail_episode_season_1_episode_2',
          ]) {
            final labels = find.descendant(of: find.byKey(ValueKey(card)), matching: find.byType(Text));
            expect(labels, findsWidgets);
            for (final text in labels.evaluate()) {
              final label = find.byElementPredicate((e) => identical(e, text));
              if (RegExp(r'^\d+$').hasMatch((text.widget as Text).data ?? '')) {
                final badge = tester.widget<DecoratedBox>(
                  find.ancestor(of: label, matching: find.byType(DecoratedBox)).first,
                );
                final scrim = (badge.decoration as BoxDecoration).color!;
                checkInk(label, background: Color.alphaBlend(scrim, Colors.white));
              } else {
                checkInk(label);
              }
            }
          }
          for (final group in ['1–10', '11–12']) {
            final label = find.text(group);
            final chip = tester.widget<Container>(find.ancestor(of: label, matching: find.byType(Container)).first);
            checkInk(label, background: (chip.decoration as BoxDecoration).color!);
          }
          final genre = find.widgetWithText(Chip, 'Fantasy');
          checkInk(
            find.descendant(of: genre, matching: find.text('Fantasy')),
            background: tester.widget<Chip>(genre).color!.resolve({}),
          );
          for (final label in [
            'First Actor',
            'Lead',
            t.explore.detail.relatedMedia,
            t.libraries.all,
            'Related film',
            '1999 · ${t.common.mediaKind.movie}',
          ]) {
            expect(find.text(label), findsOneWidget);
            checkInk(find.text(label));
          }
          expect(tester.takeException(), isNull);
        },
      );
    }

    testWidgets('actual detail fixture phone-show-cast keeps the prototype section rhythm', (tester) async {
      final show = buildShow(summary: 'A concise overview that sits between the source card and the episode rail.')
          .copyWith(
            year: 2026,
            studio: 'Example Studio',
            contentRating: 'TV-14',
            genres: const ['Animation', 'Fantasy'],
            roles: const [
              MediaRole(tag: 'First Actor', role: 'Lead'),
              MediaRole(tag: 'Second Actor', role: 'Support'),
              MediaRole(tag: 'Third Actor', role: 'Guest'),
            ],
          );
      final boundary = GlobalKey();
      final theme = monoTheme(dark: true);
      await pumpPhoneDetail(
        tester,
        singleSeasonClient(show, episodeCount: 12, mediaVersions: phoneMediaVersions, fileInfo: phoneFileInfo),
        show,
        viewport: const Size(390, 844),
        screenshotKey: boundary,
        theme: theme.copyWith(textTheme: theme.textTheme.apply(fontFamily: 'DetailFixture')),
      );
      await tester.pump(const Duration(seconds: 1));
      expect(find.byKey(const ValueKey('detail_primary_play')), findsOneWidget);
      expect(find.text(t.common.viewAll), findsOneWidget);
      expect(find.text('First Actor'), findsOneWidget);
      final pageScroll = find.descendant(of: find.byType(CustomScrollView), matching: find.byType(Scrollable)).first;
      final sourceField = find.byKey(const ValueKey('detail_source_version'));
      await tester.scrollUntilVisible(sourceField, 250, scrollable: pageScroll);
      final source = tester.widget<AppSelectField<String>>(sourceField);
      expect(source.value, 'source-1080');
      expect(source.options, hasLength(2));
      expect(source.inlineContent, isNotNull);
      expect(
        find.descendant(of: sourceField, matching: find.textContaining(t.detailPlayback.versionCount(n: 2))),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      if (const bool.fromEnvironment('UPDATE_FUSION_SCREENSHOTS')) {
        await tester.runAsync(() async {
          final render = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final picture = await render.toImage(pixelRatio: 1);
          final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
          final file = File('docs/fixtures/detail-phone-show-cast.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          picture.dispose();
        });
      }

      Future<void> selectEpisodeAndVerifyPlay(int number) async {
        final card = find.byKey(ValueKey('detail_episode_season_1_episode_$number'));
        await tester.scrollUntilVisible(card, 250, scrollable: pageScroll);
        // A built horizontal card can still extend beyond the touch viewport.
        // Reveal it on both axes before tapping its actual visible target.
        await tester.ensureVisible(card);
        await tester.pumpAndSettle();
        await tester.tap(card);
        await tester.pump();
        final outline = find.byKey(ValueKey('detail_episode_outline_season_1_episode_$number'));
        final frame = tester.widget<DecoratedBox>(outline).decoration as BoxDecoration;
        final stroke = (frame.border! as Border).top.width;
        final bounds = tester.getRect(outline);
        final image = tester.getRect(find.byKey(ValueKey('detail_episode_thumb_season_1_episode_$number')));
        expect(image.left - bounds.left, greaterThan(stroke));
        expect(image.top - bounds.top, greaterThan(stroke));
        expect(bounds.right - image.right, greaterThan(stroke));
        expect(bounds.bottom - image.bottom, greaterThan(stroke));
        final viewport = tester.getRect(find.byKey(const ValueKey('detail_episode_rail_scroll')));
        expect(bounds.intersect(viewport), bounds, reason: 'the whole selection frame must be visible');
        for (final other in tester.widgetList<DecoratedBox>(
          find.byWidgetPredicate(
            (widget) => widget is DecoratedBox && widget.key.toString().contains('detail_episode_outline_'),
          ),
        )) {
          if (other.key != tester.widget(outline).key) expect((other.decoration as BoxDecoration).border, isNull);
        }
        final primaryPlay = find.byKey(const ValueKey('detail_primary_play'));
        await tester.scrollUntilVisible(primaryPlay, -250, scrollable: pageScroll, maxScrolls: 20);
        await tester.pump();
        expect(
          find.descendant(
            of: primaryPlay,
            matching: find.text('${t.common.play} ${t.common.episodeNumber(number: number)}'),
          ),
          findsOneWidget,
        );
      }

      await selectEpisodeAndVerifyPlay(2);
      await tester.scrollUntilVisible(find.text('11–12'), 250, scrollable: pageScroll);
      await tester.tap(find.text('11–12'));
      await tester.pumpAndSettle();
      await selectEpisodeAndVerifyPlay(12);
      await tester.scrollUntilVisible(find.text('1–10'), 250, scrollable: pageScroll);
      await tester.tap(find.text('1–10'));
      await tester.pumpAndSettle();
      await selectEpisodeAndVerifyPlay(1);
      await tester.pump(const Duration(seconds: 1));

      await tester.tap(find.byTooltip(t.explore.detail.moreActions));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.explore.detail.viewMediaInfo));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(tester.getRect(find.byKey(const ValueKey('detail_technical_info'))).top, greaterThanOrEqualTo(0));
      tester.state<CastMemberStripState>(find.byType(CastMemberStrip)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'detail_technical_video');
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('detail_technical_info')), findsOneWidget);
      expect(find.textContaining('/media/shows/the-show/S01E01-1080p.mkv'), findsOneWidget);
      final filePart = phoneFileInfo.versions.first.parts.first;
      expect(filePart.fileSize, 238_000_000);
      expect(filePart.fileSizeFormatted, '226.97 MB', reason: 'existing binary MB formatter keeps two decimal places');
      final technical = tester.widget<MediaDetailTechnicalInfo>(find.byType(MediaDetailTechnicalInfo));
      expect(technical.targetKey, buildEpisode(show, buildSeason(show, 1), 1).globalKey);
      expect(technical.versionIndex, 0);
      if (technical.sourceId != null) {
        expect(technical.sourceId, phoneFileInfo.versions.first.id);
      }
      final pathRow = find.descendant(
        of: find.byKey(const ValueKey('detail_technical_info')),
        matching: find.text(filePart.filePath!),
      );
      expect(pathRow, findsOneWidget);
      final fileCard = find.ancestor(of: pathRow, matching: find.byType(Container)).first;
      expect(
        find.descendant(of: fileCard, matching: find.textContaining(filePart.fileSizeFormatted!)),
        findsOneWidget,
        reason: 'the exact localized size row belongs to the same file card as the selected source path',
      );
      expect(tester.takeException(), isNull);
      if (const bool.fromEnvironment('UPDATE_FUSION_SCREENSHOTS')) {
        await tester.runAsync(() async {
          final render = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final picture = await render.toImage(pixelRatio: 1);
          final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
          final file = File('docs/fixtures/detail-phone-show-cast-scrolled.png');
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes!.buffer.asUint8List());
          picture.dispose();
        });
      }
    });

    for (final kind in ['series', 'movie', 'four']) {
      final series = kind == 'series';
      final four = kind == 'four';
      testWidgets('390px Android $kind detail positions the title over artwork and scores below Play', (tester) async {
        final url = 'https://detail-artwork.fixture/${series ? 'series' : 'movie'}.png';
        tester.view.padding = const FakeViewPadding(top: 38);
        addTearDown(tester.view.resetPadding);
        await tester.runAsync(loadPreviewFonts);
        LocaleSettings.setLocaleSync(AppLocale.zh);
        final item =
            testMediaItem(
              id: kind,
              backend: MediaBackend.emby,
              kind: series ? MediaKind.show : MediaKind.movie,
              title: series ? '一念永恒' : '沙丘：第二部',
              serverId: 'server_1',
              serverName: 'Emby',
              thumbPath: url,
              artPath: url,
              year: 2024,
              studio: series ? 'Tencent Video' : null,
              genres: series ? ['动画'] : ['科幻', '冒险'],
              summary: series
                  ? '平凡少年踏上修行之路，在一次次奇遇中寻找属于自己的答案。热血与羁绊交织，一段新的旅程就此展开。'
                  : '当命运将熟悉的世界推向未知，一场关于选择、信念与人性的旅程缓缓展开。',
              childCount: series ? 4 : null,
              durationMs: (series ? 21 : 167) * 60000,
              mediaVersions: series ? null : phoneMediaVersions.reversed.toList(),
            ).copyWith(
              ratings: [
                MediaRatingSource(source: 'critic', value: series ? 8.6 : 8.3),
                const MediaRatingSource(source: 'imdb', value: 8.2),
                if (four) ...const [
                  MediaRatingSource(source: 'tmdb', value: 7.5),
                  MediaRatingSource(source: 'rottenTomatoesCritic', value: 9.1),
                  MediaRatingSource(source: 'simkl', value: 5.7),
                ],
              ],
            );
        final settings = await SettingsService.getInstance();
        await settings.write(SettingsService.ratingSourceOrder, [
          'critic',
          'imdb',
          'tmdb',
          'rottenTomatoesCritic',
          'simkl',
        ]);
        final season = testMediaItem(
          id: 'season4',
          title: '第 4 季',
          kind: MediaKind.season,
          backend: item.backend,
          index: 4,
          parentId: item.id,
          serverId: item.serverId,
          serverName: item.serverName,
        );
        final client = _FakeMediaServerClient(
          show: item,
          serverBackend: MediaBackend.emby,
          artworkUrl: url,
          childrenByParent: series
              ? {
                  item.id: [season],
                  season.id: [
                    for (var i = 1; i <= 4; i++)
                      testMediaItem(
                        id: 'ep$i',
                        kind: MediaKind.episode,
                        backend: item.backend,
                        title: '第 $i 集',
                        index: i,
                        parentId: season.id,
                        parentIndex: season.index,
                        grandparentId: item.id,
                        serverId: item.serverId,
                        serverName: item.serverName,
                        thumbPath: url,
                        durationMs: 21 * 60000,
                        mediaVersions: phoneMediaVersions,
                      ),
                  ],
                }
              : {},
          fileInfo: phoneFileInfo,
        );
        final boundary = GlobalKey();
        final base = monoTheme(dark: true);
        await pumpPhoneDetail(
          tester,
          client,
          item,
          viewport: const Size(390, 844),
          screenshotKey: boundary,
          theme: base.copyWith(
            platform: TargetPlatform.android,
            textTheme: base.textTheme.apply(fontFamily: 'DetailFixture'),
          ),
        );
        for (var i = 0; i < 50; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 100));
          if (HomeThemeScope.colorOf(tester.element(find.byKey(const ValueKey('detail_hero')))) !=
              AmbientPaletteExtractor.defaultFallback) {
            break;
          }
        }
        await tester.pumpAndSettle();
        expect(
          HomeThemeScope.colorOf(tester.element(find.byKey(const ValueKey('detail_hero')))),
          isNot(AmbientPaletteExtractor.defaultFallback),
        );
        if (captureFolder.isNotEmpty) {
          await tester.runAsync(() async {
            final render = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
            final image = await render.toImage();
            final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
            await File('$captureFolder/detail-$kind.png').writeAsBytes(bytes!.buffer.asUint8List());
            image.dispose();
          });
        }
        final title = tester.getRect(find.byKey(const ValueKey('detail_natural_title')));
        final play = tester.getRect(find.byKey(const ValueKey('detail_primary_play')));
        expect(title.top, closeTo(series ? 320 : 357, 3));
        expect(play.left, 24);
        expect(play.right, 366);
        expect(play.top, greaterThan(title.bottom));
        final score = find.text('8.2').hitTestable();
        expect(score, findsOneWidget);
        expect(tester.getTopLeft(score).dy, greaterThanOrEqualTo(play.bottom));
        if (four) {
          final scores = ['8.3', '8.2', '75%', '91%'].map((s) => tester.getRect(find.text(s).hitTestable())).toList();
          expect(scores.last.center.dy, closeTo(scores.first.center.dy, 1));
          expect(find.text('5.7'), findsNothing);
        }
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('phone collapses the entire rating row while loading and after an unrated response', (tester) async {
      final row = buildShow().copyWith(userRating: 9.9);
      final client = singleSeasonClient(row)..metadataGate = Completer<void>();
      await pumpPhoneDetail(
        tester,
        client,
        row,
        viewport: const Size(390, 844),
        theme: monoTheme(dark: true).copyWith(platform: TargetPlatform.android),
      );
      expect(find.text(t.ratingDetails.noPublicRating), findsNothing);

      client.metadataGate!.complete();
      await tester.pumpAndSettle();
      expect(find.text(t.ratingDetails.noPublicRating), findsNothing);
      expect(tester.getSize(find.byType(MediaRatingsStrip)).height, 0);
      expect(find.text('9.9'), findsNothing);
    });

    testWidgets('phone shows list scores immediately and merges refreshed public sources for the same item', (
      tester,
    ) async {
      final row = buildShow().copyWith(
        userRating: 9.9,
        ratings: const [
          MediaRatingSource(source: 'imdb', value: 8.1),
          MediaRatingSource(source: 'tmdb', value: 7.5),
        ],
      );
      final detail = row.copyWith(ratings: const [MediaRatingSource(source: 'imdb', value: 8.4)]);
      final client = singleSeasonClient(detail)..metadataGate = Completer<void>();
      await pumpPhoneDetail(tester, client, row);
      final scores = find.byType(MediaRatingsStrip);
      Finder score(String value) => find.descendant(of: scores, matching: find.text(value));

      expect(score('8.1').hitTestable(), findsOneWidget);
      expect(score('75%').hitTestable(), findsOneWidget);
      client.metadataGate!.complete();
      await tester.pump();
      await tester.pump();
      expect(score('8.4').hitTestable(), findsOneWidget);
      expect(score('8.1'), findsNothing);
      expect(score('75%').hitTestable(), findsOneWidget);
      expect(find.byKey(const ValueKey('detail_personal_rating_target')), findsNothing);
      expect(find.bySemanticsLabel(RegExp(RegExp.escape(t.explore.detail.yourRating))), findsNothing);
      await tester.tap(find.byTooltip(t.explore.detail.moreActions));
      await tester.pumpAndSettle();
      expect(find.text(t.explore.detail.viewMediaInfo), findsOneWidget);
      expect(find.text(t.explore.detail.yourRating), findsNothing);
    });

    testWidgets('phone replenishes detail ratings by provider ID and clears them when MDBList disconnects', (
      tester,
    ) async {
      final response = Completer<http.Response>();
      final requests = <http.Request>[];
      final ratingsClient = MdblistClient(
        const TrackerSession(accessToken: 'access', createdAt: 1900000000, expiresAt: 4000000000),
        onSessionInvalidated: () => fail('unexpected sign-out'),
        httpClient: MockClient((request) {
          requests.add(request);
          return response.future;
        }),
      );
      final trackers = _PublicRatingsTrackers(ratingsClient);
      addTearDown(trackers.dispose);
      addTearDown(ratingsClient.dispose);

      final show = buildShow().copyWith(
        raw: {
          'ProviderIds': {'Tmdb': '95396'},
        },
        ratings: const [MediaRatingSource(source: 'imdb', value: 8.1)],
      );
      final client = singleSeasonClient(show)..onDeckGate = Completer<void>();
      await pumpPhoneDetail(tester, client, show, trackers: trackers);
      final strip = find.byType(MediaRatingsStrip);
      Finder score(String value) => find.descendant(of: strip, matching: find.text(value));

      expect(score('8.1'), findsOneWidget);
      expect(requests.single.url.path, '/tmdb/show/95396/');
      response.complete(
        http.Response(
          jsonEncode({
            'ratings': [
              {'source': 'imdb', 'value': 9.9},
              {'source': 'popcorn', 'value': 87},
            ],
          }),
          200,
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(score('8.1'), findsOneWidget);
      expect(score('9.9'), findsNothing);
      expect(score('87%'), findsOneWidget);
      client.onDeckGate!.complete();
      await tester.pumpAndSettle();
      expect(requests, hasLength(1));

      trackers.disconnectRatings();
      await tester.pumpAndSettle();
      expect(score('8.1'), findsOneWidget);
      expect(score('87%'), findsNothing);
    });

    testWidgets('narrow large-text source card keeps the version label inside the row', (tester) async {
      final show = buildShow();
      await pumpPhoneDetail(
        tester,
        singleSeasonClient(show, mediaVersions: phoneMediaVersions, fileInfo: phoneFileInfo),
        show,
        viewport: const Size(320, 844),
        textScale: 2,
      );
      await tester.pump(const Duration(seconds: 1));

      final sourceCard = find.byKey(const ValueKey('detail_source_version'));
      expect(sourceCard, findsOneWidget);
      final field = tester.widget<AppSelectField<String>>(sourceCard);
      expect(field.options, hasLength(2));
      for (final text in find.descendant(of: sourceCard, matching: find.byType(Text)).evaluate()) {
        expect(tester.getRect(find.byWidget(text.widget)).right, lessThanOrEqualTo(tester.getRect(sourceCard).right));
      }
      expect(tester.takeException(), isNull);
    });

    for (final fixture in [
      (name: 'phone-dark', dark: true, size: const Size(390, 844), scale: 1.0, tv: false),
      (name: 'narrow-large', dark: false, size: const Size(320, 844), scale: 2.0, tv: false),
      (name: 'tv', dark: true, size: const Size(1280, 720), scale: 1.0, tv: true),
      (name: 'tablet-landscape', dark: true, size: const Size(1024, 768), scale: 1.0, tv: false),
      (name: 'tablet-portrait', dark: false, size: const Size(768, 1024), scale: 1.0, tv: false),
    ]) {
      testWidgets('detail first-load skeleton ${fixture.name} keeps the hero rhythm', (tester) async {
        TvDetectionService.debugSetAppleTVOverride(fixture.tv);
        addTearDown(() => TvDetectionService.debugSetAppleTVOverride(null));
        await tester.runAsync(() async {
          await (FontLoader('DetailFixture')..addFont(rootBundle.load('assets/go-noto-current-regular.ttf'))).load();
          await (FontLoader(
            'packages/material_symbols_icons/MaterialSymbolsRounded',
          )..addFont(rootBundle.load('packages/material_symbols_icons/lib/fonts/MaterialSymbolsRounded.ttf'))).load();
        });
        await tester.pump();
        final tablet = fixture.name.startsWith('tablet-');
        final show = buildShow().copyWith(artPath: tablet ? artworkUrl : null);
        final client = singleSeasonClient(show)..metadataGate = Completer<void>();
        final boundary = GlobalKey();
        final theme = monoTheme(dark: fixture.dark);
        await pumpPhoneDetail(
          tester,
          client,
          show,
          viewport: fixture.size,
          textScale: fixture.scale,
          screenshotKey: boundary,
          theme: tablet
              ? tabletFixtureTheme(theme)
              : theme.copyWith(textTheme: theme.textTheme.apply(fontFamily: 'DetailFixture')),
        );

        expect(find.byType(MediaDetailLoadingSkeleton), findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(tester.takeException(), isNull);
        if (tablet) {
          final landscape = fixture.size.width > fixture.size.height;
          final hero = tester.getRect(find.byKey(const ValueKey('detail_hero')));
          final play = tester.getRect(
            find.byWidgetPredicate((w) => w is AmbientSkeletonBox && w.width == (landscape ? 224 : 288)),
          );
          expect(hero.height, closeTo(fixture.size.height * (landscape ? .70 : .73), 1));
          expect(play.center.dy, greaterThan(hero.height * .75));
          final icon = find.byWidgetPredicate(
            (w) => w is AmbientSkeletonBox && w.shape == BoxShape.circle && w.width == 48,
          );
          if (landscape) {
            expect(tester.getCenter(icon.first).dy, closeTo(play.center.dy, 1));
          } else {
            expect(play.center.dx, closeTo(hero.center.dx, 1));
            expect(tester.getRect(icon.first).top, greaterThan(play.bottom));
          }
          await captureTablet(tester, find.byKey(boundary), '${fixture.name}-loading');
        }

        if (const bool.fromEnvironment('UPDATE_FUSION_SCREENSHOTS')) {
          await tester.runAsync(() async {
            final render = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
            final picture = await render.toImage(pixelRatio: 1);
            final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
            final file = File('docs/fixtures/detail-loading-${fixture.name}.png');
            await file.parent.create(recursive: true);
            await file.writeAsBytes(bytes!.buffer.asUint8List());
            picture.dispose();
          });
        }
        client.metadataGate!.complete();
        await tester.pumpWidget(const SizedBox());
      });
    }

    for (final dark in [false, true]) {
      testWidgets('detail artwork blends into its page with readable text in ${dark ? 'dark' : 'light'} appearance', (
        tester,
      ) async {
        LocaleSettings.setLocaleSync(AppLocale.zh);
        await (FontLoader('DetailFixture')..addFont(rootBundle.load('assets/go-noto-current-regular.ttf'))).load();
        await (FontLoader(
          'packages/material_symbols_icons/MaterialSymbolsRounded',
        )..addFont(rootBundle.load('packages/material_symbols_icons/lib/fonts/MaterialSymbolsRounded.ttf'))).load();
        final movie = testMediaItem(
          id: 'detail-dune',
          kind: MediaKind.movie,
          backend: MediaBackend.jellyfin,
          title: '沙丘：第二部',
          summary: '一段旅程，延续到沙丘深处。',
          serverId: 'server_1',
          thumbPath: artworkUrl,
          artPath: artworkUrl,
          year: 2024,
        );
        final boundary = GlobalKey();
        final base = monoTheme(dark: dark);
        await pumpPhoneDetail(
          tester,
          _FakeMediaServerClient(show: movie, childrenByParent: const {}, artworkUrl: artworkUrl),
          movie,
          viewport: const Size(390, 844),
          screenshotKey: boundary,
          theme: base.copyWith(textTheme: base.textTheme.apply(fontFamily: 'DetailFixture')),
        );
        for (var i = 0; i < 30; i++) {
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
          await tester.pump(const Duration(milliseconds: 100));
          final context = tester.element(find.byKey(const ValueKey('detail_hero')));
          if (HomeThemeScope.read(context)?.color != AmbientPaletteExtractor.defaultFallback) break;
        }
        await tester.pump(const Duration(milliseconds: 700));
        // Buttons animate their own inherited theme after the page palette
        // settles; give that final transition a frame before sampling icons.
        await tester.pump(const Duration(milliseconds: 300));
        final context = tester.element(find.byKey(const ValueKey('detail_hero')));
        final theme = Theme.of(context);
        final surface = HomeThemeScope.colorOf(context);
        expect(surface, isNot(base.scaffoldBackgroundColor));
        expect(surface, isNot(AmbientPaletteExtractor.defaultFallback));
        expect(theme.brightness, base.brightness, reason: 'artwork must not force the selected appearance');
        final light = theme.colorScheme.onSurface.computeLuminance();
        final background = surface.computeLuminance();
        final contrast = light > background ? (light + .05) / (background + .05) : (background + .05) / (light + .05);
        expect(contrast, greaterThanOrEqualTo(4.5));
        expect(theme.textTheme.bodyMedium!.color, theme.colorScheme.onSurface);
        for (final glyph in [DetailActionGlyph.favorite, DetailActionGlyph.watched]) {
          final action = tester.element(
            find.byWidgetPredicate((widget) => widget is DetailActionIcon && widget.glyph == glyph),
          );
          expect(
            IconTheme.of(action).color!.computeLuminance(),
            greaterThan(.5),
            reason:
                'bare action $glyph must stay readable over the dark artwork surface; '
                'page foreground ${theme.colorScheme.onSurface}, '
                'action foreground ${Theme.of(action).colorScheme.onSurface}, '
                'icon theme ${IconTheme.of(action).color}',
          );
        }
        expect(
          tester.widget<Text>(find.byKey(const ValueKey('detail_natural_title'))).style!.color,
          theme.colorScheme.onSurface,
        );
        final backdrop = tester.widget<CyclingMediaBackdrop>(find.byType(CyclingMediaBackdrop));
        expect(backdrop.height, backdrop.height.roundToDouble(), reason: 'no fractional-pixel artwork edge');
        expect(tester.takeException(), isNull);
        await tester.runAsync(() async {
          final render = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          final image = await render.toImage(pixelRatio: 1);
          final raw = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
          final seam = backdrop.height.toInt();
          final expected = [(surface.r * 255).round(), (surface.g * 255).round(), (surface.b * 255).round()];
          for (var y = seam - 4; y < seam + 5; y++) {
            for (var channel = 0; channel < 3; channel++) {
              expect(raw.getUint8((y * image.width + 4) * 4 + channel), expected[channel], reason: 'seam row $y');
            }
          }
          if (const bool.fromEnvironment('UPDATE_FUSION_SCREENSHOTS')) {
            final png = await image.toByteData(format: ui.ImageByteFormat.png);
            await File(
              'docs/fixtures/detail-artwork-${dark ? 'dark' : 'light'}.png',
            ).writeAsBytes(png!.buffer.asUint8List());
          }
          image.dispose();
        });
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(seconds: 6));
      });
    }

    testWidgets('phone hero title fallback follows its accessible page foreground', (tester) async {
      final show = buildShow();
      final theme = monoTheme(dark: false);
      await pumpPhoneDetail(tester, singleSeasonClient(show), show, theme: theme);

      final heroTitle = tester.widget<Text>(find.byKey(const ValueKey('detail_natural_title')));
      final context = tester.element(find.byKey(const ValueKey('detail_natural_title')));
      expect(heroTitle.style?.color, Theme.of(context).colorScheme.onSurface);
    });

    testWidgets('paints the item before the on-deck lookup settles', (tester) async {
      // Jellyfin needs a second round trip for on-deck; the phone/desktop
      // layout must not wait for it. Scoped to non-TV deliberately: on TV the
      // foreground stays at opacity 0 until `_isTvDetailReadyToReveal` is
      // satisfied, which this change does not move (see the TV counterpart).
      final show = buildShow();
      final season1 = buildSeason(show, 1);
      MediaItem episode(int number, {required int viewCount}) => testMediaItem(
        id: 'episode_$number',
        backend: MediaBackend.jellyfin,
        kind: MediaKind.episode,
        title: 'Episode $number',
        index: number,
        parentIndex: season1.index,
        parentId: season1.id,
        grandparentId: show.id,
        serverId: show.serverId,
        serverName: show.serverName,
        viewCount: viewCount,
      );

      final client = _FakeMediaServerClient(
        show: show,
        childrenByParent: {
          show.id: [season1],
          season1.id: [episode(1, viewCount: 1), episode(2, viewCount: 0)],
        },
      )..onDeckGate = Completer<void>();

      await pumpPhoneDetail(tester, client, show);

      // On-deck is still in flight, but the item has landed.
      expect(client.earlyPaints, hasLength(1));
      expect(find.byType(CircularProgressIndicator), findsNothing, reason: 'painted without waiting for on-deck');

      // Settling with no on-deck must not drop the episode-derived fallback
      // that `_ensureFallbackOnDeckEpisode` supplies.
      client.onDeckGate!.complete();
      for (var i = 0; i < 6; i++) {
        await tester.pump();
      }
      await tester.pump(const Duration(milliseconds: 300));

      expect(
        find.text('${t.common.play} ${t.common.episodeNumber(number: 2)}'),
        findsOneWidget,
        reason: 'fallback survives a settled empty on-deck',
      );
      expect(find.text('${t.common.play} ${t.common.episodeNumber(number: 1)}'), findsNothing);
    });

    testWidgets('returning from playback refreshes watch state without the full-screen loader', (tester) async {
      // The post-playback refresh used to re-run _loadFullMetadata, which
      // raises _isLoadingMetadata — build then swaps the whole detail subtree
      // for a spinner — and refetches seasons, episodes and extras.
      final show = buildShow();
      final season1 = buildSeason(show, 1);
      final episode1 = buildEpisode(show, season1, 1);
      final episode2 = buildEpisode(show, season1, 2);

      final client = _FakeMediaServerClient(
        show: show,
        childrenByParent: {
          show.id: [season1],
          season1.id: [episode1, episode2],
        },
      )..onDeckEpisode = episode1;
      final observer = _RecordingNavigatorObserver(popVideoPlayerImmediately: true);

      await pumpPhoneDetail(tester, client, show, observer: observer);

      expect(
        find.text('${t.common.play} ${t.common.episodeNumber(number: 1)}'),
        findsOneWidget,
        reason: 'play button targets the on-deck episode',
      );
      expect(find.text('1. Episode S1E1'), findsOneWidget);
      final childrenCallsBeforePlayback = client.childrenPageCalls.length;
      observer.pushedRouteNames.clear();

      // The next fetchItemWithOnDeck — the post-playback refresh — reports
      // the following episode as on deck.
      client.onDeckEpisode = episode2;

      await tester.tap(
        find.descendant(
          of: find.byType(FocusableActionBar),
          matching: find.byWidgetPredicate(
            (widget) => widget is DetailActionIcon && widget.glyph == DetailActionGlyph.play,
          ),
        ),
      );
      // Pump the push, the immediate pop, and the refresh round-trip one
      // frame at a time: the old full-reload path swapped in a loading
      // scaffold here and unmounted the episode list.
      for (var i = 0; i < 8; i++) {
        await tester.pump();
        expect(
          find.byType(MediaDetailLoadingSkeleton),
          findsNothing,
          reason: 'playback return must not raise the full-screen loader',
        );
        expect(
          find.byType(CircularProgressIndicator).evaluate().length,
          find
              .descendant(
                of: find.byKey(const ValueKey('detail_playback_selectors')),
                matching: find.byType(CircularProgressIndicator),
              )
              .evaluate()
              .length,
          reason: 'only the source selectors may show a local probe indicator while loaded content remains',
        );
        expect(
          find.text('1. Episode S1E1'),
          findsOneWidget,
          reason: 'loaded episode rows must survive the playback return',
        );
      }
      await tester.pump(const Duration(milliseconds: 300));

      expect(observer.pushedRouteNames, contains(kVideoPlayerRouteName));
      // Watch state did refresh: the play button now targets the next episode.
      expect(find.text('${t.common.play} ${t.common.episodeNumber(number: 2)}'), findsOneWidget);
      // The lightweight refresh fetches the item + on-deck only — no season
      // or episode page refetch, no early-paint (both are full-loader work).
      expect(client.childrenPageCalls.length, childrenCallsBeforePlayback);
      expect(client.earlyPaints, hasLength(1));
    });

    testWidgets('deleting a first-route detail cancels plain Play while preferences resolve', (tester) async {
      final movie = testMediaItem(
        id: 'deleted_movie',
        backend: MediaBackend.jellyfin,
        kind: MediaKind.movie,
        title: 'Deleted movie',
        serverId: 'server_1',
      );
      final client = _FakeMediaServerClient(show: movie, childrenByParent: const {});
      final observer = _RecordingNavigatorObserver(popVideoPlayerImmediately: true);
      await pumpPhoneDetail(tester, client, movie, observer: observer);
      observer.pushedRouteNames.clear();
      final play = find.ancestor(
        of: find.descendant(
          of: find.byType(FocusableActionBar),
          matching: find.byWidgetPredicate(
            (widget) => widget is DetailActionIcon && widget.glyph == DetailActionGlyph.play,
          ),
        ),
        matching: find.byType(FilledButton),
      );
      final detail = tester.state(find.byType(MediaDetailScreen)) as DeletionAware;
      // Invoke the real control synchronously so deletion lands during Play's
      // first await, before its preferences continuation can push the player.
      tester.widget<FilledButton>(play).onPressed!();
      detail.onDeletionEvent(
        DeletionEvent(
          itemId: movie.id,
          serverId: ServerId('server_1'),
          parentChain: const [],
          mediaType: 'movie',
          origin: DeletionOrigin.serverPush,
        ),
      );
      await tester.pumpAndSettle();
      expect(observer.pushedRouteNames, isNot(contains(kVideoPlayerRouteName)));
      expect(find.text(t.messages.mediaUnavailable), findsOneWidget);
    });

    testWidgets('deleting a first-route show cancels its pending download options', (tester) async {
      final show = buildShow();
      final client = _FakeMediaServerClient(show: show, childrenByParent: const {});
      await pumpPhoneDetail(tester, client, show);
      await tester.tap(find.byTooltip(t.explore.detail.moreActions));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.explore.detail.downloadMovie));
      await tester.pumpAndSettle();
      expect(find.text(t.downloads.unwatchedOnly), findsOneWidget);
      DeletionNotifier().notify(
        DeletionEvent(
          itemId: show.id,
          serverId: ServerId('server_1'),
          parentChain: const [],
          mediaType: 'show',
          origin: DeletionOrigin.serverPush,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.downloads.unwatchedOnly));
      await tester.pumpAndSettle();
      expect(find.text(t.downloads.keepSynced), findsNothing);
      expect(find.byType(Dialog), findsNothing);
      expect(find.text(t.messages.mediaUnavailable), findsOneWidget);
    });

    testWidgets('omits the removed director footer even when it is the only additional info', (tester) async {
      final movie = testMediaItem(
        id: 'director_only',
        backend: MediaBackend.plex,
        kind: MediaKind.movie,
        title: 'Director-only metadata',
        directors: ['Jane Director'],
        serverId: 'server_1',
        serverName: 'Server',
      );
      final client = _FakeMediaServerClient(show: movie, childrenByParent: const {});

      await pumpPhoneDetail(tester, client, movie);

      expect(find.text('Director'), findsNothing);
      expect(find.text('Jane Director'), findsNothing);
    });

    testWidgets('omits the director row for an empty list', (tester) async {
      final movie = testMediaItem(
        id: 'no_directors',
        backend: MediaBackend.plex,
        kind: MediaKind.movie,
        title: 'No directors',
        studio: 'Example Studio',
        directors: const [],
        serverId: 'server_1',
        serverName: 'Server',
      );
      final client = _FakeMediaServerClient(show: movie, childrenByParent: const {});

      await pumpPhoneDetail(tester, client, movie);

      expect(find.text('Example Studio'), findsNothing);
      expect(find.text('Director'), findsNothing);
    });

    testWidgets('movie version selector saves intent and primary Play uses the chosen source', (tester) async {
      // Issue #1881: the split Play chevron makes multiple versions visible
      // on the detail screen and runs the existing Play Version flow.
      final versions = [MediaVersion(id: 'v1', videoResolution: '1080'), MediaVersion(id: 'v2', videoResolution: '4k')];
      final movie = testMediaItem(
        id: 'multi_version',
        backend: MediaBackend.jellyfin,
        kind: MediaKind.movie,
        title: 'Multi Version',
        serverId: 'server_1',
        serverName: 'Server',
        mediaVersions: versions,
      );
      final client = _FakeMediaServerClient(show: movie, childrenByParent: const {});
      final observer = _RecordingNavigatorObserver(popVideoPlayerImmediately: true);

      await pumpPhoneDetail(tester, client, movie, observer: observer);

      await tester.pump(const Duration(milliseconds: 400));
      final field = find.byKey(const ValueKey('detail_source_version'));
      await tester.ensureVisible(field);
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.tap(find.text(tester.widget<AppSelectField<String>>(field).options[1].label).last);
      await tester.pumpAndSettle();
      expect(observer.pushedRouteNames, isNot(contains(kVideoPlayerRouteName)));
      final saved = await savedMediaVersionPreferenceFor(movie);
      expect(saved?.index, 1);
      final play = find
          .descendant(of: find.byType(FocusableActionBar).first, matching: find.byType(FilledButton))
          .first;
      tester.widget<FilledButton>(play).onPressed!();
      await tester.pumpAndSettle();
      expect(observer.pushedRouteNames, contains(kVideoPlayerRouteName));
      expect(observer.players.single.selectedMediaSourceId, 'v2');
    });

    for (final fixture in [
      (name: 'movie-dark', dark: true, width: 390.0, scale: 1.0, container: false, progress: .37),
      (name: 'movie-light', dark: false, width: 390.0, scale: 1.0, container: false, progress: .37),
      (name: 'movie-large', dark: false, width: 320.0, scale: 2.0, container: false, progress: .37),
      (name: 'just-started', dark: true, width: 320.0, scale: 1.0, container: false, progress: .008),
      (name: 'almost-done', dark: true, width: 320.0, scale: 1.0, container: false, progress: .992),
      (name: 'show', dark: true, width: 390.0, scale: 1.0, container: true, progress: .37),
      (name: 'split', dark: true, width: 1100.0, scale: 1.0, container: false, progress: .37),
    ]) {
      testWidgets('resume progress follows the playable target ${fixture.name}', (tester) async {
        await tester.runAsync(() async {
          await (FontLoader('DetailFixture')..addFont(rootBundle.load('assets/go-noto-current-regular.ttf'))).load();
          await (FontLoader(
            'packages/material_symbols_icons/MaterialSymbolsRounded',
          )..addFont(rootBundle.load('packages/material_symbols_icons/lib/fonts/MaterialSymbolsRounded.ttf'))).load();
        });
        await tester.pump();
        if (const String.fromEnvironment('DETAIL_RESUME_CAPTURE').isNotEmpty && fixture.name == 'movie-dark') {
          LocaleSettings.setLocaleSync(AppLocale.zh);
          addTearDown(() => LocaleSettings.setLocaleSync(AppLocale.en));
        }
        final movie = testMediaItem(
          id: 'resume_movie',
          backend: MediaBackend.jellyfin,
          kind: MediaKind.movie,
          title: 'Resume Movie',
          serverId: 'server_1',
          serverName: 'Server',
          durationMs: 6000000,
          viewOffsetMs: (6000000 * fixture.progress).round(),
          mediaVersions: fixture.name == 'split'
              ? [MediaVersion(id: 'v1', videoResolution: '1080'), MediaVersion(id: 'v2', videoResolution: '4k')]
              : null,
        );
        final show = buildShow();
        final season = buildSeason(show, 1);
        final episode = buildEpisode(
          show,
          season,
          1,
        ).copyWith(durationMs: 6000000, viewOffsetMs: (6000000 * fixture.progress).round());
        final metadata = fixture.container ? show : movie;
        final client = _FakeMediaServerClient(
          show: metadata,
          childrenByParent: fixture.container
              ? {
                  show.id: [season],
                  season.id: [episode],
                }
              : const {},
        )..onDeckEpisode = fixture.container ? episode : null;
        final boundary = GlobalKey();
        await pumpPhoneDetail(
          tester,
          client,
          metadata,
          viewport: Size(fixture.width, 844),
          textScale: fixture.scale,
          theme: monoTheme(dark: fixture.dark).copyWith(
            textTheme: monoTheme(dark: fixture.dark).textTheme.apply(fontFamily: 'DetailFixture'),
          ),
          screenshotKey: boundary,
        );
        final fill = find.byKey(const ValueKey('detail-play-progress'));
        final button = find.byKey(const ValueKey('detail_primary_play'));
        const capturePath = String.fromEnvironment('DETAIL_RESUME_CAPTURE');
        if (capturePath.isNotEmpty && fixture.name == 'movie-dark') {
          final crop = tester.getRect(button).shift(-tester.getTopLeft(find.byKey(boundary))).inflate(12);
          await tester.runAsync(() async {
            final render = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
            final layer = render.debugLayer! as OffsetLayer;
            final image = await layer.toImage(crop, pixelRatio: 3);
            final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
            await File(capturePath).writeAsBytes(bytes.buffer.asUint8List());
            image.dispose();
          });
        }
        final white = find.descendant(of: fill, matching: find.byType(ColoredBox));
        const playedOverlay = Color(0xcaffffff);
        const remainingOverlay = Color(0xe6eaeae8);
        expect(tester.widget<ColoredBox>(white).color, playedOverlay);
        final whole = tester.getSize(fill);
        final played = tester.getSize(white);
        expect(played.height, whole.height);
        expect(played.width / whole.width, closeTo(fixture.progress, .001));
        expect(find.descendant(of: button, matching: find.byType(LinearProgressIndicator)), findsNothing);
        final style = tester
            .widget<FilledButton>(find.descendant(of: button, matching: find.byType(FilledButton)))
            .style!;
        expect(style.backgroundColor!.resolve({}), remainingOverlay);
        expect(style.foregroundColor!.resolve({}), const Color(0xff202126));
        expect(style.iconColor!.resolve({}), const Color(0xff202126));
        if (['movie-dark', 'just-started', 'almost-done'].contains(fixture.name)) {
          final bounds = tester.getRect(fill).shift(-tester.getTopLeft(find.byKey(boundary)));
          await tester.runAsync(() async {
            final render = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
            final image = await render.toImage(pixelRatio: 3);
            final pixels = (await image.toByteData(format: ui.ImageByteFormat.rawRgba))!;
            Color colorAt(double dx, double dy) {
              final x = ((bounds.left + dx) * 3).floor();
              final y = ((bounds.top + dy) * 3).floor();
              return Color(0xff000000 | (pixels.getUint32(4 * (image.width * y + x)) >> 8));
            }

            void expectColor(Color actual, Color expected) {
              // Interior pixels may differ by one level due to compositor rounding.
              expect(actual.r * 255, closeTo(expected.r * 255, 2));
              expect(actual.g * 255, closeTo(expected.g * 255, 2));
              expect(actual.b * 255, closeTo(expected.b * 255, 2));
            }

            final width = bounds.width;
            final height = bounds.height;
            final backdrop = colorAt(-1, height / 2);
            final remaining = Color.alphaBlend(remainingOverlay, backdrop);
            final playedColor = Color.alphaBlend(playedOverlay, remaining);
            for (final y in [2.0, height - 2]) {
              // Both ends must expose the underlying artwork outside the stadium.
              expectColor(colorAt(2, y), backdrop);
              expectColor(colorAt(width - 2, y), backdrop);
            }
            expectColor(colorAt(1, height / 2), playedColor);
            expectColor(colorAt(width - 1, height / 2), remaining);
            final split = width * fixture.progress;
            final rows = fixture.name == 'movie-dark' ? [3.0, height - 3] : [height / 2];
            for (final y in rows) {
              expectColor(colorAt(split - 1, y), playedColor);
              expectColor(colorAt(split + 1, y), remaining);
            }
            image.dispose();
          });
        }
        expect(find.textContaining('${(fixture.progress * 100).floor().clamp(1, 99)}%'), findsOneWidget);
        expect(tester.takeException(), isNull);
        if (const bool.fromEnvironment('UPDATE_FUSION_SCREENSHOTS')) {
          await tester.runAsync(() async {
            final render = boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary;
            final picture = await render.toImage(pixelRatio: 1);
            final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
            await File('docs/fixtures/detail-resume-${fixture.name}.png').writeAsBytes(bytes!.buffer.asUint8List());
            picture.dispose();
          });
        }
      });
    }

    for (final tv in [false, true]) {
      for (final selected in [false, true]) {
        testWidgets(
          'favorite and watched actions expose their ${selected ? 'selected' : 'unselected'} state (TV: $tv)',
          (tester) async {
            final movie = testMediaItem(
              id: 'action-states',
              backend: MediaBackend.jellyfin,
              kind: MediaKind.movie,
              title: 'Action states',
              serverId: 'server_1',
              isFavorite: selected,
              viewCount: selected ? 1 : 0,
            );
            await pumpPhoneDetail(
              tester,
              _FakeMediaServerClient(show: movie, childrenByParent: const {}),
              movie,
              tv: tv,
              viewport: tv ? const Size(1280, 720) : const Size(390, 844),
            );
            for (final glyph in [DetailActionGlyph.favorite, DetailActionGlyph.watched]) {
              final icon = find.byWidgetPredicate((w) => w is DetailActionIcon && w.glyph == glyph);
              expect(tester.widget<DetailActionIcon>(icon).selected, selected);
              final control = find.ancestor(of: icon, matching: find.byType(IconButton)).first;
              final semantics = tester.getSemantics(control).getSemanticsData();
              expect(semantics.flagsCollection.isSelected, selected ? ui.Tristate.isTrue : ui.Tristate.isFalse);
            }
          },
        );
      }
    }

    for (final offset in [0, -10, 6000000, 7000000]) {
      testWidgets('invalid or complete position $offset has no button progress', (tester) async {
        final movie = testMediaItem(
          id: 'plain',
          backend: MediaBackend.jellyfin,
          kind: MediaKind.movie,
          title: 'Movie',
          serverId: 'server_1',
          durationMs: 6000000,
          viewOffsetMs: offset,
        );
        await pumpPhoneDetail(tester, _FakeMediaServerClient(show: movie, childrenByParent: const {}), movie);
        expect(find.byKey(const ValueKey('detail-play-progress')), findsNothing);
      });
    }

    testWidgets('single-version movie keeps the plain play button', (tester) async {
      final movie = testMediaItem(
        id: 'single_version',
        backend: MediaBackend.jellyfin,
        kind: MediaKind.movie,
        title: 'Single Version',
        serverId: 'server_1',
        serverName: 'Server',
        mediaVersions: [MediaVersion(id: 'v1', videoResolution: '1080')],
      );
      final client = _FakeMediaServerClient(show: movie, childrenByParent: const {});

      await pumpPhoneDetail(tester, client, movie);

      expect(
        find.descendant(
          of: find.byType(FocusableActionBar),
          matching: find.byIcon(Symbols.keyboard_arrow_down_rounded),
        ),
        findsNothing,
      );
    });

    testWidgets('phone genre chips use artwork contrast and the scrolled toolbar clears the status bar', (
      tester,
    ) async {
      tester.view.padding = const FakeViewPadding(top: 40);
      addTearDown(tester.view.resetPadding);
      final show = buildShow().copyWith(genres: ['Animation', 'Sci-Fi & Fantasy']);
      await pumpPhoneDetail(
        tester,
        _FakeMediaServerClient(show: show, childrenByParent: const {}),
        show,
        viewport: const Size(390, 740),
        theme: monoTheme(dark: false).copyWith(platform: TargetPlatform.android),
      );
      final genre = find.widgetWithText(Chip, 'Sci-Fi & Fantasy');
      await tester.ensureVisible(genre);
      await tester.pumpAndSettle();
      final material = tester.widget<Chip>(genre);
      final ink = material.labelStyle!.color!.computeLuminance();
      final fill = material.color!.resolve({})!.computeLuminance();
      final ratio = ink > fill ? (ink + .05) / (fill + .05) : (fill + .05) / (ink + .05);
      expect(ratio, greaterThanOrEqualTo(4.5));
      final back = find.byTooltip(t.common.back);
      final more = find.byTooltip(t.explore.detail.moreActions);
      expect(tester.getTopLeft(back).dy, greaterThanOrEqualTo(40));
      expect(tester.getCenter(back).dy, closeTo(tester.getCenter(more).dy, 1));
      expect(back.hitTestable(), findsOneWidget);
    });

    testWidgets('independent scores survive narrow hero metadata fitting', (tester) async {
      // External scores occupy their own region. Metadata can shed fields
      // when the viewport shrinks without hiding a valid score.
      final movie =
          testMediaItem(
            id: 'chip_movie',
            backend: MediaBackend.jellyfin,
            kind: MediaKind.movie,
            title: 'Chip Movie',
            year: 2017,
            contentRating: 'PG-13',
            durationMs: 6360000,
            mediaVersions: [MediaVersion(id: 'v1', videoResolution: '1080')],
            serverId: 'server_1',
            serverName: 'Server',
          ).copyWith(
            // Unbranded sources render a star icon plus the bare value text, so
            // each badge is findable by its formatted value.
            ratings: const [
              MediaRatingSource(source: 'critic', value: 9.2),
              MediaRatingSource(source: 'simkl', value: 7.4),
              MediaRatingSource(source: 'mal', value: 6.4),
            ],
          );
      final client = _FakeMediaServerClient(show: movie, childrenByParent: const {});

      await pumpPhoneDetail(tester, client, movie);

      Future<void> resizeTo(double width) async {
        tester.view.physicalSize = Size(width, 2400);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));
      }

      for (final width in [1100.0, 660.0, 420.0, 320.0]) {
        await resizeTo(width);
        final firstLine = tester.widget<Text>(find.byKey(const ValueKey('detail_plain_metadata')));
        final secondLine = tester.widget<Text>(find.byKey(const ValueKey('detail_secondary_metadata')));
        expect(firstLine.data, '2017');
        expect(firstLine.data, isNot(contains('PG-13')));
        expect(secondLine.data, contains('1h 46min'));
        expect(secondLine.data, isNot(contains('1080p')));
        expect(find.byType(MediaResolutionBadge), findsOneWidget);
        expect(firstLine.style?.fontSize, 12);
        expect(secondLine.style?.fontSize, 12);
        expect(find.byKey(const ValueKey('detail_personal_rating_target')), findsNothing);
        final strip = tester.widget<MediaRatingsStrip>(find.byType(MediaRatingsStrip));
        if (width <= 420) {
          expect(strip.showSourceLabels, isFalse);
          expect(find.text(t.common.ratingSource.simkl), findsNothing);
        }
        for (final score in ['9.2', '7.4', '6.4']) {
          expect(find.text(score), findsOneWidget);
        }
        expect(tester.takeException(), isNull);
      }
    });

    testWidgets('phone-width hero centres the title, chip rows and actions; wider heroes stay left', (tester) async {
      // The compact hero mirrors the collection page's stacked header; a
      // 400px logo centred in a tablet-wide hero would float, so the wide
      // hero keeps its bottom-left column.
      final movie = testMediaItem(
        id: 'centered_movie',
        backend: MediaBackend.jellyfin,
        kind: MediaKind.movie,
        title: 'Centered Movie',
        year: 2017,
        genres: const ['Drama'],
        serverId: 'server_1',
        serverName: 'Server',
      );
      final client = _FakeMediaServerClient(show: movie, childrenByParent: const {});

      await pumpPhoneDetail(tester, client, movie);

      final title = find.byKey(const ValueKey('detail_natural_title'));
      expect(tester.widget<Text>(title).textAlign, TextAlign.start);
      tester.view.physicalSize = const Size(420, 2400);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(tester.getCenter(title).dx, moreOrLessEquals(210, epsilon: 1));
      final play = find.byKey(const ValueKey('detail_primary_play'));
      expect(play, findsOneWidget);
      expect(tester.getCenter(play).dx, moreOrLessEquals(210, epsilon: 1));
      expect(tester.widget<Text>(title).textAlign, TextAlign.center);
      expect(tester.takeException(), isNull);
    });

    testWidgets('logo-less title wraps naturally without shrinking its requested text size', (tester) async {
      // #1796: the fallback title used to be laid out in the 400px logo slot
      // and ellipsized on its second line with most of a desktop hero still
      // empty beside it. It gets twice the logo slot — not the whole hero,
      // where a one-line title stops reading as a title block — and a title
      // still too long for two lines of that shrinks instead of ellipsizing.
      const title = 'A Title Long Enough To Need The Whole Wide Hero';
      final movie = testMediaItem(
        id: 'wide_title_movie',
        backend: MediaBackend.jellyfin,
        kind: MediaKind.movie,
        title: title,
        year: 2017,
        serverId: 'server_1',
        serverName: 'Server',
      );
      final client = _FakeMediaServerClient(show: movie, childrenByParent: const {});

      await pumpPhoneDetail(tester, client, movie);

      final titleFinder = find.byKey(const ValueKey('detail_natural_title'));
      final paragraph = tester.renderObject<RenderParagraph>(titleFinder);
      expect(paragraph.constraints.maxWidth, lessThanOrEqualTo(560));
      final text = tester.widget<Text>(titleFinder);
      expect(text.style!.fontSize, 32);
      expect(text.maxLines, isNull);
      expect(text.overflow, isNull);
      expect(paragraph.size.height, greaterThan(36));
    });

    testWidgets('portrait phone hero shows square art instead of the cropped backdrop', (tester) async {
      final movie = testMediaItem(
        id: 'square_hero',
        backend: MediaBackend.plex,
        kind: MediaKind.movie,
        title: 'Square hero',
        artPath: '/library/metadata/square_hero/art',
        backgroundSquarePath: '/library/metadata/square_hero/squareBg',
        serverId: 'server_1',
        serverName: 'Server',
      );
      final client = _FakeMediaServerClient(show: movie, childrenByParent: const {});

      await pumpPhoneDetail(
        tester,
        client,
        movie,
        viewport: const Size(390, 844),
        theme: monoTheme(dark: true).copyWith(platform: TargetPlatform.android),
      );

      final backdrop = find.byType(CyclingMediaBackdrop);
      expect(backdrop, findsOneWidget);
      final backdropContext = tester.element(backdrop);
      expect(MediaQuery.sizeOf(backdropContext), const Size(390, 844));
      expect(Theme.of(backdropContext).platform, TargetPlatform.android);
      // A fallback is reached only once every rotating path has failed, so the
      // square background has to be in the rotation set. Listed behind a
      // servable wide backdrop it would never be shown at all.
      final widget = tester.widget<CyclingMediaBackdrop>(backdrop);
      expect(widget.width, 390);
      expect(widget.height, greaterThan(widget.width));
      expect(widget.imagePaths, ['/library/metadata/square_hero/squareBg']);
      expect(widget.fallbackImagePaths, contains('/library/metadata/square_hero/art'));
      expect(client.thumbnailPaths.first, '/library/metadata/square_hero/squareBg');
    });

    FocusNode overviewFocusNode(WidgetTester tester) {
      final overviewFocus = find.byWidgetPredicate(
        (widget) => widget is Focus && widget.focusNode?.debugLabel == 'overview',
        description: 'overview focus widget',
      );
      expect(overviewFocus, findsOneWidget);
      return tester.widget<Focus>(overviewFocus).focusNode!;
    }

    testWidgets('overflowing overview DOWN reaches the first real section', (tester) async {
      const summary =
          'A deliberately extensive overview repeats enough concrete detail to exceed the collapsed line limit.\n'
          'It describes the setting, the characters, the central conflict, and the consequences in full.\n'
          'A second passage adds more background, more context, and more narrative detail for the viewer.\n'
          'A third passage ensures the overview remains overflowing even across a wide phone test viewport.\n'
          'Finally, another complete passage keeps the text beyond four generous lines without relying on font timing.';
      final show = buildShow(summary: summary);

      await pumpPhoneDetail(tester, singleSeasonClient(show), show);

      final overviewText = tester.widget<Text>(
        find.descendant(of: find.byType(CollapsibleText), matching: find.byType(Text)).first,
      );
      expect(overviewText.textSpan, isNotNull);
      expect(overviewText.textSpan!.toPlainText(), isNot(summary));

      final overviewNode = overviewFocusNode(tester);
      overviewNode.requestFocus();
      await tester.pump();
      expect(overviewNode.hasFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();

      expect(FocusManager.instance.primaryFocus?.debugLabel, 'first_episode');
    });

    testWidgets('short overview accepts focus and preserves DOWN then episode UP navigation', (tester) async {
      const summary = 'A short overview.';
      final show = buildShow(summary: summary);

      await pumpPhoneDetail(tester, singleSeasonClient(show), show);

      expect(find.text(summary), findsOneWidget);
      final overviewNode = overviewFocusNode(tester);
      expect(overviewNode.context, isNotNull);
      overviewNode.requestFocus();
      await tester.pump();
      expect(overviewNode.hasFocus, isTrue);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'first_episode');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'overview');
    });

    testWidgets('phone detail focuses requested season tab', (tester) async {
      final show = buildShow();
      final season1 = buildSeason(show, 1);
      final season2 = buildSeason(show, 2);
      final client = _FakeMediaServerClient(
        show: show,
        childrenByParent: {
          show.id: [season1, season2],
          season1.id: [buildEpisode(show, season1, 1)],
          season2.id: [buildEpisode(show, season2, 1)],
        },
      );

      await pumpPhoneDetail(tester, client, show, initialSeasonId: season2.id);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('1. Episode S2E1'), findsOneWidget);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'season_tab_1');
    });

    testWidgets('phone detail focuses requested episode row', (tester) async {
      final show = buildShow();
      final season1 = buildSeason(show, 1);
      final season2 = buildSeason(show, 2);
      final episode2 = buildEpisode(show, season2, 2);
      final client = _FakeMediaServerClient(
        show: show,
        childrenByParent: {
          show.id: [season1, season2],
          season1.id: [buildEpisode(show, season1, 1)],
          season2.id: [buildEpisode(show, season2, 1), episode2, buildEpisode(show, season2, 3)],
        },
      );

      await pumpPhoneDetail(
        tester,
        client,
        show,
        initialSeasonId: season2.id,
        initialSeasonIndex: season2.index,
        initialEpisodeId: episode2.id,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('2. Episode S2E2'), findsOneWidget);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'initial_episode');
    });

    testWidgets('phone detail keeps the first-episode role node when it is the target', (tester) async {
      final show = buildShow();
      final season1 = buildSeason(show, 1);
      final season2 = buildSeason(show, 2);
      final episode1 = buildEpisode(show, season2, 1);
      final client = _FakeMediaServerClient(
        show: show,
        childrenByParent: {
          show.id: [season1, season2],
          season1.id: [buildEpisode(show, season1, 1)],
          season2.id: [episode1, buildEpisode(show, season2, 2), buildEpisode(show, season2, 3)],
        },
      );

      await pumpPhoneDetail(
        tester,
        client,
        show,
        initialSeasonId: season2.id,
        initialSeasonIndex: season2.index,
        initialEpisodeId: episode1.id,
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      // The first row keeps _firstEpisodeFocusNode (so season-tab DOWN keeps
      // working) and the initial focus lands on that node instead.
      expect(find.text('1. Episode S2E1'), findsOneWidget);
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'first_episode');
    });

    testWidgets('container mark overrides an older per-episode patch', (tester) async {
      final show = buildShow();
      final season1 = buildSeason(show, 1);
      final episode1 = buildEpisode(show, season1, 1);
      final episode2 = buildEpisode(show, season1, 2);
      final client = _FakeMediaServerClient(
        show: show,
        childrenByParent: {
          show.id: [season1, buildSeason(show, 2)],
          season1.id: [episode1, episode2],
        },
      );

      await pumpPhoneDetail(tester, client, show);

      // Seed a session patch for one episode (e.g. user toggled it earlier).
      await emit(tester, () => WatchStateNotifier().notifyWatched(item: episode1, isNowWatched: false));
      expect(episodeRowWatched(tester, '1. Episode S1E1'), isFalse);

      await emit(tester, () => WatchStateNotifier().notifyWatched(item: show, isNowWatched: true));

      expect(episodeRowWatched(tester, '1. Episode S1E1'), isTrue);
      expect(episodeRowWatched(tester, '2. Episode S1E2'), isTrue);
    });

    testWidgets('marking a season watched flips its episode rows', (tester) async {
      final show = buildShow();
      final season1 = buildSeason(show, 1);
      final season2 = buildSeason(show, 2);
      final client = _FakeMediaServerClient(
        show: show,
        childrenByParent: {
          show.id: [season1, season2],
          season1.id: [buildEpisode(show, season1, 1), buildEpisode(show, season1, 2)],
          season2.id: [buildEpisode(show, season2, 1)],
        },
      );

      await pumpPhoneDetail(tester, client, show);

      await emit(tester, () => WatchStateNotifier().notifyWatched(item: season1, isNowWatched: true));

      expect(episodeRowWatched(tester, '1. Episode S1E1'), isTrue);
      expect(episodeRowWatched(tester, '2. Episode S1E2'), isTrue);
    });

    testWidgets('container mark clears progress, including after a season tab round-trip', (tester) async {
      final show = buildShow();
      final season1 = buildSeason(show, 1);
      final season2 = buildSeason(show, 2);
      final episode1 = buildEpisode(show, season1, 1);
      final client = _FakeMediaServerClient(
        show: show,
        childrenByParent: {
          show.id: [season1, season2],
          season1.id: [episode1, buildEpisode(show, season1, 2)],
          season2.id: [buildEpisode(show, season2, 1)],
        },
      );

      await pumpPhoneDetail(tester, client, show);

      // Played partway earlier in the session.
      await emit(
        tester,
        () => WatchStateNotifier().notifyProgress(item: episode1, viewOffset: 600000, duration: 1800000),
      );
      expect(episodeRowHasProgress(tester, '1. Episode S1E1'), isTrue);

      await emit(tester, () => WatchStateNotifier().notifyWatched(item: show, isNowWatched: true));
      expect(episodeRowHasProgress(tester, '1. Episode S1E1'), isFalse);
      expect(episodeRowWatched(tester, '1. Episode S1E1'), isTrue);

      // Round-trip through another season tab; the cached page restore must not
      // resurrect the dead progress offset.
      await tapSeason(tester, 'Season 2');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tapSeason(tester, 'Season 1');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(episodeRowHasProgress(tester, '1. Episode S1E1'), isFalse);
      expect(episodeRowWatched(tester, '1. Episode S1E1'), isTrue);
    });

    testWidgets('a failed season switch shows its error, not the previous season episodes', (tester) async {
      final show = buildShow();
      final season1 = buildSeason(show, 1);
      final season2 = buildSeason(show, 2);
      final client = _FakeMediaServerClient(
        show: show,
        childrenByParent: {
          show.id: [season1, season2],
          season1.id: [buildEpisode(show, season1, 1)],
        },
        childrenPageErrors: {season2.id: StateError('offline')},
      );

      await pumpPhoneDetail(tester, client, show);
      expect(episodeCardFor('1. Episode S1E1'), findsOneWidget);

      await tapSeason(tester, 'Season 2');

      expect(episodeCardFor('1. Episode S1E1'), findsNothing);
      expect(find.text(t.messages.episodesLoadFailed), findsOneWidget);
    });

    testWidgets('returning to a season whose load is still running shows its episodes when it lands', (tester) async {
      final show = buildShow();
      final seasons = [for (var index = 1; index <= 3; index++) buildSeason(show, index)];
      final season2Page = Completer<List<MediaItem>>();
      final season3Page = Completer<List<MediaItem>>();
      final client = _FakeMediaServerClient(
        show: show,
        childrenByParent: {
          show.id: seasons,
          seasons[0].id: [buildEpisode(show, seasons[0], 1)],
        },
        childrenPageFutures: {seasons[1].id: season2Page.future, seasons[2].id: season3Page.future},
      );

      await pumpPhoneDetail(tester, client, show);
      // Season 2 starts loading, Season 3 starts another load, and the return
      // to Season 2 finds its first load still running.
      await tapSeason(tester, 'Season 2');
      await tapSeason(tester, 'Season 3');
      await tapSeason(tester, 'Season 2');

      season3Page.complete([buildEpisode(show, seasons[2], 1)]);
      season2Page.complete([buildEpisode(show, seasons[1], 1)]);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(episodeCardFor('1. Episode S2E1'), findsOneWidget);
      expect(episodeCardFor('1. Episode S3E1'), findsNothing);
    });

    testWidgets('refreshing a season discards its older continuation page', (tester) async {
      final show = buildShow();
      final season1 = buildSeason(show, 1);
      final season2 = buildSeason(show, 2);
      final episodes = [for (var index = 1; index <= 250; index++) buildEpisode(show, season1, index)];
      // The continuation requested before the refresh answers with the rows
      // the season had back then.
      final staleContinuation = Completer<List<MediaItem>>();
      final client = _FakeMediaServerClient(
        show: show,
        childrenByParent: {
          show.id: [season1, season2],
          season1.id: episodes,
        },
        childrenPageFuturesByStart: {'${season1.id}@200': staleContinuation.future},
      );

      await pumpPhoneDetail(tester, client, show);
      final list = find.byKey(const ValueKey('detail_episode_rail_scroll'));
      await tester.ensureVisible(list);
      int continuationRequests() =>
          client.childrenPageCalls.where((call) => call.parentId == season1.id && call.start == 200).length;
      Future<void> scrollToEnd({required int untilRequests}) async {
        // Back off first: paging reacts to scrolling, and the list may already
        // rest at its end.
        await tester.drag(list, const Offset(1000, 0));
        await tester.pump();
        for (var i = 0; i < 40 && continuationRequests() < untilRequests; i++) {
          await tester.drag(list, const Offset(-4000, 0));
          await tester.pump();
        }
      }

      await scrollToEnd(untilRequests: 1);
      expect(continuationRequests(), 1);

      // Refresh the season while its old continuation is still in flight.
      await tester.drag(list, const Offset(100000, 0));
      await tester.pump();
      tester.widgetList<MediaContextMenu>(find.byType(MediaContextMenu)).last.onListRefresh!();
      await tester.pump();
      await tester.pump();

      staleContinuation.complete([
        ...episodes.take(200),
        for (var index = 201; index <= 250; index++)
          buildEpisode(show, season1, index).copyWith(title: 'Stale S1E$index'),
      ]);
      await tester.pump();
      await tester.pump();

      // The refreshed first page asks for its own continuation.
      await scrollToEnd(untilRequests: 2);
      await tester.pump(const Duration(milliseconds: 300));
      await tester.drag(list, const Offset(-100000, 0));
      await tester.pump();

      expect(find.textContaining('Stale S1E'), findsNothing);
      expect(continuationRequests(), 2);
      expect(episodeCardFor('250. Episode S1E250'), findsOneWidget);
    });

    testWidgets('deleting the selected season moves the selection to its neighbour', (tester) async {
      final show = buildShow();
      final season1 = buildSeason(show, 1);
      final season2 = buildSeason(show, 2);
      final client = _FakeMediaServerClient(
        show: show,
        childrenByParent: {
          show.id: [season1, season2],
          season1.id: [buildEpisode(show, season1, 1)],
          season2.id: [buildEpisode(show, season2, 1)],
        },
      );

      await pumpPhoneDetail(tester, client, show);
      expect(episodeCardFor('1. Episode S1E1'), findsOneWidget);

      await emit(
        tester,
        () => DeletionNotifier().notify(
          DeletionEvent(
            itemId: season1.id,
            serverId: ServerId('server_1'),
            parentChain: const [],
            mediaType: 'season',
            isDownloadOnly: false,
            origin: DeletionOrigin.serverPush,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Season 1'), findsNothing);
      expect(episodeCardFor('1. Episode S1E1'), findsNothing);
      expect(episodeCardFor('1. Episode S2E1'), findsOneWidget);
      expect(find.text('Season 2'), findsOneWidget);
    });
  });

  group('deletion leaves via the detail route', () {
    final show = testMediaItem(
      id: 'show_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.show,
      title: 'The Show',
      serverId: 'server_1',
      serverName: 'Server',
    );
    final season = testMediaItem(
      id: 'season_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.season,
      title: 'Season 1',
      index: 1,
      leafCount: 1,
      parentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final episode = testMediaItem(
      id: 'episode_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.episode,
      title: 'Only Episode',
      index: 1,
      parentId: season.id,
      parentIndex: season.index,
      grandparentId: show.id,
      serverId: show.serverId,
      serverName: show.serverName,
    );
    final movie = testMediaItem(
      id: 'movie_1',
      backend: MediaBackend.jellyfin,
      kind: MediaKind.movie,
      title: 'The Movie',
      serverId: show.serverId,
      serverName: show.serverName,
    );

    /// Past the metadata/episode loads and the detail route's transition.
    Future<void> settleDetail(WidgetTester tester) async {
      await tester.pump();
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump();
    }

    /// A profile navigator (the one the detail, dialogs, players and sheet
    /// fallbacks all share) whose initial route is [initialRoute].
    Future<GlobalKey<NavigatorState>> pumpProfileNavigator(
      WidgetTester tester,
      Route<dynamic> Function(RouteSettings settings) initialRoute, {
      _FakeMediaServerClient? client,
      DownloadProvider? downloads,
    }) async {
      await SettingsService.getInstance();
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      client ??= _FakeMediaServerClient(
        show: season,
        childrenByParent: {
          season.id: [episode],
        },
      );
      final provider = testMultiServer(clients: [client]).provider;
      final profileKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        TranslationProvider(
          child: MultiProvider(
            providers: [
              ChangeNotifierProvider<MultiServerProvider>.value(value: provider),
              if (downloads != null) ChangeNotifierProvider<DownloadProvider>.value(value: downloads),
            ],
            child: MaterialApp(
              theme: monoTheme(dark: true).copyWith(platform: TargetPlatform.macOS),
              home: ProfileNavigationScope(
                navigatorKey: profileKey,
                routeObserver: RouteObserver<PageRoute<dynamic>>(),
                mainScaffoldMessengerKey: GlobalKey<ScaffoldMessengerState>(),
                child: Navigator(key: profileKey, onGenerateRoute: initialRoute),
              ),
            ),
          ),
        ),
      );
      await settleDetail(tester);
      return profileKey;
    }

    Route<void> homeRoute(RouteSettings settings) => MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Center(child: Text('home'))),
    );

    Future<void> deleteOnlyEpisode(WidgetTester tester) async {
      DeletionNotifier().notify(
        DeletionEvent(
          itemId: episode.id,
          serverId: ServerId('server_1'),
          parentChain: [season.id, show.id],
          mediaType: 'episode',
        ),
      );
      await tester.pump();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
    }

    void deleteExact(String id, {String serverId = 'server_1', bool downloadOnly = false}) {
      DeletionNotifier().notify(
        DeletionEvent(
          itemId: id,
          serverId: ServerId(serverId),
          parentChain: const [],
          mediaType: 'unknown',
          isDownloadOnly: downloadOnly,
          origin: DeletionOrigin.serverPush,
        ),
      );
    }

    void expectUnavailable() {
      expect(find.byType(MediaDetailScreen), findsOneWidget);
      expect(find.text(t.messages.mediaUnavailable), findsOneWidget);
      expect(find.byType(FocusableActionBar), findsNothing);
      expect(find.byType(DetailEpisodeRail), findsNothing);
      expect(find.byType(EpisodeCard), findsNothing);
      expect(find.byKey(const ValueKey('detail_playback_tracks')), findsNothing);
    }

    testWidgets('an exact episode push with no parent information closes its own detail', (tester) async {
      await SettingsService.getInstance();
      await SettingsService.instance.write(SettingsService.hideSpoilers, true);
      final protectedEpisode = episode.copyWith(summary: 'The protected episode reveal.');
      final profileKey = await pumpProfileNavigator(
        tester,
        homeRoute,
        client: _FakeMediaServerClient(show: protectedEpisode, childrenByParent: {}),
      );
      unawaited(profileKey.currentState!.push(mediaDetailRoute(metadata: protectedEpisode)));
      await settleDetail(tester);
      expect(find.byType(FocusableActionBar), findsOneWidget);
      final information = tester.widget<Semantics>(find.byKey(const ValueKey('tv_detail_information_semantics')));
      expect(information.properties.label, isNot(contains(protectedEpisode.summary!)));

      deleteExact(episode.id);
      await settleDetail(tester);

      expect(find.byType(MediaDetailScreen), findsNothing);
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('an exact movie deletion leaves the first route unavailable rather than playable', (tester) async {
      final profileKey = await pumpProfileNavigator(
        tester,
        (_) => mediaDetailRoute(metadata: movie),
        client: _FakeMediaServerClient(show: movie, childrenByParent: {}),
      );
      expect(find.byType(FocusableActionBar), findsOneWidget);
      unawaited(
        profileKey.currentState!.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('cover')))),
      );
      await settleDetail(tester);

      deleteExact(movie.id);
      await settleDetail(tester);
      expect(find.text('cover'), findsOneWidget);
      expect(find.byType(MediaDetailScreen, skipOffstage: false), findsOneWidget);
      profileKey.currentState!.pop();
      await settleDetail(tester);

      expectUnavailable();
      expect(profileKey.currentState!.canPop(), isFalse);
      expect(find.text(movie.displayTitle), findsNothing);
      deleteExact(movie.id);
      LibraryContentNotifier().notifyChanged(
        LibraryChangeEvent(serverId: ServerId('server_1'), removedItemIds: {movie.id}),
      );
      await settleDetail(tester);
      expectUnavailable();
      expect(profileKey.currentState!.canPop(), isFalse);
    });

    testWidgets('known input ancestors remain deletion interests after a sparse metadata refresh', (tester) async {
      final client = _FakeMediaServerClient(
        show: episode.copyWith(parentId: null, grandparentId: null),
        childrenByParent: {},
      );
      await pumpProfileNavigator(tester, (_) => mediaDetailRoute(metadata: episode), client: client);
      expect(find.byType(FocusableActionBar), findsOneWidget);

      deleteExact(season.id);
      await settleDetail(tester);

      expectUnavailable();
    });

    testWidgets('an exact show deletion fences its pending seasons load', (tester) async {
      final seasons = Completer<List<MediaItem>>();
      final client = _FakeMediaServerClient(
        show: show,
        childrenByParent: {
          season.id: [episode],
        },
        childrenFutures: {show.id: seasons.future},
      );
      await pumpProfileNavigator(tester, (_) => mediaDetailRoute(metadata: show), client: client);

      deleteExact(show.id);
      await settleDetail(tester);
      expectUnavailable();

      seasons.complete([season]);
      await settleDetail(tester);
      expectUnavailable();
      expect(find.text('Only Episode'), findsNothing);
      expect(client.childrenPageCalls, isEmpty, reason: 'deleted shows must not start child loads');
    });

    testWidgets('an exact season deletion fences its pending episode page', (tester) async {
      final episodes = Completer<List<MediaItem>>();
      final client = _FakeMediaServerClient(
        show: season,
        childrenByParent: {},
        childrenPageFutures: {season.id: episodes.future},
      );
      await pumpProfileNavigator(tester, (_) => mediaDetailRoute(metadata: season), client: client);

      deleteExact(season.id);
      await settleDetail(tester);
      expectUnavailable();

      episodes.complete([episode]);
      await settleDetail(tester);
      expectUnavailable();
      expect(find.text('Only Episode'), findsNothing);
    });

    testWidgets('deleting a known show ancestor removes stacked season and episode details under a player', (
      tester,
    ) async {
      final profileKey = await pumpProfileNavigator(tester, homeRoute);
      final seasonClosed = profileKey.currentState!.push(mediaDetailRoute(metadata: season));
      await settleDetail(tester);
      final episodeClosed = profileKey.currentState!.push(mediaDetailRoute(metadata: episode));
      await settleDetail(tester);
      unawaited(
        profileKey.currentState!.push(
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: kVideoPlayerRouteName),
            builder: (_) => const Scaffold(body: Text('player')),
          ),
        ),
      );
      await settleDetail(tester);

      deleteExact(show.id);
      await settleDetail(tester);

      expect(find.text('player'), findsOneWidget);
      expect(find.byType(MediaDetailScreen, skipOffstage: false), findsNothing);
      expect(await seasonClosed, isNull);
      expect(await episodeClosed, isNull);
      profileKey.currentState!.pop();
      await settleDetail(tester);
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('full bulk IDs close an episode through an ancestor learned by the metadata load', (tester) async {
      final profileKey = await pumpProfileNavigator(
        tester,
        homeRoute,
        client: _FakeMediaServerClient(show: episode, childrenByParent: {}),
      );
      unawaited(
        profileKey.currentState!.push(
          mediaDetailRoute(metadata: episode.copyWith(parentId: null, grandparentId: null)),
        ),
      );
      await settleDetail(tester);

      LibraryContentNotifier().notifyChanged(
        LibraryChangeEvent(
          serverId: ServerId('server_1'),
          itemsRemoved: true,
          removedItemIds: {for (var i = 0; i < 80; i++) 'other_$i', season.id},
        ),
      );
      await settleDetail(tester);

      expect(find.byType(MediaDetailScreen), findsNothing);
      expect(find.text('home'), findsOneWidget);
    });

    testWidgets('bulk and per-item duplicate delivery leave a covering dialog and underlying home intact', (
      tester,
    ) async {
      final profileKey = await pumpProfileNavigator(
        tester,
        homeRoute,
        client: _FakeMediaServerClient(show: movie, childrenByParent: {}),
      );
      final detailClosed = profileKey.currentState!.push(mediaDetailRoute(metadata: movie));
      await settleDetail(tester);
      final dialogClosed = showDialog<void>(
        context: tester.element(find.byType(MediaDetailScreen)),
        useRootNavigator: false,
        builder: (_) => const AlertDialog(content: Text('dialog')),
      );
      await settleDetail(tester);
      final bulk = LibraryChangeEvent(
        serverId: ServerId('server_1'),
        removedItemIds: {for (var i = 0; i < 80; i++) 'other_$i', movie.id},
        itemsRemoved: true,
      );

      LibraryContentNotifier().notifyChanged(bulk);
      deleteExact(movie.id);
      LibraryContentNotifier().notifyChanged(bulk);
      await settleDetail(tester);

      expect(find.text('dialog'), findsOneWidget);
      expect(await detailClosed, isNull);
      expect(find.byType(MediaDetailScreen, skipOffstage: false), findsNothing);
      // Delivery after disposal must not affect the now-uncovered home.
      profileKey.currentState!.pop();
      await dialogClosed;
      LibraryContentNotifier().notifyChanged(bulk);
      deleteExact(movie.id);
      await settleDetail(tester);
      expect(find.text('home'), findsOneWidget);
      expect(profileKey.currentState!.canPop(), isFalse);
    });

    testWidgets('late early-paint metadata and settled on-deck results cannot revive a deleted first route', (
      tester,
    ) async {
      final client =
          _FakeMediaServerClient(
              show: show,
              childrenByParent: {
                show.id: [season],
              },
            )
            ..metadataGate = Completer<void>()
            ..onDeckGate = Completer<void>()
            ..onDeckEpisode = episode;
      await pumpProfileNavigator(tester, (_) => mediaDetailRoute(metadata: show), client: client);
      expect(find.byType(MediaDetailLoadingSkeleton), findsOneWidget);

      deleteExact(show.id);
      await settleDetail(tester);
      expectUnavailable();
      client.metadataGate!.complete();
      await settleDetail(tester);
      expectUnavailable();
      client.onDeckGate!.complete();
      await settleDetail(tester);
      expectUnavailable();
      expect(find.text('Only Episode'), findsNothing);
    });

    testWidgets('a playback track probe completing after deletion cannot restore playback controls', (tester) async {
      final raw = _previewItem(movie.id);
      final client = _FakeMediaServerClient(show: movie, childrenByParent: {}, rawItems: {movie.id: raw})
        ..sourceGate = Completer<void>();
      await pumpProfileNavigator(tester, (_) => mediaDetailRoute(metadata: movie), client: client);
      await settleDetail(tester);
      expect(client.sourceReads, 1, reason: 'the track probe must actually be in flight');

      deleteExact(movie.id);
      await settleDetail(tester);
      client.sourceGate!.complete();
      await settleDetail(tester);

      expectUnavailable();
    });

    testWidgets('online detail ignores wrong-server IDs, download removals and ambiguous library flags', (
      tester,
    ) async {
      final client = _FakeMediaServerClient(show: episode, childrenByParent: {});
      await pumpProfileNavigator(tester, (_) => mediaDetailRoute(metadata: episode), client: client);
      final readsBefore = client.onDeckReads;
      client.onDeckError = StateError('server is unreachable');

      deleteExact(episode.id, serverId: 'other_server');
      deleteExact(season.id, downloadOnly: true);
      LibraryContentNotifier().notifyChanged(
        LibraryChangeEvent(serverId: ServerId('other_server'), removedItemIds: {episode.id, season.id}),
      );
      LibraryContentNotifier().notifyChanged(
        LibraryChangeEvent(serverId: ServerId('server_1'), itemsRemoved: true, itemsUpdated: true),
      );
      await settleDetail(tester);

      expect(find.text(t.messages.mediaUnavailable), findsNothing);
      expect(find.byType(FocusableActionBar), findsOneWidget);
      expect(client.onDeckReads, readsBefore, reason: 'ambiguous invalidation is not a reason to refetch');
      // A child removal is not proof that its ancestor was deleted.
      LibraryContentNotifier().notifyChanged(
        LibraryChangeEvent(serverId: ServerId('server_1'), removedItemIds: {'unrelated_episode'}),
      );
      await settleDetail(tester);
      expect(find.byType(FocusableActionBar), findsOneWidget);
    });

    testWidgets('offline detail ignores server removals but accepts a matching download ancestor deletion', (
      tester,
    ) async {
      final database = AppDatabase.forTesting(NativeDatabase.memory());
      PlexApiCache.initialize(database);
      JellyfinApiCache.initialize(database);
      final manager = DownloadManagerService(
        database: database,
        storageService: DownloadStorageService.instance,
        clientResolver: (serverId, {clientScopeId}) => null,
      )..recoveryFuture = Future<void>.value();
      final downloads = DownloadProvider.forTesting(downloadManager: manager, database: database);
      await tester.runAsync(downloads.ensureInitialized);
      downloads.debugSeedState(
        ownedDownloadKeys: {episode.globalKey},
        metadata: {episode.globalKey: episode},
        downloads: {
          episode.globalKey: DownloadProgress(globalKey: episode.globalKey, status: DownloadStatus.completed),
        },
      );
      addTearDown(() async {
        downloads.dispose();
        manager.dispose();
        await database.close();
      });
      await pumpProfileNavigator(
        tester,
        (_) => mediaDetailRoute(metadata: episode, isOffline: true),
        downloads: downloads,
      );

      deleteExact(episode.id);
      LibraryContentNotifier().notifyChanged(
        LibraryChangeEvent(serverId: ServerId('server_1'), removedItemIds: {episode.id, season.id, show.id}),
      );
      deleteExact(show.id, serverId: 'other_server', downloadOnly: true);
      await settleDetail(tester);
      expect(find.text(t.messages.mediaUnavailable), findsNothing);
      expect(find.byType(FocusableActionBar), findsOneWidget);

      deleteExact(show.id, downloadOnly: true);
      await settleDetail(tester);
      expectUnavailable();
    });

    testWidgets('removes a covered detail and keeps the route on top', (tester) async {
      final profileKey = await pumpProfileNavigator(tester, homeRoute);
      var pushSettled = false;
      bool? pushResult;
      unawaited(
        profileKey.currentState!.push(mediaDetailRoute(metadata: season)).then((value) {
          pushSettled = true;
          pushResult = value;
        }),
      );
      await settleDetail(tester);
      await _revealTvSection(tester, find.byKey(ValueKey('detail_episode_${episode.id}')));
      expect(find.text(episodeDisplayTitle(episode)), findsWidgets);

      // A download-progress dialog, player, sheet fallback or another detail.
      profileKey.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Center(child: Text('cover'))),
        ),
      );
      await settleDetail(tester);
      expect(find.text('cover'), findsOneWidget);

      await deleteOnlyEpisode(tester);

      expect(find.text('cover'), findsOneWidget);
      expect(find.byType(MediaDetailScreen), findsNothing);
      expect(pushSettled, isTrue);
      expect(pushResult, isNull);
    });

    testWidgets('pops a current detail', (tester) async {
      final profileKey = await pumpProfileNavigator(tester, homeRoute);
      var pushSettled = false;
      bool? pushResult;
      unawaited(
        profileKey.currentState!.push(mediaDetailRoute(metadata: season)).then((value) {
          pushSettled = true;
          pushResult = value;
        }),
      );
      await settleDetail(tester);
      await _revealTvSection(tester, find.byKey(ValueKey('detail_episode_${episode.id}')));
      expect(find.text(episodeDisplayTitle(episode)), findsWidgets);

      await deleteOnlyEpisode(tester);

      expect(find.byType(MediaDetailScreen), findsNothing);
      expect(find.text('home'), findsOneWidget);
      expect(pushSettled, isTrue);
      expect(pushResult, isNull);
    });

    testWidgets('leaves a detail that is the navigator\'s only route in place', (tester) async {
      await pumpProfileNavigator(tester, (_) => mediaDetailRoute(metadata: season));
      await _revealTvSection(tester, find.byKey(ValueKey('detail_episode_${episode.id}')));
      expect(find.text(episodeDisplayTitle(episode)), findsWidgets);

      await deleteOnlyEpisode(tester);

      // Nothing to pop back to: the detail stays rather than stranding an
      // empty navigator.
      expect(find.byType(MediaDetailScreen), findsOneWidget);
      expectUnavailable();
    });
  });
}

Future<void> _revealTvSection(WidgetTester tester, Finder target) async {
  final page = find.byKey(const ValueKey('tv_detail_content_scroll'));
  final scroll = find.descendant(of: page, matching: find.byType(Scrollable)).first;
  await tester.scrollUntilVisible(target, 280, scrollable: scroll, maxScrolls: 20);
  await tester.ensureVisible(target);
  await tester.pump(const Duration(milliseconds: 300));
}

Future<void> _openTvMoreActions(WidgetTester tester) async {
  final more = tester
      .widget<Focus>(
        find.byWidgetPredicate((widget) => widget is Focus && widget.focusNode?.debugLabel == 'detail_more'),
      )
      .focusNode!;
  more.requestFocus();
  await tester.pump();
  await tester.sendKeyEvent(LogicalKeyboardKey.enter);
  await tester.pumpAndSettle();
}

Future<void> _openTvSeasonPicker(WidgetTester tester) async {
  final picker = find.byKey(const ValueKey('detail_season_picker'));
  await _revealTvSection(tester, picker);
  await tester.tap(picker);
  await tester.pumpAndSettle();
}

Future<void> _focusTvEpisode(WidgetTester tester, String id) async {
  final card = find.byKey(ValueKey('detail_episode_$id'));
  await _revealTvSection(tester, card);
  tester.widget<FocusableWrapper>(card).focusNode!.requestFocus();
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

Map<String, dynamic> _previewItem(
  String id, {
  bool episode = false,
  bool reverseVersions = false,
  bool alternateAccessible = true,
  bool firstPartAccessible = true,
  int sourceIdBase = 100,
}) {
  Map<String, dynamic> part(int partId, String language, {bool accessible = true}) => {
    'id': partId,
    'key': '/library/parts/$partId/file.mkv',
    'accessible': accessible,
    'Stream': [
      {'id': partId * 10, 'streamType': 2, 'index': 1, 'codec': 'aac', 'languageCode': language, 'selected': true},
    ],
  };
  final versions = [
    {
      'id': sourceIdBase,
      'videoResolution': '1080',
      'videoCodec': 'h264',
      'container': 'mkv',
      'Part': [if (!firstPartAccessible) part(9, 'fre', accessible: false), part(10, 'eng')],
    },
    {
      'id': sourceIdBase + 1,
      'videoResolution': '4k',
      'videoCodec': 'hevc',
      'container': 'mkv',
      'Part': [part(20, 'jpn', accessible: alternateAccessible)],
    },
  ];
  return {
    'ratingKey': id,
    'type': episode ? 'episode' : 'movie',
    'title': id,
    if (episode) ...{
      'grandparentRatingKey': 'show',
      'parentRatingKey': 'season',
      'parentIndex': 1,
      'index': id == 'ep1' ? 1 : 2,
    },
    'Media': reverseVersions ? versions.reversed.toList() : versions,
  };
}

class _FakeMediaServerClient implements MediaServerClient {
  MediaItem show;
  final MediaBackend serverBackend;
  Completer<void>? favoriteGate;
  int favoriteCalls = 0;
  int extrasReads = 0;
  int relatedReads = 0;
  Object? sourceError;
  Future<List<MediaItem>>? pendingExtras;
  Future<List<MediaHub>>? pendingRelated;
  final Map<String, List<MediaItem>> childrenByParent;
  final Map<String, Future<List<MediaItem>>> childrenPageFutures;

  /// One-shot overrides keyed by `parentId@start`: the next page request at
  /// that offset is sliced from this future's list instead.
  final Map<String, Future<List<MediaItem>>> childrenPageFuturesByStart;
  final Map<String, Future<List<MediaItem>>> childrenFutures;
  final Map<String, Object> childrenPageErrors;
  final Future<List<MediaItem>>? pendingPlayableDescendants;
  final Map<String, MediaSourceInfo> mediaSourcesById;
  final Map<String, Map<String, dynamic>> rawItems;
  final MediaFileInfo? fileInfo;
  final String? artworkUrl;
  Completer<void>? sourceGate;
  int itemReads = 0;
  int sourceReads = 0;
  final childrenPageCalls = <({String parentId, int? start, int? size})>[];
  final thumbnailPaths = <String?>[];
  final unwatchedItems = <String>[];

  @override
  Future<void> markUnwatched(MediaItem item) async => unwatchedItems.add(item.id);

  /// On-deck episode returned by the next [fetchItemWithOnDeck]; mutate between
  /// loads to model the series being finished.
  MediaItem? onDeckEpisode;

  /// Held open to keep the on-deck half of a load in flight while the item half
  /// has already been published.
  Completer<void>? onDeckGate;
  Completer<void>? metadataGate;
  int onDeckReads = 0;
  Object? onDeckError;

  /// Items handed to `onItemReady` — i.e. painted before on-deck settled.
  final earlyPaints = <MediaItem>[];

  _FakeMediaServerClient({
    required this.show,
    required this.childrenByParent,
    this.serverBackend = MediaBackend.jellyfin,
    this.artworkUrl,
    this.childrenPageFutures = const {},
    Map<String, Future<List<MediaItem>>>? childrenPageFuturesByStart,
    this.childrenFutures = const {},
    this.childrenPageErrors = const {},
    this.pendingPlayableDescendants,
    this.mediaSourcesById = const {},
    Map<String, Map<String, dynamic>>? rawItems,
    this.fileInfo,
  }) : rawItems = rawItems ?? {},
       childrenPageFuturesByStart = childrenPageFuturesByStart ?? {};

  @override
  Future<void> setFavorite(MediaItem item, bool isFavorite) async {
    favoriteCalls++;
    await favoriteGate?.future;
  }

  @override
  ServerId get serverId => ServerId('server_1');

  @override
  String? get serverName => 'Server';

  @override
  MediaBackend get backend => serverBackend;

  @override
  bool get isOfflineMode => false;

  @override
  ServerCapabilities get capabilities =>
      serverBackend == MediaBackend.plex ? ServerCapabilities.plex : ServerCapabilities.jellyfin;

  @override
  Future<({MediaItem? item, MediaItem? onDeckEpisode})> fetchItemWithOnDeck(
    String id, {
    void Function(MediaItem item)? onItemReady,
  }) async {
    onDeckReads++;
    final error = onDeckError;
    if (error != null) throw error;
    final pendingMetadata = metadataGate;
    if (pendingMetadata != null) await pendingMetadata.future;
    final item = id == show.id
        ? show
        : childrenByParent.values.expand((items) => items).where((item) => item.id == id).firstOrNull ?? show;
    // Mirrors the Jellyfin shape: the item is known first, on-deck needs a
    // second round trip.
    if (onItemReady != null && backend != MediaBackend.plex) {
      earlyPaints.add(item);
      onItemReady(item);
    }
    final gate = onDeckGate;
    if (gate != null) await gate.future;
    return (item: item, onDeckEpisode: onDeckEpisode);
  }

  @override
  Future<MediaItem?> fetchItem(String id) async {
    itemReads++;
    final raw = rawItems[id];
    if (raw != null) return PlexMappers.mediaItemFromCacheJson(raw, serverId: serverId);
    if (show.id == id) return show;
    for (final items in childrenByParent.values) {
      for (final item in items) {
        if (item.id == id) return item;
      }
    }
    return null;
  }

  @override
  Future<MediaSourceInfo?> fetchCachedMediaSourceInfo(
    String itemId, {
    int mediaIndex = 0,
    String? mediaSourceId,
    String? preferredVersionSignature,
  }) async {
    sourceReads++;
    final error = sourceError;
    if (error != null) throw error;
    final raw = rawItems[itemId];
    final source = raw == null
        ? mediaSourcesById[itemId]
        : plexMediaSourceInfoFromCacheJson(
            raw,
            mediaIndex: mediaIndex,
            mediaSourceId: mediaSourceId,
            preferredVersionSignature: preferredVersionSignature,
          );
    final gate = sourceGate;
    if (gate != null) await gate.future;
    return source;
  }

  @override
  Future<List<MediaItem>> fetchChildren(String parentId) async {
    return await (childrenFutures[parentId] ?? Future.value(childrenByParent[parentId] ?? const <MediaItem>[]));
  }

  @override
  Future<LibraryPage<MediaItem>> fetchChildrenPage(
    String parentId, {
    int? start,
    int? size,
    AbortController? abort,
  }) async {
    childrenPageCalls.add((parentId: parentId, start: start, size: size));
    final error = childrenPageErrors[parentId];
    if (error != null) throw error;
    final all =
        await (childrenPageFuturesByStart.remove('$parentId@$start') ??
            childrenPageFutures[parentId] ??
            Future.value(childrenByParent[parentId] ?? const <MediaItem>[]));
    return fakeLibraryPage(all, start: start, size: size);
  }

  @override
  Future<LibraryPage<MediaItem>> fetchPlayableDescendantsPage(
    String parentId, {
    int? start,
    int? size,
    AbortController? abort,
  }) async {
    final items = await pendingPlayableDescendants!;
    return LibraryPage(items: items, totalCount: items.length, offset: start ?? 0);
  }

  @override
  Future<List<MediaHub>> fetchRelatedHubs(String id, {int count = 10}) async {
    relatedReads++;
    return await (pendingRelated ?? Future.value(const <MediaHub>[]));
  }

  @override
  Future<List<MediaItem>> fetchExtras(String id) async {
    extrasReads++;
    return await (pendingExtras ?? Future.value(const <MediaItem>[]));
  }

  @override
  Future<MediaFileInfo?> getFileInfo(MediaItem item) async => fileInfo;

  @override
  String thumbnailUrl(String? path, {int? width, int? height, bool cover = true}) {
    thumbnailPaths.add(path);
    return artworkUrl ?? '';
  }

  @override
  String externalImageUrl(String url, {int? width, int? height, bool cover = true}) => url;

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PublicRatingsTrackers extends TrackersProvider {
  _PublicRatingsTrackers(this._ratingsClient);

  MdblistClient? _ratingsClient;

  @override
  MdblistClient? get mdblistCatalogClient => _ratingsClient;

  void disconnectRatings() {
    _ratingsClient = null;
    notifyListeners();
  }
}

class _RecordingNavigatorObserver extends NavigatorObserver {
  _RecordingNavigatorObserver({this.popVideoPlayerImmediately = false});

  final bool popVideoPlayerImmediately;
  final pushedRouteNames = <String?>[];
  final players = <VideoPlayerScreen>[];

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    pushedRouteNames.add(route.settings.name);
    if (route is VideoPlayerRoute) {
      players.add(
        route.pageBuilder(navigator!.context, const AlwaysStoppedAnimation(1), const AlwaysStoppedAnimation(1))
            as VideoPlayerScreen,
      );
    }
    if (popVideoPlayerImmediately && route.settings.name == kVideoPlayerRouteName) {
      scheduleMicrotask(() => navigator?.pop());
    }
  }
}
