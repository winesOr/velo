import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:liquid_glass_widgets/widgets/shared/glass_effect.dart';

void main() {
  test('tab masks match the slots of the inset indicator track', () {
    for (var index = 0; index < 4; index++) {
      final clipper = JellyClipper(
        itemCount: 4,
        alignment: Alignment(-1 + 2 * index / 3, 0),
        thickness: 0,
        expansion: EdgeInsets.zero,
        transform: Matrix4.identity(),
        borderRadius: 24,
      );
      expect(clipper.getClip(const Size(336, 58)).getBounds(), Rect.fromLTWH(4 + 82.0 * index, 4, 82, 50));
    }
  });

  testWidgets('a pressed tab clips the indicator blur at its actual position', (tester) async {
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.runAsync(GlassEffect.preWarm);
    await tester.pumpWidget(
      MaterialApp(
        home: LiquidGlassScope(
          child: Stack(
            alignment: Alignment.center,
            children: [
              const GlassBackgroundSource(
                child: ColoredBox(color: Colors.blue, child: SizedBox.expand()),
              ),
              SizedBox(
                width: 336,
                child: GlassTabBar.inline(
                  tabs: const [
                    GlassTab(label: 'First'),
                    GlassTab(label: 'Second'),
                    GlassTab(label: 'Third'),
                    GlassTab(label: 'Fourth'),
                  ],
                  selectedIndex: 1,
                  quality: GlassQuality.standard,
                  indicatorSettings: const LiquidGlassSettings(blur: 12),
                  onTabSelected: (_) {},
                ),
              ),
            ],
          ),
        ),
      ),
    );

    final gesture = await tester.startGesture(tester.getCenter(find.text('Second').first));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 150));

    final clips = tester.layers.whereType<ClipPathLayer>().where((layer) => layer.firstChild is BackdropFilterLayer);
    expect(clips, hasLength(1));
    final clip = clips.single;
    final transform = Matrix4.identity();
    void applyAncestorTransforms(Layer layer) {
      final parent = layer.parent;
      if (parent == null) return;
      applyAncestorTransforms(parent);
      parent.applyTransform(layer, transform);
    }

    applyAncestorTransforms(clip);
    final bounds = MatrixUtils.transformRect(transform, clip.clipPath!.getBounds());
    final indicator = tester.getRect(find.byType(GlassEffect).hitTestable());
    expect(bounds.center.dx, closeTo(indicator.center.dx, 0.5));
    expect(bounds.center.dy, closeTo(indicator.center.dy, 0.5));
    expect(bounds.width, closeTo(indicator.width, 0.5));
    expect(bounds.height, closeTo(indicator.height, 0.5));

    await gesture.cancel();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('only shader quality captures the scoped body during a tab press or drag', (tester) async {
    const bodyWidth = 317.0;
    const bodyHeight = 419.0;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetDevicePixelRatio);
    final quality = ValueNotifier(GlassQuality.minimal);
    addTearDown(quality.dispose);
    final previousOnCreate = ui.Image.onCreate;
    addTearDown(() => ui.Image.onCreate = previousOnCreate);
    var captures = 0;
    ui.Image.onCreate = (image) {
      previousOnCreate?.call(image);
      if (image.width == bodyWidth && image.height == bodyHeight) captures++;
    };

    await tester.pumpWidget(
      MaterialApp(
        home: LiquidGlassScope(
          child: Stack(
            alignment: Alignment.center,
            children: [
              const GlassBackgroundSource(
                child: SizedBox(
                  width: bodyWidth,
                  height: bodyHeight,
                  child: ColoredBox(color: Colors.blue),
                ),
              ),
              SizedBox(
                width: 280,
                child: ValueListenableBuilder(
                  valueListenable: quality,
                  builder: (_, value, _) => GlassTabBar.inline(
                    tabs: const [
                      GlassTab(label: 'First'),
                      GlassTab(label: 'Second'),
                    ],
                    quality: value,
                    selectedIndex: 0,
                    indicatorSettings: const LiquidGlassSettings(blur: 12),
                    onTabSelected: (_) {},
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    Future<void> pumpPress() async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 150));
      expect(
        tester.widgetList<GlassEffect>(find.byType(GlassEffect)).any((effect) => effect.interactionIntensity > 0.05),
        isTrue,
      );
      await tester.pump(const Duration(milliseconds: 16));
    }

    final bar = find.byType(GlassTabBar);
    final gesture = await tester.startGesture(tester.getCenter(bar) - const Offset(65, 0));
    await pumpPress();
    expect(captures, 0);
    await gesture.moveBy(const Offset(110, 0));
    await pumpPress();
    expect(captures, 0);
    await gesture.up();
    await tester.pumpAndSettle();

    quality.value = GlassQuality.standard;
    await tester.pump();
    final standardGesture = await tester.startGesture(tester.getCenter(bar) - const Offset(65, 0));
    await pumpPress();
    expect(captures, greaterThan(0));

    quality.value = GlassQuality.minimal;
    await tester.pump();
    final capturesOnSwitch = captures;
    await pumpPress();
    expect(captures, capturesOnSwitch);
    await standardGesture.cancel();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
}
