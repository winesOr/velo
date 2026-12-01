import 'package:flutter/material.dart';

import '../../../theme/frosted_glass.dart';
import '../../app_glass_surface.dart';

/// Shared small-area glass treatment for transient player feedback.
/// Callers retain their own positioning, semantics and pointer isolation.
class PlayerHudSurface extends StatelessWidget {
  const PlayerHudSurface({super.key, required this.child, this.radius = 22});

  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final listenable = FrostedGlassConfig.listenableOrNull();
    if (listenable == null) return _buildHud(context, FrostedGlassConfig.defaults);
    return ListenableBuilder(
      listenable: listenable,
      builder: (context, _) => _buildHud(context, FrostedGlassConfig.current()),
    );
  }

  Widget _buildHud(BuildContext context, FrostedGlassConfig config) {
    final reduced = AppGlassSurface.reduceEffects(context);
    final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius));
    final baseAlpha = reduced ? 0.88 : config.resolveSurfaceAlpha(Brightness.dark, explicitOpacity: 0.56);
    Widget content = DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xFF141416).withValues(alpha: baseAlpha),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: CustomPaint(
        painter: FrostedGlassSurfacePainter(
          brightness: Brightness.dark,
          textureFactor: config.textureFactor,
          blurFactor: config.blurFactor,
          playerGlass: true,
        ),
        foregroundPainter: FrostedGlassRimPainter(
          shape: shape,
          brightness: Brightness.dark,
          textDirection: Directionality.of(context),
          textureFactor: config.textureFactor,
          blurFactor: config.blurFactor,
        ),
        child: child,
      ),
    );
    if (!reduced) {
      content = BackdropFilter(filter: config.buildBackdropFilter(16), child: content);
    }
    return ClipRRect(borderRadius: BorderRadius.circular(radius), child: content);
  }
}
