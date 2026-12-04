import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/models/audio_channel_limit.dart';
import 'package:plezy/models/audio_quality_preset.dart';
import 'package:plezy/screens/settings/playback_settings_screen.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/theme/mono_theme.dart';
import 'package:plezy/models/player_setting_scope.dart';
import 'package:plezy/utils/platform_detector.dart';

import '../../test_helpers/prefs.dart';

void main() {
  setUp(() async {
    resetSharedPreferencesForTest(initialAsync: {'music_quality_preset': 'medium'});
    SettingsService.resetForTesting();
    await SettingsService.getInstance();
    LocaleSettings.setLocaleSync(AppLocale.en);
  });

  for (final size in [const Size(390, 844), const Size(820, 1180), const Size(1280, 720)]) {
    testWidgets('hardware decoding follows the Android core without resetting its preference at $size', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      final isTv = size.width == 1280;
      TvDetectionService.debugSetAppleTVOverride(isTv);
      addTearDown(() => TvDetectionService.debugSetAppleTVOverride(null));
      final settings = SettingsService.instance;
      await settings.write(SettingsService.enableHardwareDecoding, false);
      await settings.write(SettingsService.useExoPlayer, true);
      await tester.pumpWidget(
        MaterialApp(
          theme: monoTheme(dark: true).copyWith(platform: TargetPlatform.android),
          home: const PlaybackSettingsScreen(isAndroidOverride: true),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(t.settings.hardwareDecoding), findsNothing);

      await settings.write(SettingsService.useExoPlayer, false);
      await tester.pumpAndSettle();
      expect(find.text(t.settings.hardwareDecoding), findsOneWidget);
      expect(settings.read(SettingsService.enableHardwareDecoding), isFalse);
      await tester.tap(find.text(t.settings.hardwareDecoding));
      await tester.pumpAndSettle();
      expect(settings.read(SettingsService.enableHardwareDecoding), isTrue);

      await settings.write(SettingsService.useExoPlayer, true);
      await tester.pumpAndSettle();
      expect(find.text(t.settings.hardwareDecoding), findsNothing);
      expect(settings.read(SettingsService.enableHardwareDecoding), isTrue);
    });
  }

  testWidgets('shows and changes the persisted music quality', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(MaterialApp(theme: monoTheme(dark: true), home: const PlaybackSettingsScreen()));
    await tester.pumpAndSettle();

    final title = find.text('Music Quality');
    await tester.scrollUntilVisible(title, 500, scrollable: find.byType(Scrollable).first);

    final tile = find.widgetWithText(ListTile, 'Music Quality');
    expect(find.descendant(of: tile, matching: find.text('192 kbps')), findsOneWidget);

    await tester.tap(title);
    await tester.pumpAndSettle();
    await tester.tap(find.text('128 kbps'));
    await tester.pumpAndSettle();

    final settings = SettingsService.instance;
    expect(settings.read(SettingsService.musicQualityPreset), AudioQualityPreset.low);
    expect(settings.prefs.getString(SettingsService.musicQualityPreset.key), 'low');
    expect(find.descendant(of: tile, matching: find.text('128 kbps')), findsOneWidget);
  });

  testWidgets('changes a player-change persistence scope', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(MaterialApp(theme: monoTheme(dark: true), home: const PlaybackSettingsScreen()));
    await tester.pumpAndSettle();

    final title = find.text('Shader Preset');
    await tester.scrollUntilVisible(title, 500, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(title);
    await tester.pumpAndSettle();

    final tile = find.widgetWithText(ListTile, 'Shader Preset');
    final sharedDescription = find.text(t.settings.rememberPlayerChangesDescription);
    expect(sharedDescription, findsOneWidget);
    expect(tester.getBottomLeft(sharedDescription).dy, lessThan(tester.getTopLeft(title).dy));
    expect(find.descendant(of: tile, matching: sharedDescription), findsNothing);
    expect(find.descendant(of: tile, matching: find.text('Everywhere')), findsOneWidget);

    await tester.tap(title);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Per library'));
    await tester.pumpAndSettle();

    final settings = SettingsService.instance;
    expect(settings.read(SettingsService.shaderPresetScope), PlayerSettingScope.library);
    expect(settings.prefs.getString(SettingsService.shaderPresetScope.key), 'library');
    expect(find.descendant(of: tile, matching: find.text('Per library')), findsOneWidget);
  });

  testWidgets('skip intro shows a short value and updates its separate explanation', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(480, 850);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(theme: monoTheme(dark: false), home: const PlaybackSettingsScreen()));
    final title = find.text(t.settings.skipIntroMode);
    await tester.scrollUntilVisible(title, 500, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(title);
    final tile = find.widgetWithText(ListTile, t.settings.skipIntroMode);
    Finder inRow(String text) => find.descendant(of: tile, matching: find.text(text));
    expect(inRow(t.settings.skipMarkerModeButton), findsOneWidget);
    expect(inRow(t.settings.skipIntroModeButtonDescription), findsOneWidget);

    await SettingsService.instance.write(SettingsService.skipIntroMode, SkipMarkerMode.auto);
    await tester.pumpAndSettle();
    expect(inRow(t.settings.skipMarkerModeAuto), findsOneWidget);
    expect(inRow(t.settings.skipIntroModeAutoDescription), findsOneWidget);
    expect(inRow(t.settings.skipIntroModeButtonDescription), findsNothing);
  });

  testWidgets('changes the play next countdown and labels zero as immediate', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(MaterialApp(theme: monoTheme(dark: true), home: const PlaybackSettingsScreen()));
    await tester.pumpAndSettle();

    final title = find.text('Play Next Countdown');
    await tester.scrollUntilVisible(title, 500, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(title);
    await tester.pumpAndSettle();

    await tester.tap(title);
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '0');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    final settings = SettingsService.instance;
    expect(settings.read(SettingsService.playNextCountdown), 0);
    final tile = find.widgetWithText(ListTile, 'Play Next Countdown');
    expect(find.descendant(of: tile, matching: find.text('Play immediately')), findsOneWidget);
  });

  testWidgets('toggles deinterlacing on the mpv path', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(MaterialApp(theme: monoTheme(dark: true), home: const PlaybackSettingsScreen()));
    await tester.pumpAndSettle();

    final title = find.text('Deinterlacing');
    await tester.scrollUntilVisible(title, 500, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(title);
    await tester.pumpAndSettle();
    await tester.tap(title);
    await tester.pumpAndSettle();

    expect(SettingsService.instance.read(SettingsService.deinterlace), isTrue);
  });

  testWidgets('audio passthrough is held off and inactive while loudness normalization is on', (tester) async {
    TvDetectionService.debugSetAppleTVOverride(true);
    addTearDown(() => TvDetectionService.debugSetAppleTVOverride(null));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    final settings = SettingsService.instance;
    await settings.write(SettingsService.audioNormalization, true);
    expect(settings.read(SettingsService.audioPassthrough), isTrue);

    await tester.pumpWidget(MaterialApp(theme: monoTheme(dark: true), home: const PlaybackSettingsScreen()));
    await tester.pumpAndSettle();

    final title = find.text('Audio Passthrough');
    await tester.scrollUntilVisible(title, 500, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(title);
    await tester.pumpAndSettle();

    final tile = find.widgetWithText(SwitchListTile, 'Audio Passthrough');
    final override = find.descendant(of: tile, matching: find.text('Off while loudness normalization is on'));
    expect(override, findsOneWidget);
    await tester.tap(title);
    await tester.pumpAndSettle();
    expect(settings.read(SettingsService.audioPassthrough), isTrue);

    await settings.write(SettingsService.audioNormalization, false);
    await tester.pumpAndSettle();
    expect(override, findsNothing);
    await tester.tap(title);
    await tester.pumpAndSettle();
    expect(settings.read(SettingsService.audioPassthrough), isFalse);
  });

  testWidgets('picks an audio channel limit and shows only the mix options it uses', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(MaterialApp(theme: monoTheme(dark: true), home: const PlaybackSettingsScreen()));
    await tester.pumpAndSettle();

    final title = find.text('Audio Channels');
    await tester.scrollUntilVisible(title, 500, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(title);
    await tester.pumpAndSettle();
    expect(find.text('Center Channel Boost'), findsNothing);
    expect(find.text('Normalize Volume on Downmix'), findsNothing);

    await tester.tap(title);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Up to 5.1'));
    await tester.pumpAndSettle();

    final settings = SettingsService.instance;
    expect(settings.read(SettingsService.audioChannelLimit), AudioChannelLimit.surround51);
    // A 5.1 fold keeps the center channel, so only normalization applies.
    expect(find.text('Center Channel Boost'), findsNothing);
    expect(find.text('Normalize Volume on Downmix'), findsOneWidget);

    await settings.write(SettingsService.audioChannelLimit, AudioChannelLimit.stereo);
    await tester.pumpAndSettle();
    expect(find.text('Center Channel Boost'), findsOneWidget);
    expect(find.text('Normalize Volume on Downmix'), findsOneWidget);
  });

  testWidgets('turns the covered-source direct play off from the quality group (#2193)', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(MaterialApp(theme: monoTheme(dark: true), home: const PlaybackSettingsScreen()));
    await tester.pumpAndSettle();

    final title = find.text('Play Smaller Videos at Original Quality');
    await tester.scrollUntilVisible(title, 500, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(title);
    await tester.pumpAndSettle();

    expect(SettingsService.instance.read(SettingsService.directPlayCoveredQuality), isTrue);
    await tester.tap(title);
    await tester.pumpAndSettle();

    expect(SettingsService.instance.read(SettingsService.directPlayCoveredQuality), isFalse);
  });

  testWidgets('gesture toggles render on mobile and persist', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        theme: monoTheme(dark: true).copyWith(platform: TargetPlatform.android),
        home: const PlaybackSettingsScreen(),
      ),
    );
    await tester.pumpAndSettle();

    final title = find.text('Volume Swipe');
    await tester.scrollUntilVisible(title, 500, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(title);
    await tester.pumpAndSettle();
    await tester.tap(title);
    await tester.pumpAndSettle();

    final settings = SettingsService.instance;
    expect(settings.read(SettingsService.gestureVolumeSwipe), isFalse);
    expect(settings.read(SettingsService.gestureBrightnessSwipe), isTrue);
    expect(settings.read(SettingsService.gesturePinchToZoom), isTrue);
  });

  testWidgets('shuffle starts at beginning toggle persists (#2303)', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(MaterialApp(theme: monoTheme(dark: true), home: const PlaybackSettingsScreen()));
    await tester.pumpAndSettle();

    final title = find.text('Shuffle Starts at Beginning');
    await tester.scrollUntilVisible(title, 500, scrollable: find.byType(Scrollable).first);
    await tester.ensureVisible(title);
    await tester.pumpAndSettle();
    await tester.tap(title);
    await tester.pumpAndSettle();

    expect(SettingsService.instance.read(SettingsService.shuffleStartsFromBeginning), isTrue);
    expect(SettingsService.instance.prefs.getBool(SettingsService.shuffleStartsFromBeginning.key), isTrue);
  });

  testWidgets('gesture toggles stay hidden on non-mobile layouts', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1000, 1400);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        theme: monoTheme(dark: true).copyWith(platform: TargetPlatform.macOS),
        home: const PlaybackSettingsScreen(),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Gestures'), findsNothing);
  });
}
