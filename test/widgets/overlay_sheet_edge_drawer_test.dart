import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/theme/frosted_glass.dart';
import 'package:plezy/theme/mono_theme.dart';
import 'package:plezy/theme/overlay_tokens.dart';
import 'package:plezy/widgets/app_glass_surface.dart';
import 'package:plezy/widgets/overlay_sheet.dart';

void main() {
  testWidgets('edgeDrawer sits flush right at full height', (tester) async {
    tester.view.physicalSize = const Size(800, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: OverlaySheetHost(
          child: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => OverlaySheetController.of(context).show<void>(
                  presentation: OverlaySheetPresentation.edgeDrawer,
                  constraints: const BoxConstraints(maxWidth: 340),
                  builder: (_) => const Text('Drawer body'),
                ),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    final rect = tester.getRect(find.ancestor(of: find.text('Drawer body'), matching: find.byType(SizedBox)).first);
    expect(rect.right, 800);
    expect(rect.top, 0);
    expect(rect.height, 600);
    expect(rect.width, 340);

    await tester.tapAt(const Offset(10, 300));
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(300, 600);
    await tester.pump();
    await tester.tap(find.text('Open'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    final drawer = find.ancestor(of: find.text('Drawer body'), matching: find.byType(SizedBox)).first;
    expect(tester.getRect(drawer).right, greaterThan(300));
    await tester.pump(const Duration(milliseconds: 120));
    expect(tester.getRect(drawer).right, 300);
    expect(tester.getSize(drawer).width, 255);
  });

  testWidgets('player drawers and menus render translucent optical frost with accessible contrast', (tester) async {
    tester.view.physicalSize = const Size(800, 400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.view.padding = const FakeViewPadding(top: 14, right: 18, bottom: 10);

    final mode = ValueNotifier(ThemeMode.light);
    addTearDown(mode.dispose);
    const greenVideo = Color(0xff00ff00);
    const magentaVideo = Color(0xffff00ff);
    final video = ValueNotifier(greenVideo);
    addTearDown(video.dispose);
    final scene = GlobalKey();
    await tester.pumpWidget(
      ValueListenableBuilder(
        valueListenable: mode,
        builder: (_, themeMode, home) => MaterialApp(
          theme: monoTheme(dark: false),
          darkTheme: monoTheme(dark: true),
          themeMode: themeMode,
          themeAnimationDuration: Duration.zero,
          builder: (context, child) => RepaintBoundary(key: scene, child: child),
          home: home,
        ),
        child: OverlaySheetHost(
          playerGlass: true,
          child: ValueListenableBuilder(
            valueListenable: video,
            builder: (context, background, _) => Scaffold(
              backgroundColor: background,
              body: Column(
                children: [
                  ElevatedButton(
                    onPressed: () => OverlaySheetController.of(context).show<void>(
                      presentation: OverlaySheetPresentation.edgeDrawer,
                      builder: (_) => const Text('Drawer body'),
                    ),
                    child: const Text('Drawer'),
                  ),
                  ElevatedButton(
                    onPressed: () => OverlaySheetController.of(context).show<void>(
                      anchor: const Rect.fromLTWH(600, 340, 60, 32),
                      constraints: const BoxConstraints(maxWidth: OverlayTokens.playerMenuWidth),
                      builder: (_) => const SizedBox(height: 120, child: Text('Menu body')),
                    ),
                    child: const Text('Menu'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

    for (final panel in ['Drawer', 'Menu']) {
      await tester.tap(find.text(panel));
      await tester.pumpAndSettle();

      final body = find.text('$panel body');
      final surface = find.ancestor(of: body, matching: find.byType(AppGlassSurface));
      for (final brightness in [Brightness.light, Brightness.dark, Brightness.light]) {
        final dark = brightness == Brightness.dark;
        mode.value = dark ? ThemeMode.dark : ThemeMode.light;
        video.value = greenVideo;
        await tester.pumpAndSettle();

        final context = tester.element(body);
        final glass = tester.widget<AppGlassSurface>(surface);
        expect(Theme.of(context).brightness, brightness);
        expect(glass.backgroundColor, monoTheme(dark: dark).colorScheme.surface);
        expect(glass.playerGlass, isTrue);
        expect(find.descendant(of: surface, matching: find.byType(BackdropFilter)), findsOneWidget);
        expect(
          find.descendant(
            of: surface,
            matching: find.byWidgetPredicate((w) => w is CustomPaint && w.painter is FrostedGlassSurfacePainter),
          ),
          findsOneWidget,
        );
        final material = tester.widget<Material>(find.descendant(of: surface, matching: find.byType(Material)).first);
        expect(material.color!.a, lessThan(1));

        final barrier = Colors.black.withValues(alpha: OverlayTokens.playerBarrierOpacity);
        expect(tester.widgetList<ColoredBox>(find.byType(ColoredBox)).any((box) => box.color == barrier), isTrue);
        final rect = tester.getRect(surface);
        final panelPoints = [
          rect.topLeft + Offset(rect.width * .16, rect.height * .17),
          rect.center,
          rect.center + Offset(rect.width * .27, rect.height * .32),
        ];
        const videoPoint = Offset(10, 380);
        final pixels = await _samplePixels(tester, scene, [...panelPoints, videoPoint]);
        final fills = pixels.sublist(0, panelPoints.length);

        video.value = magentaVideo;
        await tester.pumpAndSettle();
        final recolored = await _samplePixels(tester, scene, [...panelPoints, videoPoint]);
        expect(recolored.last, isNot(pixels.last));
        // Translucent frosted glass lets ambient backdrop colour diffuse through.
        expect(recolored.sublist(0, panelPoints.length), isNot(fills));

        for (final fill in fills) {
          final muted = Color.alphaBlend(GlassSheetColors.of(context).muted, fill);
          final lighter = (dark ? muted : fill).computeLuminance();
          final darker = (dark ? fill : muted).computeLuminance();
          expect((lighter + .05) / (darker + .05), greaterThanOrEqualTo(4.2));
        }
      }

      final rect = tester.getRect(surface);
      if (panel == 'Menu') {
        expect(rect.bottom, closeTo(340 - OverlayTokens.playerMenuGap, 1));
        expect(rect.center.dx, closeTo(630, 1), reason: 'centred on the chip');
      } else {
        expect(rect.top, 14 + OverlayTokens.playerDrawerInset);
        expect(rect.right, 800 - 18 - OverlayTokens.playerDrawerInset);
        expect(rect.bottom, 400 - 10 - OverlayTokens.playerDrawerInset);
        final shape = tester.widget<AppGlassSurface>(surface).shape! as RoundedRectangleBorder;
        expect(shape.borderRadius, BorderRadius.circular(OverlayTokens.playerDrawerRadius));
      }
      await tester.tapAt(const Offset(10, 380));
      await tester.pumpAndSettle();
    }
  });
}

Future<List<Color>> _samplePixels(WidgetTester tester, GlobalKey scene, List<Offset> points) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(find.byKey(scene));
  return (await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final pixels = (await image.toByteData())!;
      return points.map((point) {
        final offset = (point.dy.toInt() * image.width + point.dx.toInt()) * 4;
        return Color.fromARGB(
          pixels.getUint8(offset + 3),
          pixels.getUint8(offset),
          pixels.getUint8(offset + 1),
          pixels.getUint8(offset + 2),
        );
      }).toList();
    } finally {
      image.dispose();
    }
  }))!;
}
