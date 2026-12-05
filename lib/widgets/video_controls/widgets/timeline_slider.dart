import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart' show DragStartBehavior;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../../danmaku/danmaku_heatmap.dart';
import '../../../focus/dpad_navigator.dart';
import '../../../media/media_source_info.dart';
import '../../../mpv/models.dart';
import '../../../i18n/strings.g.dart';
import '../../../focus/focusable_wrapper.dart';
import '../../../focus/input_mode_tracker.dart';
import '../../../theme/gapped_track_shape.dart';
import '../../../utils/platform_detector.dart';
import '../../../services/scrub_preview_source.dart';
import '../../../utils/formatters.dart';
import '../helpers/eager_horizontal_drag_recognizer.dart';
import '../helpers/render_geometry.dart';
import '../painters/buffer_range_painter.dart';
import 'player_focus_disc.dart';

/// Timeline slider with chapter markers for video playback
///
/// Displays a horizontal slider showing playback position and duration,
/// with optional chapter markers overlaid at their respective positions.
class TimelineSlider extends StatefulWidget {
  final Duration position;
  final Duration duration;
  final List<BufferRange> bufferRanges;
  final List<MediaChapter> chapters;
  final bool chaptersLoaded;
  final bool showChapterMarkersOnTimeline;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<Duration> onSeekEnd;
  final VoidCallback? onScrubStart;
  final VoidCallback? onScrubEnd;
  final DanmakuHeatmap? heatmap;
  final bool heatmapEnabled;
  final List<BufferRange> skipRanges;
  final String Function(int count)? heatmapCountLabel;
  final String? noHeatmapPeakLabel;

  /// Optional FocusNode for D-pad/keyboard navigation.
  final FocusNode? focusNode;

  /// Custom key event handler for focus navigation.
  final KeyEventResult Function(FocusNode, KeyEvent)? onKeyEvent;

  /// Called when focus changes.
  final ValueChanged<bool>? onFocusChange;

  /// Whether the slider is enabled for interaction.
  final bool enabled;

  /// Optional callback that returns a scrub-preview frame for a given timestamp.
  /// Plex returns [BytesScrubFrame] (BIF JPEG bytes); Jellyfin returns
  /// [SheetScrubFrame] (sprite-sheet URL + crop). The tooltip renders both.
  final ScrubFrame? Function(Duration time)? thumbnailDataBuilder;

  /// When true, show the preview thumbnail at the current playback position.
  /// Intended for sustained dpad/keyboard seeking where the decoder cannot
  /// keep up with accumulated seeks. Single presses should leave this false.
  final bool showKeyRepeatThumbnail;

  /// Minimum interactive height reserved below the optional heatmap band.
  final double minTapTargetHeight;

  /// Vertical alignment of the track inside its touch band (`-1` top .. `+1` bottom).
  final double trackVerticalAlignment;

  const TimelineSlider({
    super.key,
    required this.position,
    required this.duration,
    this.bufferRanges = const [],
    required this.chapters,
    required this.chaptersLoaded,
    this.showChapterMarkersOnTimeline = true,
    required this.onSeek,
    required this.onSeekEnd,
    this.onScrubStart,
    this.onScrubEnd,
    this.heatmap,
    this.heatmapEnabled = true,
    this.skipRanges = const [],
    this.heatmapCountLabel,
    this.noHeatmapPeakLabel,
    this.focusNode,
    this.onKeyEvent,
    this.onFocusChange,
    this.enabled = true,
    this.thumbnailDataBuilder,
    this.showKeyRepeatThumbnail = false,
    this.minTapTargetHeight = 48.0,
    this.trackVerticalAlignment = 0.0,
  });

  @override
  State<TimelineSlider> createState() => _TimelineSliderState();
}

class _TimelineSliderState extends State<TimelineSlider> {
  double? _mousePosition;
  double? _dragValue;
  int? _hoverTimeMs;
  int? _hoverLabelSecond;
  int? _hoverPixelBucket;
  ScrubFrame? _hoverFrame;
  Object? _hoverFrameKey;
  bool _isFocused = false;
  bool _scrubbing = false;
  int? _scrubPointer;
  String? _heatmapFeedback;
  Timer? _feedbackTimer;
  KeyEvent? _selectDown;
  static const _heatmapHeight = 12.0;

  bool get _showHeatmap => widget.heatmapEnabled && widget.heatmap?.hasData == true;

  // Must match the slider track inset: max(overlayRadius, thumbRadius)
  static const _sliderPadding = 0.0;

  static const _thumbWidth = 160.0;

  @override
  void dispose() {
    _feedbackTimer?.cancel();
    final wasScrubbing = _scrubbing;
    _scrubbing = false;
    _scrubPointer = null;
    if (wasScrubbing) widget.onScrubEnd?.call();
    super.dispose();
  }

  @override
  void didUpdateWidget(TimelineSlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.enabled && !widget.enabled && _scrubbing) {
      // The gestures map is only registered while enabled, so the swap
      // disposes the recognizer without firing onCancel; finalize after this
      // frame so the parent isn't notified mid-build.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _handleScrubEnd(cancelled: true);
      });
    }
  }

  void _handleScrubStart(DragStartDetails details, BuildContext sliderContext) {
    if (widget.duration.inMilliseconds <= 0) return;
    _feedbackTimer?.cancel();
    if (_heatmapFeedback != null) {
      setState(() => _heatmapFeedback = null);
    }
    _scrubbing = true;
    widget.onScrubStart?.call();
    _applyScrub(details.localPosition.dx, sliderContext);
  }

  void _handleScrubUpdate(DragUpdateDetails details, BuildContext sliderContext) {
    if (!_scrubbing) return;
    _applyScrub(details.localPosition.dx, sliderContext);
  }

  void _applyScrub(double dx, BuildContext sliderContext) {
    final durationMs = widget.duration.inMilliseconds;
    final trackWidth = renderBoxSizeOf(sliderContext).width - 2 * _sliderPadding;
    if (durationMs <= 0 || trackWidth <= 0) return;
    final fraction = ((dx - _sliderPadding) / trackWidth).clamp(0.0, 1.0);
    final value = fraction * durationMs;
    setState(() => _dragValue = value);
    widget.onSeek(Duration(milliseconds: value.round()));
  }

  void _handleScrubEnd({bool cancelled = false}) {
    if (!_scrubbing) return;
    _scrubbing = false;
    final value = _dragValue;
    setState(() => _dragValue = null);
    try {
      if (!cancelled && value != null) widget.onSeekEnd(Duration(milliseconds: value.round()));
    } finally {
      widget.onScrubEnd?.call();
    }
  }

  int _heatmapTime(double dx, double width) => ((dx / width).clamp(0.0, 1.0) * widget.duration.inMilliseconds).round();

  void _tapHeatmap(TapUpDetails details, double width) {
    if (width <= 0 || !_showHeatmap) return;
    final heatmap = widget.heatmap!;
    final time = _heatmapTime(details.localPosition.dx, width);
    final peak = heatmap.peakNear(time);
    widget.onSeekEnd(Duration(milliseconds: peak == null ? time : heatmap.bucketCenterMs(peak)));
  }

  void _showCount(LongPressStartDetails details, double width) {
    if (width <= 0 || !_showHeatmap) return;
    final heatmap = widget.heatmap!;
    final count = heatmap.counts[heatmap.bucketAt(_heatmapTime(details.localPosition.dx, width))];
    _feedbackTimer?.cancel();
    setState(() => _heatmapFeedback = widget.heatmapCountLabel?.call(count) ?? count.toString());
  }

  void _jumpToNearestPeak() {
    final heatmap = widget.heatmap;
    final peak = heatmap?.nearestPeak(widget.position.inMilliseconds);
    if (peak != null) {
      widget.onSeekEnd(Duration(milliseconds: heatmap!.bucketCenterMs(peak)));
    } else {
      setState(() => _heatmapFeedback = widget.noHeatmapPeakLabel);
      _feedbackTimer?.cancel();
      _feedbackTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) setState(() => _heatmapFeedback = null);
      });
    }
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;
    if (!widget.enabled) {
      if (key.isLeftKey || key.isRightKey || key.isSelectKey) return KeyEventResult.handled;
      if (!key.isUpKey && !key.isDownKey) return KeyEventResult.ignored;
    }
    if (widget.heatmapEnabled && widget.heatmap != null && key.isSelectKey) {
      if (event is KeyDownEvent) _selectDown = event;
      return KeyEventResult.ignored; // FocusableWrapper owns the one-shot hold.
    }
    return widget.onKeyEvent?.call(node, event) ?? KeyEventResult.ignored;
  }

  /// Discrete a11y step (VoiceOver/TalkBack swipe): a complete seek.
  void _semanticSeekBy(Duration delta) {
    final durationMs = widget.duration.inMilliseconds;
    if (durationMs <= 0) return;
    final base = _dragValue ?? widget.position.inMilliseconds.toDouble();
    final target = (base + delta.inMilliseconds).clamp(0.0, durationMs.toDouble());
    widget.onSeekEnd(Duration(milliseconds: target.round()));
  }

  // Keeps the visual Slider in its enabled style; real input goes through the
  // eager scrub recognizer above it.
  static void _noopSliderChanged(double _) {}

  Object? _scrubFrameKey(ScrubFrame? frame) {
    return switch (frame) {
      null => null,
      BytesScrubFrame(:final bytes) => bytes,
      SheetScrubFrame(:final sheet, :final tileColumn, :final tileRow, :final sheetColumns, :final sheetRows) =>
        Object.hash(sheet, tileColumn, tileRow, sheetColumns, sheetRows),
    };
  }

  void _clearHoverPosition() {
    if (_mousePosition == null && _hoverTimeMs == null && _hoverFrame == null) return;
    setState(() {
      _mousePosition = null;
      _hoverTimeMs = null;
      _hoverLabelSecond = null;
      _hoverPixelBucket = null;
      _hoverFrame = null;
      _hoverFrameKey = null;
    });
  }

  void _updateHoverPosition(double pixelX, double trackWidth, int durationMs) {
    if (durationMs <= 0 || trackWidth <= 0) {
      _clearHoverPosition();
      return;
    }

    final fraction = ((pixelX - _sliderPadding) / trackWidth).clamp(0.0, 1.0);
    final timeMs = (fraction * durationMs).round();
    final frame = widget.thumbnailDataBuilder?.call(Duration(milliseconds: timeMs));
    final frameKey = _scrubFrameKey(frame);
    final labelSecond = timeMs ~/ 1000;
    final pixelBucket = (pixelX / 4).round();

    if (_mousePosition != null &&
        _hoverLabelSecond == labelSecond &&
        _hoverPixelBucket == pixelBucket &&
        _hoverFrameKey == frameKey) {
      return;
    }

    setState(() {
      _mousePosition = pixelX;
      _hoverTimeMs = timeMs;
      _hoverLabelSecond = labelSecond;
      _hoverPixelBucket = pixelBucket;
      _hoverFrame = frame;
      _hoverFrameKey = frameKey;
    });
  }

  Widget? _buildActiveTooltip(double sliderWidth, int durationMs, double displayValue, Duration displayPosition) {
    if (durationMs <= 0 || sliderWidth <= 0) return null;

    final trackWidth = sliderWidth - 2 * _sliderPadding;
    if (_dragValue != null) {
      final fraction = (displayValue / durationMs).clamp(0.0, 1.0);
      final px = _sliderPadding + fraction * trackWidth;
      return _buildTooltip(sliderWidth, px, displayPosition);
    }

    if (_mousePosition != null) {
      final time = Duration(milliseconds: _hoverTimeMs ?? 0);
      return _buildTooltip(sliderWidth, _mousePosition!, time, frame: _hoverFrame);
    }

    if (widget.showKeyRepeatThumbnail && widget.thumbnailDataBuilder != null) {
      final fraction = (displayValue / durationMs).clamp(0.0, 1.0);
      final px = _sliderPadding + fraction * trackWidth;
      return _buildTooltip(sliderWidth, px, displayPosition);
    }

    return null;
  }

  Widget _buildTooltip(double sliderWidth, double pixelX, Duration time, {ScrubFrame? frame}) {
    final resolvedFrame = frame ?? widget.thumbnailDataBuilder?.call(time);
    final hasThumbnail = resolvedFrame != null;

    final tooltipWidth = hasThumbnail ? _thumbWidth : 64.0;
    final tooltipHeight = hasThumbnail ? _thumbWidth / resolvedFrame.aspectRatio : 26.0;
    final tooltipTop = -(tooltipHeight + 2.0);

    // Center tooltip on cursor, clamped so it stays within the slider bounds
    final left = (pixelX - tooltipWidth / 2).clamp(0.0, (sliderWidth - tooltipWidth).clamp(0.0, double.infinity));

    final timeLabel = Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        borderRadius: const BorderRadius.all(Radius.circular(20)),
      ),
      child: Text(
        formatDurationTimestamp(time),
        style: const TextStyle(
          color: Colors.white,
          fontSize: 12,
          height: 1.0,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
    );

    return Positioned(
      left: left,
      top: tooltipTop,
      child: IgnorePointer(
        child: hasThumbnail
            ? Container(
                width: tooltipWidth,
                height: tooltipHeight,
                decoration: BoxDecoration(
                  color: Colors.black,
                  borderRadius: const BorderRadius.all(Radius.circular(6)),
                  boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.5), blurRadius: 8, spreadRadius: 1)],
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    _ScrubFrameView(frame: resolvedFrame),
                    Positioned(bottom: 4, left: 0, right: 0, child: Center(child: timeLabel)),
                  ],
                ),
              )
            : timeLabel,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final durationMs = widget.duration.inMilliseconds;
    final max = durationMs > 0 ? durationMs.toDouble() : 0.0;
    final displayValue = max > 0
        ? (_dragValue ?? widget.position.inMilliseconds.toDouble()).clamp(0.0, max).toDouble()
        : 0.0;
    final displayPosition = Duration(milliseconds: displayValue.toInt());
    final hasTooltip =
        durationMs > 0 &&
        (_dragValue != null ||
            _mousePosition != null ||
            (widget.showKeyRepeatThumbnail && widget.thumbnailDataBuilder != null));
    final isKeyboardMode = InputModeTracker.isKeyboardMode(context);
    final showFocus = _isFocused && isKeyboardMode;
    final expanded = widget.enabled && durationMs > 0 && (showFocus || _dragValue != null || _mousePosition != null);
    final targetTrackHeight = expanded ? 8.0 : 3.0;

    // Keep the track recognizer mounted: curve gestures never claim a scrub.
    Widget slider = TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 3.0, end: targetTrackHeight),
      duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : const Duration(milliseconds: 120),
      builder: (context, trackHeight, _) => LayoutBuilder(
        builder: (context, constraints) {
          final heatHeight = _showHeatmap ? _heatmapHeight : 0.0;
          final sliderBoxHeight = constraints.hasBoundedHeight
              ? (constraints.maxHeight - heatHeight).clamp(0.0, double.infinity)
              : widget.minTapTargetHeight;
          final minCenter = trackHeight / 2;
          final maxCenter = math.max(minCenter, sliderBoxHeight - minCenter);
          final centerOffset = (sliderBoxHeight * ((widget.trackVerticalAlignment + 1.0) / 2.0)).clamp(
            minCenter,
            maxCenter,
          );
          final trackTopLocal = centerOffset - trackHeight / 2;
          final heatmapBounds = _showHeatmap && durationMs > 0
              ? BufferRangePainter.heatmapVerticalBounds(heatHeight + trackTopLocal)
              : null;
          final idleThumbRadius = widget.enabled && durationMs > 0 ? 4.5 : 0.0;
          final activeThumbRadius = expanded ? 7.0 : idleThumbRadius;
          return Builder(
            builder: (sliderContext) => Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.center,
              children: [
                Positioned.fill(
                  child: IgnorePointer(
                    child: CustomPaint(
                      painter: BufferRangePainter(
                        trackHeight: trackHeight,
                        ranges: widget.bufferRanges,
                        duration: widget.duration,
                        chapters: widget.chaptersLoaded && widget.showChapterMarkersOnTimeline
                            ? widget.chapters
                            : const [],
                        heatmap: widget.heatmap,
                        heatmapEnabled: widget.heatmapEnabled,
                        heatmapHeight: heatHeight,
                        skipRanges: widget.skipRanges,
                        trackVerticalAlignment: widget.trackVerticalAlignment,
                      ),
                    ),
                  ),
                ),
                if (showFocus && PlatformDetector.isTV())
                  Positioned(
                    left: 0,
                    right: 0,
                    top: heatHeight + trackTopLocal - 2,
                    height: trackHeight + 4,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.white, width: 2),
                          borderRadius: BorderRadius.circular(trackHeight),
                        ),
                      ),
                    ),
                  ),
                Padding(
                  padding: EdgeInsets.only(top: heatHeight),
                  child: RawGestureDetector(
                    behavior: HitTestBehavior.opaque,
                    excludeFromSemantics: true,
                    gestures: widget.enabled
                        ? <Type, GestureRecognizerFactory>{
                            EagerHorizontalDragGestureRecognizer:
                                GestureRecognizerFactoryWithHandlers<EagerHorizontalDragGestureRecognizer>(
                                  () =>
                                      EagerHorizontalDragGestureRecognizer(debugOwner: this)
                                        ..dragStartBehavior = DragStartBehavior.down,
                                  (instance) {
                                    instance.onStart = (details) => _handleScrubStart(details, sliderContext);
                                    instance.onUpdate = (details) => _handleScrubUpdate(details, sliderContext);
                                    instance.onEnd = (_) => _handleScrubEnd();
                                    instance.onCancel = () => _handleScrubEnd(cancelled: true);
                                  },
                                ),
                          }
                        : const <Type, GestureRecognizerFactory>{},
                    child: Semantics(
                      label: t.videoControls.timelineSlider,
                      slider: true,
                      value: formatDurationTimestamp(displayPosition),
                      increasedValue: formatDurationTimestamp(
                        Duration(milliseconds: (displayValue + 10000).clamp(0.0, max).round()),
                      ),
                      decreasedValue: formatDurationTimestamp(
                        Duration(milliseconds: (displayValue - 10000).clamp(0.0, max).round()),
                      ),
                      enabled: widget.enabled,
                      onIncrease: widget.enabled && durationMs > 0
                          ? () => _semanticSeekBy(const Duration(seconds: 10))
                          : null,
                      onDecrease: widget.enabled && durationMs > 0
                          ? () => _semanticSeekBy(const Duration(seconds: -10))
                          : null,
                      child: ExcludeSemantics(
                        child: IgnorePointer(
                          child: SizedBox(
                            height: sliderBoxHeight,
                            child: Stack(
                              clipBehavior: Clip.none,
                              children: [
                                Positioned(
                                  left: 0,
                                  right: 0,
                                  top: trackTopLocal,
                                  height: trackHeight,
                                  child: Theme(
                                    data: Theme.of(
                                      context,
                                    ).copyWith(materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
                                    child: SliderTheme(
                                      data: SliderTheme.of(context).copyWith(
                                        trackHeight: trackHeight,
                                        trackShape: const GappedTrackShape(),
                                        trackGap: 0,
                                        padding: .zero,
                                        overlayShape: const RoundSliderOverlayShape(overlayRadius: 0),
                                        tickMarkShape: SliderTickMarkShape.noTickMark,
                                        thumbShape: showFocus
                                            ? const _FocusKnobThumbShape()
                                            : _PointerKnobThumbShape(
                                                radius: activeThumbRadius,
                                                haloRadius: _dragValue != null ? 13.0 : 0.0,
                                              ),
                                        thumbSize: const WidgetStatePropertyAll(Size.zero),
                                      ),
                                      child: Slider(
                                        value: displayValue,
                                        min: 0.0,
                                        max: max,
                                        onChanged: _noopSliderChanged,
                                        activeColor: Colors.white,
                                        inactiveColor: Colors.transparent,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  top: heatmapBounds?.top ?? 0,
                  height: heatmapBounds == null ? 0 : heatmapBounds.bottom - heatmapBounds.top,
                  child: GestureDetector(
                    key: const ValueKey('timeline-heatmap-region'),
                    behavior: HitTestBehavior.opaque,
                    dragStartBehavior: DragStartBehavior.down,
                    excludeFromSemantics: true,
                    onTapUp: widget.enabled && _showHeatmap
                        ? (details) => _tapHeatmap(details, constraints.maxWidth)
                        : null,
                    onLongPressStart: widget.enabled && _showHeatmap
                        ? (details) => _showCount(details, constraints.maxWidth)
                        : null,
                    onLongPressEnd: (_) => setState(() => _heatmapFeedback = null),
                    onHorizontalDragStart: widget.enabled && _showHeatmap
                        ? (details) => _handleScrubStart(details, sliderContext)
                        : null,
                    onHorizontalDragUpdate: widget.enabled && _showHeatmap
                        ? (details) => _handleScrubUpdate(details, sliderContext)
                        : null,
                    onHorizontalDragEnd: widget.enabled && _showHeatmap ? (_) => _handleScrubEnd() : null,
                    onHorizontalDragCancel: widget.enabled && _showHeatmap
                        ? () => _handleScrubEnd(cancelled: true)
                        : null,
                  ),
                ),
                Positioned.fill(
                  child: IgnorePointer(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final tooltip = hasTooltip && _heatmapFeedback == null
                            ? _buildActiveTooltip(constraints.maxWidth, durationMs, displayValue, displayPosition)
                            : null;
                        return Stack(clipBehavior: Clip.none, children: [?tooltip]);
                      },
                    ),
                  ),
                ),
                if (_heatmapFeedback != null)
                  Positioned(
                    left: 0,
                    right: 0,
                    top: -40,
                    child: IgnorePointer(
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: .8),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(_heatmapFeedback!, maxLines: 2, textAlign: TextAlign.center),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );

    // Wrap with FocusableWrapper when focusNode is provided
    if (widget.focusNode != null) {
      slider = FocusableWrapper(
        focusNode: widget.focusNode,
        onKeyEvent: _handleKeyEvent,
        enableLongPress: widget.enabled && widget.heatmapEnabled && widget.heatmap != null,
        onLongPress: widget.enabled && widget.heatmapEnabled && widget.heatmap != null ? _jumpToNearestPeak : null,
        onSelect: widget.enabled && widget.heatmapEnabled && widget.heatmap != null
            ? () {
                final event = _selectDown;
                if (event != null) widget.onKeyEvent?.call(widget.focusNode!, event);
                _selectDown = null;
              }
            : null,
        onFocusChange: (hasFocus) {
          setState(() => _isFocused = hasFocus);
          widget.onFocusChange?.call(hasFocus);
        },
        borderRadius: 8,
        autoScroll: false,
        disableScale: true,
        focusColor: Colors.transparent,
        descendantsAreFocusable: false,
        child: slider,
      );
    }

    return Builder(
      builder: (context) => MouseRegion(
        cursor: widget.enabled ? SystemMouseCursors.click : MouseCursor.defer,
        onHover: (event) {
          final trackWidth = renderBoxSizeOf(context).width - 2 * _sliderPadding;
          _updateHoverPosition(event.localPosition.dx, trackWidth, durationMs);
        },
        onExit: (_) => _clearHoverPosition(),
        child: Listener(
          // DragGestureRecognizer reports pointer cancellation through onEnd
          // after accepting a drag. Clear the scrub before that callback runs.
          onPointerDown: (event) => _scrubPointer ??= event.pointer,
          onPointerUp: (event) {
            if (_scrubPointer == event.pointer) _scrubPointer = null;
          },
          onPointerCancel: (event) {
            if (_scrubPointer != event.pointer) return;
            _scrubPointer = null;
            _handleScrubEnd(cancelled: true);
          },
          child: slider,
        ),
      ),
    );
  }
}

class _ScrubFrameView extends StatelessWidget {
  final ScrubFrame frame;
  const _ScrubFrameView({required this.frame});

  int? _cacheDimension(double logicalSize, double devicePixelRatio) {
    if (!logicalSize.isFinite || logicalSize <= 0) return null;
    return (logicalSize * devicePixelRatio).round().clamp(1, 8192).toInt();
  }

  @override
  Widget build(BuildContext context) {
    final f = frame;
    switch (f) {
      case BytesScrubFrame():
        return LayoutBuilder(
          builder: (context, constraints) {
            final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
            return Image.memory(
              f.bytes,
              fit: BoxFit.cover,
              gaplessPlayback: true,
              cacheWidth: _cacheDimension(constraints.maxWidth, devicePixelRatio),
              cacheHeight: _cacheDimension(constraints.maxHeight, devicePixelRatio),
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            );
          },
        );
      case SheetScrubFrame():
        // The parent tooltip box matches the source tile aspect (see
        // `tooltipHeight = tooltipWidth / frame.aspectRatio` above), so each
        // source tile maps 1:1 to the box without distortion or cropping.
        return LayoutBuilder(
          builder: (context, constraints) {
            final tileW = constraints.maxWidth;
            final tileH = constraints.maxHeight;
            final sheetW = tileW * f.sheetColumns;
            final sheetH = tileH * f.sheetRows;
            final devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
            final sheet = ResizeImage.resizeIfNeeded(
              _cacheDimension(sheetW, devicePixelRatio),
              _cacheDimension(sheetH, devicePixelRatio),
              f.sheet,
            );
            return ClipRect(
              child: OverflowBox(
                maxWidth: sheetW,
                maxHeight: sheetH,
                alignment: .topLeft,
                child: Transform.translate(
                  offset: Offset(-f.tileColumn * tileW, -f.tileRow * tileH),
                  child: Image(
                    image: sheet,
                    width: sheetW,
                    height: sheetH,
                    fit: BoxFit.fill,
                    gaplessPlayback: true,
                    errorBuilder: (_, _, _) => const SizedBox.shrink(),
                  ),
                ),
              ),
            );
          },
        );
    }
  }
}

/// Zero preferred extent keeps painted knobs from shrinking the seek track.
/// Pointer coordinates and visual progress use the same full-width geometry.
class _PointerKnobThumbShape extends SliderComponentShape {
  const _PointerKnobThumbShape({required this.radius, this.haloRadius = 0.0});
  final double radius;
  final double haloRadius;

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => Size.zero;

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) {
    if (radius <= 0) return;
    final canvas = context.canvas;
    if (haloRadius > radius) {
      canvas.drawCircle(center, haloRadius, Paint()..color = Colors.white.withValues(alpha: 0.24));
    }
    canvas.drawCircle(
      center,
      radius + 1.0,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.28)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2.0),
    );
    canvas.drawCircle(center, radius, Paint()..color = Colors.white);
  }
}

class _FocusKnobThumbShape extends SliderComponentShape {
  const _FocusKnobThumbShape();

  @override
  Size getPreferredSize(bool isEnabled, bool isDiscrete) => const Size.fromRadius(playerFocusKnobRadius);

  @override
  void paint(
    PaintingContext context,
    Offset center, {
    required Animation<double> activationAnimation,
    required Animation<double> enableAnimation,
    required bool isDiscrete,
    required TextPainter labelPainter,
    required RenderBox parentBox,
    required SliderThemeData sliderTheme,
    required TextDirection textDirection,
    required double value,
    required double textScaleFactor,
    required Size sizeWithOverflow,
  }) => paintPlayerFocusKnob(context.canvas, center);
}
