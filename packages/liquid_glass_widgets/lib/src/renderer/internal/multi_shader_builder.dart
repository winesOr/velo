// ignore_for_file: public_member_api_docs

import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../shaders.dart';

/// A callback used by [MultiShaderBuilder].
typedef MultiShaderBuilderCallback = Widget Function(
  BuildContext context,
  List<ui.FragmentShader> shaders,
  Widget? child,
);

/// A callback used by [ShaderBuilder].
typedef ShaderBuilderCallback = Widget Function(
  BuildContext context,
  ui.FragmentShader shader,
  Widget? child,
);

/// A widget that loads and caches a single [ui.FragmentProgram] based on an [assetKey].
class ShaderBuilder extends StatelessWidget {
  /// Create a new [ShaderBuilder].
  const ShaderBuilder(
    this.builder, {
    required this.assetKey,
    super.key,
    this.child,
    this.fallbackBuilder,
  });

  /// The asset key used to lookup the shader.
  final String assetKey;

  /// The child widget to pass through to the [builder], optional.
  final Widget? child;

  /// The builder that provides access to the [ui.FragmentShader].
  final ShaderBuilderCallback builder;
  final TransitionBuilder? fallbackBuilder;

  @override
  Widget build(BuildContext context) {
    return MultiShaderBuilder(
      (context, shaders, child) => builder(context, shaders.first, child),
      assetKeys: [assetKey],
      fallbackBuilder: fallbackBuilder,
      child: child,
    );
  }
}

/// A widget that loads and caches [ui.FragmentProgram]s based on asset keys.
///
/// Usage of this widget avoids the need for a user authored stateful widget
/// for managing the lifecycle of loading shaders. Once shaders are cached,
/// subsequent usages of them via a [MultiShaderBuilder] will always be
/// available synchronously. These shaders can also be precached imperatively
/// with [MultiShaderBuilder.precacheShader].
///
/// If the shaders are not yet loaded, the provided child widget or a [SizedBox]
/// is returned instead of invoking the builder callback.
///
/// Example: providing access to [ui.FragmentShader] instances.
///
/// ```dart
/// Widget build(BuildContext context) {
///  return ShaderBuilder(
///    builder: (BuildContext context, List<ui.FragmentShader> shaders, Widget?
/// child) {
///      return WidgetThatUsesFragmentShaders(
///        shaders: shaders,
///        child: child,
///      );
///    },
///    assetKeys: ['shader1.frag', 'shader2.frag'],
///    child: Text('Hello, Shaders'),
///  );
/// }
/// ```
class MultiShaderBuilder extends StatefulWidget {
  /// Create a new [MultiShaderBuilder].
  const MultiShaderBuilder(
    this.builder, {
    required this.assetKeys,
    super.key,
    this.child,
    this.fallbackBuilder,
  });

  /// The asset keys used to lookup shaders.
  final List<String> assetKeys;

  /// The child widget to pass through to the [builder], optional.
  final Widget? child;

  /// The builder that provides access to [ui.FragmentShader]s.
  final MultiShaderBuilderCallback builder;
  final TransitionBuilder? fallbackBuilder;

  static final _shaderCache = <String, ui.FragmentProgram>{};
  static final _pendingLoads = <String, Future<ui.FragmentProgram>>{};

  @override
  State<StatefulWidget> createState() {
    return _MultiShaderBuilderState();
  }

  /// Precache a [ui.FragmentProgram] based on its [assetKey].
  ///
  /// When this future has completed, any newly created [MultiShaderBuilder]s
  /// that reference this asset will be guaranteed to immediately have access to
  /// the shader.
  static Future<void> precacheShader(String assetKey) async {
    if (_shaderCache.containsKey(assetKey)) return;
    final load = _pendingLoads.putIfAbsent(
      assetKey,
      () => ShaderKeys.loadProgram(assetKey),
    );
    try {
      _shaderCache[assetKey] = await load;
    } finally {
      if (identical(_pendingLoads[assetKey], load)) {
        unawaited(_pendingLoads.remove(assetKey));
      }
    }
  }

  /// Precache multiple [ui.FragmentProgram]s based on their [assetKeys].
  ///
  /// When this future has completed, any newly created [MultiShaderBuilder]s
  /// that reference these assets will be guaranteed to immediately have access
  /// to the shaders.
  static Future<void> precacheShaders(List<String> assetKeys) {
    return Future.wait(
      assetKeys.map(precacheShader),
    );
  }

  /// Returns the cached [ui.FragmentProgram] for [assetKey], or `null` if it
  /// has not been precached yet.
  ///
  /// This is an internal accessor used by the pipeline warm-up path in
  /// [LiquidGlassWidgets.initialize] to reuse already-compiled program objects
  /// rather than loading them a second time from the asset bundle.
  ///
  /// Must only be called after [precacheShaders] has completed for the
  /// requested [assetKey].
  static ui.FragmentProgram? cachedProgram(String assetKey) =>
      _shaderCache[assetKey];
}

class _MultiShaderBuilderState extends State<MultiShaderBuilder> {
  final Map<String, ui.FragmentShader> _shaders = {};
  final _loadingKeys = <String>{};
  final _retiredShaders = <ui.FragmentShader>[];

  @override
  void initState() {
    super.initState();
    _updateShaders();
  }

  @override
  void didUpdateWidget(covariant MultiShaderBuilder oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!listEquals(oldWidget.assetKeys, widget.assetKeys)) _updateShaders();
  }

  void _updateShaders() {
    final wanted = widget.assetKeys.toSet();
    final wasEmpty = _retiredShaders.isEmpty;
    _shaders.removeWhere((key, shader) {
      if (wanted.contains(key)) return false;
      _retiredShaders.add(shader);
      return true;
    });
    if (wasEmpty && _retiredShaders.isNotEmpty) {
      // Let the descendants update or detach their render objects first.
      WidgetsBinding.instance.addPostFrameCallback((_) => _disposeRetired());
    }

    for (final key in wanted) {
      if (_shaders.containsKey(key)) continue;
      final program = MultiShaderBuilder.cachedProgram(key);
      if (program != null) {
        _shaders[key] = program.fragmentShader();
      } else if (_loadingKeys.add(key)) {
        unawaited(_loadShader(key));
      }
    }
  }

  Future<void> _loadShader(String key) async {
    try {
      await MultiShaderBuilder.precacheShader(key);
      if (!mounted ||
          !widget.assetKeys.contains(key) ||
          _shaders.containsKey(key)) {
        return;
      }
      final shader = MultiShaderBuilder.cachedProgram(key)!.fragmentShader();
      setState(() => _shaders[key] = shader);
    } catch (error) {
      if (mounted && widget.assetKeys.contains(key)) {
        debugPrint('[LiquidGlass] Shader $key unavailable: $error');
      }
    } finally {
      _loadingKeys.remove(key);
    }
  }

  void _disposeRetired() {
    for (final shader in _retiredShaders) {
      shader.dispose();
    }
    _retiredShaders.clear();
  }

  @override
  void dispose() {
    _retiredShaders.addAll(_shaders.values);
    _shaders.clear();
    _disposeRetired();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.assetKeys.every(_shaders.containsKey)) {
      return widget.fallbackBuilder?.call(context, widget.child) ??
          widget.child ??
          const SizedBox.shrink();
    }

    // Build shader list in the same order as assetKeys
    final shaders = widget.assetKeys.map((key) => _shaders[key]!).toList();

    return widget.builder(context, shaders, widget.child);
  }
}
