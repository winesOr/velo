import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:liquid_glass_widgets/src/renderer/internal/multi_shader_builder.dart';
import 'package:liquid_glass_widgets/src/renderer/liquid_glass.dart';
import 'package:liquid_glass_widgets/src/renderer/liquid_glass_blend_group.dart'
    show GlassGroupLink;
import 'package:liquid_glass_widgets/src/renderer/shaders.dart';

const _missingShader = 'shaders/missing_premium_stage.frag';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('failed prewarm completes with an error and leaves the program uncached',
      () async {
    await expectLater(
      MultiShaderBuilder.precacheShaders([_missingShader]),
      throwsA(anything),
    );
    expect(MultiShaderBuilder.cachedProgram(_missingShader), isNull);
  });

  testWidgets('premium content paints without an active render layer',
      (tester) async {
    var paints = 0;
    await tester.pumpWidget(
      LiquidGlassBlendGroup(
        child: LiquidGlass.grouped(
          shape: const LiquidRoundedRectangle(borderRadius: 8),
          child: CustomPaint(painter: _PaintProbe(() => paints++)),
        ),
      ),
    );

    expect(paints, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('a raw shape paints normally while its linked renderer is absent',
      (tester) async {
    final link = GlassGroupLink();
    addTearDown(link.dispose);
    var paints = 0;
    await tester.pumpWidget(
      _RawShapeProbe(
        link: link,
        child: CustomPaint(painter: _PaintProbe(() => paints++)),
      ),
    );

    expect(link.hasShapes, isTrue);
    expect(paints, greaterThan(0));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'shader builder paints content while a required stage is unavailable',
      (tester) async {
    var paints = 0;
    var stageBuilds = 0;
    final content = LiquidGlassBlendGroup(
      child: LiquidGlass.grouped(
        shape: const LiquidRoundedRectangle(borderRadius: 8),
        child: CustomPaint(painter: _PaintProbe(() => paints++)),
      ),
    );

    await tester.runAsync(() async {
      await tester.pumpWidget(
        MultiShaderBuilder(
          (context, shaders, child) {
            stageBuilds++;
            return child!;
          },
          assetKeys: [ShaderKeys.liquidGlassRender, _missingShader],
          child: content,
        ),
      );
      expect(paints, greaterThan(0));
      await expectLater(
          MultiShaderBuilder.precacheShader(_missingShader), throwsA(anything));
      await MultiShaderBuilder.precacheShader(ShaderKeys.liquidGlassRender);
    });
    await tester.pump();

    expect(stageBuilds, 0);
    expect(paints, greaterThan(0));
    expect(tester.takeException(), isNull);
  });

  testWidgets('shader instances survive equal lists and dispose after removal',
      (tester) async {
    final keys = [ShaderKeys.blendedGeometry, ShaderKeys.liquidGlassRender];
    await tester.runAsync(() => MultiShaderBuilder.precacheShaders(keys));
    late List<ui.FragmentShader> builtShaders;

    Widget build(List<String> assetKeys) => MultiShaderBuilder(
          (context, shaders, child) {
            builtShaders = shaders;
            return const SizedBox();
          },
          assetKeys: assetKeys,
        );

    await tester.pumpWidget(build(keys));
    final first = builtShaders[0];
    final second = builtShaders[1];
    await tester.pumpWidget(build([...keys]));
    expect(builtShaders, [same(first), same(second)]);
    expect(first.debugDisposed, isFalse);
    expect(second.debugDisposed, isFalse);

    await tester.pumpWidget(build([keys[1]]));
    expect(builtShaders.single, same(second));
    expect(first.debugDisposed, isTrue);
    expect(second.debugDisposed, isFalse);

    await tester.pumpWidget(const SizedBox());
    expect(second.debugDisposed, isTrue);
  });

  test('geometry shader covers all sixteen registered shapes', () async {
    final program = await ShaderKeys.loadProgram(ShaderKeys.blendedGeometry);
    final shader = program.fragmentShader();
    addTearDown(shader.dispose);
    const extent = 64.0;
    const count = LiquidGlassBlendGroup.maxShapesPerLayer;
    shader
      ..setFloat(0, extent)
      ..setFloat(1, extent)
      ..setFloat(4, 6)
      ..setFloat(6, count.toDouble())
      ..setFloat(7, 1);

    for (var i = 0; i < count; i++) {
      final slot = 8 + i * 7;
      shader
        ..setFloat(slot, 3)
        ..setFloat(slot + 1, 8 + 16.0 * (i % 4))
        ..setFloat(slot + 2, 8 + 16.0 * (i ~/ 4))
        ..setFloat(slot + 3, 10)
        ..setFloat(slot + 4, 10)
        ..setFloat(slot + 5, 2)
        ..setFloat(slot + 6, 2);
    }

    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      const Rect.fromLTWH(0, 0, extent, extent),
      ui.Paint()..shader = shader,
    );
    final picture = recorder.endRecording();
    addTearDown(picture.dispose);
    final image = await picture.toImage(extent.toInt(), extent.toInt());
    addTearDown(image.dispose);
    final rgba = (await image.toByteData())!.buffer.asUint8List();

    for (var i = 0; i < count; i++) {
      final x = 8 + 16 * (i % 4);
      final y = 8 + 16 * (i ~/ 4);
      expect(rgba[(y * extent.toInt() + x) * 4 + 3], greaterThan(0),
          reason: 'Shape ${i + 1}');
    }
  });
}

class _PaintProbe extends CustomPainter {
  _PaintProbe(this.onPaint);

  final VoidCallback onPaint;

  @override
  void paint(Canvas canvas, Size size) => onPaint();

  @override
  bool shouldRepaint(_PaintProbe oldDelegate) => false;
}

class _RawShapeProbe extends SingleChildRenderObjectWidget {
  const _RawShapeProbe({required this.link, required super.child});

  final GlassGroupLink link;

  @override
  RenderLiquidGlass createRenderObject(BuildContext context) =>
      RenderLiquidGlass(
        shape: const LiquidRoundedRectangle(borderRadius: 8),
        glassContainsChild: false,
        blendGroupLink: link,
      );
}
