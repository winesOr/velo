import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/database/app_database.dart';
import 'package:plezy/database/skip_detection_dao.dart';

void main() {
  test('v25 migration adds detection data without replacing the existing cache', () async {
    final directory = await Directory.systemTemp.createTemp('velo-skip-migration-');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/library.sqlite');
    final previous = AppDatabase.forTesting(NativeDatabase(file));
    await previous.into(previous.apiCache).insert(ApiCacheCompanion.insert(cacheKey: 'existing', data: '{}'));
    for (final name in ['skip_audio_fingerprints', 'skip_detected_markers', 'skip_season_templates']) {
      await previous.customStatement('DROP TABLE $name');
    }
    await previous.customStatement('PRAGMA user_version = 25');
    await previous.close();
    final database = AppDatabase.forTesting(NativeDatabase(file));
    addTearDown(database.close);
    expect((await database.select(database.apiCache).get()).single.cacheKey, 'existing');
    expect(await database.select(database.skipAudioFingerprints).get(), isEmpty);
    expect(await database.select(database.skipDetectedMarkers).get(), isEmpty);
    expect(await database.select(database.skipSeasonTemplates).get(), isEmpty);
  });

  test('detection lookups filter scope and algorithm, and pruning expires old seasons', () async {
    final db = AppDatabase.forTesting(NativeDatabase.memory());
    addTearDown(db.close);
    for (final (season, scope, version, updated) in [
      ('old', 'a', 1, 10),
      ('recent', 'a', 1, 90),
      ('recent', 'b', 2, 95),
    ]) {
      await db.upsertSkipAudioFingerprint(
        SkipAudioFingerprintsCompanion.insert(
          itemKey: 'episode-$season',
          seasonKey: season,
          scopeKey: scope,
          windowKind: 'intro',
          algorithmVersion: version,
          sampleRateHz: 11025,
          stepMs: 124,
          framesBase64: '[]',
          coveredSegmentsJson: '[]',
          updatedAt: updated,
        ),
      );
      await db.upsertSkipDetectedMarker(
        SkipDetectedMarkersCompanion.insert(
          itemKey: 'episode-$season',
          seasonKey: season,
          scopeKey: scope,
          markerType: 'intro',
          algorithmVersion: version,
          startMs: 1000,
          endMs: 18000,
          confidence: .9,
          highConfidence: true,
          updatedAt: updated,
        ),
      );
      await db.upsertSkipSeasonTemplate(
        SkipSeasonTemplatesCompanion.insert(
          seasonKey: season,
          scopeKey: scope,
          markerType: 'intro',
          signatureFramesBase64: '',
          durationMs: 17000,
          medianAnchorMs: 1000,
          supportingEpisodes: 2,
          algorithmVersion: version,
          updatedAt: updated,
        ),
      );
    }
    expect(
      await db.getSeasonSkipAudioFingerprints(
        seasonKey: 'recent',
        scopeKey: 'a',
        windowKind: 'intro',
        algorithmVersion: 1,
      ),
      hasLength(1),
    );
    expect(await db.getSkipDetectedMarkers(itemKey: 'episode-recent', scopeKey: 'b', algorithmVersion: 1), isEmpty);
    expect(
      await db.getSkipSeasonTemplate(seasonKey: 'recent', scopeKey: 'b', markerType: 'intro', algorithmVersion: 1),
      isNull,
    );
    await db.pruneSkipDetectionData(nowMs: 100, maxSeasons: 1, maxAgeMs: 80);
    expect(await db.select(db.skipAudioFingerprints).get(), hasLength(2));
    expect(await db.select(db.skipDetectedMarkers).get(), hasLength(2));
    expect(await db.select(db.skipSeasonTemplates).get(), hasLength(2));
  });
}
