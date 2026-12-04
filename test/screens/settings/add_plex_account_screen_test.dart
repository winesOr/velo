import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:plezy/connection/connection.dart';
import 'package:plezy/connection/connection_registry.dart';
import 'package:plezy/connection/plex_account_setup.dart';
import 'package:plezy/database/app_database.dart';
import 'package:plezy/focus/input_mode_tracker.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/profiles/plex_home_service.dart';
import 'package:plezy/profiles/profile.dart';
import 'package:plezy/profiles/profile_connection.dart';
import 'package:plezy/profiles/profile_connection_registry.dart';
import 'package:plezy/screens/auth/plex_pin_auth_flow.dart';
import 'package:plezy/screens/settings/add_plex_account_screen.dart';
import 'package:plezy/services/credential_vault.dart';
import 'package:plezy/services/storage_service.dart';
import 'package:plezy/theme/mono_theme.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/prefs.dart';
import '../../test_helpers/profile_stack.dart';

void main() {
  setUp(() {
    resetSharedPreferencesForTest();
    CredentialVault.resetKeyForTesting();
    PackageInfo.setMockInitialValues(
      appName: 'Velo',
      packageName: 'test',
      version: '1',
      buildNumber: '1',
      buildSignature: '',
    );
  });

  for (final scenario in ['new unbound account', 'existing account', 'concurrent binding', 'global account']) {
    testWidgets('leaving during registration correctly handles $scenario', (tester) async {
      final stack = await ProfileStack.create();
      addTearDown(stack.dispose);
      final target = Profile.local(id: 'target', displayName: 'Target', createdAt: DateTime(2026));
      await stack.profiles.upsert(target);
      final connection = PlexAccountConnection(
        id: 'plex.test',
        accountToken: 'test-token',
        clientIdentifier: 'test-device',
        accountLabel: 'Test',
        createdAt: DateTime(2026),
      );
      final registration = Completer<PlexAccountRegistration>();

      await tester.pumpWidget(
        TranslationProvider(
          child: MultiProvider(
            providers: [
              Provider<AppDatabase>.value(value: stack.db),
              Provider<ConnectionRegistry>.value(value: stack.connections),
              Provider<ProfileConnectionRegistry>.value(value: stack.profileConnections),
              Provider<PlexHomeService>.value(value: stack.plexHome),
              Provider<StorageService>.value(value: stack.storage),
            ],
            child: InputModeTracker(
              child: MaterialApp(
                theme: monoTheme(dark: true),
                home: AddPlexAccountScreen(
                  targetProfile: scenario == 'global account' ? null : target,
                  registerAccount: (_) => registration.future,
                ),
              ),
            ),
          ),
        ),
      );
      final finished = tester.widget<PlexPinAuthFlow>(find.byType(PlexPinAuthFlow)).onTokenReceived('test-token');
      await tester.pumpWidget(const SizedBox());
      await stack.connections.upsert(connection);
      if (scenario == 'concurrent binding') {
        await stack.profileConnections.upsert(
          ProfileConnection(profileId: target.id, connectionId: connection.id, userIdentifier: 'home-user'),
        );
      }
      registration.complete((
        connection: connection,
        homeUsersFetched: true,
        existedBefore: scenario == 'existing account',
        username: 'Test',
        email: '',
      ));
      await finished;

      expect(await stack.connections.get(connection.id), scenario == 'new unbound account' ? isNull : isNotNull);
      if (scenario == 'concurrent binding') {
        expect(await stack.profileConnections.get(target.id, connection.id), isNotNull);
      }
      expect(tester.takeException(), isNull);
    });
  }
}
