import 'package:drift/drift.dart';

import 'app_database.dart';

// The config contains the authoritative public machine id even on old
// installations whose connection id is bare. Never parse a URL or username.
const _slot = r'''
  CASE WHEN c.kind IN ('jellyfin', 'emby') AND json_valid(c.config_json)
    THEN c.kind || '/' || NULLIF(json_extract(c.config_json, '$.serverMachineId'), '')
  END
''';

Future<String?> mediaBrowserServerKey(AppDatabase db, String connectionId) async {
  final row = await db
      .customSelect(
        'SELECT $_slot AS slot FROM connections c WHERE c.id = ?',
        variables: [Variable.withString(connectionId)],
      )
      .getSingleOrNull();
  return row?.readNullable<String>('slot');
}

/// Scope comparison also handles legacy bare-id rows and a later canonical
/// login for the same user. Keep that account's data while any alias is bound.
Future<void> clearUnboundMediaBrowserOfflineData(AppDatabase db, String profileId, String connectionId) async {
  const scope = r'''
    CASE WHEN c.kind IN ('emby', 'jellyfin') AND json_valid(c.config_json) THEN
      NULLIF(json_extract(c.config_json, '$.serverMachineId'), '') || '/' ||
      NULLIF(json_extract(c.config_json, '$.userId'), '') END
  ''';
  final result = await db
      .customSelect(
        '''
    WITH accounts AS (SELECT c.id, c.kind, $scope AS scope FROM connections c)
    SELECT removed.scope FROM accounts removed WHERE removed.id = ?
    AND NOT EXISTS (
      SELECT 1 FROM profile_connections pc JOIN accounts sibling ON sibling.id = pc.connection_id
      WHERE pc.profile_id = ? AND sibling.kind = removed.kind AND sibling.scope = removed.scope
    )
  ''',
        variables: [Variable.withString(connectionId), Variable.withString(profileId)],
      )
      .getSingleOrNull();
  final id = result?.readNullable<String>('scope');
  if (id != null) await db.clearOfflineDataForProfileScope(profileId, id);
}

/// A cascading deletion also fires this trigger. The selected account may
/// have already disappeared from connections, so use its key on the OLD join.
Future<void> installAccountSelectionTrigger(AppDatabase db) => db.customStatement('''
  CREATE TRIGGER IF NOT EXISTS restore_media_browser_selection
  AFTER DELETE ON profile_connections
  WHEN OLD.selected_server_key IS NOT NULL
  BEGIN
    UPDATE profile_connections SET selected_server_key = OLD.selected_server_key
    WHERE profile_id = OLD.profile_id AND connection_id = (
      SELECT pc.connection_id
      FROM profile_connections pc JOIN connections c ON c.id = pc.connection_id
      WHERE pc.profile_id = OLD.profile_id AND ($_slot) = OLD.selected_server_key
      ORDER BY pc.is_default DESC, pc.connection_id ASC
      LIMIT 1
    );
  END
''');

/// Preserve explicit selections. Seed missing groups on upgrade or when
/// restoring a pre-v27 tvOS image, without touching tokens, scopes or ids.
Future<void> seedMediaBrowserAccountSelections(AppDatabase db) async {
  final rows = await db.customSelect('''
    SELECT pc.profile_id, pc.connection_id, pc.selected_server_key, $_slot AS slot
    FROM profile_connections pc JOIN connections c ON c.id = pc.connection_id
    ORDER BY pc.profile_id, pc.is_default DESC, pc.connection_id
  ''').get();
  final filled = <(String, String)>{};
  for (final row in rows) {
    final selected = row.readNullable<String>('selected_server_key');
    if (selected != null) {
      if (selected != row.readNullable<String>('slot')) {
        throw const FormatException('Invalid MediaBrowser account selection');
      }
      filled.add((row.read<String>('profile_id'), selected));
    }
  }
  for (final row in rows) {
    final profileId = row.read<String>('profile_id');
    final slot = row.readNullable<String>('slot');
    if (slot == null || !filled.add((profileId, slot))) continue;
    final id = row.read<String>('connection_id');
    await (db.update(db.profileConnections)..where((t) => t.profileId.equals(profileId) & t.connectionId.equals(id)))
        .write(ProfileConnectionsCompanion(selectedServerKey: Value(slot)));
  }
}
