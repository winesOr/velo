import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/media/skip_audio_fingerprint.dart';
import 'package:plezy/media/skip_audio_matcher.dart';

Int16List testMelody({int seconds = 24, int seed = 1}) {
  const rate = skipAudioTargetSampleRateHz;
  const noteSize = 3200;
  const voices = 6;
  final random = math.Random(seed);
  final notes = List.generate(
    seconds * rate ~/ noteSize + 1,
    (_) => List.generate(voices, (_) => 320 + random.nextInt(2600)),
  );
  return Int16List.fromList(
    List.generate(seconds * rate, (i) {
      final time = i / rate;
      final note = notes[i ~/ noteSize];
      final envelope = math.sin(math.pi * (i % noteSize) / noteSize);
      return (note.fold(0.0, (sum, hz) => sum + math.sin(2 * math.pi * hz * time)) * envelope * 3200).round();
    }),
  );
}

List<FingerprintSegment> fingerprint(Int16List pcm, {int startMs = 0}) =>
    (SkipAudioFingerprinter()
          ..add(AudioPcmChunk(mediaStartMs: startMs, samples: pcm, sampleRateHz: skipAudioTargetSampleRateHz)))
        .segments;

void main() {
  test('two episodes align a repeated melody and later playback finds a shifted start', () {
    final pcm = testMelody();
    final watch = Stopwatch()..start();
    final episode = matchEpisodeFingerprints(
      segmentsA: fingerprint(pcm, startMs: 2400),
      segmentsB: fingerprint(pcm, startMs: 5300),
    )!;
    expect(episode.startMsA, closeTo(2400, 350));
    expect(episode.startMsB, closeTo(5300, 350));
    final template = buildSeasonTemplate(markerType: 'intro', matches: [episode])!;
    final prefix = Int16List.sublistView(pcm, 0, skipAudioTargetSampleRateHz * 6);
    final hit = matchOnlinePrefix(
      template: template,
      liveSegments: fingerprint(prefix, startMs: 11300),
      episodeDurationMs: 90000,
    )!;
    expect(hit.startMs, closeTo(11300, 350));
    expect(hit.endMs, closeTo(35300, 350));
    expect(hit.hasTrailingContent, isTrue);
    debugPrint(
      'Synthesized six-second prefix: start=${hit.startMs}, end=${hit.endMs}, elapsed=${watch.elapsedMilliseconds} ms',
    );
  });

  test('silence, unrelated audio, short matches and split spans do not create templates', () {
    final a = fingerprint(testMelody());
    final b = fingerprint(testMelody(seed: 9));
    expect(matchEpisodeFingerprints(segmentsA: a, segmentsB: b), isNull);
    final silence = fingerprint(Int16List(skipAudioTargetSampleRateHz * 18));
    expect(matchEpisodeFingerprints(segmentsA: silence, segmentsB: silence), isNull);
    final short = fingerprint(testMelody(seconds: 10));
    expect(matchEpisodeFingerprints(segmentsA: a, segmentsB: [...short, ...short]), isNull);
    expect(matchEpisodeFingerprints(segmentsA: [], segmentsB: b), isNull);
  });
}
