import 'package:flutter/foundation.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' show GlassQuality;

enum GlassRenderMode { off, auto, minimal, standard, premium }

enum GlassSurfaceRole { navigation, control, overlay, playerControl }

@immutable
class GlassPlatformCapabilities {
  const GlassPlatformCapabilities({
    required this.platform,
    required this.isWeb,
    required this.shaderSupported,
    required this.isTv,
    required this.isReducedDevice,
  });

  final TargetPlatform platform;
  final bool isWeb;
  final bool shaderSupported;
  final bool isTv;
  final bool isReducedDevice;

  bool get supportsPremium =>
      !isWeb &&
      !isTv &&
      !isReducedDevice &&
      shaderSupported &&
      (platform == TargetPlatform.android || platform == TargetPlatform.iOS || platform == TargetPlatform.macOS);
}

@immutable
class GlassAppearanceProfile {
  const GlassAppearanceProfile({required this.tintMultiplier, required this.refractionMultiplier});

  final double tintMultiplier;
  final double refractionMultiplier;
}

abstract final class GlassAppearancePolicy {
  static GlassAppearanceProfile resolve(GlassRenderMode mode) => switch (mode) {
    GlassRenderMode.off ||
    GlassRenderMode.minimal => const GlassAppearanceProfile(tintMultiplier: 1, refractionMultiplier: 0.75),
    GlassRenderMode.auto ||
    GlassRenderMode.standard => const GlassAppearanceProfile(tintMultiplier: 0.82, refractionMultiplier: 1),
    GlassRenderMode.premium => const GlassAppearanceProfile(tintMultiplier: 0.62, refractionMultiplier: 1.2),
  };
}

abstract final class GlassRenderPolicy {
  static GlassQuality? resolve({
    required GlassRenderMode mode,
    required GlassSurfaceRole role,
    required GlassPlatformCapabilities capabilities,
    bool initializationFailed = false,
    bool highContrast = false,
  }) {
    if (mode == GlassRenderMode.off || initializationFailed || highContrast || capabilities.isReducedDevice) {
      return null;
    }
    if (mode == GlassRenderMode.minimal ||
        capabilities.isTv ||
        !capabilities.shaderSupported ||
        role == GlassSurfaceRole.playerControl) {
      return GlassQuality.minimal;
    }
    if (mode == GlassRenderMode.premium && role != GlassSurfaceRole.overlay && capabilities.supportsPremium) {
      return GlassQuality.premium;
    }
    return GlassQuality.standard;
  }
}
