import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/connection/connection.dart';
import 'package:plezy/models/plex/plex_home_user.dart';
import 'package:plezy/profiles/profile.dart';
import 'package:plezy/profiles/profile_connection.dart';
import 'package:plezy/providers/catalog_sources_provider.dart';
import 'package:plezy/providers/seerr_account_provider.dart';

import '../test_helpers/prefs.dart';
import '../test_helpers/profile_stack.dart';

void main() {
  setUp(resetSharedPreferencesForTest);

  for (final (user, expected) in [('', 'owner-token'), ('owner', 'owner-token'), ('child', null)]) {
    test('tokenless local profile can only fall back for an account-owner binding ($user)', () async {
      final stack = await ProfileStack.create();
      addTearDown(stack.dispose);
      final account = PlexAccountConnection(
        id: 'plex.owner',
        accountToken: 'owner-token',
        clientIdentifier: 'device',
        accountLabel: 'owner',
        createdAt: DateTime(2026),
      );
      await stack.connections.upsert(account);
      await stack.profiles.upsert(Profile.local(id: 'local', displayName: 'Local', createdAt: DateTime(2026)));
      await stack.profileConnections.upsert(
        ProfileConnection(profileId: 'local', connectionId: account.id, userIdentifier: user),
      );
      await stack.storage.setActiveProfileId('local');
      final discover = await resolvePlexDiscoverSession(
        activeProfile: stack.active,
        connections: stack.connections,
        profileConnections: stack.profileConnections,
      );
      expect(discover?.accessToken, expected);
    });
  }
  for (final (user, admin, rowUser, token, expected) in [
    ('child', false, '', '', null),
    ('child', false, 'foreign', 'switched', null),
    ('child', false, 'child', 'owner-token', null),
    ('child', false, 'child', 'switched', 'switched'),
    ('owner', true, '', '', 'owner-token'),
  ]) {
    test('Discover and Seerr use the correct Home credential ($user/$rowUser/$token)', () async {
      final homeUser = PlexHomeUser.fromJson({'id': 1, 'uuid': user, 'title': user, 'admin': admin});
      final stack = await ProfileStack.create(homeUsers: [homeUser]);
      addTearDown(stack.dispose);
      final account = PlexAccountConnection(
        id: 'plex.owner',
        accountToken: 'owner-token',
        clientIdentifier: 'device',
        accountLabel: 'owner',
        createdAt: DateTime(2026),
      );
      await stack.connections.upsert(account);
      final profile = Profile.virtualPlexHome(connectionId: account.id, homeUser: homeUser);
      await stack.plexHome.refresh(account);
      await stack.storage.setActiveProfileId(profile.id);
      if (token.isNotEmpty) {
        await stack.profileConnections.upsert(
          ProfileConnection(profileId: profile.id, connectionId: account.id, userIdentifier: rowUser, userToken: token),
        );
      }
      await stack.active.initialize();
      expect(stack.active.activeId, profile.id);
      final discover = await resolvePlexDiscoverSession(
        activeProfile: stack.active,
        connections: stack.connections,
        profileConnections: stack.profileConnections,
      );
      final seerr = buildSeerrPlexTokenSupplier(
        activeProfile: stack.active,
        connections: stack.connections,
        profileConnections: stack.profileConnections,
      );
      expect(discover?.accessToken, expected);
      expect(await seerr(), expected);
    });
  }
}
