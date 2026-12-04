import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/connection/connection.dart';
import 'package:plezy/connection/plex_account_setup.dart';
import 'package:plezy/profiles/profile.dart';
import 'package:plezy/profiles/profile_connection.dart';

import '../test_helpers/prefs.dart';
import '../test_helpers/profile_stack.dart';

void main() {
  setUp(resetSharedPreferencesForTest);

  for (final legacyUuid in ['new-uuid', 'different-uuid', '']) {
    test('registration preserves identity when legacy lookup returns "$legacyUuid"', () async {
      final stack = await ProfileStack.create();
      addTearDown(stack.dispose);
      final legacy = PlexAccountConnection(
        id: 'plex.device',
        accountToken: 'old-login',
        clientIdentifier: 'device',
        accountLabel: 'old',
        createdAt: DateTime(2026),
      );
      await stack.connections.upsert(legacy);
      await stack.profiles.upsert(Profile.local(id: 'local', displayName: 'Local', createdAt: DateTime(2026)));
      await stack.profileConnections.upsert(
        ProfileConnection(
          profileId: 'local',
          connectionId: legacy.id,
          userIdentifier: 'user-a',
          userToken: 'switched-a',
        ),
      );
      final result = await registerPlexAccountFromToken(
        token: 'new-login',
        clientIdentifier: 'device',
        storage: stack.storage,
        connections: stack.connections,
        profileConnections: stack.profileConnections,
        plexHome: stack.plexHome,
        fetchServers: (_) async => [],
        fetchUserInfo: (token) async {
          if (token == 'new-login') return {'uuid': 'new-uuid'};
          expect(token, 'old-login');
          if (legacyUuid.isEmpty) throw StateError('Identity unavailable');
          return {'uuid': legacyUuid};
        },
      );
      final migrated = legacyUuid == 'new-uuid';
      expect(result.existedBefore, migrated);
      expect(await stack.connections.get(legacy.id), migrated ? isNull : isA<PlexAccountConnection>());
      final newRow = await stack.profileConnections.get('local', result.connection.id);
      expect(newRow?.userToken, migrated ? 'switched-a' : null);
      if (!migrated) expect((await stack.profileConnections.get('local', legacy.id))?.userToken, 'switched-a');
    });
  }

  test('two unidentifiable sign-ins cannot overwrite each other on the same device', () async {
    final stack = await ProfileStack.create();
    addTearDown(stack.dispose);
    Future<PlexAccountRegistration> register(String token, {String? uuid}) => registerPlexAccountFromToken(
      token: token,
      clientIdentifier: 'device',
      storage: stack.storage,
      connections: stack.connections,
      profileConnections: stack.profileConnections,
      plexHome: stack.plexHome,
      fetchServers: (_) async => [],
      fetchUserInfo: (candidate) async => {'uuid': candidate == token ? uuid : null},
    );
    final a = await register('a');
    final b = await register('b');
    expect(b.connection.id, isNot(a.connection.id));
    expect((await register('b')).connection.id, b.connection.id);
    final known = await register('b', uuid: 'b-uuid');
    expect(known.existedBefore, isTrue);
    expect(await stack.connections.get(b.connection.id), isNull);
    expect((await stack.connections.getPlexAccount(a.connection.id))!.accountToken, 'a');
  });
}
