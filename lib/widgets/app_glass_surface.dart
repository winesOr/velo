import 'package:flutter/material.dart';

import '../services/device_performance.dart';
import '../theme/frosted_glass.dart';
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

  /// Keeps live optical blur and frost active inside the settings preview even
  /// when device/system reduced-effects flags are turned on.
  final bool forceEffectsPreview;

  static bool reduceEffects(BuildContext context) =>
      DevicePerformance.isReduced || MediaQuery.highContrastOf(context) || MediaQuery.disableAnimationsOf(context);

  @override
  Widget build(BuildContext context) {
    final listenable = FrostedGlassConfig.listenableOrNull();
    if (listenable == null) return _buildSurface(context, FrostedGlassConfig.defaults);
    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) => _buildSurface(context, FrostedGlassConfig.current()),
    );
  }

  Widget _buildSurface(BuildContext context, FrostedGlassConfig config) {
    final colors = Theme.of(context).colorScheme;
    final brightness = colors.brightness;
    final dark = brightness == Brightness.dark;
    final reduced = !forceEffectsPreview && reduceEffects(context);
    final highContrast = !forceEffectsPreview && MediaQuery.highContrastOf(context);
    final glass = frosted && !reduced;
    final staticPlayerFrost = playerGlass && frosted && reduced && !highContrast;
    final paintOptics = glass || staticPlayerFrost;

    // A fully transparent legacy container carries no meaningful tint. Its
    // hidden RGB is often black; making that opaque would create black halos
    // in light mode and an unreadable fallback.
    final tint = backgroundColor == null || backgroundColor!.a == 0
        ? VeloPalette.surface(brightness)
        : backgroundColor!;
    final alpha = config.resolveSurfaceAlpha(brightness, explicitOpacity: surfaceOpacity, playerGlass: playerGlass);
    final surface = glass ? tint.withValues(alpha: alpha) : tint.withValues(alpha: 1);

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
      color: staticPlayerFrost ? Colors.transparent : surface,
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
          paintSurfaceGrain: glass,
          playerGlass: playerGlass,
        ),
        child: body,
      );
    }
    final video = videoBackdrop;
    if (playerGlass && glass) {
      final filter = config.buildBackdropFilter(blurSigma);
      body = Stack(
        fit: StackFit.passthrough,
        children: [
          Positioned.fill(
            child: video != null
                ? ImageFiltered(imageFilter: filter, child: video)
                : BackdropFilter(
                    filter: filter,
                    child: const ColoredBox(color: Colors.transparent),
                  ),
          ),
          KeyedSubtree(key: const ValueKey('glass-surface-content'), child: body),
        ],
      );
    } else if (glass) {
      body = BackdropFilter(filter: config.buildBackdropFilter(blurSigma), child: body);
    }
    return DecoratedBox(
      decoration: ShapeDecoration(shape: outline, shadows: [shadow]),
      child: ClipPath(
        clipper: ShapeBorderClipper(shape: outline),
        child: body,
      ),
    );
  }
}
