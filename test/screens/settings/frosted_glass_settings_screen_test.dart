import 'package:flutter/material.dart';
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
import 'package:plezy/theme/mono_theme.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/prefs.dart';

void main() {
  setUp(() async {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    DevicePerformance.debugReset();
    await SettingsService.getInstance();
    LocaleSettings.setLocaleSync(AppLocale.en);
  });

  tearDown(() {
    DevicePerformance.debugReset();
    LocaleSettings.setLocaleSync(AppLocale.en);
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

    // Reset back to default Balanced values.
    await tester.ensureVisible(find.byKey(const ValueKey('frosted-glass-reset')));
    await tester.tap(find.byKey(const ValueKey('frosted-glass-reset')));
    await tester.pumpAndSettle();
    expect(FrostedGlassConfig.current(), FrostedGlassConfig.defaults);
    expect(readPreviewMaterial().color!.a, closeTo(0.72, 0.01));
  });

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
