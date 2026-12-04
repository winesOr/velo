import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../theme/frosted_glass.dart';
import '../theme/glass_policy.dart';
import '../utils/app_logger.dart';
import '../utils/platform_detector.dart';
import 'device_performance.dart';

abstract final class AppGlassController {
  static final _initializationFailed = ValueNotifier(false);

  static ValueListenable<bool> get initializationFailed => _initializationFailed;

  @visibleForTesting
  static void debugSetInitializationFailed(bool value) => _initializationFailed.value = value;

  static Future<void> initialize() async {
    try {
      await LiquidGlassWidgets.initialize(warmUpMode: GlassWarmUpMode.auto, enablePerformanceMonitor: false);
    } catch (error, stackTrace) {
      _initializationFailed.value = true;
      appLogger.w('Liquid Glass initialization failed', error: error, stackTrace: stackTrace);
    }
  }

  static Widget wrap(Widget child) => LiquidGlassWidgets.wrap(
    child: child,
    adaptiveQuality: false,
    respectSystemAccessibility: true,
    brightnessResolver: Theme.maybeBrightnessOf,
  );

  static GlassQuality? qualityOf(
    BuildContext context, {
    required GlassSurfaceRole role,
    FrostedGlassConfig? config,
    bool forceEffectsPreview = false,
    bool? isTv,
  }) {
    if (!forceEffectsPreview && MediaQuery.disableAnimationsOf(context)) return null;
    return GlassRenderPolicy.resolve(
      mode: (config ?? FrostedGlassConfig.current()).mode,
      role: role,
      capabilities: GlassPlatformCapabilities(
        platform: defaultTargetPlatform,
        isWeb: kIsWeb,
        shaderSupported: ui.ImageFilter.isShaderFilterSupported,
        isTv: isTv ?? PlatformDetector.isTV(),
        isReducedDevice: !forceEffectsPreview && DevicePerformance.isReduced,
      ),
      initializationFailed: _initializationFailed.value,
      highContrast: !forceEffectsPreview && MediaQuery.highContrastOf(context),
    );
  }

  static LiquidGlassSettings buildSettings({
    required FrostedGlassConfig config,
    required Color tintColor,
    required double alpha,
    required double baseBlurSigma,
    bool showEdgeHighlight = true,
    double thickness = 20,
    double refractiveIndex = 1.2,
    double chromaticAberration = 0.01,
    double lightIntensity = 0.5,
    double ambientRim = 0.12,
  }) {
    final appearance = GlassAppearancePolicy.resolve(config.mode);
    final texture = config.textureFactor;
    final refraction = appearance.refractionMultiplier * (0.75 + 0.5 * texture);
    return LiquidGlassSettings(
      glassColor: tintColor.withValues(alpha: (alpha * appearance.tintMultiplier).clamp(0.0, 1.0)),
      blur: config.resolveBlurSigma(baseBlurSigma),
      saturation: 1.18 + 0.34 * texture,
      thickness: thickness * refraction,
      refractiveIndex: 1 + (refractiveIndex - 1) * refraction,
      chromaticAberration: chromaticAberration * refraction,
      lightIntensity: showEdgeHighlight ? lightIntensity * (0.4 + 0.6 * texture) : 0,
      ambientRim: showEdgeHighlight ? ambientRim * texture : 0,
      fresnelStrength: showEdgeHighlight ? texture : 0,
      glowIntensity: 0,
    );
  }
}
