import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/focus/focusable_slider.dart';
import 'package:plezy/focus/input_mode_tracker.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/providers/theme_provider.dart';
import 'package:plezy/screens/settings/appearance_settings_screen.dart';
import 'package:plezy/screens/settings/frosted_glass_settings_screen.dart';
import 'package:plezy/services/device_performance.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/theme/frosted_glass.dart';
import 'package:plezy/theme/glass_policy.dart';
import 'package:plezy/theme/mono_theme.dart';
import 'package:plezy/widgets/expressive_button_group.dart';
import 'package:plezy/widgets/focusable_list_tile.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';

import '../../test_helpers/prefs.dart';

void main() {
  late _GatedGlassPreferences store;

  setUp(() async {
    resetSharedPreferencesForTest();
    store = _GatedGlassPreferences();
    SharedPreferencesAsyncPlatform.instance = store;
    SettingsService.resetForTesting();
    DevicePerformance.debugReset();
    await SettingsService.getInstance();
    LocaleSettings.setLocaleSync(AppLocale.en);
  });

  tearDown(() {
    DevicePerformance.debugReset();
    LocaleSettings.setLocaleSync(AppLocale.en);
  });

  for (final reset in [false, true]) {
    testWidgets('${reset ? 'reset' : 'preset'} persists all values after leaving the glass settings', (tester) async {
      final settings = SettingsService.instance;
      await settings.write(glassMode, GlassRenderMode.standard);
      await settings.write(glassBlur, 38);
      await settings.write(SettingsService.glassOpacity, 80);
      await settings.write(SettingsService.glassFrostIntensity, 90);

      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(390, 844);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(theme: monoTheme(dark: true), home: const FrostedGlassSettingsScreen()));
      await tester.pumpAndSettle();

      final gate = store.holdNextWrite(reset ? glassMode.key : glassBlur.key);
      if (reset) {
        final resetTile = find.byKey(const ValueKey('frosted-glass-reset'));
        await tester.scrollUntilVisible(resetTile, 180, scrollable: find.byType(Scrollable).first);
        final tile = tester.widget<FocusableListTile>(resetTile);
        tile.onTap!();
      } else {
        final presets = tester.widget<ExpressiveButtonGroup<FrostedGlassPreset?>>(
          find.byKey(const ValueKey('frosted-glass-preset-group')),
        );
        presets.onChanged(FrostedGlassPreset.crystal);
      }
      await tester.pump();
      expect(store.heldWriteStarted, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(find.byType(FrostedGlassSettingsScreen), findsNothing);
      gate.complete();
      await tester.pumpAndSettle();

      final persisted = SharedPreferencesAsync();
      final expected = reset ? FrostedGlassPreset.balanced : FrostedGlassPreset.crystal;
      expect(await persisted.getString(glassMode.key), (reset ? GlassRenderMode.auto : GlassRenderMode.standard).name);
      expect(await persisted.getInt(glassBlur.key), expected.blur);
      expect(await persisted.getInt(SettingsService.glassOpacity.key), expected.opacity);
      expect(await persisted.getInt(SettingsService.glassFrostIntensity.key), expected.texture);
      expect(tester.takeException(), isNull);
    });
  }

  test('a second appearance change waits for the whole first preset', () async {
    final settings = SettingsService.instance;
    final gate = store.holdNextWrite(glassBlur.key);
    final first = settings.writeGlassAppearance(blur: 20, opacity: 56, texture: 40);
    final second = settings.writeGlassAppearance(mode: GlassRenderMode.premium, blur: 36, opacity: 90, texture: 80);
    await Future<void>.delayed(Duration.zero);
    expect(store.heldWriteStarted, isTrue);
    expect(await SharedPreferencesAsync().getString(glassMode.key), isNull);
    gate.complete();
    await Future.wait([first, second]);

    final persisted = SharedPreferencesAsync();
    expect(await persisted.getString(glassMode.key), GlassRenderMode.premium.name);
    expect(await persisted.getInt(glassBlur.key), 36);
    expect(await persisted.getInt(SettingsService.glassOpacity.key), 90);
    expect(await persisted.getInt(SettingsService.glassFrostIntensity.key), 80);
  });

  testWidgets('navigates from Appearance settings, previews changes live while scrolling, and resets', (tester) async {
    await tester.runAsync(() => LocaleSettings.setLocale(AppLocale.zh));
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(390, 844);
    addTearDown(tester.view.reset);

    final theme = ThemeProvider();
    addTearDown(theme.dispose);
    await tester.pumpWidget(
      ChangeNotifierProvider<ThemeProvider>.value(
        value: theme,
        child: MaterialApp(theme: monoTheme(dark: true), home: const AppearanceSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('appearance-frosted-glass-tile')), findsOneWidget);
    expect(find.text('模糊 24 · 浓度 72%'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('appearance-frosted-glass-tile')));
    await tester.pumpAndSettle();

    expect(find.byType(FrostedGlassSettingsScreen), findsOneWidget);
    final previewSurface = find.byKey(const ValueKey('frosted-glass-live-preview-surface'));
    expect(previewSurface, findsOneWidget);

    Material readPreviewMaterial() =>
        tester.widget<Material>(find.descendant(of: previewSurface, matching: find.byType(Material)).first);
    expect(readPreviewMaterial().color!.a, closeTo(0.72, 0.01));

    // Select Crystal preset and verify live preview updates immediately.
    await tester.tap(find.text(t.settings.frostedGlassPresetCrystal));
    await tester.pumpAndSettle();
    expect(
      FrostedGlassConfig.current(),
      const FrostedGlassConfig(blurSigma: 20, opacityPercent: 56, texturePercent: 40),
    );
    expect(readPreviewMaterial().color!.a, closeTo(0.56, 0.01));

    // Scroll controls list on portrait phone — pinned preview stage stays visible on screen!
    final controlsScrollable = find.descendant(
      of: find.byType(FrostedGlassSettingsScreen),
      matching: find.byType(Scrollable),
    );
    await tester.drag(controlsScrollable.first, const Offset(0, -240));
    await tester.pumpAndSettle();
    final previewRect = tester.getRect(find.byKey(const ValueKey('frosted-glass-preview-stage')));
    expect(previewRect.top, greaterThanOrEqualTo(0));
    expect(previewRect.bottom, lessThan(400));

    // Adjust sliders directly and verify live preview reflects custom parameters.
    final blurSlider = tester.widget<FocusableSlider>(find.byKey(const ValueKey('frosted-glass-blur-slider')));
    blurSlider.onChanged!(38);
    final opacitySlider = tester.widget<FocusableSlider>(find.byKey(const ValueKey('frosted-glass-opacity-slider')));
    opacitySlider.onChanged!(64);
    final textureSlider = tester.widget<FocusableSlider>(find.byKey(const ValueKey('frosted-glass-texture-slider')));
    textureSlider.onChanged!(80);
    await tester.pumpAndSettle();

    expect(FrostedGlassConfig.current().matchingPreset, isNull);
    expect(readPreviewMaterial().color!.a, closeTo(0.64, 0.01));
    expect(find.text('38 · 64%'), findsOneWidget);

    // Switch preview backdrop scenes.
    await tester.tap(find.text(t.settings.frostedGlassSceneCinema));
    await tester.pumpAndSettle();
    await tester.tap(find.text(t.settings.frostedGlassSceneVivid));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // Close glass, verify the preview and settings react, then reset the entire profile.
    final modeGroup = find.byKey(const ValueKey('frosted-glass-mode-group'));
    await tester.scrollUntilVisible(modeGroup, -180, scrollable: controlsScrollable.first);
    await tester.tap(find.descendant(of: modeGroup, matching: find.text(t.settings.frostedGlassModePremium)));
    await tester.pumpAndSettle();
    expect(SettingsService.instance.read(SettingsService.glassMode), GlassRenderMode.premium);
    await tester.tap(find.descendant(of: modeGroup, matching: find.text(t.settings.frostedGlassModeOff)));
    await tester.pumpAndSettle();
    expect(SettingsService.instance.read(SettingsService.glassMode), GlassRenderMode.off);
    expect(readPreviewMaterial().color!.a, 1);
    expect(find.text(t.settings.frostedGlassOffNotice), findsOneWidget);
    final previewPanel = tester.element(previewSurface);
    expect(previewPanel.mounted, isTrue);

    // Reset back to default Balanced values.
    await tester.scrollUntilVisible(
      find.byKey(const ValueKey('frosted-glass-reset')),
      180,
      scrollable: controlsScrollable.first,
    );
    await tester.tap(find.byKey(const ValueKey('frosted-glass-reset')));
    await tester.pumpAndSettle();
    expect(FrostedGlassConfig.current(), FrostedGlassConfig.defaults);
    expect(readPreviewMaterial().color!.a, closeTo(0.72, 0.01));
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('360px mode pills fit and support touch and D-pad at text scale $scale', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(360, 800);
      addTearDown(tester.view.reset);
      final semantics = tester.ensureSemantics();
      await tester.pumpWidget(
        InputModeTracker(
          child: MaterialApp(
            theme: monoTheme(dark: true),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)),
              child: child!,
            ),
            home: const FrostedGlassSettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final group = find.byKey(const ValueKey('frosted-glass-mode-group'));
      final bounds = tester.getRect(group);
      final labels = [
        t.settings.frostedGlassModeOff,
        t.settings.frostedGlassModeAuto,
        t.settings.frostedGlassModeMinimal,
        t.settings.frostedGlassModeStandard,
        t.settings.frostedGlassModePremium,
      ];
      Finder label(String text) => find.descendant(of: group, matching: find.text(text));
      for (final text in labels) {
        final target = label(text);
        expect(target.hitTestable(), findsOneWidget);
        final rect = tester.getRect(target);
        expect(bounds.contains(rect.topLeft) && bounds.contains(rect.bottomRight), isTrue);
        expect(tester.renderObject<RenderParagraph>(target).didExceedMaxLines, isFalse);
        final data = tester.getSemantics(find.bySemanticsLabel(text)).getSemanticsData();
        expect(data.hasAction(ui.SemanticsAction.tap), isTrue);
        expect(
          data.flagsCollection.isChecked,
          text == t.settings.frostedGlassModeAuto ? ui.CheckedState.isTrue : ui.CheckedState.isFalse,
        );
      }

      await tester.tap(label(t.settings.frostedGlassModePremium));
      await tester.pumpAndSettle();
      expect(FrostedGlassConfig.current().mode, GlassRenderMode.premium);
      expect(
        tester
            .getSemantics(find.bySemanticsLabel(t.settings.frostedGlassModePremium))
            .getSemanticsData()
            .flagsCollection
            .isChecked,
        ui.CheckedState.isTrue,
      );
      final off = label(t.settings.frostedGlassModeOff);
      final auto = label(t.settings.frostedGlassModeAuto);
      Focus.of(tester.element(off)).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(Focus.of(tester.element(auto)).hasPrimaryFocus, isTrue);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(FrostedGlassConfig.current().mode, GlassRenderMode.auto);
      expect(tester.takeException(), isNull);
      semantics.dispose();
    });
  }

  testWidgets('wide / TV layout uses side-by-side preview and supports D-pad slider adjustment', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(960, 540);
    addTearDown(tester.view.reset);
    DevicePerformance.debugReset(autoReduced: true);

    await tester.pumpWidget(
      InputModeTracker(
        child: MaterialApp(theme: monoTheme(dark: true), home: const FrostedGlassSettingsScreen()),
      ),
    );
    await tester.pumpAndSettle();

    // Reduced effects shows informational notice, while preview still renders live BackdropFilter.
    expect(find.text(t.settings.frostedGlassReducedNotice), findsOneWidget);
    final previewSurface = find.byKey(const ValueKey('frosted-glass-live-preview-surface'));
    expect(find.descendant(of: previewSurface, matching: find.byType(BackdropFilter)), findsOneWidget);

    final previewRect = tester.getRect(find.byKey(const ValueKey('frosted-glass-preview-stage')));
    final sliderRect = tester.getRect(find.byKey(const ValueKey('frosted-glass-blur-slider')));
    expect(previewRect.right, lessThan(sliderRect.left), reason: 'wide layout keeps preview beside sliders');

    // Focus opacity slider and adjust with D-pad right key.
    final opacityFinder = find.byKey(const ValueKey('frosted-glass-opacity-slider'));
    final sliderChild = find.descendant(of: opacityFinder, matching: find.byType(Slider));
    Focus.of(tester.element(sliderChild)).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();

    expect(SettingsService.instance.read(SettingsService.glassOpacity), 73);
    expect(tester.takeException(), isNull);
  });
}

const glassMode = SettingsService.glassMode;
const glassBlur = SettingsService.glassBlurSigma;

final class _GatedGlassPreferences extends InMemorySharedPreferencesAsync {
  _GatedGlassPreferences() : super.empty();

  String? _heldKey;
  Completer<void>? _gate;
  bool heldWriteStarted = false;

  Completer<void> holdNextWrite(String key) {
    _heldKey = key;
    heldWriteStarted = false;
    return _gate = Completer<void>();
  }

  Future<void> _waitForWrite(String key) async {
    if (key != _heldKey) return;
    _heldKey = null;
    heldWriteStarted = true;
    await _gate!.future;
  }

  @override
  Future<bool> setString(String key, String value, SharedPreferencesOptions options) async {
    await _waitForWrite(key);
    return super.setString(key, value, options);
  }

  @override
  Future<bool> setInt(String key, int value, SharedPreferencesOptions options) async {
    await _waitForWrite(key);
    return super.setInt(key, value, options);
  }
}
