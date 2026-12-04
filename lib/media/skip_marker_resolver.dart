import 'media_source_info.dart';

import 'skip_overrides.dart';

/// Chooses one source per marker type.
const _sourcePriority = [
  'server',
  'item_override',
  'series_override',
  'detected_high',
  'aniskip',
  'detected_candidate',
  'behavior',
  'custom',
];

List<MediaMarker> resolveSkipMarkers({
  List<MediaMarker> serverMarkers = const [],
  List<MediaMarker> aniskipMarkers = const [],
  List<MediaMarker> detectedMarkers = const [],
  List<MediaMarker> behaviorMarkers = const [],
  ScopedSkipOverride? itemOverride,
  ScopedSkipOverride? seriesOverride,
  int customIntroSeconds = 0,
  int customEndSeconds = 0,
  int? durationMs,
  bool isEpisode = true,
}) {
  MediaMarker? manual(String type, SkipSegmentOverride? item, SkipSegmentOverride? series, int seconds, int id) {
    if (item != null && item.mode != SkipOverrideMode.inherit) {
      return item.toMarker(id: -10 - id, type: type, source: 'item_override', durationMs: durationMs);
    }
    if (series != null && series.mode != SkipOverrideMode.inherit) {
      return series.toMarker(id: -20 - id, type: type, source: 'series_override', durationMs: durationMs);
    }
    return isEpisode
        ? SkipSegmentOverride.seconds(seconds).toMarker(id: -id, type: type, source: 'custom', durationMs: durationMs)
        : null;
  }

  final intro = manual('intro', itemOverride?.intro, seriesOverride?.intro, customIntroSeconds, 1);
  final credits = manual('credits', itemOverride?.credits, seriesOverride?.credits, customEndSeconds, 2);
  if (serverMarkers.isEmpty &&
      aniskipMarkers.isEmpty &&
      detectedMarkers.isEmpty &&
      behaviorMarkers.isEmpty &&
      intro == null &&
      credits == null) {
    return serverMarkers;
  }

  final byType = <String, List<MediaMarker>>{};
  for (final marker in [
    ...serverMarkers,
    ...aniskipMarkers,
    ...detectedMarkers,
    ...behaviorMarkers,
    ?intro,
    ?credits,
  ]) {
    if (marker.startTimeOffset < 0 || marker.endTimeOffset <= marker.startTimeOffset) continue;
    byType.putIfAbsent(marker.type, () => []).add(marker);
  }

  final resolved = <MediaMarker>[];
  for (final candidates in byType.values) {
    final sources = candidates.map((marker) => marker.source).toSet();
    final source = _sourcePriority.where(sources.contains).firstOrNull ?? candidates.first.source;
    final intervals = <(int, int)>{};
    for (final marker in candidates) {
      if (marker.source == source && intervals.add((marker.startTimeOffset, marker.endTimeOffset))) {
        resolved.add(marker);
      }
    }
  }
  resolved.sort((a, b) => a.startTimeOffset.compareTo(b.startTimeOffset));
  return resolved;
}
