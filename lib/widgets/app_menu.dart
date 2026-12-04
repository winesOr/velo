import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

import '../focus/dpad_navigator.dart';
import '../focus/focusable_tile_mixin.dart';
import '../focus/input_mode_tracker.dart';
import '../focus/key_event_utils.dart';
import '../focus/focus_theme.dart';
import '../i18n/strings.g.dart';
import '../services/glass_controller.dart';
import '../theme/frosted_glass.dart';
import '../theme/glass_policy.dart';
import '../theme/velo_brand.dart';
import '../theme/mono_tokens.dart';
import '../theme/overlay_tokens.dart';
import 'app_glass_surface.dart';
import '../utils/focus_utils.dart';
import 'app_icon.dart';
import 'app_dialog.dart';
import 'clickable_cursor.dart';
import 'overlay_sheet.dart';
import 'press_feedback.dart';

typedef AppMenuEntryBuilder<T> = List<AppMenuEntry<T>> Function(BuildContext context);

enum AppMenuAnchorAlignment { start, end, center }

abstract class AppMenuEntry<T> {
  const AppMenuEntry();
}

class AppMenuItem<T> extends AppMenuEntry<T> {
  final T value;
  final String? label;
  final Widget? child;
  final String? subtitle;
  final Widget? subtitleWidget;
  final IconData? icon;
  final Widget? leading;
  final Widget? trailing;
  final bool enabled;
  final bool selected;
  final bool destructive;
  final Color? foregroundColor;
  final Color? stateLayerColor;
  final String? semanticLabel;
  final bool autofocus;
  final bool wrapLines;
  final double? minHeight;

  const AppMenuItem({
    required this.value,
    this.label,
    this.child,
    this.subtitle,
    this.subtitleWidget,
    this.icon,
    this.leading,
    this.trailing,
    this.enabled = true,
    this.selected = false,
    this.destructive = false,
    this.foregroundColor,
    this.stateLayerColor,
    this.semanticLabel,
    this.autofocus = false,
    this.wrapLines = false,
    this.minHeight,
  }) : assert(label != null || child != null, 'AppMenuItem requires either label or child'),
       assert(subtitle == null || subtitleWidget == null, 'Provide subtitle or subtitleWidget, not both'),
       assert(icon == null || leading == null, 'Provide icon or leading, not both');
}

class AppMenuDivider<T> extends AppMenuEntry<T> {
  const AppMenuDivider();
}

class AppMenuHeader<T> extends AppMenuEntry<T> {
  final String? label;
  final Widget? child;

  const AppMenuHeader({this.label, this.child})
    : assert(label != null || child != null, 'AppMenuHeader requires either label or child');
}

Future<T?> showAppMenu<T>(
  BuildContext context, {
  required List<AppMenuEntry<T>> entries,
  String? title,
  Offset? position,
  Rect? anchorRect,
  AppMenuAnchorAlignment anchorAlignment = AppMenuAnchorAlignment.start,
  bool focusFirstItem = false,
  Duration selectionDelay = Duration.zero,
}) {
  assert(position != null || anchorRect != null, 'showAppMenu requires a position or anchorRect');

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Theme.of(context).brightness == Brightness.dark ? const Color(0x88000000) : const Color(0x4517151d),
    transitionDuration: AppGlassSurface.reduceEffects(context) ? Duration.zero : OverlayTokens.motion,
    pageBuilder: (dialogContext, _, _) => _AppMenuPopup<T>(
      entries: entries,
      title: title ?? t.common.options,
      position: position,
      anchorRect: anchorRect,
      anchorAlignment: anchorAlignment,
      focusFirstItem: focusFirstItem,
      selectionDelay: selectionDelay,
    ),
    transitionBuilder: (dialogContext, animation, _, child) {
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
      final alignment = _transitionAlignment(dialogContext, position: position, anchorRect: anchorRect);

      return FadeTransition(
        opacity: curved,
        child: AnimatedBuilder(
          animation: curved,
          child: child,
          builder: (context, child) => Transform.scale(
            scale: 0.96 + curved.value * 0.04,
            alignment: alignment,
            transformHitTests: false,
            child: child,
          ),
        ),
      );
    },
  );
}

const double _anchoredPanelWidth = 380;
const double _anchoredPanelMaxHeight = 560;

/// Shows arbitrary content in a menu-styled surface anchored to [anchorRect].
///
/// The menu entry API covers rows that close on selection; a panel hosts a
/// control the user stays inside (the library filter editor), which a
/// `PopupMenu` cannot do because selecting an item pops the route. Dismissal
/// (barrier, back key, secondary click) resolves the future with null, so a
/// caller commits pending state the same way it does for a sheet.
Future<T?> showAnchoredPanel<T>(
  BuildContext context, {
  required Rect anchorRect,
  required WidgetBuilder builder,
  AppMenuAnchorAlignment anchorAlignment = AppMenuAnchorAlignment.start,
  double width = _anchoredPanelWidth,
  double maxHeight = _anchoredPanelMaxHeight,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.transparent,
    transitionDuration: AppGlassSurface.reduceEffects(context) ? Duration.zero : OverlayTokens.motion,
    pageBuilder: (dialogContext, _, _) => _AnchoredPanel(
      anchorRect: anchorRect,
      anchorAlignment: anchorAlignment,
      width: width,
      maxHeight: maxHeight,
      builder: builder,
    ),
    transitionBuilder: (dialogContext, animation, _, child) {
      final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
      return FadeTransition(
        opacity: curved,
        child: AnimatedBuilder(
          animation: curved,
          child: child,
          builder: (context, child) => Transform.scale(
            scale: 0.96 + curved.value * 0.04,
            alignment: _transitionAlignment(dialogContext, anchorRect: anchorRect),
            transformHitTests: false,
            child: child,
          ),
        ),
      );
    },
  );
}

class _AnchoredPanel extends StatelessWidget {
  final Rect anchorRect;
  final AppMenuAnchorAlignment anchorAlignment;
  final double width;
  final double maxHeight;
  final WidgetBuilder builder;

  const _AnchoredPanel({
    required this.anchorRect,
    required this.anchorAlignment,
    required this.width,
    required this.maxHeight,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.sizeOf(context);
    const edgePadding = 8.0;
    const gap = 4.0;
    final panelWidth = width.clamp(0.0, math.max(160.0, screenSize.width - edgePadding * 2)).toDouble();
    final leftCandidate = switch (anchorAlignment) {
      AppMenuAnchorAlignment.start => anchorRect.left,
      AppMenuAnchorAlignment.end => anchorRect.right - panelWidth,
      AppMenuAnchorAlignment.center => anchorRect.center.dx - panelWidth / 2,
    };
    final maxLeft = screenSize.width - panelWidth - edgePadding;
    final left = leftCandidate.clamp(edgePadding, maxLeft < edgePadding ? edgePadding : maxLeft).toDouble();

    // Below the chip when there is room for the panel's ceiling, otherwise
    // pinned above it. Anchoring by the opposite edge in the flipped case
    // keeps a content-sized panel attached to the chip instead of floating.
    final spaceBelow = screenSize.height - anchorRect.bottom - gap - edgePadding;
    final openBelow = spaceBelow >= math.min(maxHeight, 220.0);
    final availableHeight = openBelow ? spaceBelow : anchorRect.top - gap - edgePadding;
    final effectiveMaxHeight = math.max(120.0, math.min(maxHeight, availableHeight));

    final panel = AppGlassSurface(
      readabilityScrim: true,
      radius: OverlayTokens.compactRadius,
      child: ConstrainedBox(
        constraints: BoxConstraints(minWidth: panelWidth, maxWidth: panelWidth, maxHeight: effectiveMaxHeight),
        child: PrimaryScrollController.none(child: builder(context)),
      ),
    );

    return FocusScope(
      autofocus: false,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (node, event) {
          if (SelectKeyUpSuppressor.consumeIfSuppressed(event)) return KeyEventResult.handled;
          if (BackKeyUpSuppressor.consumeIfSuppressed(event)) return KeyEventResult.handled;
          if (event.logicalKey.isBackKey) return handleBackKeyAction(event, () => Navigator.pop(context));
          return KeyEventResult.ignored;
        },
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) {
            if ((event.buttons & kSecondaryMouseButton) != 0) Navigator.pop(context);
          },
          child: Stack(
            children: [
              if (openBelow)
                Positioned(left: left, top: anchorRect.bottom + gap, child: panel)
              else
                Positioned(left: left, bottom: screenSize.height - anchorRect.top + gap, child: panel),
            ],
          ),
        ),
      ),
    );
  }
}

Future<T?> showAdaptiveAppMenu<T>(
  BuildContext context, {
  required List<AppMenuEntry<T>> entries,
  String? title,
  Offset? position,
  Rect? anchorRect,
  AppMenuAnchorAlignment anchorAlignment = AppMenuAnchorAlignment.start,
  bool focusFirstItem = false,
  bool isScrollControlled = false,
  Duration selectionDelay = Duration.zero,
}) {
  // Menus stay attached to their trigger on touch, mouse and TV alike.
  // Legacy callers without an explicit anchor use their triggering widget.
  if (position == null && anchorRect == null) {
    final box = context.findRenderObject();
    if (box is RenderBox && box.hasSize) {
      anchorRect = box.localToGlobal(Offset.zero) & box.size;
    } else {
      position = MediaQuery.sizeOf(context).center(Offset.zero);
    }
  }

  return showAppMenu<T>(
    context,
    entries: entries,
    title: title,
    position: position,
    anchorRect: anchorRect,
    anchorAlignment: anchorAlignment,
    focusFirstItem: focusFirstItem,
    selectionDelay: selectionDelay,
  );
}

Alignment _transitionAlignment(BuildContext context, {Offset? position, Rect? anchorRect}) {
  final size = MediaQuery.sizeOf(context);
  final origin = position ?? anchorRect?.center ?? Offset(size.width / 2, size.height / 2);
  return Alignment(
    size.width <= 0 ? 0 : ((origin.dx / size.width) * 2 - 1).clamp(-1.0, 1.0).toDouble(),
    size.height <= 0 ? 0 : ((origin.dy / size.height) * 2 - 1).clamp(-1.0, 1.0).toDouble(),
  );
}

class AppMenuButton<T> extends StatefulWidget {
  final Widget? icon;
  final Widget? child;
  final String? tooltip;

  /// Compatibility flag for callers choosing the adaptive API. All platforms
  /// now use the same anchored popup rather than a bottom-attached sheet.
  final bool adaptiveSheet;
  final bool enabled;
  final AppMenuEntryBuilder<T> entriesBuilder;
  final ValueChanged<T>? onSelected;
  final AppMenuAnchorAlignment anchorAlignment;

  const AppMenuButton({
    super.key,
    this.icon,
    this.child,
    this.tooltip,
    this.adaptiveSheet = false,
    this.enabled = true,
    required this.entriesBuilder,
    this.onSelected,
    this.anchorAlignment = AppMenuAnchorAlignment.start,
  }) : assert(icon != null || child != null, 'AppMenuButton requires icon or child');

  @override
  State<AppMenuButton<T>> createState() => AppMenuButtonState<T>();
}

class AppMenuButtonState<T> extends State<AppMenuButton<T>> {
  Future<T?> showButtonMenu({bool focusFirstItem = true}) async {
    if (!widget.enabled) return null;

    final renderBox = context.findRenderObject() as RenderBox?;
    if (renderBox == null) return null;

    final topLeft = renderBox.localToGlobal(Offset.zero);
    final anchorRect = Rect.fromLTWH(topLeft.dx, topLeft.dy, renderBox.size.width, renderBox.size.height);
    final selected = widget.adaptiveSheet
        ? await showAdaptiveAppMenu<T>(
            context,
            entries: widget.entriesBuilder(context),
            anchorRect: anchorRect,
            anchorAlignment: widget.anchorAlignment,
            focusFirstItem: focusFirstItem,
          )
        : await showAppMenu<T>(
            context,
            entries: widget.entriesBuilder(context),
            anchorRect: anchorRect,
            anchorAlignment: widget.anchorAlignment,
            focusFirstItem: focusFirstItem,
          );
    if (!mounted || selected == null) return selected;
    widget.onSelected?.call(selected);
    return selected;
  }

  Future<void> _handlePressed() async {
    await showButtonMenu(focusFirstItem: InputModeTracker.isKeyboardMode(context, listen: false));
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.child;
    if (child != null) {
      final button = ClickableCursor(
        enabled: widget.enabled,
        child: PressFeedbackInkWell(
          onTap: widget.enabled ? _handlePressed : null,
          borderRadius: BorderRadius.circular(tokens(context).radiusSm),
          child: child,
        ),
      );
      final tooltip = widget.tooltip;
      return tooltip == null ? button : Tooltip(message: tooltip, child: button);
    }

    return IconButton(icon: widget.icon!, tooltip: widget.tooltip, onPressed: widget.enabled ? _handlePressed : null);
  }
}

class AppMenuSheet<T> extends StatelessWidget {
  final String? title;
  final Widget? titleWidget;
  final List<AppMenuEntry<T>> entries;
  final bool focusFirstItem;
  final ValueChanged<T>? onSelected;
  final bool closeOnSelected;

  const AppMenuSheet({
    super.key,
    this.title,
    this.titleWidget,
    required this.entries,
    this.focusFirstItem = false,
    this.onSelected,
    this.closeOnSelected = true,
  }) : assert(title == null || titleWidget == null, 'Provide title or titleWidget, not both');

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (titleWidget != null || title != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
            child:
                titleWidget ??
                Text(
                  title!,
                  style: Theme.of(context).textTheme.titleMedium,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
          ),
        Flexible(
          child: SingleChildScrollView(
            child: AppMenuList<T>(
              entries: entries,
              focusFirstItem: focusFirstItem,
              onSelected: (value) {
                if (closeOnSelected) OverlaySheetController.closeAdaptive(context, value);
                onSelected?.call(value);
              },
            ),
          ),
        ),
      ],
    );
  }
}

class AppMenuList<T> extends StatefulWidget {
  final List<AppMenuEntry<T>> entries;
  final bool focusFirstItem;
  final ValueChanged<T> onSelected;
  final EdgeInsetsGeometry padding;
  final Duration selectionDelay;

  const AppMenuList({
    super.key,
    required this.entries,
    required this.onSelected,
    this.focusFirstItem = false,
    this.padding = const EdgeInsets.symmetric(vertical: 5),
    this.selectionDelay = Duration.zero,
  });

  @override
  State<AppMenuList<T>> createState() => _AppMenuListState<T>();
}

class _AppMenuListState<T> extends State<AppMenuList<T>> {
  late final FocusNode _initialFocusNode;
  Timer? _selectionTimer;
  bool _selectionPending = false;
  T? _pendingValue;

  @override
  void initState() {
    super.initState();
    _initialFocusNode = FocusNode(debugLabel: 'AppMenuInitialFocus');
    if (widget.focusFirstItem) {
      FocusUtils.requestFocusAfterBuild(this, _initialFocusNode);
    }
  }

  @override
  void dispose() {
    _selectionTimer?.cancel();
    _initialFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var initialFocusAssigned = false;
    final preferredFocus = widget.entries
        .whereType<AppMenuItem<T>>()
        .where((entry) => entry.enabled && entry.autofocus)
        .firstOrNull;
    return Padding(
      padding: widget.padding,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final entry in widget.entries)
            switch (entry) {
              AppMenuItem<T>() => _buildItem(
                entry,
                initialFocusAssigned: () {
                  if (initialFocusAssigned || !entry.enabled || (preferredFocus != null && entry != preferredFocus)) {
                    return false;
                  }
                  initialFocusAssigned = true;
                  return widget.focusFirstItem;
                }(),
              ),
              AppMenuDivider<T>() => const Padding(padding: EdgeInsets.symmetric(vertical: 4), child: Divider()),
              AppMenuHeader<T>() => _AppMenuHeaderTile(entry: entry),
              _ => const SizedBox.shrink(),
            },
        ],
      ),
    );
  }

  Widget _buildItem(AppMenuItem<T> item, {required bool initialFocusAssigned}) {
    return AppMenuItemTile<T>(
      item: item,
      focusNode: initialFocusAssigned ? _initialFocusNode : null,
      selectionOverride: _selectionPending ? _pendingValue == item.value : null,
      onPressed: item.enabled && !_selectionPending ? () => _select(item.value) : null,
    );
  }

  void _select(T value) {
    if (_selectionPending) return;
    if (widget.selectionDelay == Duration.zero) {
      widget.onSelected(value);
      return;
    }
    setState(() {
      _selectionPending = true;
      _pendingValue = value;
    });
    _selectionTimer = Timer(widget.selectionDelay, () {
      if (!mounted || !(ModalRoute.of(context)?.isCurrent ?? true)) return;
      widget.onSelected(value);
    });
  }
}

class AppMenuItemTile<T> extends StatefulWidget {
  final AppMenuItem<T> item;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  final bool? selectionOverride;

  const AppMenuItemTile({super.key, required this.item, this.onPressed, this.focusNode, this.selectionOverride});

  @override
  State<AppMenuItemTile<T>> createState() => _AppMenuItemTileState<T>();
}

class _AppMenuItemTileState<T> extends State<AppMenuItemTile<T>> with FocusableTileStateMixin<AppMenuItemTile<T>> {
  bool _isHovered = false;
  bool _isFocused = false;
  bool get _selected => widget.selectionOverride ?? widget.item.selected;

  @override
  FocusNode? get widgetFocusNode => widget.focusNode;

  @override
  void initState() {
    super.initState();
    effectiveFocusNode.addListener(_updateFocusedState);
  }

  @override
  void didUpdateWidget(AppMenuItemTile<T> oldWidget) {
    final rebinds = oldWidget.focusNode != widget.focusNode;
    if (rebinds) effectiveFocusNode.removeListener(_updateFocusedState);
    super.didUpdateWidget(oldWidget);
    if (rebinds) {
      effectiveFocusNode.addListener(_updateFocusedState);
      _isFocused = effectiveFocusNode.hasFocus;
    }
  }

  @override
  void dispose() {
    effectiveFocusNode.removeListener(_updateFocusedState);
    super.dispose();
  }

  void _updateFocusedState() {
    final focused = effectiveFocusNode.hasFocus;
    if (_isFocused != focused) setState(() => _isFocused = focused);
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final enabled = item.enabled && widget.onPressed != null;
    final active = enabled && ((_isFocused && InputModeTracker.isKeyboardMode(context)) || _isHovered);
    final foreground = _foregroundColor(context, active: active);
    final subtitleColor = foreground.withValues(alpha: active && item.stateLayerColor != null ? 0.86 : 0.68);
    final background = _backgroundColor(context, active: active);

    final leading = item.leading ?? (item.icon != null ? AppIcon(item.icon!, size: 20) : null);
    final trailing = item.trailing ?? (_selected ? AppIcon(Symbols.check_rounded, size: 18) : null);
    final subtitle = item.subtitleWidget ?? (item.subtitle != null ? Text(item.subtitle!) : null);

    return Semantics(
      button: true,
      enabled: enabled,
      selected: _selected,
      label: item.semanticLabel,
      child: Focus(
        focusNode: effectiveFocusNode,
        canRequestFocus: enabled,
        onKeyEvent: (node, event) {
          if (SelectKeyUpSuppressor.consumeIfSuppressed(event)) return KeyEventResult.handled;
          return dpadKeyHandler(onSelect: enabled ? widget.onPressed : null, trapHorizontalEdges: true)(node, event);
        },
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
          onEnter: enabled ? (_) => setState(() => _isHovered = true) : null,
          onExit: enabled ? (_) => setState(() => _isHovered = false) : null,
          child: ClickableCursor(
            enabled: enabled,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: enabled ? widget.onPressed : null,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                child: AnimatedContainer(
                  duration: tokens(context).fast,
                  decoration: FocusTheme.focusDecoration(
                    context,
                    isFocused: enabled && _isFocused && InputModeTracker.isKeyboardMode(context),
                    borderRadius: 12,
                  ).copyWith(color: background),
                  constraints: BoxConstraints(minHeight: math.max(48, item.minHeight ?? 48)),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  child: Row(
                    children: [
                      if (leading != null) ...[
                        SizedBox(
                          width: 24,
                          child: IconTheme.merge(
                            data: IconThemeData(color: foreground),
                            child: leading,
                          ),
                        ),
                        const SizedBox(width: 12),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            DefaultTextStyle(
                              style: (textTheme.bodyMedium ?? const TextStyle()).copyWith(
                                color: enabled ? foreground : colorScheme.onSurface.withValues(alpha: 0.38),
                                fontWeight: _selected ? FontWeight.w600 : null,
                              ),
                              maxLines: item.wrapLines ? null : 1,
                              overflow: item.wrapLines ? TextOverflow.visible : TextOverflow.ellipsis,
                              child: item.child ?? Text(item.label!),
                            ),
                            if (subtitle != null)
                              DefaultTextStyle(
                                style: (textTheme.labelSmall ?? const TextStyle()).copyWith(
                                  color: enabled ? subtitleColor : colorScheme.onSurface.withValues(alpha: 0.38),
                                ),
                                maxLines: item.wrapLines ? null : 1,
                                overflow: item.wrapLines ? TextOverflow.visible : TextOverflow.ellipsis,
                                child: subtitle,
                              ),
                          ],
                        ),
                      ),
                      if (trailing != null) ...[
                        const SizedBox(width: 12),
                        IconTheme.merge(
                          data: IconThemeData(color: foreground),
                          child: trailing,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Color _foregroundColor(BuildContext context, {required bool active}) {
    final item = widget.item;
    final colorScheme = Theme.of(context).colorScheme;
    if (active && item.stateLayerColor != null) return colorScheme.onError;
    if (item.foregroundColor != null) return item.foregroundColor!;
    if (item.destructive) return _destructiveMenuForeground(context);
    if (_selected) return VeloBrand.foreground(Theme.of(context).brightness);
    return colorScheme.onSurface;
  }

  Color _backgroundColor(BuildContext context, {required bool active}) {
    final item = widget.item;
    final colorScheme = Theme.of(context).colorScheme;
    if (active && item.stateLayerColor != null) return item.stateLayerColor!;
    if (_selected) return VeloBrand.selection(Theme.of(context).brightness);
    if (active) return colorScheme.onSurface.withValues(alpha: 0.07);
    return Colors.transparent;
  }
}

class _AppMenuHeaderTile<T> extends StatelessWidget {
  final AppMenuHeader<T> entry;

  const _AppMenuHeaderTile({required this.entry});

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      fontWeight: FontWeight.w600,
      letterSpacing: 0.4,
      color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.62),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
      child: DefaultTextStyle.merge(
        style: style,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        child: entry.child ?? Text(entry.label!),
      ),
    );
  }
}

class _AppMenuPopup<T> extends StatelessWidget {
  final List<AppMenuEntry<T>> entries;
  final String title;
  final Offset? position;
  final Rect? anchorRect;
  final AppMenuAnchorAlignment anchorAlignment;
  final bool focusFirstItem;
  final Duration selectionDelay;

  const _AppMenuPopup({
    required this.entries,
    required this.title,
    required this.position,
    required this.anchorRect,
    required this.anchorAlignment,
    required this.focusFirstItem,
    required this.selectionDelay,
  });

  @override
  Widget build(BuildContext context) {
    return FocusScope(
      autofocus: false,
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: (node, event) {
          if (SelectKeyUpSuppressor.consumeIfSuppressed(event)) return KeyEventResult.handled;
          if (BackKeyUpSuppressor.consumeIfSuppressed(event)) return KeyEventResult.handled;
          if (event.logicalKey.isBackKey) return handleBackKeyAction(event, () => Navigator.pop(context));
          return KeyEventResult.ignored;
        },
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) {
            if ((event.buttons & kSecondaryMouseButton) != 0) Navigator.pop(context);
          },
          child: Stack(
            children: [
              Positioned.fill(
                child: IgnorePointer(
                  child: ListenableBuilder(
                    listenable: Listenable.merge([
                      FrostedGlassConfig.listenableOrNull(),
                      AppGlassController.initializationFailed,
                    ]),
                    builder: (context, child) =>
                        AppGlassController.qualityOf(context, role: GlassSurfaceRole.overlay) == null
                        ? child!
                        : BackdropFilter(filter: ImageFilter.blur(sigmaX: 5, sigmaY: 5), child: child),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
              Positioned.fill(
                child: CustomSingleChildLayout(
                  delegate: _AppMenuLayout(anchorRect, anchorAlignment, position, MediaQuery.paddingOf(context)),
                  child: _AppMenuSurface<T>(
                    entries: entries,
                    title: title,
                    focusFirstItem: focusFirstItem,
                    selectionDelay: selectionDelay,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// Measure wrapped labels, subtitles and custom entries at the final menu width
// before positioning the popup. Only the viewport limits its scroll height.
class _AppMenuLayout extends SingleChildLayoutDelegate {
  const _AppMenuLayout(this.anchor, this.alignment, this.position, this.padding);

  final Rect? anchor;
  final AppMenuAnchorAlignment alignment;
  final Offset? position;
  final EdgeInsets padding;

  Rect _viewport(Size size) => (padding + const EdgeInsets.all(16)).deflateRect(Offset.zero & size);

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final viewport = _viewport(constraints.biggest);
    final width = viewport.width.clamp(0.0, 286.0).toDouble();
    return BoxConstraints(minWidth: width, maxWidth: width, maxHeight: math.max(0, viewport.height));
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final viewport = _viewport(size);
    final center = viewport.center - childSize.center(Offset.zero);
    final trigger = anchor;
    final Offset candidate;
    if (trigger != null) {
      final below = trigger.bottom + 9;
      if (below + childSize.height > viewport.bottom) return center;
      final left = switch (alignment) {
        AppMenuAnchorAlignment.start => trigger.left,
        AppMenuAnchorAlignment.end => trigger.right - childSize.width,
        AppMenuAnchorAlignment.center => trigger.center.dx - childSize.width / 2,
      };
      candidate = Offset(left, below);
    } else {
      candidate = (position ?? viewport.center) - childSize.center(Offset.zero);
    }
    return Offset(
      candidate.dx.clamp(viewport.left, math.max(viewport.left, viewport.right - childSize.width)).toDouble(),
      candidate.dy.clamp(viewport.top, math.max(viewport.top, viewport.bottom - childSize.height)).toDouble(),
    );
  }

  @override
  bool shouldRelayout(_AppMenuLayout oldDelegate) =>
      anchor != oldDelegate.anchor ||
      alignment != oldDelegate.alignment ||
      position != oldDelegate.position ||
      padding != oldDelegate.padding;
}

class _AppMenuSurface<T> extends StatefulWidget {
  final String title;
  final List<AppMenuEntry<T>> entries;
  final bool focusFirstItem;
  final Duration selectionDelay;

  const _AppMenuSurface({
    required this.title,
    required this.entries,
    required this.focusFirstItem,
    required this.selectionDelay,
  });

  @override
  State<_AppMenuSurface<T>> createState() => _AppMenuSurfaceState<T>();
}

class _AppMenuSurfaceState<T> extends State<_AppMenuSurface<T>> {
  // Keep scroll, selection, and focus state when AppGlassSurface switches render paths.
  final _contentKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    return AppGlassSurface(
      readabilityScrim: true,
      radius: OverlayTokens.compactRadius,
      child: PrimaryScrollController.none(
        key: _contentKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 12, 12, 6),
                child: Row(
                  children: [
                    Expanded(child: Text(widget.title, style: Theme.of(context).textTheme.titleMedium)),
                    const SizedBox(width: 8),
                    AppDialogCloseButton(onPressed: () => Navigator.pop(context)),
                  ],
                ),
              ),
              AppMenuList<T>(
                entries: widget.entries,
                focusFirstItem: widget.focusFirstItem,
                selectionDelay: widget.selectionDelay,
                onSelected: (value) => Navigator.pop(context, value),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Color _destructiveMenuForeground(BuildContext context) {
  return Theme.of(context).colorScheme.brightness == Brightness.dark
      ? const Color(0xFFFF453A)
      : const Color(0xFFFF3B30);
}
