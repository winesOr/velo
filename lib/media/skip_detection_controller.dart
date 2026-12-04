import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:drift/drift.dart' show BooleanExpressionOperators, Value;

import '../database/app_database.dart';
import '../database/skip_detection_dao.dart';
import '../mpv/models.dart';
import '../utils/serial_future_queue.dart';
import 'media_item.dart';
import 'media_version.dart';
import 'media_source_info.dart';
import 'skip_audio_fingerprint.dart';
import 'skip_audio_matcher.dart';

/// A timestamp applies to one source and track. Fingerprints can still be
/// compared across episodes with the same technical signature and language.
typedef SkipDetectionScopeKey = ({String markers, String fingerprints});

SkipDetectionScopeKey buildSkipDetectionScopeKey({
  required String profileId,
  required MediaItem metadata,
  MediaVersion? selectedVersion,
  AudioTrack? audioTrack,
}) {
  final version = selectedVersion ?? metadata.mediaVersions?.firstOrNull;
  final group = [
    profileId,
    metadata.serverId ?? '',
    version?.signature ?? 'default',
    (audioTrack?.language ?? audioTrack?.id ?? 'default').toLowerCase(),
  ];
  return (
    fingerprints: jsonEncode(group),
    markers: jsonEncode([
      ...group,
      version?.id,
      version?.name,
      if (version != null)
        [
          for (final part in version.parts) [part.id, part.file],
        ],
      audioTrack?.id,
    ]),
  );
}

class SkipDetectionSessionScope {
  const SkipDetectionSessionScope({
    required this.itemKey,
    required this.seasonKey,
    required this.scopeKey,
    required this.durationMs,
  });

  final String itemKey;
  final String seasonKey;
  final SkipDetectionScopeKey scopeKey;
  final int? durationMs;
}

class SkipDetectionController {
  SkipDetectionController({
    required this.database,
    required this.scope,
    required this.onMarkersUpdated,
    this.autoSkipDetectedCredits = false,
  }) {
    final duration = scope.durationMs;
    _windows = [
      _AudioWindow('intro', 0, duration == null ? skipIntroWindowMs : math.min(skipIntroWindowMs, duration ~/ 3)),
      if (duration != null && duration > 0)
        _AudioWindow('credits', duration - math.min(skipCreditsWindowMs, duration ~/ 3), duration),
    ];
  }

  final AppDatabase database;
  final SkipDetectionSessionScope scope;
  final void Function(List<MediaMarker>) onMarkersUpdated;
  final bool autoSkipDetectedCredits;
  late final List<_AudioWindow> _windows;
  final _markers = <String, MediaMarker>{};
  final _operations = SerialFutureQueue();
  bool _disposed = false;
  int _inputGeneration = 0;
  Future<void>? _closing;

  Future<void> start() => _operations.run(() async {
    if (_disposed) return;
    final rows = await database.getSkipDetectedMarkers(
      itemKey: scope.itemKey,
      scopeKey: scope.scopeKey.markers,
      algorithmVersion: skipAudioAlgorithmVersion,
    );
    for (final row in rows) {
      if (row.startMs < 0 || row.endMs <= row.startMs || row.endMs > (scope.durationMs ?? row.endMs)) continue;
      _markers[row.markerType] = _marker(row.markerType, row.startMs, row.endMs, high: row.highConfidence);
    }
    _publish();
    for (final window in _windows) {
      if (_disposed) return;
      final row = await database.getSkipSeasonTemplate(
        seasonKey: scope.seasonKey,
        scopeKey: scope.scopeKey.fingerprints,
        markerType: window.kind,
        algorithmVersion: skipAudioAlgorithmVersion,
      );
      if (row == null) continue;
      try {
        window.template = SeasonAudioTemplate(
          markerType: row.markerType,
          signatureFrames: decodeUint32Frames(row.signatureFramesBase64),
          durationMs: row.durationMs,
          medianAnchorMs: row.medianAnchorMs,
          supportingEpisodes: row.supportingEpisodes,
        );
      } on FormatException {
        // A corrupt local fingerprint is disposable.
      }
    }
  });

  Future<void> ingestPcm(AudioPcmChunk chunk) {
    final generation = _inputGeneration;
    return _operations.run(() async {
      if (_disposed || generation != _inputGeneration || chunk.sampleRateHz <= 0) return;
      for (final window in _windows) {
        final rate = chunk.sampleRateHz;
        final start = math.max(0, ((window.startMs - chunk.mediaStartMs) * rate / 1000).ceil());
        final stop = math.min(chunk.samples.length, ((window.endMs - chunk.mediaStartMs) * rate / 1000).ceil());
        if (start < stop) {
          final time = chunk.mediaStartMs + (start * 1000 / rate).round();
          final end = chunk.mediaStartMs + (stop * 1000 / rate).round();
          window.addCoverage(time, end);
          window.fingerprinter.add(
            AudioPcmChunk(
              mediaStartMs: time,
              samples: Int16List.sublistView(chunk.samples, start, stop),
              sampleRateHz: rate,
              discontinuity: chunk.discontinuity,
            ),
          );
          if (window.template case final template?) {
            final count = window.fingerprinter.frameCount;
            if (_markers[window.kind] == null && count - window.lastMatchFrames >= 8) {
              window.lastMatchFrames = count;
              final hit = matchOnlinePrefix(
                template: template,
                liveSegments: window.fingerprinter.segments,
                episodeDurationMs: scope.durationMs,
              );
              if (hit != null && hit.startMs >= window.startMs - 250 && hit.endMs <= window.endMs + 250) {
                _markers[window.kind] = _marker(window.kind, hit.startMs, hit.endMs, high: true);
                _publish();
                await _saveMarker(window.kind, hit.startMs, hit.endMs, hit.confidence);
              }
            }
          }
          if (end >= window.endMs - 1) await _saveWindow(window);
        }
      }
    });
  }

  void markWindowInterrupted(String windowKind) {
    _inputGeneration++;
    for (final window in _windows) {
      if (window.kind != windowKind) continue;
      window.fingerprinter.interrupt();
    }
  }

  Future<void> flushAndFinalize() => _operations.run(_saveAll);

  Future<void> _saveAll() async {
    for (final window in _windows) {
      await _saveWindow(window);
    }
    await database.pruneSkipDetectionData();
  }

  Future<void> dispose() {
    _disposed = true;
    return _closing ??= _operations.run(_saveAll);
  }

  void _publish() {
    if (!_disposed) onMarkersUpdated(List.unmodifiable(_markers.values));
  }

  MediaMarker _marker(String kind, int start, int end, {required bool high}) => MediaMarker(
    id: kind == 'intro' ? -201 : -202,
    type: kind,
    startTimeOffset: start,
    endTimeOffset: end,
    source: high ? 'detected_high' : 'detected_candidate',
    autoSkipAllowed:
        high &&
        (kind == 'intro' ||
            (autoSkipDetectedCredits && scope.durationMs != null && scope.durationMs! - end <= postCreditsGuardMs)),
  );

  Future<void> _saveMarker(String kind, int start, int end, double confidence) => database.upsertSkipDetectedMarker(
    SkipDetectedMarkersCompanion.insert(
      itemKey: scope.itemKey,
      seasonKey: scope.seasonKey,
      scopeKey: scope.scopeKey.markers,
      markerType: kind,
      startMs: start,
      endMs: end,
      confidence: confidence,
      highConfidence: true,
      algorithmVersion: skipAudioAlgorithmVersion,
      updatedAt: DateTime.now().millisecondsSinceEpoch,
    ),
  );

  Future<void> _saveWindow(_AudioWindow window) async {
    if (!window.coverageChanged || window.fingerprinter.frameCount == 0) return;
    final captured = window.fingerprinter.segments;
    final now = DateTime.now().millisecondsSinceEpoch;
    final segments = await database.transaction(() async {
      // Season reference queries are limited. Read the entire primary key here
      // so an older episode cannot disappear from the read/merge/write cycle.
      final existing =
          await (database.select(database.skipAudioFingerprints)..where(
                (row) =>
                    row.itemKey.equals(scope.itemKey) &
                    row.scopeKey.equals(scope.scopeKey.fingerprints) &
                    row.windowKind.equals(window.kind) &
                    row.algorithmVersion.equals(skipAudioAlgorithmVersion),
              ))
              .getSingleOrNull();
      var prior = <FingerprintSegment>[];
      var priorCoverage = <(int, int)>[];
      if (existing != null) {
        try {
          prior = decodeFingerprintSegments(existing.framesBase64);
          priorCoverage = _decodeCoverage(existing.coveredSegmentsJson);
        } on FormatException {
          // Preserve readable frames even if the old coverage JSON is corrupt.
        }
      }
      final coverage = window.mergeCoverage([...priorCoverage, ...window.coverage]);
      if (existing?.complete == true) {
        final previousCoverage = window.mergeCoverage(priorCoverage);
        if (window.coversWindow(previousCoverage) &&
            coverage.length == 1 &&
            previousCoverage.single == coverage.single) {
          final normalized = mergeFingerprintSegments(prior, startMs: window.startMs, endMs: window.endMs);
          if (window.framesCoverWindow(normalized)) return normalized;
        }
      }
      final merged = mergeFingerprintSegments([...prior, ...captured], startMs: window.startMs, endMs: window.endMs);
      await database.upsertSkipAudioFingerprint(
        SkipAudioFingerprintsCompanion.insert(
          itemKey: scope.itemKey,
          seasonKey: scope.seasonKey,
          scopeKey: scope.scopeKey.fingerprints,
          windowKind: window.kind,
          algorithmVersion: skipAudioAlgorithmVersion,
          sampleRateHz: skipAudioTargetSampleRateHz,
          stepMs: skipAudioFrameMs.round(),
          durationMs: Value(scope.durationMs),
          framesBase64: encodeFingerprintSegments(merged),
          coveredSegmentsJson: jsonEncode([
            for (final (start, end) in coverage) [start, end],
          ]),
          complete: Value(window.coversWindow(coverage) && window.framesCoverWindow(merged)),
          updatedAt: now,
        ),
      );
      return merged;
    });
    window.coverageChanged = false;
    if (window.template != null || !segments.any((s) => s.frames.length * skipAudioFrameMs >= minMatchDurationMs)) {
      return;
    }
    final references = await database.getSeasonSkipAudioFingerprints(
      seasonKey: scope.seasonKey,
      scopeKey: scope.scopeKey.fingerprints,
      windowKind: window.kind,
      algorithmVersion: skipAudioAlgorithmVersion,
    );
    EpisodeAudioMatch? best;
    SkipAudioFingerprintRow? bestReference;
    for (final row in references.where((row) => row.itemKey != scope.itemKey).take(6)) {
      try {
        final match = matchEpisodeFingerprints(
          segmentsA: segments,
          segmentsB: decodeFingerprintSegments(row.framesBase64),
        );
        if (match == null ||
            (best != null && best.durationMs * best.confidence >= match.durationMs * match.confidence)) {
          continue;
        }
        best = match;
        bestReference = row;
      } on FormatException {
        // Skip unreadable older samples.
      }
    }
    if (best == null || bestReference == null) return;
    final template = buildSeasonTemplate(
      markerType: window.kind,
      matches: [best],
      episodeDurationMsA: scope.durationMs,
      episodeDurationMsB: bestReference.durationMs,
    );
    if (template == null) return;
    await database.upsertSkipSeasonTemplate(
      SkipSeasonTemplatesCompanion.insert(
        seasonKey: scope.seasonKey,
        scopeKey: scope.scopeKey.fingerprints,
        markerType: window.kind,
        signatureFramesBase64: encodeUint32Frames(template.signatureFrames),
        durationMs: template.durationMs,
        medianAnchorMs: template.medianAnchorMs,
        supportingEpisodes: template.supportingEpisodes,
        algorithmVersion: skipAudioAlgorithmVersion,
        updatedAt: now,
      ),
    );
    window.template = template;
    if (_markers[window.kind] == null && best.endMsA <= (scope.durationMs ?? best.endMsA)) {
      await _saveMarker(window.kind, best.startMsA, best.endMsA, best.confidence);
      _markers[window.kind] = _marker(window.kind, best.startMsA, best.endMsA, high: true);
      _publish();
    }
  }
}

List<(int, int)> _decodeCoverage(String encoded) {
  final data = jsonDecode(encoded);
  if (data is! List) throw const FormatException('Invalid fingerprint coverage');
  return [
    for (final row in data)
      if (row case [final int start, final int end]) (start, end),
  ];
}

class _AudioWindow {
  _AudioWindow(this.kind, this.startMs, this.endMs);

  final String kind;
  final int startMs;
  final int endMs;
  final fingerprinter = SkipAudioFingerprinter();
  var coverage = <(int, int)>[];
  SeasonAudioTemplate? template;
  bool coverageChanged = false;
  int lastMatchFrames = 0;

  List<(int, int)> mergeCoverage(Iterable<(int, int)> ranges) =>
      mergeFingerprintCoverage(ranges, startMs: startMs, endMs: endMs);

  bool coversWindow(List<(int, int)> ranges) =>
      ranges.length == 1 && ranges.single.$1 <= startMs + 250 && ranges.single.$2 >= endMs - 250;

  bool framesCoverWindow(List<FingerprintSegment> segments) {
    // Each FFT frame covers a full analysis window, including the trailing
    // samples beyond its hop. Inactive frames still represent captured silence.
    final fftMs = (skipAudioWindowSize * 1000 / skipAudioTargetSampleRateHz).round();
    return coversWindow(
      mergeCoverage([
        for (final s in segments)
          if (s.frames.isNotEmpty) (s.startMs, s.timeAt(s.frames.length - 1) + fftMs),
      ]),
    );
  }

  void addCoverage(int start, int end) {
    coverage = mergeCoverage([...coverage, (start, end)]);
    coverageChanged = true;
  }
}
