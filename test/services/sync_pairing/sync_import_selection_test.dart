import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/connection/connection.dart';
import 'package:plezy/connection/connection_registry.dart';
import 'package:plezy/database/app_database.dart';
import 'package:plezy/media/media_browser_dialect.dart';
import 'package:plezy/profiles/plex_home_service.dart';
import 'package:plezy/profiles/profile_connection.dart';
import 'package:plezy/profiles/profile_connection_registry.dart';
import 'package:plezy/profiles/profile_registry.dart';
import 'package:plezy/services/storage_service.dart';
import 'package:plezy/services/sync_pairing/sync_import_service.dart';
import 'package:plezy/services/sync_pairing/sync_pairing_protocol.dart';

import '../../test_helpers/prefs.dart';

void main() {
  test(
    'TV imports an explicit selection, retains it for older senders, and rejects conflicting selections atomically',
    () async {
      resetSharedPreferencesForTest();
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final registry = ProfileConnectionRegistry(db);
      final connections = ConnectionRegistry(db);
      final home = PlexHomeService(connections: connections, profileConnections: registry);
      addTearDown(home.dispose);
      final service = SyncImportService(
        connections: connections,
        profiles: ProfileRegistry(db),
        profileConnections: registry,
        plexHome: home,
        storage: await StorageService.getInstance(),
      );
      final account = JellyfinConnection(
        id: 'machine-1/user-1',
        dialect: MediaBrowserDialect.emby,
        serverMachineId: 'machine-1',
        serverName: 'Home',
        baseUrl: 'https://home.example',
        userId: 'user-1',
        userName: 'First',
        accessToken: 'test-a',
        deviceId: 'device',
        createdAt: DateTime.fromMillisecondsSinceEpoch(1),
      );
      final second = account.copyWith(id: 'machine-1/user-2', userId: 'user-2');
      const profileId = 'profile';
      final firstBinding = ProfileConnection(
        profileId: profileId,
        connectionId: account.id,
        userIdentifier: account.userId,
        isDefault: true,
      );
      final nextBinding = firstBinding.copyWith(
        connectionId: second.id,
        userIdentifier: second.userId,
        isDefault: false,
      );
      SyncPayload payload(bool first, bool next) => SyncPayload(
        connections: [account, second],
        profiles: [
          SyncableProfile(
            id: profileId,
            kind: 'local',
            displayName: 'Home',
            connectionIds: [account.id, second.id],
            isDefault: true,
          ),
        ],
        profileConnections: [
          firstBinding.copyWith(isSelectedForServer: first),
          nextBinding.copyWith(isSelectedForServer: next),
        ],
        plexHomeUsers: const {},
        activeProfileId: profileId,
        hostId: 'test',
      );
      Future<String> selected() async => (await registry.listForProfile(
        firstBinding.profileId,
      )).singleWhere((pc) => pc.isSelectedForServer).connectionId;
      await service.apply(payload(false, false));
      expect(await selected(), account.id);
      await service.apply(payload(false, true));
      expect(await selected(), second.id);
      await service.apply(payload(false, false));
      expect(await selected(), second.id);
      await expectLater(service.apply(payload(true, true)), throwsFormatException);
      expect(await selected(), second.id);
    },
  );
}
