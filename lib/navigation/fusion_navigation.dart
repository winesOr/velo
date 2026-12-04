import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import '../focus/focusable_button.dart';
import '../services/glass_controller.dart';
import '../theme/frosted_glass.dart';
import '../theme/glass_policy.dart';
import '../theme/interaction_tokens.dart';
import '../theme/mono_presentation.dart';
import '../theme/overlay_tokens.dart';
import '../theme/velo_brand.dart';
import '../utils/selection_feedback.dart';
import '../widgets/app_glass_surface.dart';
import '../widgets/app_icon.dart';
import '../widgets/app_toast.dart';
import '../widgets/press_feedback.dart';
import 'home_theme.dart';
import 'navigation_tabs.dart';

/// Shared destinations; only the orientation and search affordance differ.
class FusionNavigation extends StatelessWidget {
  const FusionNavigation({
    super.key,
    required this.tabs,
    required this.selectedTab,
    required this.onSelected,
    this.isTv = false,
    this.isOffline = false,
    this.showLabels = true,
    this.focusNodes = const {},
    this.onNavigateDown,
    this.onLibrariesLongPress,
    this.backgroundKey,
  });

  final List<NavigationTab> tabs;
  final NavigationTabId selectedTab;
  final ValueChanged<NavigationTabId> onSelected;
  final bool isTv;
  final bool isOffline;
  final bool showLabels;
  final Map<NavigationTabId, FocusNode> focusNodes;
  final VoidCallback? onNavigateDown;
  final VoidCallback? onLibrariesLongPress;
  final GlobalKey? backgroundKey;

  Brightness _brightness(BuildContext context) => Theme.of(context).brightness;

  void _select(NavigationTabId id) {
    if (!isTv && id != selectedTab) selectionFeedback();
    onSelected(id);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([FrostedGlassConfig.listenableOrNull(), AppGlassController.initializationFailed]),
      builder: (context, _) => _buildBar(context, FrostedGlassConfig.current()),
    );
  }

  Widget _buildBar(BuildContext context, FrostedGlassConfig config) {
    final destinations = isOffline ? tabs : primaryNavigationTabs(tabs);
    final color = HomeThemeScope.colorOf(context);
    final brightness = _brightness(context);
    final dark = brightness == Brightness.dark;
    if (destinations.isEmpty) return const SizedBox.shrink();
    final quality = AppGlassController.qualityOf(
      context,
      role: GlassSurfaceRole.navigation,
      config: config,
      isTv: isTv,
    );
    final tint = MonoPresentation.navigationSurface(
      brightness,
      artwork: !isTv && selectedTab == NavigationTabId.discover ? color : null,
      alpha: 1,
    );
    if (!isTv && quality != null && destinations.any((tab) => tab.id == selectedTab)) {
      return _buildLiquidBar(context, config, quality, destinations, tint);
    }
    final pillRadius = BorderRadius.circular(isTv ? 24 : 30);
    final rowContent = Material(
      type: MaterialType.transparency,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [for (final tab in destinations) Expanded(child: _destination(context, tab))],
      ),
    );
    final navigationBody = AnimatedContainer(
      key: const ValueKey('fusion-navigation-surface'),
      duration: Duration.zero,
      constraints: BoxConstraints(
        minHeight: isTv ? 0 : MonoPresentation.navigationHeight,
        maxWidth: isTv ? 440 : MonoPresentation.navigationMaxWidth,
      ),
      padding: isTv ? const EdgeInsets.symmetric(horizontal: 6, vertical: 4) : const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: quality == null ? tint : Colors.transparent,
        borderRadius: pillRadius,
        border: Border.all(color: dark ? const Color(0x40ffffff) : const Color(0x3d242c3b)),
      ),
      child: rowContent,
    );
    final surface = quality != null
        ? AppGlassSurface(
            role: GlassSurfaceRole.navigation,
            radius: isTv ? 24 : 30,
            backgroundColor: tint,
            surfaceOpacity: isTv ? (dark ? .91 : .94) : null,
            blurSigma: isTv ? 28 : OverlayTokens.blurSigma,
            liveBackdrop: true,
            child: navigationBody,
          )
        : navigationBody;
    final anchoredBody = isTv ? AppToastAnchor(child: surface) : surface;
    return SafeArea(
      top: isTv,
      bottom: !isTv,
      minimum: EdgeInsets.symmetric(horizontal: isTv ? 28 : 16, vertical: 18),
      child: Center(
        heightFactor: 1,
        child: ClipRRect(borderRadius: pillRadius, child: anchoredBody),
      ),
    );
  }

  Widget _buildLiquidBar(
    BuildContext context,
    FrostedGlassConfig config,
    GlassQuality quality,
    List<NavigationTab> destinations,
    Color tint,
  ) {
    final brightness = _brightness(context);
    final dark = brightness == Brightness.dark;
    final selectedColor = VeloBrand.foreground(brightness);
    final glass = AppGlassController.buildSettings(
      config: config,
      tintColor: tint,
      alpha: config.resolveSurfaceAlpha(brightness),
      baseBlurSigma: OverlayTokens.blurSigma,
      thickness: 24,
      refractiveIndex: 1.24,
      chromaticAberration: 0.012,
      lightIntensity: 0.62,
      ambientRim: 0.16,
    );
    final backdrop = selectedTab == NavigationTabId.discover
        ? HomeThemeScope.colorOf(context)
        : Theme.of(context).scaffoldBackgroundColor;
    final capsule = Color.alphaBlend(glass.glassColor, backdrop);
    // A light theme can still place this translucent bar over a dark poster.
    final luminance = capsule.computeLuminance();
    final darkInkContrast = (luminance + .05) / (VeloPalette.lightText.computeLuminance() + .05);
    final lightInkContrast = (VeloPalette.darkText.computeLuminance() + .05) / (luminance + .05);
    final unselectedColor = darkInkContrast >= lightInkContrast ? VeloPalette.lightText : VeloPalette.darkText;
    final indicatorTint = VeloBrand.selection(brightness);
    const labelStyle = TextStyle(fontSize: 10, fontWeight: FontWeight.w500, height: 1.2);
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      child: Center(
        heightFactor: 1,
        child: LayoutBuilder(
          builder: (context, constraints) => SizedBox(
            key: const ValueKey('fusion-navigation-surface'),
            width: math.min(constraints.maxWidth, MonoPresentation.navigationMaxWidth),
            height: MonoPresentation.navigationHeight,
            child: GlassTabBar.inline(
              key: ValueKey(destinations.map((tab) => tab.id.name).join('/')),
              tabs: [
                for (final tab in destinations)
                  GlassTab(
                    icon: AppIcon(tab.icon, size: 22, fill: 0, weight: 400),
                    activeIcon: AppIcon(tab.icon, size: 22, fill: 1, weight: 500),
                    label: showLabels ? tab.getLabel() : null,
                    semanticLabel: tab.getLabel(),
                    onLongPress: tab.id == NavigationTabId.libraries ? onLibrariesLongPress : null,
                  ),
              ],
              selectedIndex: destinations.indexWhere((tab) => tab.id == selectedTab),
              onTabSelected: (index) {
                if (index >= 0 && index < destinations.length) _select(destinations[index].id);
              },
              backgroundKey: backgroundKey ?? LiquidGlassScope.of(context),
              quality: quality,
              barHeight: MonoPresentation.navigationHeight,
              barBorderRadius: 30,
              spacing: 0,
              iconSize: 22,
              labelFontSize: 10,
              iconLabelSpacing: 2,
              tabPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
              indicatorExpansion: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
              indicatorBorderRadius: 24,
              indicatorPinchStrength: 0.55,
              magnification: 1.04,
              pressScale: 1.025,
              settings: glass,
              indicatorColor: indicatorTint.withValues(alpha: dark ? 0.45 : 0.65),
              indicatorSettings: AppGlassController.buildSettings(
                config: config,
                tintColor: indicatorTint,
                alpha: dark ? 0.24 : 0.32,
                baseBlurSigma: 10,
                thickness: 34,
                refractiveIndex: 1.38,
                chromaticAberration: 0.018,
                lightIntensity: 0.78,
                ambientRim: 0.28,
              ).copyWith(blur: 0),
              selectedIconColor: selectedColor,
              selectedLabelColor: selectedColor,
              unselectedIconColor: unselectedColor,
              unselectedLabelColor: unselectedColor,
              selectedLabelStyle: labelStyle,
              unselectedLabelStyle: labelStyle,
            ),
          ),
        ),
      ),
    );
  }

  Widget _destination(BuildContext context, NavigationTab tab) {
    final selected = selectedTab == tab.id;
    final brightness = _brightness(context);
    final dark = brightness == Brightness.dark;
    final foreground = selected ? VeloBrand.foreground(brightness) : MonoPresentation.navigationForeground(brightness);
    final focusColor = dark ? Colors.white : const Color(0xff46526b);
    return Semantics(
      selected: selected,
      button: true,
      label: isTv || showLabels ? null : tab.getLabel(),
      child: PressFeedbackBuilder(
        pressedScale: InteractionTokens.navigationPressedScale,
        borderRadius: BorderRadius.circular(isTv ? 20 : 26),
        builder: (context, setPressed, confirm) => FocusableButton(
          focusNode: focusNodes[tab.id],
          onPressed: () {
            confirm();
            _select(tab.id);
          },
          onNavigateDown: onNavigateDown,
          focusColor: isTv ? focusColor : null,
          dimWhenUnfocused: !isTv,
          child: GestureDetector(
            onTap: () => _select(tab.id),
            onTapDown: (_) => setPressed(true),
            onTapUp: (_) => setPressed(false),
            onTapCancel: () => setPressed(false),
            onLongPress: tab.id == NavigationTabId.libraries ? onLibrariesLongPress : null,
            behavior: HitTestBehavior.opaque,
            child: Container(
              constraints: isTv
                  ? const BoxConstraints(minHeight: 35, minWidth: 54, maxWidth: 136)
                  : const BoxConstraints(minHeight: 48),
              padding: EdgeInsets.symmetric(horizontal: isTv ? 12 : 2),
              decoration: BoxDecoration(color: Colors.transparent, borderRadius: BorderRadius.circular(isTv ? 20 : 26)),
              child: isTv
                  ? FittedBox(
                      fit: BoxFit.scaleDown,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [_icon(tab, foreground), const SizedBox(width: 7), _label(tab, foreground)],
                      ),
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _icon(tab, foreground),
                        if (showLabels) ...[const SizedBox(height: 2), _label(tab, foreground)],
                      ],
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _icon(NavigationTab tab, Color color) => AppIcon(
    tab.icon,
    size: isTv ? 17 : 22,
    color: color,
    fill: selectedTab == tab.id ? 1 : 0,
    weight: selectedTab == tab.id ? 500 : 400,
  );

  Widget _label(NavigationTab tab, Color color) => Text(
    tab.getLabel(),
    maxLines: 2,
    overflow: TextOverflow.ellipsis,
    textAlign: TextAlign.center,
    style: TextStyle(color: color, fontSize: isTv ? 12 : 10, fontWeight: FontWeight.w500, height: 1.2),
  );
}
