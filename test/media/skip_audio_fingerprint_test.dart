import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/media/skip_audio_fingerprint.dart';

import 'package:plezy/media/skip_audio_matcher.dart';
import 'skip_audio_matcher_test.dart' show testMelody, fingerprint;

void main() {
  test('coverage sorts replayed intervals, clips bounds and joins gaps up to 250ms', () {
    expect(mergeFingerprintCoverage([(1400, 2500), (-10, 700), (950, 1500), (2751, 5000)], startMs: 0, endMs: 3000), [
      (0, 2500),
      (2751, 3000),
    ]);
  });

  test('cross-phase join retains the final frame inside the window', () {
    final start = FingerprintSegment(
      startMs: 120,
      frames: Uint32List.fromList([1, 2]),
      activeFlags: Uint8List.fromList([1, 1]),
    );
    final tail = FingerprintSegment(
      startMs: 248,
      frames: Uint32List.fromList([3]),
      activeFlags: Uint8List.fromList([1]),
    );
    final result = mergeFingerprintSegments([start, tail], startMs: 0, endMs: 300);
    expect(result.expand((segment) => segment.frames), [1, 2, 3]);
    expect(result.last.timeAt(result.last.frames.length - 1), 248);
  });

  test('overlap keeps active hashes then prefers the longer recording', () {
    final original = FingerprintSegment(
      startMs: 0,
      frames: Uint32List.fromList([10, 11, 0, 13]),
      activeFlags: Uint8List.fromList([1, 1, 0, 1]),
    );
    final replay = FingerprintSegment(
      startMs: original.timeAt(1) + 20,
      frames: Uint32List.fromList([21, 22]),
      activeFlags: Uint8List.fromList([1, 1]),
    );
    final result = mergeFingerprintSegments([replay, original, replay], startMs: 0, endMs: 500);
    expect(result.single.frames, [10, 11, 22, 13]);
    expect(result.single.activeFlags, [1, 1, 1, 1]);
  });

  test('overlapping replay merges into a bounded signature that matches another episode', () {
    final pcm = testMelody();
    final episode = fingerprint(pcm).single;
    FingerprintSegment slice(int start, int end) => FingerprintSegment(
      startMs: episode.timeAt(start),
      frames: Uint32List.sublistView(episode.frames, start, end),
      activeFlags: Uint8List.sublistView(episode.activeFlags, start, end),
    );
    final tail = slice(80, episode.frames.length);
    final first = slice(0, 110);
    final merged = mergeFingerprintSegments([tail, first, tail, first], startMs: 0, endMs: 24000);
    expect(merged.single.frames, episode.frames);
    final persisted = decodeFingerprintSegments(encodeFingerprintSegments(merged));
    final match = matchEpisodeFingerprints(segmentsA: persisted, segmentsB: fingerprint(pcm, startMs: 5000))!;
    expect(match.startMsB - match.startMsA, 5000);
    expect(buildSeasonTemplate(markerType: 'intro', matches: [match]), isNotNull);
  });

  test('streaming resampling preserves hashes across arbitrary input block sizes', () {
    const rate = 48000;
    final pcm = Int16List.fromList(List.generate(rate, (i) => (16000 * math.sin(i * .31 + i * i * .000001)).round()));
    final whole = SkipAudioFingerprinter()..add(AudioPcmChunk(mediaStartMs: 0, samples: pcm, sampleRateHz: rate));
    final streaming = SkipAudioFingerprinter();
    for (var start = 0; start < pcm.length; start += 1373) {
      streaming.add(
        AudioPcmChunk(
          mediaStartMs: (start * 1000 / rate).round(),
          samples: Int16List.sublistView(pcm, start, math.min(start + 1373, pcm.length)),
          sampleRateHz: rate,
        ),
      );
    }
    expect(streaming.segments.single.frames, whole.segments.single.frames);
    expect(streaming.frameCount, 7);
  });

  test('separate windows round-trip with their timestamps and silence flags', () {
    const rate = skipAudioTargetSampleRateHz;
    final engine = SkipAudioFingerprinter()
      ..add(AudioPcmChunk(mediaStartMs: 100, samples: Int16List(rate), sampleRateHz: rate))
      ..add(AudioPcmChunk(mediaStartMs: 2100, samples: Int16List(rate), sampleRateHz: rate));
    final restored = decodeFingerprintSegments(encodeFingerprintSegments(engine.segments));
    expect(restored.map((segment) => segment.startMs), [100, 2100]);
    expect(restored.expand((segment) => segment.activeFlags), everyElement(0));
  });
}
