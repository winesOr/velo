import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:plezy/services/glass_controller.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/theme/frosted_glass.dart';
import 'package:plezy/theme/glass_policy.dart';
import 'package:plezy/theme/overlay_tokens.dart';

void main() {
  test('all supported navigation blur values reach the glass renderer', () {
    expect(SettingsService.numericBounds(SettingsService.glassBlurSigma), (
      FrostedGlassConfig.minBlur,
      FrostedGlassConfig.maxBlur,
    ));
    for (var blur = FrostedGlassConfig.minBlur; blur <= FrostedGlassConfig.maxBlur; blur += 2) {
      final settings = AppGlassController.buildSettings(
        config: FrostedGlassConfig(blurSigma: blur),
        tintColor: const Color(0xFFFFFFFF),
        alpha: 1,
        baseBlurSigma: OverlayTokens.blurSigma,
      );
      expect(settings.blur, closeTo(blur.toDouble(), 0.001));
    }
  });

  testWidgets('minimal glass paints the upper navigation blur values', (tester) async {
    for (final blur in [42.0, 44.0, 46.0, 48.0]) {
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: GlassContainer(
              useOwnLayer: true,
              quality: GlassQuality.minimal,
              platformViewBackdrop: true,
              settings: LiquidGlassSettings(blur: blur, saturation: 1),
              child: const SizedBox(width: 100, height: 40),
            ),
          ),
        ),
      );
      expect(
        tester.widget<BackdropFilter>(find.byType(BackdropFilter)).filter,
        ui.ImageFilter.blur(sigmaX: blur, sigmaY: blur),
      );
    }
  });

  const flags = [false, true];
  test('glass quality respects role, platform, renderer, and accessibility caps', () {
    for (final mode in GlassRenderMode.values) {
      for (final role in GlassSurfaceRole.values) {
        for (final platform in TargetPlatform.values) {
          for (final isWeb in flags) {
            for (final isTv in flags) {
              for (final shaderSupported in flags) {
                for (final isReducedDevice in flags) {
                  for (final highContrast in flags) {
                    for (final failed in flags) {
                      final capabilities = GlassPlatformCapabilities(
                        platform: platform,
                        isWeb: isWeb,
                        shaderSupported: shaderSupported,
                        isTv: isTv,
                        isReducedDevice: isReducedDevice,
                      );
                      final quality = GlassRenderPolicy.resolve(
                        mode: mode,
                        role: role,
                        capabilities: capabilities,
                        highContrast: highContrast,
                        initializationFailed: failed,
                      );
                      if (mode == GlassRenderMode.off || failed || highContrast || isReducedDevice) {
                        expect(quality, isNull);
                      } else if (!shaderSupported ||
                          isTv ||
                          role == GlassSurfaceRole.playerControl ||
                          mode == GlassRenderMode.minimal) {
                        expect(quality, GlassQuality.minimal);
                      } else if (mode == GlassRenderMode.premium &&
                          role != GlassSurfaceRole.overlay &&
                          !isWeb &&
                          const [TargetPlatform.android, TargetPlatform.iOS, TargetPlatform.macOS].contains(platform)) {
                        expect(quality, GlassQuality.premium);
                      } else {
                        expect(quality, GlassQuality.standard);
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
  });
}
