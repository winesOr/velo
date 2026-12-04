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
