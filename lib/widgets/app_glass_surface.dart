import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';

import '../services/device_performance.dart';
import '../services/glass_controller.dart';
import '../theme/frosted_glass.dart';
import '../theme/glass_policy.dart';
import '../theme/overlay_tokens.dart';
import '../theme/velo_brand.dart';

/// Multi-layer optical frosted glass surface shared by dialogs, menus, drawers,
/// and player popovers. Combines vibrancy-boosted backdrop blur, translucent
/// surface tint, etched micro-crystal frost grain, and a refractive bevel rim,
/// while degrading cleanly to an accessible opaque panel when reduced effects
/// or high-contrast mode is active.
class AppGlassSurface extends StatelessWidget {
  const AppGlassSurface({
    super.key,
    required this.child,
    this.radius = OverlayTokens.radius,
    this.backgroundColor,
    this.surfaceOpacity,
    this.blurSigma = OverlayTokens.blurSigma,
    this.frosted = true,
    this.shape,
    this.edgeColor,
    this.playerGlass = false,
    this.forceEffectsPreview = false,
    this.videoBackdrop,
    this.role,
    this.liveBackdrop = false,
    this.disablePlatformViewBackdrop = false,
    this.showEdgeHighlight = true,
    this.readabilityScrim = false,
  });

  final Widget child;
  final double radius;
  final Color? backgroundColor;
  final double? surfaceOpacity;
  final double blurSigma;
  final bool frosted;
  final ShapeBorder? shape;

  /// Hairline colour override; defaults to the refractive bevel palette.
  final Color? edgeColor;

  final bool playerGlass;
  final Widget? videoBackdrop;
  final GlassSurfaceRole? role;
  final bool liveBackdrop;
  final bool disablePlatformViewBackdrop;
  final bool showEdgeHighlight;
  final bool readabilityScrim;

  /// Keeps live optical blur and frost active inside the settings preview even
  /// when device/system reduced-effects flags are turned on.
  final bool forceEffectsPreview;

  static bool reduceEffects(BuildContext context) =>
      DevicePerformance.isReduced || MediaQuery.highContrastOf(context) || MediaQuery.disableAnimationsOf(context);

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([FrostedGlassConfig.listenableOrNull(), AppGlassController.initializationFailed]),
      builder: (context, _) => _buildSurface(context, FrostedGlassConfig.current()),
    );
  }

  Widget _buildSurface(BuildContext context, FrostedGlassConfig config) {
    final colors = Theme.of(context).colorScheme;
    final brightness = colors.brightness;
    final dark = brightness == Brightness.dark;
    final reduced = !forceEffectsPreview && reduceEffects(context);
    final highContrast = !forceEffectsPreview && MediaQuery.highContrastOf(context);
    final effectiveRole = role ?? (playerGlass ? GlassSurfaceRole.playerControl : GlassSurfaceRole.overlay);
    final quality = frosted
        ? AppGlassController.qualityOf(
            context,
            role: effectiveRole,
            config: config,
            forceEffectsPreview: forceEffectsPreview,
          )
        : null;
    final glass = quality != null;
    final staticPlayerFrost = playerGlass && frosted && reduced && !highContrast && config.mode != GlassRenderMode.off;
    final paintOptics = showEdgeHighlight && (glass || staticPlayerFrost);

    // A fully transparent legacy container carries no meaningful tint. Its
    // hidden RGB is often black; making that opaque would create black halos
    // in light mode and an unreadable fallback.
    final tint = backgroundColor == null || backgroundColor!.a == 0
        ? (effectiveRole == GlassSurfaceRole.playerControl ? const Color(0xFF141416) : VeloPalette.surface(brightness))
        : backgroundColor!;
    final alpha = config.resolveSurfaceAlpha(brightness, explicitOpacity: surfaceOpacity, playerGlass: playerGlass);
    final surface = tint.withValues(alpha: glass ? alpha.clamp(readabilityScrim && !playerGlass ? 0.56 : 0.0, 1.0) : 1);

    final fallbackEdge = BorderSide(
      color: reduced ? colors.onSurface.withValues(alpha: .35) : (edgeColor ?? VeloPalette.edge(brightness)),
    );
    final materialSide = paintOptics ? BorderSide.none : fallbackEdge;
    final baseShape = shape ?? RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));
    final outline = switch (baseShape) {
      final OutlinedBorder border when border.side == BorderSide.none => border.copyWith(side: materialSide),
      final OutlinedBorder border when paintOptics => border.copyWith(side: BorderSide.none),
      final ShapeBorder border => border,
    };

    final shadow = BoxShadow(
      color: Colors.black.withValues(alpha: playerGlass ? (dark ? .38 : .22) : (dark ? .26 : .12)),
      blurRadius: playerGlass ? 26 : 30,
      offset: const Offset(0, 10),
    );

    Widget body = Material(
      color: staticPlayerFrost && paintOptics ? Colors.transparent : surface,
      shape: outline,
      clipBehavior: Clip.antiAlias,
      textStyle: Theme.of(context).textTheme.bodyMedium,
      child: IconTheme.merge(
        data: IconThemeData(color: colors.onSurface),
        child: child,
      ),
    );
    if (paintOptics) {
      body = CustomPaint(
        painter: FrostedGlassSurfacePainter(
          brightness: brightness,
          textureFactor: config.textureFactor,
          blurFactor: config.blurFactor,
          playerGlass: playerGlass,
          baseColor: staticPlayerFrost ? surface : null,
          paintGrain: staticPlayerFrost,
        ),
        foregroundPainter: FrostedGlassRimPainter(
          shape: outline,
          brightness: brightness,
          textDirection: Directionality.of(context),
          textureFactor: config.textureFactor,
          blurFactor: config.blurFactor,
          edgeColor: edgeColor,
          paintSurfaceGrain: glass && (quality == GlassQuality.minimal || playerGlass),
          playerGlass: playerGlass,
        ),
        child: body,
      );
    }
    if (quality != null) {
      final direction = Directionality.of(context);
      final liquidShape = switch (baseShape) {
        OvalBorder() || CircleBorder() => const LiquidOval(),
        RoundedRectangleBorder(:final borderRadius) => _liquidRoundedRectangle(borderRadius.resolve(direction)),
        LiquidShape() => baseShape,
        _ => LiquidRoundedSuperellipse(borderRadius: radius),
      };
      final settings = AppGlassController.buildSettings(
        config: config,
        tintColor: tint,
        alpha: 0,
        baseBlurSigma: blurSigma,
        showEdgeHighlight: showEdgeHighlight && !playerGlass,
      );
      if (playerGlass) {
        final video = videoBackdrop;
        final backdropLayer = video != null
            ? ImageFiltered(imageFilter: config.buildBackdropFilter(blurSigma), child: video)
            : disablePlatformViewBackdrop
            ? const SizedBox.shrink()
            : GlassContainer(
                useOwnLayer: true,
                quality: quality,
                settings: settings,
                shape: liquidShape,
                platformViewBackdrop: true,
                child: const SizedBox.expand(),
              );
        body = Stack(
          fit: StackFit.passthrough,
          children: [
            Positioned.fill(child: IgnorePointer(child: backdropLayer)),
            KeyedSubtree(key: const ValueKey('glass-surface-content'), child: body),
          ],
        );
      } else {
        body = GlassContainer(
          useOwnLayer: true,
          quality: quality,
          settings: settings,
          shape: liquidShape,
          platformViewBackdrop: liveBackdrop,
          child: body,
        );
      }
    }
    final clipped = outline is RoundedRectangleBorder
        ? ClipRRect(borderRadius: outline.borderRadius, child: body)
        : ClipPath(
            clipper: ShapeBorderClipper(shape: outline),
            child: body,
          );
    return DecoratedBox(
      decoration: ShapeDecoration(shape: outline, shadows: [shadow]),
      child: clipped,
    );
  }

  LiquidRoundedRectangle _liquidRoundedRectangle(BorderRadius borderRadius) {
    final corner = borderRadius.topLeft;
    final uniform = corner.x == corner.y && borderRadius == BorderRadius.all(corner);
    // The outer clip already follows the full shape. A uniform inner radius
    // would cut away corners that should stay square.
    return LiquidRoundedRectangle(borderRadius: uniform ? corner.x : 0);
  }
}
