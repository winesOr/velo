import 'package:plezy/widgets/app_toast.dart';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:plezy/theme/glass_policy.dart';
import 'package:plezy/services/device_performance.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/theme/frosted_glass.dart';
import 'package:plezy/theme/mono_theme.dart';
import 'package:plezy/utils/dialogs.dart';
import 'package:plezy/utils/snackbar_helper.dart';
import 'package:plezy/widgets/app_glass_surface.dart';

import '../test_helpers/prefs.dart';
import '../test_helpers/tablet_screenshots.dart';

void main() {
  tearDown(DevicePerformance.debugReset);

  testWidgets('a captured backdrop blurs behind the same mounted panel content', (tester) async {
    final backdrop = ValueNotifier<Widget?>(null);
    addTearDown(backdrop.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: ValueListenableBuilder(
            valueListenable: backdrop,
            builder: (context, video, child) => AppGlassSurface(playerGlass: true, videoBackdrop: video, child: child!),
            child: const SizedBox(width: 160, height: 96, child: Text('Panel body')),
          ),
        ),
      ),
    );
    final content = tester.element(find.text('Panel body'));
    expect(find.byType(BackdropFilter), findsOneWidget);
    expect(find.byType(ImageFiltered), findsNothing);
    final material = tester.widget<Material>(
      find.descendant(of: find.byType(AppGlassSurface), matching: find.byType(Material)),
    );
    expect(material.color!.a, lessThan(1));

    backdrop.value = const ColoredBox(color: Color(0xff1476be));
    await tester.pump();
    expect(find.byType(ImageFiltered), findsOneWidget);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.element(find.text('Panel body')), same(content));
    backdrop.value = null;
    await tester.pump();
    expect(find.byType(ImageFiltered), findsNothing);
    expect(tester.element(find.text('Panel body')), same(content));
  });

  testWidgets('a mounted surface falls back when glass is turned off', (tester) async {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    final settings = await SettingsService.getInstance();
    addTearDown(SettingsService.resetForTesting);
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(child: AppGlassSurface(child: SizedBox(width: 160, height: 96))),
      ),
    );
    expect(find.byType(GlassContainer), findsOneWidget);
    await settings.write(SettingsService.glassMode, GlassRenderMode.off);
    await tester.pump();
    expect(find.byType(GlassContainer), findsNothing);
    expect(find.byType(BackdropFilter), findsNothing);
    final material = tester.widget<Material>(
      find.descendant(of: find.byType(AppGlassSurface), matching: find.byType(Material)),
    );
    expect(material.color!.a, 1);
  });

  testWidgets('video controls can skip native background sampling', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Center(
          child: AppGlassSurface(
            playerGlass: true,
            disablePlatformViewBackdrop: true,
            child: SizedBox(width: 160, height: 96),
          ),
        ),
      ),
    );
    expect(find.byType(BackdropFilter), findsNothing);
    expect(find.byType(ImageFiltered), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('drawer glass leaves asymmetric corners to the original outer clip', (tester) async {
    const drawerRadius = BorderRadius.horizontal(left: Radius.circular(24));
    const roundedRadius = BorderRadius.all(Radius.circular(18));
    for (final (radius, innerRadius) in [(drawerRadius, 0.0), (roundedRadius, 18.0)]) {
      final shape = RoundedRectangleBorder(borderRadius: radius);
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: AppGlassSurface(shape: shape, child: const SizedBox(width: 200, height: 100)),
          ),
        ),
      );

      final container = find.byType(GlassContainer);
      final glass = tester.widget<GlassContainer>(container);
      expect((glass.shape as LiquidRoundedRectangle).borderRadius, innerRadius);
      final clip = tester.widget<ClipRRect>(find.ancestor(of: container, matching: find.byType(ClipRRect)));
      expect(clip.borderRadius, radius);
      final material = tester.widget<Material>(find.descendant(of: container, matching: find.byType(Material)));
      expect(material.shape, shape);
    }
  });

  for (final mode in ['full', 'contrast', 'motion', 'reduced']) {
    testWidgets('glass uses one clipped blur or an opaque $mode fallback', (tester) async {
      if (mode == 'reduced') DevicePerformance.debugReset(autoReduced: true);
      await tester.pumpWidget(
        MaterialApp(
          theme: monoTheme(dark: true),
          home: MediaQuery(
            data: MediaQueryData(highContrast: mode == 'contrast', disableAnimations: mode == 'motion'),
            child: const Center(child: AppGlassSurface(child: SizedBox(width: 200, height: 100))),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), mode == 'full' ? findsOneWidget : findsNothing);
      final glassMaterial = tester.widget<Material>(
        find.descendant(of: find.byType(AppGlassSurface), matching: find.byType(Material)),
      );
      expect(glassMaterial.color!.a, mode == 'full' ? lessThan(1) : 1);
      if (mode == 'full') {
        expect(find.ancestor(of: find.byType(GlassContainer), matching: find.byType(ClipRRect)), findsOneWidget);
      }
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('reducing system motion keeps the static player frost', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: const MediaQuery(
          data: MediaQueryData(disableAnimations: true),
          child: Center(child: AppGlassSurface(playerGlass: true, child: SizedBox(width: 200, height: 100))),
        ),
      ),
    );
    final surface = find.byType(AppGlassSurface);
    final paint = tester.widget<CustomPaint>(find.descendant(of: surface, matching: find.byType(CustomPaint)).first);
    expect(paint.painter, isNotNull);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('transparent legacy surfaces use the light theme tint instead of black', (tester) async {
    final theme = monoTheme(dark: false);
    await tester.pumpWidget(
      MaterialApp(
        theme: theme,
        home: const Center(
          child: AppGlassSurface(backgroundColor: Colors.transparent, child: SizedBox(width: 200, height: 100)),
        ),
      ),
    );
    final material = tester.widget<Material>(
      find.descendant(of: find.byType(AppGlassSurface), matching: find.byType(Material)),
    );
    expect(material.color!.withValues(alpha: 1), theme.colorScheme.surface.withValues(alpha: 1));
  });

  testWidgets('glass surface reacts live to blur, opacity, and frost texture settings', (tester) async {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    final settings = await SettingsService.getInstance();
    addTearDown(SettingsService.resetForTesting);

    await tester.pumpWidget(
      MaterialApp(
        theme: monoTheme(dark: true),
        home: const Center(child: AppGlassSurface(child: SizedBox(width: 220, height: 120))),
      ),
    );

    Material readMaterial() =>
        tester.widget<Material>(find.descendant(of: find.byType(AppGlassSurface), matching: find.byType(Material)));
    FrostedGlassSurfacePainter readSurfacePainter() {
      final paint = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byType(AppGlassSurface),
          matching: find.byWidgetPredicate((w) => w is CustomPaint && w.painter is FrostedGlassSurfacePainter),
        ),
      );
      return paint.painter! as FrostedGlassSurfacePainter;
    }

    expect(readMaterial().color!.a, closeTo(0.72, 0.01));
    expect(readSurfacePainter().textureFactor, closeTo(0.55, 0.001));

    await settings.write(SettingsService.glassOpacity, 52);
    await settings.write(SettingsService.glassFrostIntensity, 85);
    await settings.write(SettingsService.glassBlurSigma, 38);
    await tester.pump();

    expect(readMaterial().color!.a, closeTo(0.52, 0.01));
    expect(readSurfacePainter().textureFactor, closeTo(0.85, 0.001));
    expect(FrostedGlassConfig.current().blurSigma, 38);
  });

  testWidgets('playerGlass surface follows low opacity down to 0.40 and propagates blurFactor', (tester) async {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    final settings = await SettingsService.getInstance();
    addTearDown(SettingsService.resetForTesting);

    await tester.pumpWidget(
      MaterialApp(
        theme: monoTheme(dark: true),
        home: const Center(child: AppGlassSurface(playerGlass: true, child: SizedBox(width: 220, height: 120))),
      ),
    );

    Material readMaterial() =>
        tester.widget<Material>(find.descendant(of: find.byType(AppGlassSurface), matching: find.byType(Material)));
    FrostedGlassSurfacePainter readSurfacePainter() {
      final paint = tester.widget<CustomPaint>(
        find.descendant(
          of: find.byType(AppGlassSurface),
          matching: find.byWidgetPredicate((w) => w is CustomPaint && w.painter is FrostedGlassSurfacePainter),
        ),
      );
      return paint.painter! as FrostedGlassSurfacePainter;
    }

    expect(readMaterial().color!.a, closeTo(0.64, 0.01));

    await settings.write(SettingsService.glassOpacity, 40);
    await settings.write(SettingsService.glassBlurSigma, 48);
    await tester.pump();

    expect(readMaterial().color!.a, closeTo(0.40, 0.01));
    expect(readSurfacePainter().blurFactor, closeTo(1.0, 0.001));
  });

  for (final dark in [true, false]) {
    testWidgets('dialog and notification visual fixture dark=$dark', (tester) async {
      tester.view.physicalSize = const Size(1000, 700);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await loadTabletFonts(loadDefaultFont: true);
      final artworkImages = <String, ui.Image>{};
      await tester.runAsync(() async {
        for (final name in ['dune', 'interstellar', 'blade', 'spirited']) {
          final codec = await ui
              .instantiateImageCodec(File('test/fixtures/artwork/$name.png').readAsBytesSync())
              .timeout(const Duration(seconds: 5));
          final frame = await codec.getNextFrame().timeout(const Duration(seconds: 5));
          artworkImages[name] = frame.image;
          codec.dispose();
        }
      });
      addTearDown(() {
        for (final picture in artworkImages.values) {
          picture.dispose();
        }
      });
      final boundary = GlobalKey();
      late BuildContext host;
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: tabletFixtureTheme(monoTheme(dark: dark)),
            home: Builder(
              builder: (context) {
                host = context;
                return Scaffold(
                  appBar: AppBar(
                    title: const Text('Velo'),
                    actions: const [Padding(padding: EdgeInsets.all(16), child: Icon(Icons.search))],
                  ),
                  body: Padding(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Your library', style: Theme.of(context).textTheme.headlineMedium),
                        const SizedBox(height: 24),
                        Expanded(
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              for (final artwork in ['dune', 'interstellar', 'blade', 'spirited'])
                                Expanded(
                                  child: Padding(
                                    padding: const EdgeInsets.only(right: 16),
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(20),
                                      child: RawImage(image: artworkImages[artwork], fit: BoxFit.cover),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 56),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      showSuccessSnackBar(host, 'Your library is up to date.');
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(tester.takeException(), isNull);
      await _capture(tester, boundary, 'notification-${dark ? 'dark' : 'light'}');
      AppToast.dismiss(immediately: true);
      final result = showConfirmDialog(
        host,
        title: 'Remove download?',
        message: 'This clears the local copy from this device. The original media stays in your library.',
        confirmText: 'Remove download',
        cancelText: 'Keep download',
        isDestructive: true,
      );
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNWidgets(2));
      expect(tester.takeException(), isNull);
      await _capture(tester, boundary, 'dialog-${dark ? 'dark' : 'light'}');
      await tester.tap(find.text('Keep download'));
      await tester.pumpAndSettle();
      await expectLater(result, completion(false));
    });
  }
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  if (!const bool.fromEnvironment('CAPTURE_UI')) return;
  final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await tester.runAsync(() async {
    final picture = await boundary.toImage();
    final bytes = await picture.toByteData(format: ui.ImageByteFormat.png);
    final file = File('/tmp/velo-ui-screenshots/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
    picture.dispose();
  });
}
