import 'dart:convert';
import 'dart:typed_data';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/database/app_database.dart';
import 'package:plezy/database/skip_detection_dao.dart';
import 'package:plezy/media/media_source_info.dart';
import 'package:plezy/media/media_version.dart';
import 'package:plezy/mpv/models.dart';
import 'package:plezy/media/skip_audio_fingerprint.dart';
import 'package:plezy/media/skip_detection_controller.dart';

import '../test_helpers/media_items.dart';
import 'skip_audio_matcher_test.dart' show testMelody;

void main() {
  const rate = skipAudioTargetSampleRateHz;
  test('two watched episodes teach a template and the third confirms its own timing', () async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final sampled = testMelody();
    final markers = <MediaMarker>[];
    SkipDetectionController episode(String id) => SkipDetectionController(
      database: database,
      scope: SkipDetectionSessionScope(
        itemKey: id,
        seasonKey: 'season',
        scopeKey: (markers: id, fingerprints: 'audio'),
        durationMs: 120000,
      ),
      onMarkersUpdated: (result) => markers
        ..clear()
        ..addAll(result),
    );
    for (final (id, start) in [('episode-1', 3000), ('episode-2', 7000)]) {
      final controller = episode(id);
      await controller.start();
      await controller.ingestPcm(AudioPcmChunk(mediaStartMs: start, samples: sampled, sampleRateHz: rate));
      await controller.dispose();
    }

    final controller = episode('episode-3');
    await controller.start();
    expect(markers, isEmpty);
    for (var second = 0; second < 7; second++) {
      await controller.ingestPcm(
        AudioPcmChunk(
          mediaStartMs: 11500 + 1000 * second,
          samples: Int16List.sublistView(sampled, rate * second, rate * (second + 1)),
          sampleRateHz: rate,
        ),
      );
    }
    expect(markers.single.source, 'detected_high');
    expect(markers.single.startTimeOffset, closeTo(11500, 350));
    expect(markers.single.endTimeOffset, closeTo(35500, 350));
    controller.markWindowInterrupted('intro');
    await controller.dispose();
    final rows = await database.getSeasonSkipAudioFingerprints(
      seasonKey: 'season',
      scopeKey: 'audio',
      windowKind: 'intro',
      algorithmVersion: skipAudioAlgorithmVersion,
    );
    expect(rows.firstWhere((row) => row.itemKey == 'episode-3').complete, isFalse);
  });

  group('intro fingerprint persistence', () {
    late AppDatabase database;
    late Int16List pcm;

    setUp(() {
      database = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(database.close);
      pcm = testMelody(seconds: 6);
    });

    Future<SkipDetectionController> openSession({int durationMs = 1440000}) async {
      final controller = SkipDetectionController(
        database: database,
        scope: SkipDetectionSessionScope(
          itemKey: 'episode',
          seasonKey: 'season',
          scopeKey: (markers: 'edition', fingerprints: 'audio'),
          durationMs: durationMs,
        ),
        onMarkersUpdated: (_) {},
      );
      await controller.start();
      return controller;
    }

    Future<void> play(SkipDetectionController controller, int startSeconds, int seconds) async {
      for (var elapsed = 0; elapsed < seconds; elapsed += 6) {
        final remaining = seconds - elapsed;
        await controller.ingestPcm(
          AudioPcmChunk(
            mediaStartMs: (startSeconds + elapsed) * 1000,
            samples: remaining >= 6 ? pcm : Int16List.sublistView(pcm, 0, remaining * rate),
            sampleRateHz: rate,
          ),
        );
      }
    }

    Future<SkipAudioFingerprintRow> savedIntro() => database.select(database.skipAudioFingerprints).getSingle();

    test('a six-second resume preserves the preceding 96 seconds of fingerprints', () async {
      final first = await openSession();
      await play(first, 0, 96);
      await first.dispose();
      final original = decodeFingerprintSegments((await savedIntro()).framesBase64).single;
      final resume = await openSession();
      await play(resume, 175, 6);
      await resume.dispose();

      final row = await savedIntro();
      expect(row.complete, isFalse);
      expect(jsonDecode(row.coveredSegmentsJson), [
        [0, 96000],
        [175000, 181000],
      ]);
      final stored = decodeFingerprintSegments(row.framesBase64);
      expect(stored, hasLength(2));
      expect(stored.first.startMs, original.startMs);
      expect(stored.first.frames, orderedEquals(original.frames));
      expect(stored.last.startMs, closeTo(175000, 250));
      expect(stored.last.frames.length * skipAudioFrameMs, closeTo(6000, 350));
    });

    test('a rewind and full playback completes the window and survives a partial replay', () async {
      final first = await openSession();
      await play(first, 175, 6);
      first.markWindowInterrupted('intro');
      await play(first, 0, 480);
      await first.dispose();
      final complete = await savedIntro();
      expect(complete.complete, isTrue);
      expect(jsonDecode(complete.coveredSegmentsJson), [
        [0, 480000],
      ]);
      final segments = decodeFingerprintSegments(complete.framesBase64);
      expect(segments.first.startMs, closeTo(0, 250));
      expect(segments.last.timeAt(segments.last.frames.length), closeTo(480000, 350));
      final total = segments.fold(0, (sum, segment) => sum + segment.frames.length);
      expect(total * skipAudioFrameMs, closeTo(480000, 350));

      final replay = await openSession();
      await play(replay, 37, 6);
      await replay.dispose();
      final preserved = await savedIntro();
      expect(preserved.complete, isTrue);
      expect(preserved.coveredSegmentsJson, complete.coveredSegmentsJson);
      expect(preserved.framesBase64, complete.framesBase64);
    });

    test('two partial sessions in reverse order complete one window', () async {
      final tail = await openSession(durationMs: 72000);
      await play(tail, 12, 12);
      await tail.dispose();
      expect((await savedIntro()).complete, isFalse);

      final head = await openSession(durationMs: 72000);
      await play(head, 0, 12);
      await head.dispose();
      final row = await savedIntro();
      expect(row.complete, isTrue);
      expect(jsonDecode(row.coveredSegmentsJson), [
        [0, 24000],
      ]);
      final segments = decodeFingerprintSegments(row.framesBase64);
      expect(segments.first.startMs, closeTo(0, 250));
      expect(segments.last.timeAt(segments.last.frames.length), closeTo(24000, 350));
    });

    test('legacy full coverage with a missing span of frames remains partial', () async {
      final first = await openSession(durationMs: 72000);
      await play(first, 0, 6);
      await first.dispose();
      final original = await savedIntro();
      await database.upsertSkipAudioFingerprint(
        original.copyWith(coveredSegmentsJson: '[[0,24000]]', complete: true).toCompanion(false),
      );

      final resume = await openSession(durationMs: 72000);
      await play(resume, 18, 6);
      await resume.dispose();
      final row = await savedIntro();
      expect(jsonDecode(row.coveredSegmentsJson), [
        [0, 24000],
      ]);
      expect(row.complete, isFalse);
      expect(decodeFingerprintSegments(row.framesBase64), hasLength(2));
    });

    test('concurrent exits preserve both disjoint contributions', () async {
      final early = await openSession();
      final late = await openSession();
      await play(early, 3, 6);
      await play(late, 61, 6);
      await Future.wait([late.dispose(), early.dispose()]);
      final row = await savedIntro();
      expect(row.complete, isFalse);
      expect(jsonDecode(row.coveredSegmentsJson), [
        [3000, 9000],
        [61000, 67000],
      ]);
      expect(decodeFingerprintSegments(row.framesBase64), hasLength(2));
    });
  });

  test('restores only the markers for the same source and audio track', () async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final metadata = testMediaItem(id: 'episode');
    SkipDetectionScopeKey key(String cut, String track) => buildSkipDetectionScopeKey(
      profileId: 'profile',
      metadata: metadata,
      selectedVersion: MediaVersion(id: cut, videoCodec: 'hevc'),
      audioTrack: AudioTrack(id: track, language: 'eng'),
    );
    final original = key('theatrical', '1');
    await database.upsertSkipDetectedMarker(
      SkipDetectedMarkersCompanion.insert(
        itemKey: 'episode',
        seasonKey: 'season',
        scopeKey: original.markers,
        markerType: 'intro',
        startMs: 10,
        endMs: 20,
        confidence: 1,
        highConfidence: true,
        algorithmVersion: skipAudioAlgorithmVersion,
        updatedAt: DateTime.now().millisecondsSinceEpoch,
      ),
    );
    for (final selection in [original, key('directors', '1'), key('theatrical', '2')]) {
      expect(selection.fingerprints, original.fingerprints);
      final published = <MediaMarker>[];
      final controller = SkipDetectionController(
        database: database,
        scope: SkipDetectionSessionScope(
          itemKey: 'episode',
          seasonKey: 'season',
          scopeKey: selection,
          durationMs: 120000,
        ),
        onMarkersUpdated: published.addAll,
      );
      await controller.start();
      expect(published, hasLength(selection == original ? 1 : 0));
      await controller.dispose();
    }
  });

  test('disposed sessions cannot publish historical markers or queued PCM', () async {
    final database = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(database.close);
    final controller = SkipDetectionController(
      database: database,
      scope: const SkipDetectionSessionScope(
        itemKey: 'episode',
        seasonKey: 'season',
        scopeKey: (markers: 'edition', fingerprints: 'audio'),
        durationMs: 120000,
      ),
      onMarkersUpdated: (_) => fail('Disposed session reported markers'),
    );
    final pending = controller.start();
    final queued = controller.ingestPcm(AudioPcmChunk(mediaStartMs: 0, samples: Int16List(rate), sampleRateHz: rate));
    await controller.dispose();
    await pending;
    await queued;
    expect(await database.select(database.skipAudioFingerprints).get(), isEmpty);
  });
}
