import 'media_source_info.dart';

import 'skip_overrides.dart';

/// Chooses one marker per type without merging intervals from different sources.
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
    byType.putIfAbsent(marker.type, () => []).add(marker);
  }

  final resolved = <MediaMarker>[];
  for (final candidates in byType.values) {
    MediaMarker? winner;
    for (final source in _sourcePriority) {
      for (final candidate in candidates) {
        if (candidate.source == source) {
          winner = candidate;
          break;
        }
      }
      if (winner != null) break;
    }
    resolved.add(winner ?? candidates.first);
  }
  resolved.sort((a, b) => a.startTimeOffset.compareTo(b.startTimeOffset));
  return resolved;
}

/// Synthetic markers from the user's skip-seconds fallback. Intro spans
/// `[0, N)`; credits spans `[duration - M, duration)`. Zero seconds — or an
/// unknown [durationMs], for credits — produces no marker on that side.
/// [MediaMarker.id] uses negative ids so synthetic markers can never collide
/// with server-assigned index ids.
List<MediaMarker> customSkipMarkers({int introSeconds = 0, int endSeconds = 0, int? durationMs}) => [
  ?SkipSegmentOverride.seconds(introSeconds).toMarker(id: -1, type: 'intro', source: 'custom', durationMs: durationMs),
  ?SkipSegmentOverride.seconds(endSeconds).toMarker(id: -2, type: 'credits', source: 'custom', durationMs: durationMs),
];
