import 'dart:io' show Platform;

import 'package:flutter/material.dart';

import '../../../theme/glass_policy.dart';
import '../../app_glass_surface.dart';

/// Shared glass treatment for transient player feedback.
class PlayerHudSurface extends StatelessWidget {
  const PlayerHudSurface({super.key, required this.child, this.radius = 22});

  final Widget child;
  final double radius;

  @override
  Widget build(BuildContext context) => AppGlassSurface(
    role: GlassSurfaceRole.playerControl,
    playerGlass: true,
    radius: radius,
    backgroundColor: const Color(0xFF141416),
    surfaceOpacity: 0.56,
    blurSigma: 16,
    disablePlatformViewBackdrop: Platform.isAndroid,
    child: child,
  );
}
