import 'dart:convert';
import 'dart:math' as math;

import 'media_item.dart';
import 'media_kind.dart';
import 'media_source_info.dart';

enum SkipOverrideMode { inherit, disabled, custom }

class SkipSegmentOverride {
  const SkipSegmentOverride.inherit() : this._(SkipOverrideMode.inherit);
  const SkipSegmentOverride.disabled() : this._(SkipOverrideMode.disabled);
  const SkipSegmentOverride.seconds(int seconds) : this._(SkipOverrideMode.custom, seconds: seconds);
  const SkipSegmentOverride.range({int? startMs, int? endMs})
    : this._(SkipOverrideMode.custom, startMs: startMs, endMs: endMs);

  const SkipSegmentOverride._(this.mode, {this.seconds, this.startMs, this.endMs});

  final SkipOverrideMode mode;
  final int? seconds;
  final int? startMs;
  final int? endMs;

  Map<String, Object> toJson() => {'mode': mode.name, 'seconds': ?seconds, 'startMs': ?startMs, 'endMs': ?endMs};

  static SkipSegmentOverride fromJson(Object? raw) {
    if (raw is! Map) return const SkipSegmentOverride.inherit();
    if (raw['mode'] == 'disabled') return const SkipSegmentOverride.disabled();
    if (raw['mode'] != 'custom') return const SkipSegmentOverride.inherit();
    final seconds = raw['seconds'];
    final start = raw['startMs'];
    final end = raw['endMs'];
    if (seconds is int && seconds > 0 && seconds <= 2147483 && start == null && end == null) {
      return SkipSegmentOverride.seconds(seconds);
    }
    if (seconds == null &&
        (start != null || end != null) &&
        (start == null || (start is int && start >= 0)) &&
        (end == null || (end is int && end > 0)) &&
        (start is! int || end is! int || end > start)) {
      return SkipSegmentOverride.range(startMs: start as int?, endMs: end as int?);
    }
    return const SkipSegmentOverride.inherit();
  }

  MediaMarker? toMarker({required int id, required String type, required String source, required int? durationMs}) {
    if (mode != SkipOverrideMode.custom) return null;
    final duration = durationMs != null && durationMs > 0 ? durationMs : null;
    final length = seconds;
    final (int? start, int? end) = switch (type) {
      'intro' => (startMs ?? 0, endMs ?? (length != null && length > 0 ? (startMs ?? 0) + length * 1000 : null)),
      'credits' => (
        startMs ?? (duration != null && length != null && length > 0 ? duration - length * 1000 : null),
        endMs ?? duration,
      ),
      _ => (null, null),
    };
    if (start == null || end == null) return null;
    final clippedStart = math.max(0, start);
    final clippedEnd = duration == null ? end : math.min(duration, end);
    if (clippedEnd <= clippedStart) return null;
    return MediaMarker(id: id, type: type, startTimeOffset: clippedStart, endTimeOffset: clippedEnd, source: source);
  }
}

class ScopedSkipOverride {
  const ScopedSkipOverride({
    this.intro = const SkipSegmentOverride.inherit(),
    this.credits = const SkipSegmentOverride.inherit(),
  });

  final SkipSegmentOverride intro;
  final SkipSegmentOverride credits;

  bool get isEmpty => intro.mode == SkipOverrideMode.inherit && credits.mode == SkipOverrideMode.inherit;

  ScopedSkipOverride copyWith({SkipSegmentOverride? intro, SkipSegmentOverride? credits}) =>
      ScopedSkipOverride(intro: intro ?? this.intro, credits: credits ?? this.credits);

  Map<String, Object> toJson() => {'intro': intro.toJson(), 'credits': credits.toJson()};

  static ScopedSkipOverride fromJson(Object? raw) => raw is Map
      ? ScopedSkipOverride(
          intro: SkipSegmentOverride.fromJson(raw['intro']),
          credits: SkipSegmentOverride.fromJson(raw['credits']),
        )
      : const ScopedSkipOverride();
}

class SkipOverridesStore {
  const SkipOverridesStore({this.series = const {}, this.items = const {}});

  static const version = 1;
  final Map<String, ScopedSkipOverride> series;
  final Map<String, ScopedSkipOverride> items;

  static SkipOverridesStore decode(String? raw) {
    if (raw == null || raw.isEmpty) return const SkipOverridesStore();
    try {
      final json = jsonDecode(raw);
      if (json is Map && json['v'] == version) {
        return SkipOverridesStore(series: _decodeOverrides(json['series']), items: _decodeOverrides(json['items']));
      }
    } on FormatException {
      return const SkipOverridesStore();
    }
    return const SkipOverridesStore();
  }

  static Map<String, ScopedSkipOverride> _decodeOverrides(Object? raw) => raw is Map<String, dynamic>
      ? raw.map((key, value) => MapEntry(key, ScopedSkipOverride.fromJson(value)))
      : const {};

  String encode() => jsonEncode({
    'v': version,
    'series': series.map((key, value) => MapEntry(key, value.toJson())),
    'items': items.map((key, value) => MapEntry(key, value.toJson())),
  });

  ScopedSkipOverride? forSeries(String? seriesKey) => series[seriesKey];
  ScopedSkipOverride? forItem(String itemKey) => items[itemKey];

  SkipOverridesStore withSeriesOverride(String seriesKey, ScopedSkipOverride override) =>
      SkipOverridesStore(series: _updated(series, seriesKey, override), items: items);

  SkipOverridesStore withItemOverride(String itemKey, ScopedSkipOverride override) =>
      SkipOverridesStore(series: series, items: _updated(items, itemKey, override));

  static Map<String, ScopedSkipOverride> _updated(
    Map<String, ScopedSkipOverride> entries,
    String key,
    ScopedSkipOverride override,
  ) {
    if (!override.isEmpty) return {...entries, key: override};
    return {...entries}..remove(key);
  }
}

String? seasonBehaviorScopeKey(MediaItem metadata) {
  if (metadata.kind != MediaKind.episode) return null;
  final parent = metadata.parentId;
  if (parent != null && parent.isNotEmpty) {
    final server = metadata.serverId;
    return server == null ? parent : '$server:$parent';
  }
  final series = metadata.seriesGlobalKey;
  final index = metadata.parentIndex;
  return series != null && index != null ? '$series:s$index' : series;
}
