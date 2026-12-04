import 'package:drift/drift.dart';

import '../media/ids.dart';
import '../services/jellyfin_cache_resolver.dart';
import '../utils/global_key_utils.dart';
import '../utils/active_client_scope.dart';
import 'app_database.dart';

/// Preserve each old logical owner once. A shared physical file is never
/// duplicated. A legacy row without provable ownership remains inaccessible
/// until its identity can be established.
Future<void> migrateAccountScopedOfflineData(AppDatabase db) async {
  final columns = await db.customSelect('PRAGMA table_info(download_owners)').get();
  if (columns.isNotEmpty) {
    await db.customStatement('ALTER TABLE download_owners RENAME TO legacy_download_owners_v26');
    await db.customStatement('DROP INDEX IF EXISTS idx_download_owners_profile');
    await db.customStatement('DROP INDEX IF EXISTS idx_download_owners_global_key');
    await Migrator(db).createTable(db.downloadOwners);
    await db.customStatement('''
      INSERT INTO download_owners(profile_id, owner_scope_key, global_key, backend, client_scope_id, created_at)
      SELECT profile_id, CASE
        WHEN backend IN ('emby', 'jellyfin')
          AND substr(client_scope_id, 1, instr(global_key, ':')) =
            substr(global_key, 1, instr(global_key, ':') - 1) || '/'
        THEN client_scope_id ELSE '' END,
        global_key, backend, client_scope_id, created_at FROM legacy_download_owners_v26
    ''');
    await db.customStatement('DROP TABLE legacy_download_owners_v26');
    await db.customStatement('CREATE INDEX IF NOT EXISTS idx_download_owners_profile ON download_owners(profile_id)');
    await db.customStatement(
      'CREATE INDEX IF NOT EXISTS idx_download_owners_global_key ON download_owners(global_key)',
    );
  }

  final resolver = JellyfinCacheResolver(db);
  final resolved = <(String, String), Future<String?>>{};
  Future<String?> onlyAccount(String serverOrScope, String profile) => resolved.putIfAbsent((
    serverOrScope,
    profile,
  ), () => resolver.findProfileScopeId(serverOrScope, profile, onlyWhenUnique: true));
  final kinds = <String, Future<String?>>{};
  Future<String?> backendFor(String scope) =>
      kinds.putIfAbsent(scope, () async => (await resolver.findConnection(scope))?.kind);

  if (columns.isNotEmpty) {
    final owners = await (db.select(db.downloadOwners)..where((t) => t.ownerScopeKey.equals(''))).get();
    for (final owner in owners) {
      if (owner.backend == 'plex') continue;
      final serverId = parseGlobalKey(owner.globalKey)?.serverId;
      if (serverId == null) continue;
      final scope = owner.clientScopeId;
      if (scope != null && publicPlexServerIdFromCacheScope(scope) != null) continue;
      final explicit = scope != null && isJellyfinUserScopeId(serverId: serverId, cacheServerId: scope);
      final proven = await onlyAccount(explicit ? scope : serverId, owner.profileId);
      if (proven == null) continue;
      final backend = await backendFor(proven);
      if (backend == null) continue;
      await (db.update(db.downloadOwners)..where(
            (t) =>
                t.profileId.equals(owner.profileId) & t.globalKey.equals(owner.globalKey) & t.ownerScopeKey.equals(''),
          ))
          .write(
            DownloadOwnersCompanion(
              ownerScopeKey: Value(proven),
              clientScopeId: Value(proven),
              backend: Value(backend),
            ),
          );
    }
  }

  final ruleColumns = await db.customSelect('PRAGMA table_info(sync_rules)').get();
  if (ruleColumns.isEmpty) return;
  if (!ruleColumns.any((column) => column.read<String>('name') == 'client_scope_id')) {
    await Migrator(db).addColumn(db.syncRules, db.syncRules.clientScopeId);
  }
  final legacyRules = await db.select(db.syncRules).get();
  for (final rule in legacyRules) {
    // Historical rules lack evidence that the profile's *current* selection
    // created them. Only bind one when there is exactly one eligible account.
    final scope = await onlyAccount(rule.serverId, rule.profileId);
    if (scope == null) continue;
    await (db.update(db.syncRules)..where((t) => t.id.equals(rule.id))).write(
      SyncRulesCompanion(
        clientScopeId: Value(scope),
        globalKey: Value(buildProfileScopedGlobalKey(rule.profileId, ServerId(scope), rule.ratingKey)),
      ),
    );
  }

  // Membership is derived server data but may be the only copy on an
  // offline device. Keep a uniquely attributable profile's existing groups.
  for (final table in ['download_collections', 'download_collection_syncs']) {
    final exists = await db
        .customSelect(
          "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
          variables: [Variable<String>(table)],
        )
        .get();
    if (exists.isEmpty) continue;
    final oldScopes = await db.customSelect('SELECT DISTINCT profile_id, server_id FROM $table').get();
    for (final row in oldScopes) {
      final profile = row.read<String>('profile_id');
      final server = row.read<String>('server_id');
      if (server.contains('/')) continue;
      final scope = await onlyAccount(server, profile);
      if (scope == null) continue;
      await db.customStatement('UPDATE $table SET server_id = ? WHERE profile_id = ? AND server_id = ?', [
        scope,
        profile,
        server,
      ]);
    }
  }
}
