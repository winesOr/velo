import 'dart:math' as math;
import 'dart:typed_data';

import 'skip_audio_fingerprint.dart';

const skipIntroWindowMs = 8 * 60 * 1000;
const skipCreditsWindowMs = 10 * 60 * 1000;
const maxHammingDistance = 9;
const minActiveDistinctInWindow = 3;
const minMatchDurationMs = 15000;
const maxMatchDurationMs = 360000;
const minDistinctHashesInMatch = 25;
const onlinePrefixMinMatchFrames = 40;
const onlinePrefixMatchRatio = 0.80;
const postCreditsGuardMs = 30000;

class EpisodeAudioMatch {
  const EpisodeAudioMatch({
    required this.startMsA,
    required this.endMsA,
    required this.startMsB,
    required this.endMsB,
    required this.confidence,
    required this.signatureFrames,
  });

  final int startMsA;
  final int endMsA;
  final int startMsB;
  final int endMsB;
  final double confidence;
  final Uint32List signatureFrames;
  int get durationMs => endMsA - startMsA;
}

class SeasonAudioTemplate {
  const SeasonAudioTemplate({
    required this.markerType,
    required this.signatureFrames,
    required this.durationMs,
    required this.medianAnchorMs,
    required this.supportingEpisodes,
  });

  final String markerType;
  final Uint32List signatureFrames;
  final int durationMs;
  final int medianAnchorMs;
  final int supportingEpisodes;
}

typedef OnlinePrefixHit = ({int startMs, int endMs, double confidence, bool hasTrailingContent});

EpisodeAudioMatch? matchEpisodeFingerprints({
  required List<FingerprintSegment> segmentsA,
  required List<FingerprintSegment> segmentsB,
}) {
  EpisodeAudioMatch? best;
  final minFrames = (minMatchDurationMs / skipAudioFrameMs).ceil();
  final maxFrames = (maxMatchDurationMs / skipAudioFrameMs).floor();
  for (final a in segmentsA.where((segment) => segment.frames.length >= minFrames)) {
    final usefulA = _usefulFrames(a);
    for (final b in segmentsB.where((segment) => segment.frames.length >= minFrames)) {
      final usefulB = _usefulFrames(b);
      for (final offset in _voteOffsets(a, b, usefulA, usefulB)) {
        final start = math.max(0, -offset);
        final end = math.min(a.frames.length, b.frames.length - offset);
        if (end - start < minFrames) continue;
        var runStart = start;
        var lastGood = start - 1;
        var good = 0;
        void consider() {
          final length = lastGood + 1 - runStart;
          if (length < minFrames || length > maxFrames || good / length < 0.85) return;
          final signature = Uint32List.sublistView(a.frames, runStart, lastGood + 1);
          if (!_hasDiversity(signature)) return;
          final confidence = good / length;
          if (best != null && confidence * length <= best!.confidence * best!.signatureFrames.length) return;
          best = EpisodeAudioMatch(
            startMsA: a.timeAt(runStart),
            endMsA: a.timeAt(lastGood + 1),
            startMsB: b.timeAt(runStart + offset),
            endMsB: b.timeAt(lastGood + offset + 1),
            confidence: confidence,
            signatureFrames: Uint32List.fromList(signature),
          );
        }

        for (var i = start; i < end; i++) {
          final j = i + offset;
          if (usefulA[i] != 0 && usefulB[j] != 0 && _similar(a.frames[i], b.frames[j])) {
            if (good == 0) runStart = i;
            lastGood = i;
            good++;
          } else if (i - lastGood >= 4 && good > 0) {
            consider();
            good = 0;
          }
        }
        consider();
      }
    }
  }
  return best;
}

SeasonAudioTemplate? buildSeasonTemplate({
  required String markerType,
  required List<EpisodeAudioMatch> matches,
  int? episodeDurationMsA,
  int? episodeDurationMsB,
}) {
  if (matches.isEmpty || (markerType == 'credits' && (episodeDurationMsA == null || episodeDurationMsB == null))) {
    return null;
  }
  final match = matches.reduce((a, b) => a.confidence * a.durationMs >= b.confidence * b.durationMs ? a : b);
  final anchor = markerType == 'credits'
      ? ((episodeDurationMsA! - match.startMsA) + (episodeDurationMsB! - match.startMsB)) ~/ 2
      : (match.startMsA + match.startMsB) ~/ 2;
  return SeasonAudioTemplate(
    markerType: markerType,
    signatureFrames: match.signatureFrames,
    durationMs: match.durationMs,
    medianAnchorMs: anchor,
    supportingEpisodes: 2,
  );
}

OnlinePrefixHit? matchOnlinePrefix({
  required SeasonAudioTemplate template,
  required List<FingerprintSegment> liveSegments,
  required int? episodeDurationMs,
}) {
  if (template.signatureFrames.length < onlinePrefixMinMatchFrames) return null;
  final reference = FingerprintSegment(
    startMs: 0,
    frames: template.signatureFrames,
    activeFlags: Uint8List(template.signatureFrames.length)..fillRange(0, template.signatureFrames.length, 1),
  );
  final usefulReference = _usefulFrames(reference);
  for (final live in liveSegments.reversed) {
    if (live.frames.length < onlinePrefixMinMatchFrames) continue;
    final usefulLive = _usefulFrames(live);
    final last = live.frames.length;
    final first = math.max(0, last - 64);
    OnlinePrefixHit? best;
    var bestScore = 0;
    var ambiguous = false;
    for (final offset in _voteOffsets(live, reference, usefulLive, usefulReference, startA: first)) {
      final start = math.max(first, -offset);
      final end = math.min(last, reference.frames.length - offset);
      if (end - start < onlinePrefixMinMatchFrames || last - end > 4) continue;
      var good = 0;
      for (var i = start; i < end; i++) {
        final j = i + offset;
        if (usefulLive[i] != 0 && usefulReference[j] != 0 && _similar(live.frames[i], reference.frames[j])) good++;
      }
      final confidence = good / (end - start);
      if (good < onlinePrefixMinMatchFrames || confidence < onlinePrefixMatchRatio) continue;
      final estimatedStart = live.timeAt(-offset);
      final estimatedEnd = estimatedStart + template.durationMs;
      if (estimatedStart < -250 ||
          estimatedEnd <= live.timeAt(last - 1) ||
          (episodeDurationMs != null && estimatedEnd > episodeDurationMs + 250)) {
        continue;
      }
      final hit = (
        startMs: math.max(0, estimatedStart),
        endMs: math.min(estimatedEnd, episodeDurationMs ?? estimatedEnd),
        confidence: confidence,
        hasTrailingContent: episodeDurationMs == null || episodeDurationMs - estimatedEnd > postCreditsGuardMs,
      );
      if (best != null && (best.startMs - hit.startMs).abs() > 500 && (good - bestScore).abs() <= 3) ambiguous = true;
      if (good > bestScore) {
        best = hit;
        bestScore = good;
      }
    }
    if (best != null && !ambiguous) return best;
  }
  return null;
}

bool _similar(int a, int b) {
  var different = a ^ b;
  for (var count = 0; different != 0; count++) {
    if (count == maxHammingDistance) return false;
    different &= different - 1;
  }
  return true;
}

bool _hasDiversity(Uint32List hashes) {
  if (hashes.toSet().length < minDistinctHashesInMatch) return false;
  // Reject a repeated short loop even if its individual frames are diverse.
  for (var period = 1; period <= math.min(hashes.length ~/ 3, 80); period++) {
    var same = 0;
    for (var i = period; i < hashes.length; i++) {
      if (_similar(hashes[i], hashes[i - period])) same++;
    }
    if (same / (hashes.length - period) > 0.92) return false;
  }
  return true;
}

Uint8List _usefulFrames(FingerprintSegment segment) {
  final result = Uint8List(segment.frames.length);
  for (var i = 0; i < result.length; i++) {
    if (segment.activeFlags[i] == 0) continue;
    final distinct = <int>{};
    for (var j = math.max(0, i - 4); j < math.min(result.length, i + 5); j++) {
      if (segment.activeFlags[j] != 0) distinct.add(segment.frames[j]);
      if (distinct.length >= minActiveDistinctInWindow) {
        result[i] = 1;
        break;
      }
    }
  }
  return result;
}

List<int> _voteOffsets(
  FingerprintSegment a,
  FingerprintSegment b,
  Uint8List usefulA,
  Uint8List usefulB, {
  int startA = 0,
}) {
  // Full half-words discriminate exact alignment. Smaller bands retain votes
  // across the quantization differences of independently decoded episodes.
  const bands = [(0, 16), (16, 16), (0, 8), (8, 8), (16, 8), (24, 8)];
  final votes = <int, int>{};
  for (final (shift, bits) in bands) {
    final mask = (1 << bits) - 1;
    final index = <int, List<int>>{};
    for (var j = 0; j < b.frames.length; j++) {
      if (usefulB[j] != 0) index.putIfAbsent((b.frames[j] >> shift) & mask, () => []).add(j);
    }
    for (var i = startA; i < a.frames.length; i++) {
      if (usefulA[i] == 0) continue;
      final hits = index[(a.frames[i] >> shift) & mask];
      if (hits == null || hits.length > 48) continue;
      for (final j in hits) {
        if (_similar(a.frames[i], b.frames[j])) votes.update(j - i, (value) => value + 1, ifAbsent: () => 1);
      }
    }
  }
  final ordered = votes.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
  return [for (final vote in ordered.take(12)) vote.key];
}
