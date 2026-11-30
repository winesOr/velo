import 'dart:convert';

import 'media_source_info.dart';

const introWindowMs = 8 * 60 * 1000;
const creditsWindowMs = 10 * 60 * 1000;
const matchToleranceMs = 5000;
const minIntroJumpMs = 15000;
const minCreditsRemainingMs = 5000;
const maxStoredSeasons = 64;
const maxEpisodesPerSeason = 12;

typedef _Observation = ({int updatedAtMs, int? startMs, int? endMs, int? creditsOffsetMs});

class SkipBehaviorStore {
  const SkipBehaviorStore() : _seasons = const {};
  const SkipBehaviorStore._(this._seasons);

  final Map<String, Map<String, _Observation>> _seasons;

  static SkipBehaviorStore decode(String? raw) {
    if (raw == null || raw.isEmpty) return const SkipBehaviorStore();
    try {
      final json = jsonDecode(raw);
      if (json is! Map<String, dynamic> || json['v'] != 1) return const SkipBehaviorStore();
      final seasons = json['seasons'];
      if (seasons is! Map<String, dynamic>) return const SkipBehaviorStore();
      return SkipBehaviorStore._({
        for (final entry in seasons.entries)
          if (entry.value is Map<String, dynamic>) entry.key: _decodeSeason(entry.value as Map<String, dynamic>),
      });
    } on FormatException {
      return const SkipBehaviorStore();
    }
  }

  static Map<String, _Observation> _decodeSeason(Map<String, dynamic> raw) => {
    for (final entry in raw.entries) entry.key: ?_decodeObservation(entry.value),
  };

  static _Observation? _decodeObservation(Object? raw) {
    if (raw is! List || raw.length != 4 || raw.first is! int || raw.any((value) => value != null && value is! int)) {
      return null;
    }
    return (
      updatedAtMs: raw[0] as int,
      startMs: raw[1] as int?,
      endMs: raw[2] as int?,
      creditsOffsetMs: raw[3] as int?,
    );
  }

  String encode() => jsonEncode({
    'v': 1,
    'seasons': _seasons.map(
      (key, episodes) => MapEntry(
        key,
        episodes.map(
          (episode, record) =>
              MapEntry(episode, [record.updatedAtMs, record.startMs, record.endMs, record.creditsOffsetMs]),
        ),
      ),
    ),
  });

  SkipBehaviorStore recordIntroSeek({
    required String seasonKey,
    required String episodeKey,
    required int fromMs,
    required int toMs,
    int? nowMs,
  }) {
    if (fromMs < 0 || fromMs >= introWindowMs || toMs - fromMs < minIntroJumpMs || toMs > introWindowMs + 60000) {
      return this;
    }
    final previous = _seasons[seasonKey]?[episodeKey];
    return _record(seasonKey, episodeKey, (
      updatedAtMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
      startMs: fromMs,
      endMs: toMs,
      creditsOffsetMs: previous?.creditsOffsetMs,
    ));
  }

  SkipBehaviorStore recordCreditsExit({
    required String seasonKey,
    required String episodeKey,
    required int positionMs,
    required int durationMs,
    int? nowMs,
  }) {
    final offset = durationMs - positionMs;
    if (durationMs <= 0 || positionMs < 0 || offset < minCreditsRemainingMs || offset > creditsWindowMs) return this;
    final previous = _seasons[seasonKey]?[episodeKey];
    return _record(seasonKey, episodeKey, (
      updatedAtMs: nowMs ?? DateTime.now().millisecondsSinceEpoch,
      startMs: previous?.startMs,
      endMs: previous?.endMs,
      creditsOffsetMs: offset,
    ));
  }

  SkipBehaviorStore _record(String season, String episode, _Observation observation) {
    final episodes = {...?_seasons[season], episode: observation};
    final seasons = {..._seasons, season: _mostRecent(episodes, maxEpisodesPerSeason, (record) => record.updatedAtMs)};
    return SkipBehaviorStore._(
      _mostRecent(
        seasons,
        maxStoredSeasons,
        (episodes) =>
            episodes.values.fold(0, (latest, record) => latest > record.updatedAtMs ? latest : record.updatedAtMs),
      ),
    );
  }

  static Map<String, T> _mostRecent<T>(Map<String, T> entries, int limit, int Function(T) time) {
    if (entries.length <= limit) return entries;
    final ordered = entries.entries.toList()..sort((a, b) => time(b.value).compareTo(time(a.value)));
    return Map.fromEntries(ordered.take(limit));
  }

  List<MediaMarker> candidatesForEpisode({required String seasonKey, required int? durationMs}) {
    final records = _seasons[seasonKey]?.values ?? const <_Observation>[];
    final intro = _closestPair([
      for (final record in records)
        if (record.startMs case final start?)
          if (record.endMs case final end?) (start, end),
    ]);
    final credits = _closestPair([
      for (final record in records)
        if (record.creditsOffsetMs case final offset?) (offset, offset),
    ]);
    final duration = durationMs;
    return [
      if (intro != null && intro.$2 > intro.$1 && (duration == null || duration <= 0 || intro.$2 <= duration))
        MediaMarker(
          id: -101,
          type: 'intro',
          startTimeOffset: intro.$1,
          endTimeOffset: intro.$2,
          source: 'behavior',
          autoSkipAllowed: false,
        ),
      if (credits != null && duration != null && duration > credits.$1)
        MediaMarker(
          id: -102,
          type: 'credits',
          startTimeOffset: duration - credits.$1,
          endTimeOffset: duration,
          source: 'behavior',
          autoSkipAllowed: false,
        ),
    ];
  }

  static (int, int)? _closestPair(List<(int, int)> points) {
    (int, int)? match;
    var bestDistance = 2 * matchToleranceMs + 1;
    for (var i = 0; i < points.length; i++) {
      final (start, end) = points[i];
      for (final (otherStart, otherEnd) in points.skip(i + 1)) {
        final startDelta = (start - otherStart).abs();
        final endDelta = (end - otherEnd).abs();
        final distance = startDelta + endDelta;
        if (startDelta > matchToleranceMs || endDelta > matchToleranceMs || distance >= bestDistance) continue;
        bestDistance = distance;
        match = ((start + otherStart) ~/ 2, (end + otherEnd) ~/ 2);
      }
    }
    return match;
  }
}
