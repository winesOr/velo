import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/connection/connection.dart';
import 'package:plezy/connection/connection_registry.dart';
import 'package:plezy/connection/server_routes.dart';
import 'package:plezy/database/app_database.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_browser_dialect.dart';
import 'package:plezy/services/credential_vault.dart';
import 'package:plezy/services/plex_auth_service.dart';

import '../test_helpers/prefs.dart';

JellyfinConnection _jellyfin({String id = 'srv-1', int createdAtMs = 1_000_000}) {
  return JellyfinConnection(
    id: id,
    baseUrl: 'https://jellyfin.local',
    serverName: 'Home',
    serverMachineId: 'jf-machine-$id',
    userId: 'user-$id',
    userName: 'edde',
    accessToken: 'tok-$id',
    deviceId: 'dev-1',
    createdAt: DateTime.fromMillisecondsSinceEpoch(createdAtMs),
  );
}

JellyfinConnection _emby({String id = 'emby-1', String accessToken = 'emby-token', int createdAtMs = 1_000_000}) {
  return JellyfinConnection(
    id: id,
    baseUrl: 'https://emby.local',
    serverName: 'Emby Home',
    serverMachineId: 'emby-machine-$id',
    userId: 'user-$id',
    userName: 'edde',
    accessToken: accessToken,
    deviceId: 'dev-1',
    dialect: MediaBrowserDialect.emby,
    createdAt: DateTime.fromMillisecondsSinceEpoch(createdAtMs),
  );
}

PlexAccountConnection _plex({String id = 'plex-1'}) {
  return PlexAccountConnection(
    id: id,
    accountToken: 'tok-$id',
    clientIdentifier: 'cid-$id',
    accountLabel: 'me@example.com',
    servers: [
      PlexServer(
        name: 'Server $id',
        clientIdentifier: 'server-$id',
        accessToken: 'server-token-$id',
        connections: [
          PlexConnection(
            protocol: 'https',
            address: 'plex.example.com',
            port: 443,
            uri: 'https://plex.example.com',
            local: false,
            relay: false,
            ipv6: false,
          ),
        ],
        owned: true,
      ),
    ],
    createdAt: DateTime.fromMillisecondsSinceEpoch(1_000_000),
  );
}

void main() {
  late AppDatabase db;
  late ConnectionRegistry registry;

  setUp(() {
    resetSharedPreferencesForTest();
    db = AppDatabase.forTesting(NativeDatabase.memory());
    registry = ConnectionRegistry(db);
  });

  tearDown(() async {
    await db.close();
  });

  group('ConnectionRegistry', () {
    for (final remove in [true, false]) {
      test('validated refresh loses to a concurrent ${remove ? 'logout' : 'credential rotation'}', () async {
        final original = _plex();
        await registry.upsert(original);
        final stored = (await registry.getPlexAccount(original.id))!;
        final replacement = original.copyWith(accountToken: 'reauthenticated');
        final replacementJson = jsonEncode(
          await CredentialVault.protectConnectionConfig('plex', replacement.toConfigJson()),
        );
        Future<void>? mutation;
        final refresh = registry.upsert(
          stored.copyWith(servers: []),
          expected: stored,
          checkCurrent: () {
            // The registry has already selected the row. Queue a second writer
            // while the refresh decrypts the expectation and encrypts new data.
            mutation ??= remove
                ? db.customStatement('DELETE FROM connections WHERE id = ?', [stored.id])
                : db.customStatement('UPDATE connections SET config_json = ? WHERE id = ?', [
                    replacementJson,
                    stored.id,
                  ]);
          },
        );
        await expectLater(refresh, throwsStateError);
        await mutation;
        final result = await registry.getPlexAccount(stored.id);
        if (remove) {
          expect(result, isNull);
        } else {
          expect(result?.accountToken, replacement.accountToken);
          expect(result?.servers, hasLength(1));
        }
      });
    }

    test('route names and manual selection survive stale token refreshes', () async {
      final original = _jellyfin();
      await registry.upsert(original);
      final settings = ServerRouteSettings(
        routes: const [
          ServerRoute(name: 'Primary', url: 'https://jellyfin.local'),
          ServerRoute(name: 'Backup', url: 'https://backup.local'),
        ],
        selectedUrl: 'https://backup.local',
      );
      final configured = original.copyWith(serverRoutes: {original.serverMachineId: settings});
      await registry.upsert(configured, expected: original, updateServerRoutes: true);
      // A callback from the old client still carries the old metadata.
      final refreshedToken = '${original.accessToken}-refreshed';
      await registry.upsert(original.copyWith(accessToken: refreshedToken));
      final restored = await registry.get(original.id) as JellyfinConnection;
      expect(restored.accessToken, refreshedToken);
      expect(restored.serverRoutes[original.serverMachineId]!.selectedUrl, 'https://backup.local');
      expect(restored.serverRoutes[original.serverMachineId]!.routes.last.name, 'Backup');
      final primaryOnly = restored.copyWith(
        serverRoutes: {
          original.serverMachineId: ServerRouteSettings(routes: [settings.routes.first]),
        },
      );
      await registry.upsert(primaryOnly, expected: restored, updateServerRoutes: true);
      final deleted = await registry.get(original.id) as JellyfinConnection;
      expect(deleted.serverRoutes[original.serverMachineId]!.routes.length, 1);
      expect(deleted.serverRoutes[original.serverMachineId]!.selectedUrl, isNull);
      await registry.upsert(
        deleted.copyWith(serverRoutes: {original.serverMachineId: const ServerRouteSettings()}),
        expected: deleted,
        updateServerRoutes: true,
      );
      final cleared = await registry.get(original.id) as JellyfinConnection;
      expect(cleared.serverRoutes[original.serverMachineId]!.routes, isEmpty);
      expect(cleared.serverRoutes[original.serverMachineId]!.effectiveUrl, isNull);
      expect(cleared.baseUrls, original.baseUrls);
      expect(cleared.accessToken, refreshedToken);
    });

    test('a late MediaBrowser probe cannot resurrect a removed login or restore its retired token', () async {
      final original = _emby();
      await registry.upsert(original);
      final probe = original.copyWith(isAdministrator: true);
      await registry.updateMediaBrowserSession(probe);
      expect((await registry.get(original.id) as JellyfinConnection).isAdministrator, isTrue);
      await registry.upsert(original.copyWith(accessToken: 'renewed', deviceId: 'new-device'));
      await registry.updateMediaBrowserSession(probe);
      final renewed = await registry.get(original.id) as JellyfinConnection;
      expect(renewed.accessToken, 'renewed');
      expect(renewed.isAdministrator, isFalse);
      await registry.remove(original.id);
      await registry.updateMediaBrowserSession(probe);
      expect(await registry.get(original.id), isNull);
    });

    test('list() returns empty when no connections stored', () async {
      expect(await registry.list(), isEmpty);
    });

    test('upserted connection round-trips through list()', () async {
      await registry.upsert(_jellyfin(id: 'a'));
      final list = await registry.list();
      expect(list.length, 1);
      expect(list.first.id, 'a');
    });

    test('upsert preserves type discriminator (Plex vs Jellyfin)', () async {
      await registry.upsert(_plex(id: 'p'));
      await registry.upsert(_jellyfin(id: 'j'));

      final plex = await registry.get('p');
      final jelly = await registry.get('j');
      expect(plex, isA<PlexAccountConnection>());
      expect(jelly, isA<JellyfinConnection>());

      expect((plex as PlexAccountConnection).accountToken, 'tok-p');
      expect((jelly as JellyfinConnection).baseUrl, 'https://jellyfin.local');
    });

    test('Emby upsert preserves its persisted discriminator and connection dialect', () async {
      await registry.upsert(_emby(id: 'e'));

      final restored = await registry.get('e') as JellyfinConnection;
      final row = await (db.select(db.connections)..where((table) => table.id.equals('e'))).getSingle();

      expect(restored.dialect, MediaBrowserDialect.emby);
      expect(restored.kind, MediaBackend.emby);
      expect(restored.kind.id, 'emby');
      expect(row.kind, 'emby');
    });

    test('Jellyfin and Emby rows coexist and round-trip to their own dialects', () async {
      await registry.upsert(_jellyfin(id: 'j'));
      await registry.upsert(_emby(id: 'e'));

      final jellyfin = await registry.get('j') as JellyfinConnection;
      final emby = await registry.get('e') as JellyfinConnection;
      final rows = await db.select(db.connections).get();
      final kindById = {for (final row in rows) row.id: row.kind};

      expect(jellyfin.dialect, MediaBrowserDialect.jellyfin);
      expect(jellyfin.kind, MediaBackend.jellyfin);
      expect(emby.dialect, MediaBrowserDialect.emby);
      expect(emby.kind, MediaBackend.emby);
      expect(kindById, {'j': 'jellyfin', 'e': 'emby'});
    });

    test('upsert encrypts tokens at rest and decrypts on read', () async {
      await registry.upsert(_plex(id: 'p'));
      await registry.upsert(_jellyfin(id: 'j'));
      await registry.upsert(_emby(id: 'e', accessToken: 'emby-raw-token'));

      final rows = await db.select(db.connections).get();
      expect(rows.singleWhere((r) => r.id == 'p').configJson, isNot(contains('tok-p')));
      expect(rows.singleWhere((r) => r.id == 'p').configJson, isNot(contains('server-token-p')));
      expect(rows.singleWhere((r) => r.id == 'j').configJson, isNot(contains('tok-j')));
      expect(rows.singleWhere((r) => r.id == 'e').configJson, isNot(contains('emby-raw-token')));

      expect((await registry.get('p') as PlexAccountConnection).accountToken, 'tok-p');
      expect((await registry.get('p') as PlexAccountConnection).servers.single.accessToken, 'server-token-p');
      expect((await registry.get('j') as JellyfinConnection).accessToken, 'tok-j');
      expect((await registry.get('e') as JellyfinConnection).accessToken, 'emby-raw-token');
    });

    test('read migrates legacy plaintext Plex server tokens', () async {
      final plex = _plex(id: 'legacy');
      final config = plex.toConfigJson();
      config['accountToken'] = await CredentialVault.protect(plex.accountToken);
      await db
          .into(db.connections)
          .insert(
            ConnectionsCompanion.insert(
              id: plex.id,
              kind: plex.kind.id,
              displayName: plex.displayName,
              configJson: jsonEncode(config),
              createdAt: plex.createdAt.millisecondsSinceEpoch,
            ),
          );

      final restored = await registry.get('legacy') as PlexAccountConnection;
      expect(restored.accountToken, 'tok-legacy');
      expect(restored.servers.single.accessToken, 'server-token-legacy');

      final row = await (db.select(db.connections)..where((t) => t.id.equals('legacy'))).getSingle();
      expect(row.configJson, isNot(contains('server-token-legacy')));
    });

    test('remove deletes a row', () async {
      await registry.upsert(_jellyfin(id: 'a'));
      await registry.upsert(_jellyfin(id: 'b'));
      await registry.remove('a');
      expect((await registry.list()).map((c) => c.id).toList(), ['b']);
      await registry.remove('b');
      expect(await registry.list(), isEmpty);
    });

    test('re-upsert preserves the original creation order', () async {
      // Regression: creation order decides which connection lends a profile
      // its picture (issue #1667) and which row `remove` promotes to default.
      // Re-authenticating rebuilds the model with `DateTime.now()` under the
      // same stable id, so an unguarded writer restamped the originally-first
      // connection and shuffled it to last.
      await registry.upsert(_jellyfin(id: 'first', createdAtMs: 1_000_000));
      await registry.upsert(_jellyfin(id: 'second', createdAtMs: 2_000_000));

      await registry.upsert(_jellyfin(id: 'first', createdAtMs: 9_000_000));

      final list = await registry.list();
      expect(list.map((c) => c.id).toList(), ['first', 'second']);
      expect(list.first.createdAt, DateTime.fromMillisecondsSinceEpoch(1_000_000));
    });

    test('a genuinely new connection keeps the creation time it was built with', () async {
      await registry.upsert(_jellyfin(id: 'a', createdAtMs: 5_000_000));

      expect((await registry.list()).single.createdAt, DateTime.fromMillisecondsSinceEpoch(5_000_000));
    });
  });
}
