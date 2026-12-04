import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/cupertino.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

void main() {
  setUp(LightweightLiquidGlass.resetForTesting);
  tearDown(LightweightLiquidGlass.resetForTesting);

  testWidgets('one pre-warm request refreshes all mounted glass surfaces', (
    tester,
  ) async {
    late Future<void> loading;
    await tester.pumpWidget(
      CupertinoApp(
        home: Builder(
          builder: (context) {
            loading = LightweightLiquidGlass.preWarm();
            expect(LightweightLiquidGlass.preWarm(), same(loading));
            return const Row(
              children: [
                LightweightLiquidGlass(
                  shape: LiquidOval(),
                  child: SizedBox.square(dimension: 40),
                ),
                LightweightLiquidGlass(
                  shape: LiquidOval(),
                  child: SizedBox.square(dimension: 40),
                ),
              ],
            );
          },
        ),
      ),
    );

    expect(tester.layers.whereType<BackdropFilterLayer>(), isEmpty);
    await loading;
    await tester.pump();
    expect(tester.layers.whereType<BackdropFilterLayer>(), hasLength(2));
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('a same-size replacement invalidates a settled capture', (
    tester,
  ) async {
    final first = _Background();
    final second = _Background();

    await tester.pumpWidget(_scene(first));
    await tester.pump();
    final oldImage = _newImage();
    first.captures.single.complete(oldImage);
    await tester.pumpAndSettle();
    expect(oldImage.debugDisposed, isFalse);
    final oldRect = tester.getRect(find.byKey(first.key));

    await tester.pumpWidget(_scene(second));
    expect(tester.getRect(find.byKey(second.key)), oldRect);
    expect(oldImage.debugDisposed, isTrue);
    await tester.pump();
    final newImage = _newImage();
    second.captures.single.complete(newImage);
    await tester.pumpAndSettle();
    expect(newImage.debugDisposed, isFalse);

    await tester.pumpWidget(const SizedBox.shrink());
    expect(newImage.debugDisposed, isTrue);
  });

  testWidgets('a pending capture cannot replace the new background', (
    tester,
  ) async {
    final first = _Background();
    final second = _Background();

    await tester.pumpWidget(_scene(first));
    await tester.pump();
    expect(first.captures, hasLength(1));
    await tester.pumpWidget(_scene(second));

    final staleImage = _newImage();
    first.captures.single.complete(staleImage);
    await tester.pump();
    expect(staleImage.debugDisposed, isTrue);
    await tester.pump();
    final newImage = _newImage();
    second.captures.single.complete(newImage);
    await tester.pumpAndSettle();
    expect(newImage.debugDisposed, isFalse);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(newImage.debugDisposed, isTrue);
  });
}

Widget _scene(_Background background) {
  return CupertinoApp(
    home: Stack(
      alignment: Alignment.center,
      children: [
        _SampleBoundary(
          key: background.key,
          captures: background.captures,
          child: const SizedBox.square(dimension: 80),
        ),
        LightweightLiquidGlass(
          shape: const LiquidOval(),
          backgroundKey: background.key,
          child: const SizedBox.square(dimension: 40),
        ),
      ],
    ),
  );
}

ui.Image _newImage() {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder);
  final picture = recorder.endRecording();
  try {
    return picture.toImageSync(2, 2);
  } finally {
    picture.dispose();
  }
}

class _Background {
  final key = GlobalKey();
  final captures = <Completer<ui.Image>>[];
}

class _SampleBoundary extends SingleChildRenderObjectWidget {
  const _SampleBoundary({
    required super.key,
    required this.captures,
    required super.child,
  });

  final List<Completer<ui.Image>> captures;

  @override
  RenderRepaintBoundary createRenderObject(BuildContext context) =>
      _RenderSampleBoundary(captures);
}

class _RenderSampleBoundary extends RenderRepaintBoundary {
  _RenderSampleBoundary(this.captures);

  final List<Completer<ui.Image>> captures;

  @override
  Future<ui.Image> toImage({double pixelRatio = 1}) {
    final capture = Completer<ui.Image>();
    captures.add(capture);
    return capture.future;
  }
}
