import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/media/skip_audio_fingerprint.dart';

void main() {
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
