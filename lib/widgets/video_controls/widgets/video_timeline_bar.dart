import 'package:flutter/material.dart';

import '../../../danmaku/danmaku_heatmap.dart';
import '../../../danmaku/danmaku_session.dart';
import '../../../i18n/strings.g.dart';
import '../../../mpv/mpv.dart';
import '../../../media/media_source_info.dart';
import '../../../services/scrub_preview_source.dart';
import '../../../utils/formatters.dart';
import '../../../utils/platform_detector.dart';
import 'timeline_slider.dart';

/// Encapsulates the StreamBuilder stack for video timeline with timestamps.
///
/// This widget listens to player position and duration streams, and displays
/// a timeline slider with formatted timestamps. Supports both horizontal
/// layout (timestamps beside slider) and TV layout (timestamps above slider).
class VideoTimelineBar extends StatelessWidget {
  final Player player;
  final List<MediaChapter> chapters;
  final bool chaptersLoaded;
  final List<BufferRange> skipRanges;
  final bool showChapterMarkersOnTimeline;
  final ValueChanged<Duration> onSeek;
  final ValueChanged<Duration> onSeekEnd;
  final VoidCallback? onScrubStart;
  final VoidCallback? onScrubEnd;

  /// Desktop timestamps retain remaining time; touch uses total duration.
  /// TV always puts timestamps above the track.
  final bool horizontalLayout;

  /// Optional FocusNode for D-pad/keyboard navigation.
  final FocusNode? focusNode;

  /// Custom key event handler for focus navigation.
  final KeyEventResult Function(FocusNode, KeyEvent)? onKeyEvent;

  /// Called when focus changes.
  final ValueChanged<bool>? onFocusChange;

  final bool enabled;

  /// Optional callback that returns thumbnail image bytes for a given timestamp.
  final ScrubFrame? Function(Duration time)? thumbnailDataBuilder;

  /// When true, show the preview thumbnail at the current playback position
  /// (used during sustained dpad/keyboard key-repeat seeking).
  final bool showKeyRepeatThumbnail;

  /// Optional UI-only position used while a remote/keyboard seek is pending.
  final Duration? previewPosition;

  /// Mobile touch bottom-bar preset: places the visual track lower inside a
  /// 44dp top-biased touch band so the gap above the transport row stays tight.
  final bool compactTouchLayout;

  const VideoTimelineBar({
    super.key,
    required this.player,
    required this.chapters,
    required this.chaptersLoaded,
    this.skipRanges = const [],
    this.showChapterMarkersOnTimeline = true,
    required this.onSeek,
    required this.onSeekEnd,
    this.onScrubStart,
    this.onScrubEnd,
    this.horizontalLayout = true,
    this.focusNode,
    this.onKeyEvent,
    this.onFocusChange,
    this.enabled = true,
    this.thumbnailDataBuilder,
    this.showKeyRepeatThumbnail = false,
    this.previewPosition,
    this.compactTouchLayout = false,
  });

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Duration>(
      stream: player.streams.position,
      initialData: player.state.position,
      builder: (context, positionSnapshot) {
        return StreamBuilder<Duration>(
          stream: player.streams.duration,
          initialData: player.state.duration,
          builder: (context, durationSnapshot) {
            return StreamBuilder<List<BufferRange>>(
              stream: player.streams.bufferRanges,
              initialData: player.state.bufferRanges,
              builder: (context, bufferRangesSnapshot) {
                final rawPosition = positionSnapshot.data ?? Duration.zero;
                final duration = durationSnapshot.data ?? Duration.zero;
                final position = previewPosition == null ? rawPosition : clampDuration(previewPosition!, duration);
                final bufferRanges = bufferRangesSnapshot.data ?? const [];
                final remaining = position - duration; // We want this to be negative

                return RepaintBoundary(
                  child: PlatformDetector.isTV()
                      ? _buildTvLayout(position, duration, bufferRanges)
                      : _buildHorizontalLayout(
                          position,
                          duration,
                          horizontalLayout ? remaining : duration,
                          bufferRanges,
                        ),
                );
              },
            );
          },
        );
      },
    );
  }

  static Duration clampDuration(Duration position, Duration duration) {
    if (position.isNegative) return Duration.zero;
    if (duration > Duration.zero && position > duration) return duration;
    return position;
  }

  Widget _buildHorizontalLayout(
    Duration position,
    Duration duration,
    Duration remaining,
    List<BufferRange> bufferRanges,
  ) {
    Widget timestamp(Duration time) {
      final text = _buildTimestamp(time);
      return compactTouchLayout ? Padding(padding: const EdgeInsets.only(bottom: 4), child: text) : text;
    }

    return Row(
      crossAxisAlignment: compactTouchLayout ? CrossAxisAlignment.end : CrossAxisAlignment.center,
      children: [
        timestamp(position),
        const SizedBox(width: 12),
        Expanded(child: _buildSlider(position, duration, bufferRanges)),
        const SizedBox(width: 12),
        timestamp(remaining),
      ],
    );
  }

  Widget _buildTvLayout(Duration position, Duration duration, List<BufferRange> bufferRanges) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [_buildTimestamp(position), _buildTimestamp(duration)],
        ),
        _buildSlider(position, duration, bufferRanges),
      ],
    );
  }

  static const _timestampStyle = TextStyle(
    color: Colors.white,
    fontSize: 14,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const _compactTimestampStyle = TextStyle(
    color: Colors.white,
    fontSize: 13,
    height: 1.2,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  Widget _buildTimestamp(Duration time) {
    return Text(formatDurationTimestamp(time), style: compactTouchLayout ? _compactTimestampStyle : _timestampStyle);
  }

  Widget _buildSlider(Duration position, Duration duration, List<BufferRange> bufferRanges) {
    return _DanmakuTimeline(
      duration: duration,
      builder: (heatmap, heatmapEnabled) => TimelineSlider(
        heatmap: heatmap,
        heatmapEnabled: heatmapEnabled,
        heatmapCountLabel: (count) => t.danmaku.commentsAtTime(count: count),
        noHeatmapPeakLabel: t.danmaku.noHeatmapPeak,
        skipRanges: skipRanges,
        position: position,
        duration: duration,
        bufferRanges: bufferRanges,
        chapters: chapters,
        chaptersLoaded: chaptersLoaded,
        showChapterMarkersOnTimeline: showChapterMarkersOnTimeline,
        onSeek: onSeek,
        onSeekEnd: onSeekEnd,
        onScrubStart: onScrubStart,
        onScrubEnd: onScrubEnd,
        focusNode: focusNode,
        onKeyEvent: onKeyEvent,
        onFocusChange: onFocusChange,
        enabled: enabled,
        thumbnailDataBuilder: thumbnailDataBuilder,
        showKeyRepeatThumbnail: showKeyRepeatThumbnail,
        minTapTargetHeight: compactTouchLayout ? 44.0 : 48.0,
        trackVerticalAlignment: compactTouchLayout ? 0.45 : 0.0,
      ),
    );
  }
}

class _DanmakuTimeline extends StatefulWidget {
  const _DanmakuTimeline({required this.duration, required this.builder});

  final Duration duration;
  final Widget Function(DanmakuHeatmap?, bool) builder;

  @override
  State<_DanmakuTimeline> createState() => _DanmakuTimelineState();
}

class _DanmakuTimelineState extends State<_DanmakuTimeline> {
  final _cache = DanmakuHeatmapCache();

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: DanmakuSession.instance,
    builder: (context, _) {
      final session = DanmakuSession.instance;
      final enabled = session.heatmapEnabled;
      final heatmap = enabled
          ? _cache.resolve(
              comments: session.comments,
              itemKey: session.mediaContext?.identity,
              dataVersion: session.dataVersion,
              durationMs: widget.duration.inMilliseconds,
            )
          : null;
      return widget.builder(heatmap, enabled);
    },
  );
}
