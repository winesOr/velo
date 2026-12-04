import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../../focus/focusable_button.dart';
import '../../focus/focusable_slider.dart';
import '../../focus/input_mode_tracker.dart';
import '../../focus/key_event_utils.dart';
import '../../i18n/strings.g.dart';
import '../../services/settings_service.dart';
import '../../theme/frosted_glass.dart';
import '../../theme/glass_policy.dart';
import '../../theme/mono_presentation.dart';
import '../../theme/settings_presentation.dart';
import '../../theme/velo_brand.dart';
import '../../utils/selection_feedback.dart';
import '../../widgets/app_glass_surface.dart';
import '../../widgets/app_icon.dart';
import '../../widgets/desktop_app_bar.dart';
import '../../widgets/expressive_button_group.dart';
import '../../widgets/focusable_list_tile.dart';
import '../../widgets/settings_builder.dart';
import '../../widgets/settings_icon.dart';
import '../../widgets/settings_page.dart';
import '../../widgets/settings_section.dart';
import '../../widgets/system_bottom_inset.dart';
import 'settings_utils.dart';

enum _FrostedPreviewScene { poster, cinema, vivid }

/// Interactive tuning screen for Velo's frosted glass surfaces with a pinned
/// or side-by-side live optical preview.
class FrostedGlassSettingsScreen extends StatefulWidget {
  const FrostedGlassSettingsScreen({super.key});

  @override
  State<FrostedGlassSettingsScreen> createState() => _FrostedGlassSettingsScreenState();
}

class _FrostedGlassSettingsScreenState extends State<FrostedGlassSettingsScreen> {
  final _scopeNode = FocusScopeNode(debugLabel: 'FrostedGlassSettingsScope');
  _FrostedPreviewScene _scene = _FrostedPreviewScene.poster;
  bool _initialFocusRequested = false;

  @override
  void dispose() {
    _scopeNode.dispose();
    super.dispose();
  }

  void _ensureInitialFocus() {
    if (_initialFocusRequested || !mounted || !InputModeTracker.isKeyboardMode(context, listen: false)) return;
    _initialFocusRequested = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _scopeNode.focusedChild != null || !_scopeNode.canRequestFocus) return;
      _scopeNode.requestFocus();
      _scopeNode.nextFocus();
    });
  }

  Future<void> _saveAppearance({GlassRenderMode? mode, int? blur, int? opacity, int? texture}) async {
    final settings = SettingsService.instance;
    await guardSettingsOperation<void, FormatException>(
      context,
      operation: 'Save glass appearance',
      body: () => settings.writeGlassAppearance(mode: mode, blur: blur, opacity: opacity, texture: texture),
    );
  }

  Future<void> _applyPreset(FrostedGlassPreset preset) =>
      _saveAppearance(blur: preset.blur, opacity: preset.opacity, texture: preset.texture);

  Future<void> _resetDefaults() async {
    selectionFeedback();
    const defaults = FrostedGlassConfig.defaults;
    await _saveAppearance(
      mode: defaults.mode,
      blur: defaults.blurSigma,
      opacity: defaults.opacityPercent,
      texture: defaults.texturePercent,
    );
  }

  String _modeLabel(GlassRenderMode mode) => switch (mode) {
    GlassRenderMode.off => t.settings.frostedGlassModeOff,
    GlassRenderMode.auto => t.settings.frostedGlassModeAuto,
    GlassRenderMode.minimal => t.settings.frostedGlassModeMinimal,
    GlassRenderMode.standard => t.settings.frostedGlassModeStandard,
    GlassRenderMode.premium => t.settings.frostedGlassModePremium,
  };

  String _presetLabel(FrostedGlassPreset preset) => switch (preset) {
    FrostedGlassPreset.crystal => t.settings.frostedGlassPresetCrystal,
    FrostedGlassPreset.balanced => t.settings.frostedGlassPresetBalanced,
    FrostedGlassPreset.dense => t.settings.frostedGlassPresetDense,
    FrostedGlassPreset.clean => t.settings.frostedGlassPresetClean,
  };

  @override
  Widget build(BuildContext context) {
    if (!_initialFocusRequested && InputModeTracker.isKeyboardMode(context)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _ensureInitialFocus());
    }
    final embedded = SettingsPaneScope.isEmbedded(context);

    return SettingsAppearance(
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) => handleBackKeyNavigation(context, event),
        child: FocusScope(
          node: _scopeNode,
          child: Scaffold(
            appBar: embedded
                ? null
                : PreferredSize(
                    preferredSize: const Size.fromHeight(kToolbarHeight),
                    child: ExcludeFocus(
                      child: DesktopPageAppBar(
                        title: Text(
                          t.settings.frostedGlass,
                          style: MonoPresentation.pageTitle(context, secondary: true),
                        ),
                      ),
                    ),
                  ),
            body: SettingsBuilder(
              prefs: FrostedGlassConfig.prefs,
              builder: (context) {
                final config = FrostedGlassConfig.current();
                return LayoutBuilder(
                  builder: (context, constraints) {
                    final sideBySide =
                        constraints.maxWidth >= 680 || (constraints.maxWidth >= 560 && constraints.maxHeight < 560);
                    if (sideBySide) {
                      return Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 1040),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(
                                flex: 5,
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(16, 16, 8, 16),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Flexible(
                                        child: ConstrainedBox(
                                          constraints: const BoxConstraints(maxHeight: 320),
                                          child: _buildPreviewCard(context, config),
                                        ),
                                      ),
                                      const SizedBox(height: 12),
                                      _buildSceneSelector(),
                                    ],
                                  ),
                                ),
                              ),
                              Expanded(
                                flex: 6,
                                child: CustomScrollView(
                                  primary: false,
                                  slivers: [
                                    SliverPadding(
                                      padding: const EdgeInsets.only(top: 8, bottom: 24),
                                      sliver: SliverList(
                                        delegate: SliverChildListDelegate(_buildControlGroups(context, config)),
                                      ),
                                    ),
                                    const SliverSystemBottomInset(),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    }

                    return Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                height: 192.0 + (MediaQuery.textScalerOf(context).scale(56) - 56).clamp(0.0, 64.0),
                                child: _buildPreviewCard(context, config),
                              ),
                              const SizedBox(height: 10),
                              _buildSceneSelector(),
                            ],
                          ),
                        ),
                        Divider(height: 1, thickness: 0.5, color: SettingsPresentation.outline(context)),
                        Expanded(
                          child: CustomScrollView(
                            primary: false,
                            slivers: [
                              SliverPadding(
                                padding: const EdgeInsets.only(bottom: 24),
                                sliver: SliverList(
                                  delegate: SliverChildListDelegate(_buildControlGroups(context, config)),
                                ),
                              ),
                              const SliverSystemBottomInset(),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSceneSelector() {
    return ExpressiveButtonGroup<_FrostedPreviewScene>(
      key: const ValueKey('frosted-glass-scene-selector'),
      minHeight: 36,
      selected: _scene,
      onChanged: (next) => setState(() => _scene = next),
      segments: [
        ButtonSegment(value: _FrostedPreviewScene.poster, label: Text(t.settings.frostedGlassScenePoster)),
        ButtonSegment(value: _FrostedPreviewScene.cinema, label: Text(t.settings.frostedGlassSceneCinema)),
        ButtonSegment(value: _FrostedPreviewScene.vivid, label: Text(t.settings.frostedGlassSceneVivid)),
      ],
    );
  }

  Widget _buildPreviewCard(BuildContext context, FrostedGlassConfig config) {
    final theme = Theme.of(context);
    final brightness = theme.brightness;
    final dark = brightness == Brightness.dark;
    final accentFg = VeloBrand.foreground(brightness);
    final accentFill = VeloBrand.selection(brightness);

    return DecoratedBox(
      key: const ValueKey('frosted-glass-preview-stage'),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: SettingsPresentation.outline(context)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: dark ? 0.32 : 0.12),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(22),
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(painter: _PreviewSceneBackdropPainter(scene: _scene)),
            Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Flexible(
                        flex: 3,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.42),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.18), width: 0.8),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const AppIcon(Symbols.visibility_rounded, size: 13, color: Colors.white),
                                const SizedBox(width: 5),
                                Flexible(
                                  child: Text(
                                    t.settings.frostedGlassPreview,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        flex: 2,
                        child: AppGlassSurface(
                          key: const ValueKey('frosted-glass-preview-capsule'),
                          radius: 999,
                          role: GlassSurfaceRole.navigation,
                          forceEffectsPreview: true,
                          backgroundColor: const Color(0xFF18181C),
                          surfaceOpacity: 0.56,
                          blurSigma: 20,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    t.videoControls.skipIntro,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                const AppIcon(Symbols.fast_forward_rounded, fill: 1, size: 13, color: Colors.white),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const Spacer(),
                  ExcludeFocus(
                    child: AppGlassSurface(
                      key: const ValueKey('frosted-glass-live-preview-surface'),
                      radius: 18,
                      role: GlassSurfaceRole.overlay,
                      forceEffectsPreview: true,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                AppIcon(Symbols.tune_rounded, size: 16, color: accentFg),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: Text(
                                    t.settings.frostedGlassPreviewTitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.titleSmall?.copyWith(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text(
                                    t.settings.frostedGlassPreviewSubtitle,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.bodySmall?.copyWith(
                                      fontSize: 11,
                                      color: VeloPalette.caption(brightness),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: accentFill.withValues(alpha: dark ? 0.72 : 0.82),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                child: Row(
                                  children: [
                                    AppIcon(Symbols.check_rounded, size: 14, color: accentFg),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        t.settings.frostedGlassPreviewActiveItem,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: theme.colorScheme.onSurface,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(height: 5),
                            Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                              child: Row(
                                children: [
                                  AppIcon(Symbols.subtitles_rounded, size: 14, color: VeloPalette.caption(brightness)),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      t.settings.frostedGlassPreviewSecondaryItem,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(color: VeloPalette.caption(brightness), fontSize: 11.5),
                                    ),
                                  ),
                                  Text(
                                    '${config.blurSigma} · ${config.opacityPercent}%',
                                    style: TextStyle(
                                      color: VeloPalette.caption(brightness),
                                      fontSize: 11,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _modePill(
    BuildContext context,
    GlassRenderMode mode, {
    required bool selected,
    required VoidCallback onSelect,
  }) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Semantics(
      checked: selected,
      inMutuallyExclusiveGroup: true,
      onTap: onSelect,
      child: FocusableButton(
        onPressed: onSelect,
        dimWhenUnfocused: false,
        child: GestureDetector(
          onTap: onSelect,
          excludeFromSemantics: true,
          behavior: HitTestBehavior.opaque,
          child: Container(
            constraints: const BoxConstraints(minHeight: 38),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            decoration: ShapeDecoration(
              color: selected ? colors.primary : colors.surfaceContainerHighest,
              shape: const StadiumBorder(),
            ),
            child: Align(
              widthFactor: 1,
              heightFactor: 1,
              child: Text(
                _modeLabel(mode),
                style: theme.textTheme.labelLarge?.copyWith(color: selected ? colors.onPrimary : colors.onSurface),
              ),
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _buildControlGroups(BuildContext context, FrostedGlassConfig config) {
    final reduced = AppGlassSurface.reduceEffects(context);
    final disabled = config.mode == GlassRenderMode.off;
    return [
      SettingsGroup(
        title: t.settings.frostedGlassMode,
        children: [
          Padding(
            key: const ValueKey('frosted-glass-mode-group'),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: LayoutBuilder(
              builder: (context, constraints) {
                void select(GlassRenderMode mode) {
                  unawaited(_saveAppearance(mode: mode));
                }

                if (constraints.maxWidth >= 420) {
                  return ExpressiveButtonGroup<GlassRenderMode>(
                    selected: config.mode,
                    onChanged: select,
                    segments: [
                      for (final mode in GlassRenderMode.values)
                        ButtonSegment(value: mode, label: Text(_modeLabel(mode))),
                    ],
                  );
                }
                return Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final mode in GlassRenderMode.values)
                      _modePill(
                        context,
                        mode,
                        selected: mode == config.mode,
                        onSelect: () {
                          if (mode == config.mode) return;
                          selectionFeedback();
                          select(mode);
                        },
                      ),
                  ],
                );
              },
            ),
          ),
        ],
      ),
      if (disabled || reduced)
        SettingsGroup(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  AppIcon(Symbols.info_rounded, size: 18, color: Theme.of(context).colorScheme.tertiary),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      disabled ? t.settings.frostedGlassOffNotice : t.settings.frostedGlassReducedNotice,
                      style: SettingsPresentation.description(context),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      SettingsGroup(
        title: t.settings.frostedGlassPresets,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: ExpressiveButtonGroup<FrostedGlassPreset?>(
              key: const ValueKey('frosted-glass-preset-group'),
              selected: config.matchingPreset,
              enabled: !disabled,
              onChanged: (preset) {
                if (preset != null) unawaited(_applyPreset(preset));
              },
              segments: [
                for (final preset in FrostedGlassPreset.values)
                  ButtonSegment<FrostedGlassPreset?>(value: preset, label: Text(_presetLabel(preset))),
              ],
            ),
          ),
        ],
      ),
      SettingsGroup(
        title: t.settings.frostedGlass,
        children: [
          _buildSliderRow(
            context: context,
            sliderKey: const ValueKey('frosted-glass-blur-slider'),
            icon: Symbols.animation_rounded,
            title: t.settings.frostedGlassBlur,
            valueLabel: '${config.blurSigma}',
            value: config.blurSigma.toDouble(),
            min: FrostedGlassConfig.minBlur.toDouble(),
            max: FrostedGlassConfig.maxBlur.toDouble(),
            divisions: (FrostedGlassConfig.maxBlur - FrostedGlassConfig.minBlur) ~/ 2,
            minCaption: t.settings.frostedGlassBlurLight,
            maxCaption: t.settings.frostedGlassBlurDeep,
            onChanged: disabled ? null : (v) => unawaited(_saveAppearance(blur: v.round())),
          ),
          _buildSliderRow(
            context: context,
            sliderKey: const ValueKey('frosted-glass-opacity-slider'),
            icon: Symbols.opacity_rounded,
            title: t.settings.frostedGlassOpacity,
            valueLabel: '${config.opacityPercent}%',
            value: config.opacityPercent.toDouble(),
            min: FrostedGlassConfig.minOpacity.toDouble(),
            max: FrostedGlassConfig.maxOpacity.toDouble(),
            divisions: FrostedGlassConfig.maxOpacity - FrostedGlassConfig.minOpacity,
            minCaption: t.settings.frostedGlassOpacityClear,
            maxCaption: t.settings.frostedGlassOpacitySolid,
            onChanged: disabled ? null : (v) => unawaited(_saveAppearance(opacity: v.round())),
          ),
          _buildSliderRow(
            context: context,
            sliderKey: const ValueKey('frosted-glass-texture-slider'),
            icon: Symbols.contrast_rounded,
            title: t.settings.frostedGlassTexture,
            valueLabel: '${config.texturePercent}%',
            value: config.texturePercent.toDouble(),
            min: FrostedGlassConfig.minTexture.toDouble(),
            max: FrostedGlassConfig.maxTexture.toDouble(),
            divisions: 20,
            minCaption: t.settings.frostedGlassTextureSmooth,
            maxCaption: t.settings.frostedGlassTextureEtched,
            onChanged: disabled ? null : (v) => unawaited(_saveAppearance(texture: v.round())),
          ),
        ],
      ),
      SettingsGroup(
        children: [
          FocusableListTile(
            key: const ValueKey('frosted-glass-reset'),
            leading: const SettingsIcon(Symbols.refresh_rounded),
            title: Text(t.settings.resetToDefault),
            enabled: !config.isDefault,
            onTap: config.isDefault ? null : _resetDefaults,
          ),
        ],
      ),
      if (Platform.isAndroid && !reduced && !disabled)
        SettingsGroup(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 1),
                    child: AppIcon(
                      Symbols.info_rounded,
                      size: 18,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      t.settings.frostedGlassAndroidVideoNotice,
                      style: SettingsPresentation.description(context),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
    ];
  }

  Widget _buildSliderRow({
    required BuildContext context,
    required Key sliderKey,
    required IconData icon,
    required String title,
    required String valueLabel,
    required double value,
    required double min,
    required double max,
    required int divisions,
    required String minCaption,
    required String maxCaption,
    required ValueChanged<double>? onChanged,
  }) {
    final captionStyle = SettingsPresentation.description(context);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              AppIcon(icon, fill: 1),
              const SizedBox(width: 14),
              Expanded(child: Text(title, style: settingsOptionTitleStyle(context))),
              const SizedBox(width: 8),
              Text(valueLabel, style: SettingsPresentation.value(context)),
            ],
          ),
          const SizedBox(height: 10),
          ExcludeFocus(
            excluding: onChanged == null,
            child: FocusableSlider(
              key: sliderKey,
              value: value.clamp(min, max),
              min: min,
              max: max,
              divisions: divisions,
              onChanged: onChanged,
            ),
          ),
          const SizedBox(height: 2),
          Row(
            children: [
              Expanded(child: Text(minCaption, style: captionStyle)),
              const SizedBox(width: 8),
              Expanded(
                child: Text(maxCaption, style: captionStyle, textAlign: TextAlign.end),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// High-contrast procedural artwork scenes with both smooth colour fields and
/// crisp geometric edges so blur sigma, vibrancy, tint density, and etched
/// frost grain changes are immediately perceptible while dragging sliders.
class _PreviewSceneBackdropPainter extends CustomPainter {
  const _PreviewSceneBackdropPainter({required this.scene});

  final _FrostedPreviewScene scene;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final bounds = Offset.zero & size;

    switch (scene) {
      case _FrostedPreviewScene.poster:
        _paintPosterScene(canvas, bounds);
      case _FrostedPreviewScene.cinema:
        _paintCinemaScene(canvas, bounds);
      case _FrostedPreviewScene.vivid:
        _paintVividScene(canvas, bounds);
    }
  }

  void _paintPosterScene(Canvas canvas, Rect bounds) {
    final w = bounds.width;
    final h = bounds.height;
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF10142A), Color(0xFF281C48), Color(0xFF16131E)],
        ).createShader(bounds),
    );

    // Ambient colour glows.
    _drawGlow(canvas, Offset(w * 0.22, h * 0.34), w * 0.45, const Color(0xD86258F5));
    _drawGlow(canvas, Offset(w * 0.78, h * 0.28), w * 0.42, const Color(0xCCFA7A48));
    _drawGlow(canvas, Offset(w * 0.56, h * 0.76), w * 0.46, const Color(0xBFEC407A));

    // Crisp poster cards and luminous bars behind the glass boundary so the
    // exact Gaussian blur radius is clearly visible.
    final card1 = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.08, h * 0.20, w * 0.25, h * 0.68),
      const Radius.circular(12),
    );
    canvas.drawRRect(
      card1,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF42A5F5), Color(0xFF5C6BC0)],
        ).createShader(card1.outerRect),
    );
    canvas.drawRRect(
      card1,
      Paint()
        ..color = const Color(0x66FFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    final card2 = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.38, h * 0.16, w * 0.26, h * 0.74),
      const Radius.circular(12),
    );
    canvas.drawRRect(
      card2,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFFFB74D), Color(0xFFE53935)],
        ).createShader(card2.outerRect),
    );
    canvas.drawRRect(
      card2,
      Paint()
        ..color = const Color(0x70FFFFFF)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );

    final card3 = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.69, h * 0.22, w * 0.23, h * 0.66),
      const Radius.circular(12),
    );
    canvas.drawRRect(
      card3,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF26C6DA), Color(0xFF7E57C2)],
        ).createShader(card3.outerRect),
    );
  }

  void _paintCinemaScene(Canvas canvas, Rect bounds) {
    final w = bounds.width;
    final h = bounds.height;
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF07090E), Color(0xFF121824), Color(0xFF0A0B10)],
        ).createShader(bounds),
    );

    _drawGlow(canvas, Offset(w * 0.32, h * 0.45), w * 0.48, const Color(0xB81E88A8));
    _drawGlow(canvas, Offset(w * 0.72, h * 0.56), w * 0.40, const Color(0xADDE923A));

    // Crisp danmaku / subtitle highlight strips crossing behind the glass.
    final stripPaint = Paint()..color = const Color(0xCCFFF8E7);
    for (final (x, y, len) in [(0.10, 0.44, 0.34), (0.52, 0.52, 0.38), (0.18, 0.66, 0.42), (0.64, 0.74, 0.26)]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromLTWH(w * x, h * y, w * len, 6), const Radius.circular(3)),
        stripPaint,
      );
    }
    canvas.drawCircle(Offset(w * 0.76, h * 0.36), h * 0.14, Paint()..color = const Color(0x99FFD54F));
  }

  void _paintVividScene(Canvas canvas, Rect bounds) {
    final w = bounds.width;
    final h = bounds.height;
    canvas.drawRect(
      bounds,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFFE3F0FF), Color(0xFFCFE8F8), Color(0xFFFCE6D8)],
        ).createShader(bounds),
    );

    _drawGlow(canvas, Offset(w * 0.25, h * 0.40), w * 0.44, const Color(0xCC34C7A0));
    _drawGlow(canvas, Offset(w * 0.76, h * 0.55), w * 0.46, const Color(0xCCFF8A50));
    _drawGlow(canvas, Offset(w * 0.50, h * 0.75), w * 0.38, const Color(0xBF7C69F6));

    // Sharp geometric ribbons for high-key contrast verification.
    final path = Path()
      ..moveTo(0, h * 0.72)
      ..quadraticBezierTo(w * 0.36, h * 0.38, w * 0.72, h * 0.64)
      ..quadraticBezierTo(w * 0.88, h * 0.76, w, h * 0.52)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();
    canvas.drawPath(path, Paint()..color = const Color(0x7026324B));

    canvas.drawCircle(Offset(w * 0.22, h * 0.56), h * 0.16, Paint()..color = const Color(0xCC1E293B));
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(w * 0.46, h * 0.38, w * 0.36, h * 0.26), const Radius.circular(14)),
      Paint()..color = const Color(0xCCFFFFFF),
    );
  }

  void _drawGlow(Canvas canvas, Offset center, double radius, Color color) {
    final rect = Rect.fromCircle(center: center, radius: radius);
    canvas.drawCircle(
      center,
      radius,
      Paint()..shader = RadialGradient(colors: [color, color.withValues(alpha: 0)]).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_PreviewSceneBackdropPainter oldDelegate) => oldDelegate.scene != scene;
}
