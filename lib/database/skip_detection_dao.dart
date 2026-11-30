import 'package:drift/drift.dart';

import 'app_database.dart';

extension SkipDetectionDatabaseOps on AppDatabase {
  Future<void> upsertSkipAudioFingerprint(SkipAudioFingerprintsCompanion value) =>
      into(skipAudioFingerprints).insertOnConflictUpdate(value);

  Future<List<SkipAudioFingerprintRow>> getSeasonSkipAudioFingerprints({
    required String seasonKey,
    required String scopeKey,
    required String windowKind,
    required int algorithmVersion,
  }) =>
      (select(skipAudioFingerprints)
            ..where(
              (row) =>
                  row.seasonKey.equals(seasonKey) &
                  row.scopeKey.equals(scopeKey) &
                  row.windowKind.equals(windowKind) &
                  row.algorithmVersion.equals(algorithmVersion),
            )
            ..orderBy([(row) => OrderingTerm.desc(row.updatedAt)])
            ..limit(16))
          .get();

  Future<void> upsertSkipDetectedMarker(SkipDetectedMarkersCompanion value) =>
      into(skipDetectedMarkers).insertOnConflictUpdate(value);

  Future<List<SkipDetectedMarkerRow>> getSkipDetectedMarkers({
    required String itemKey,
    required String scopeKey,
    required int algorithmVersion,
  }) =>
      (select(skipDetectedMarkers)..where(
            (row) =>
                row.itemKey.equals(itemKey) &
                row.scopeKey.equals(scopeKey) &
                row.algorithmVersion.equals(algorithmVersion),
          ))
          .get();

  Future<void> upsertSkipSeasonTemplate(SkipSeasonTemplatesCompanion value) =>
      into(skipSeasonTemplates).insertOnConflictUpdate(value);

  Future<SkipSeasonTemplateRow?> getSkipSeasonTemplate({
    required String seasonKey,
    required String scopeKey,
    required String markerType,
    required int algorithmVersion,
  }) =>
      (select(skipSeasonTemplates)..where(
            (row) =>
                row.seasonKey.equals(seasonKey) &
                row.scopeKey.equals(scopeKey) &
                row.markerType.equals(markerType) &
                row.algorithmVersion.equals(algorithmVersion),
          ))
          .getSingleOrNull();

  Future<void> pruneSkipDetectionData({int maxSeasons = 64, int maxAgeMs = 90 * 24 * 60 * 60 * 1000, int? nowMs}) =>
      transaction(() async {
        final cutoff = (nowMs ?? DateTime.now().millisecondsSinceEpoch) - maxAgeMs;
        const tables = ['skip_audio_fingerprints', 'skip_detected_markers', 'skip_season_templates'];
        final activity = [for (final name in tables) 'SELECT season_key, updated_at FROM $name'].join(' UNION ALL ');
        final retained = await customSelect(
          'SELECT season_key FROM ($activity) WHERE updated_at >= ? '
          'GROUP BY season_key ORDER BY MAX(updated_at) DESC, season_key LIMIT ?',
          variables: [Variable(cutoff), Variable(maxSeasons.clamp(0, 256))],
        ).get();
        final seasons = [for (final row in retained) row.read<String>('season_key')];
        final outside = seasons.isEmpty ? '1' : 'season_key NOT IN (${List.filled(seasons.length, '?').join(',')})';
        for (final name in tables) {
          await customStatement('DELETE FROM $name WHERE updated_at < ? OR $outside', [cutoff, ...seasons]);
        }
      });
}
