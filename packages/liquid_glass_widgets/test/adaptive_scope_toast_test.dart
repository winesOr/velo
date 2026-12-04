import 'dart:ui' show FrameTiming;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:liquid_glass_widgets/utils/glass_quality_adapter.dart';

void main() {
  testWidgets('restored quality respects the cap on mount and reconfiguration', (tester) async {
    GlassQualityAdapter.skipStaticProbeForTesting = true;
    addTearDown(() => GlassQualityAdapter.skipStaticProbeForTesting = false);
    GlassQualityAdapter.clearSessionCache();
    addTearDown(GlassQualityAdapter.clearSessionCache);
    final previous = GlassQualityAdapter(
      minQuality: GlassQuality.minimal,
      maxQuality: GlassQuality.premium,
      targetFrameMs: 16,
      allowStepUp: true,
      onQualityChanged: (from, to) {},
    );
    previous.simulateFrameTimings(List.filled(
      GlassQualityAdapter.skipInitialFrames + GlassQualityAdapter.warmupFrames,
      FrameTiming(
          vsyncStart: 0, buildStart: 0, buildFinish: 0, rasterStart: 0, rasterFinish: 5000, rasterFinishWallTime: 5000),
    ));
    expect(GlassQualityAdapter.sessionSettledQuality, GlassQuality.premium);
    late GlassQuality effective;
    Future<void> pump(GlassQuality max) => tester.pumpWidget(GlassAdaptiveScope(
          maxQuality: max,
          child: Builder(builder: (context) {
            effective = GlassAdaptiveScopeData.of(context).effectiveQuality;
            return const SizedBox();
          }),
        ));
    await pump(GlassQuality.standard);
    expect(effective, GlassQuality.standard);
    await pump(GlassQuality.premium);
    expect(effective, GlassQuality.premium);
    await pump(GlassQuality.standard);
    expect(effective, GlassQuality.standard);
  });

  testWidgets('manual dismissal is safe before mount and after timeout or swipe', (tester) async {
    late BuildContext host;
    await tester.pumpWidget(MaterialApp(home: Builder(builder: (context) {
      host = context;
      return const SizedBox();
    })));
    VoidCallback show(Duration duration) => GlassToast.show(
          host,
          message: 'toast',
          duration: duration,
          quality: GlassQuality.minimal,
        );
    final immediate = show(Duration.zero);
    immediate();
    immediate();
    await tester.pump();
    expect(find.text('toast'), findsNothing);

    final timeout = show(const Duration(seconds: 1));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    timeout();
    expect(find.text('toast'), findsNothing);

    final swipe = show(Duration.zero);
    await tester.pumpAndSettle();
    await tester.fling(find.byType(Dismissible), const Offset(0, 400), 2000);
    await tester.pumpAndSettle();
    swipe();
    expect(find.text('toast'), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
