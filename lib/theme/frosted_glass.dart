import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../services/settings_service.dart';
import 'glass_policy.dart';
import 'overlay_tokens.dart';

/// Curated presets for Velo's optical frosted glass surfaces.
enum FrostedGlassPreset {
  crystal(blur: 20, opacity: 56, texture: 40),
  balanced(blur: 24, opacity: 72, texture: 55),
  dense(blur: 34, opacity: 84, texture: 75),
  clean(blur: 14, opacity: 68, texture: 15);

  const FrostedGlassPreset({required this.blur, required this.opacity, required this.texture});

  final int blur;
  final int opacity;
  final int texture;
}

/// Resolved optical parameters for frosted glass rendering across dialogs,
/// menus, sheets, navigation capsules, and player overlays.
@immutable
class FrostedGlassConfig {
  const FrostedGlassConfig({
    this.mode = GlassRenderMode.auto,
    this.blurSigma = defaultBlur,
    this.opacityPercent = defaultOpacity,
    this.texturePercent = defaultTexture,
  });

  static const int minBlur = SettingsService.glassMinBlurSigma;
  static const int maxBlur = SettingsService.glassMaxBlurSigma;
  static const int defaultBlur = 24;

  static const int minOpacity = 40;
  static const int maxOpacity = 95;
  static const int defaultOpacity = 72;

  static const int minTexture = 0;
  static const int maxTexture = 100;
  static const int defaultTexture = 55;

  static const defaults = FrostedGlassConfig();

  static const List<Pref<Object?>> prefs = [
    SettingsService.glassMode,
    SettingsService.glassBlurSigma,
    SettingsService.glassOpacity,
    SettingsService.glassFrostIntensity,
  ];

  final GlassRenderMode mode;
  final int blurSigma;
  final int opacityPercent;
  final int texturePercent;

  static Listenable? listenableOrNull() => SettingsService.instanceOrNull?.listenableOfAll(prefs);

  static FrostedGlassConfig current() {
    final svc = SettingsService.instanceOrNull;
    if (svc == null) return defaults;
    return FrostedGlassConfig(
      mode: svc.read(SettingsService.glassMode),
      blurSigma: svc.read(SettingsService.glassBlurSigma).clamp(minBlur, maxBlur),
      opacityPercent: svc.read(SettingsService.glassOpacity).clamp(minOpacity, maxOpacity),
      texturePercent: svc.read(SettingsService.glassFrostIntensity).clamp(minTexture, maxTexture),
    );
  }

  static bool get hasCustomOpacity =>
      SettingsService.instanceOrNull?.prefs.containsKey(SettingsService.glassOpacity.key) ?? false;

  bool get isDefault => this == defaults;

  FrostedGlassPreset? get matchingPreset {
    for (final preset in FrostedGlassPreset.values) {
      if (blurSigma == preset.blur && opacityPercent == preset.opacity && texturePercent == preset.texture) {
        return preset;
      }
    }
    return null;
  }

  double get blurFactor => ((blurSigma.clamp(minBlur, maxBlur) - minBlur) / (maxBlur - minBlur)).clamp(0.0, 1.0);

  double get textureFactor => texturePercent.clamp(minTexture, maxTexture) / 100.0;

  double resolveBlurSigma(double baseSigma) {
    final scale = blurSigma.clamp(minBlur, maxBlur) / OverlayTokens.blurSigma;
    return (baseSigma * scale).clamp(2.0, 64.0);
  }

  double resolveSurfaceAlpha(Brightness brightness, {double? explicitOpacity, bool playerGlass = false}) {
    final dark = brightness == Brightness.dark;
    final base = opacityPercent.clamp(minOpacity, maxOpacity) / 100.0;
    if (explicitOpacity != null) {
      return (explicitOpacity + (base - (defaultOpacity / 100.0)) * 0.65).clamp(0.36, 0.97);
    }
    if (playerGlass) {
      const pivot = defaultOpacity / 100.0;
      final pivotAlpha = dark ? 0.64 : 0.68;
      if (base <= pivot) {
        final t = ((base - minOpacity / 100.0) / (pivot - minOpacity / 100.0)).clamp(0.0, 1.0);
        return ui.lerpDouble(dark ? 0.40 : 0.44, pivotAlpha, t)!;
      }
      final t = ((base - pivot) / (maxOpacity / 100.0 - pivot)).clamp(0.0, 1.0);
      return ui.lerpDouble(pivotAlpha, dark ? 0.95 : 0.96, t)!;
    }
    return dark ? base : (base + 0.04).clamp(0.42, 0.96);
  }

  /// Combines Gaussian blur with Rec.709 vibrancy lift so blurred artwork
  /// keeps luminous colour rather than turning into muddy grey.
  ui.ImageFilter buildBackdropFilter(double baseSigma) {
    final sigma = resolveBlurSigma(baseSigma);
    final saturation = 1.0 + (0.18 + 0.34 * textureFactor) * (sigma / OverlayTokens.blurSigma).clamp(0.5, 1.35);
    return ui.ImageFilter.compose(
      outer: _saturationColorFilter(saturation),
      inner: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma, tileMode: ui.TileMode.clamp),
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FrostedGlassConfig &&
          other.mode == mode &&
          other.blurSigma == blurSigma &&
          other.opacityPercent == opacityPercent &&
          other.texturePercent == texturePercent;

  @override
  int get hashCode => Object.hash(mode, blurSigma, opacityPercent, texturePercent);
}

ColorFilter _saturationColorFilter(double s) {
  const r = 0.2126;
  const g = 0.7152;
  const b = 0.0722;
  final inv = 1.0 - s;
  return ColorFilter.matrix(<double>[
    r * inv + s, g * inv, b * inv, 0, 0, //
    r * inv, g * inv + s, b * inv, 0, 0, //
    r * inv, g * inv, b * inv + s, 0, 0, //
    0, 0, 0, 1, 0,
  ]);
}

/// Deterministic R2 low-discrepancy quasirandom micro-crystal coordinates in a
/// repeatable 96x96 tile. Gives uniform sandblasted frost texture with zero
/// clumping, zero async image decoding, and negligible GPU cost.
abstract final class _FrostGrainTile {
  static const double extent = 96.0;
  static const double _alpha1 = 0.7548776662466927;
  static const double _alpha2 = 0.5698402909980532;

  static final Float32List fineLight = _generate(startIndex: 1, count: 420);
  static final Float32List softLight = _generate(startIndex: 421, count: 300);
  static final Float32List microDark = _generate(startIndex: 721, count: 340);

  static Float32List _generate({required int startIndex, required int count}) {
    final coords = Float32List(count * 2);
    for (var i = 0; i < count; i++) {
      final n = startIndex + i;
      final x = (0.5 + n * _alpha1) % 1.0;
      final y = (0.5 + n * _alpha2) % 1.0;
      coords[i * 2] = x * extent;
      coords[i * 2 + 1] = y * extent;
    }
    return coords;
  }

  static void paintAcross(Canvas canvas, Size size, {required bool dark, required double strength}) {
    if (strength <= 0.02) return;
    final finePaint = Paint()
      ..color = Colors.white.withValues(alpha: ((dark ? 0.036 : 0.058) * strength).clamp(0.0, 0.085))
      ..strokeWidth = 0.9
      ..strokeCap = StrokeCap.butt;
    final softPaint = Paint()
      ..color = Colors.white.withValues(alpha: ((dark ? 0.019 : 0.032) * strength).clamp(0.0, 0.05))
      ..strokeWidth = 1.25
      ..strokeCap = StrokeCap.round;
    final darkPaint = Paint()
      ..color = Colors.black.withValues(alpha: ((dark ? 0.030 : 0.020) * strength).clamp(0.0, 0.06))
      ..strokeWidth = 0.9
      ..strokeCap = StrokeCap.butt;

    for (var dy = 0.0; dy < size.height; dy += extent) {
      for (var dx = 0.0; dx < size.width; dx += extent) {
        canvas.save();
        canvas.translate(dx, dy);
        canvas.drawRawPoints(ui.PointMode.points, fineLight, finePaint);
        canvas.drawRawPoints(ui.PointMode.points, softLight, softPaint);
        canvas.drawRawPoints(ui.PointMode.points, microDark, darkPaint);
        canvas.restore();
      }
    }
  }
}

/// Paints optical diffusion sheen (and optional static base fill) behind the
/// surface's Material layer.
class FrostedGlassSurfacePainter extends CustomPainter {
  const FrostedGlassSurfacePainter({
    required this.brightness,
    required this.textureFactor,
    this.blurFactor = 0.5,
    this.playerGlass = false,
    this.baseColor,
    this.paintGrain = true,
  });

  final Brightness brightness;
  final double textureFactor;
  final double blurFactor;
  final bool playerGlass;
  final Color? baseColor;
  final bool paintGrain;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;
    final dark = brightness == Brightness.dark;
    final t = textureFactor.clamp(0.0, 1.0);
    final b = blurFactor.clamp(0.0, 1.0);
    final boost = playerGlass ? 1.16 : 1.0;
    final sheen = (0.20 + 0.62 * t + 0.24 * b) * boost;
    final paint = Paint();

    if (baseColor != null) {
      canvas.drawRect(bounds, Paint()..color = baseColor!);
    }

    // 0. Soft optical satin diffusion haze so blur slider visibly softens panels
    // even over Android hardware SurfaceView video layers.
    if (playerGlass) {
      final grainMix = 0.45 + 0.55 * t;
      final haze = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        stops: const [0.0, 0.5, 1.0],
        colors: dark
            ? [
                Colors.white.withValues(alpha: (0.012 + 0.042 * b) * grainMix),
                Colors.white.withValues(alpha: (0.006 + 0.018 * b) * grainMix),
                Colors.black.withValues(alpha: 0.02 + 0.04 * b),
              ]
            : [
                Colors.white.withValues(alpha: (0.04 + 0.14 * b) * grainMix),
                Colors.white.withValues(alpha: (0.025 + 0.09 * b) * grainMix),
                Colors.white.withValues(alpha: (0.015 + 0.06 * b) * grainMix),
              ],
      );
      canvas.drawRect(bounds, paint..shader = haze.createShader(bounds));
    }

    // 1. Soft upper-left optical diffusion bloom.
    final bloom = RadialGradient(
      center: const Alignment(-0.66, -0.88),
      radius: 1.34,
      stops: const [0.0, 0.38, 0.78, 1.0],
      colors: [
        Colors.white.withValues(alpha: ((dark ? 0.11 : 0.48) * sheen).clamp(0.0, 0.65)),
        Colors.white.withValues(alpha: ((dark ? 0.045 : 0.20) * sheen).clamp(0.0, 0.32)),
        Colors.white.withValues(alpha: ((dark ? 0.012 : 0.055) * sheen).clamp(0.0, 0.11)),
        Colors.transparent,
      ],
    );
    canvas.drawRect(bounds, paint..shader = bloom.createShader(bounds));

    // 2. Subtle diagonal light-to-depth falloff so the sheet feels dimensional.
    final depth = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      stops: const [0.0, 0.48, 1.0],
      colors: [
        Colors.white.withValues(alpha: ((dark ? 0.042 : 0.16) * sheen).clamp(0.0, 0.26)),
        Colors.transparent,
        Colors.black.withValues(alpha: ((dark ? 0.18 : 0.06) * (0.42 + 0.58 * t) * boost).clamp(0.0, 0.28)),
      ],
    );
    canvas.drawRect(bounds, paint..shader = depth.createShader(bounds));

    // 3. Etched micro-crystal sandblasted grain when requested on this pass.
    if (paintGrain && t > 0.02) {
      _FrostGrainTile.paintAcross(canvas, size, dark: dark, strength: (t * boost).clamp(0.0, 1.2));
    }
  }

  @override
  bool shouldRepaint(FrostedGlassSurfacePainter oldDelegate) =>
      oldDelegate.brightness != brightness ||
      oldDelegate.textureFactor != textureFactor ||
      oldDelegate.blurFactor != blurFactor ||
      oldDelegate.playerGlass != playerGlass ||
      oldDelegate.baseColor != baseColor ||
      oldDelegate.paintGrain != paintGrain;
}

/// Paints un-muffled micro-frost sheen, inner lip glow, and a dual-pass
/// refractive specular bevel along the glass perimeter.
class FrostedGlassRimPainter extends CustomPainter {
  const FrostedGlassRimPainter({
    required this.shape,
    required this.brightness,
    required this.textDirection,
    required this.textureFactor,
    this.blurFactor = 0.5,
    this.edgeColor,
    this.paintSurfaceGrain = false,
    this.playerGlass = false,
  });

  final ShapeBorder shape;
  final Brightness brightness;
  final TextDirection textDirection;
  final double textureFactor;
  final double blurFactor;
  final Color? edgeColor;
  final bool paintSurfaceGrain;
  final bool playerGlass;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 3 || size.height <= 3) return;
    final bounds = Offset.zero & size;
    final dark = brightness == Brightness.dark;
    final t = textureFactor.clamp(0.0, 1.0);
    final b = blurFactor.clamp(0.0, 1.0);
    final boost = playerGlass ? 1.15 : 1.0;
    final blurWeight = 0.78 + 0.36 * b;

    if (paintSurfaceGrain) {
      final topSheen = RadialGradient(
        center: const Alignment(-0.68, -0.92),
        radius: 1.25,
        stops: const [0.0, 0.42, 1.0],
        colors: [
          Colors.white.withValues(
            alpha: ((dark ? 0.055 : 0.22) * (0.2 + 0.8 * t) * boost * blurWeight).clamp(0.0, 0.32),
          ),
          Colors.white.withValues(
            alpha: ((dark ? 0.018 : 0.07) * (0.2 + 0.8 * t) * boost * blurWeight).clamp(0.0, 0.14),
          ),
          Colors.transparent,
        ],
      );
      canvas.drawRect(bounds, Paint()..shader = topSheen.createShader(bounds));
      if (t > 0.02) {
        _FrostGrainTile.paintAcross(canvas, size, dark: dark, strength: (t * 0.85 * boost).clamp(0.0, 1.0));
      }
    }

    // Inner top lip soft refraction glow for perceived 3D glass thickness.
    if (t > 0.08 && size.width > 6 && size.height > 6) {
      final innerRect = bounds.deflate(1.35);
      final innerGlow = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        stops: const [0.0, 0.28, 1.0],
        colors: [
          Colors.white.withValues(alpha: ((dark ? 0.075 : 0.30) * t * blurWeight).clamp(0.0, 0.36)),
          Colors.white.withValues(alpha: ((dark ? 0.018 : 0.08) * t * blurWeight).clamp(0.0, 0.14)),
          Colors.transparent,
        ],
      );
      canvas.drawPath(
        shape.getOuterPath(innerRect, textDirection: textDirection),
        Paint()
          ..shader = innerGlow.createShader(innerRect)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.9,
      );
    }

    final rimRect = bounds.deflate(0.5);
    final rimPath = shape.getOuterPath(rimRect, textDirection: textDirection);

    // Subtle dark definition in light mode so glass never vanishes on white pages.
    if (!dark) {
      canvas.drawPath(
        rimPath,
        Paint()
          ..color = edgeColor ?? const Color(0x18242424)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8,
      );
    }

    // Angled 4-stop specular bevel highlight.
    final midEdge =
        edgeColor ??
        (dark ? Colors.white.withValues(alpha: (0.045 + 0.035 * t).clamp(0.03, 0.12)) : const Color(0x12242424));
    final rimGradient = LinearGradient(
      begin: const Alignment(-0.85, -1.0),
      end: const Alignment(0.85, 1.0),
      stops: const [0.0, 0.34, 0.68, 1.0],
      colors: dark
          ? [
              Colors.white.withValues(alpha: (0.12 + 0.26 * t).clamp(0.08, 0.42)),
              Colors.white.withValues(alpha: (0.065 + 0.095 * t).clamp(0.04, 0.19)),
              midEdge,
              Colors.white.withValues(alpha: (0.075 + 0.135 * t).clamp(0.05, 0.24)),
            ]
          : [
              Colors.white.withValues(alpha: (0.50 + 0.42 * t).clamp(0.35, 0.94)),
              Colors.white.withValues(alpha: (0.20 + 0.24 * t).clamp(0.12, 0.48)),
              midEdge,
              Colors.white.withValues(alpha: (0.26 + 0.30 * t).clamp(0.16, 0.60)),
            ],
    );
    canvas.drawPath(
      rimPath,
      Paint()
        ..shader = rimGradient.createShader(rimRect)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(FrostedGlassRimPainter oldDelegate) =>
      oldDelegate.shape != shape ||
      oldDelegate.brightness != brightness ||
      oldDelegate.textDirection != textDirection ||
      oldDelegate.textureFactor != textureFactor ||
      oldDelegate.blurFactor != blurFactor ||
      oldDelegate.edgeColor != edgeColor ||
      oldDelegate.paintSurfaceGrain != paintSurfaceGrain ||
      oldDelegate.playerGlass != playerGlass;
}
