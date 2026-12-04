import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plezy/focus/input_mode_tracker.dart';
import 'package:plezy/media/media_backend.dart';
import 'package:plezy/media/media_item.dart';
import 'package:plezy/media/media_kind.dart';
import 'package:plezy/providers/multi_server_provider.dart';
import 'package:plezy/screens/libraries/folder_tree_view.dart';
import 'package:plezy/services/jellyfin_client.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/theme/mono_theme.dart';
import 'package:provider/provider.dart';

import '../../test_helpers/backend_client_fixtures.dart';
import '../../test_helpers/home_startup_fixtures.dart';
import '../../test_helpers/multi_server_fixtures.dart';
import '../../test_helpers/prefs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    await SettingsService.getInstance();
  });

  testWidgets('Jellyfin music artists and albums expand through direct children', (tester) async {
    var trackName = 'Track One';
    final client = JellyfinClient.forTesting(
      connection: testJellyfinConnection(machineId: 'music-server'),
      httpClient: MockClient((request) async {
        final parentId = request.url.queryParameters['ParentId'];
        final foldersOnly = request.url.queryParameters['IncludeItemTypes'] == 'Folder,CollectionFolder';
        final items = foldersOnly
            ? const <Map<String, Object?>>[]
            : switch (parentId) {
                'music-library' => const [
                  {'Id': 'artist-1', 'Name': 'Artist One', 'Type': 'MusicArtist', 'IsFolder': true},
                ],
                'artist-1' => const [
                  {
                    'Id': 'album-1',
                    'Name': 'Album One',
                    'Type': 'MusicAlbum',
                    'IsFolder': true,
                    'AlbumArtists': [
                      {'Id': 'artist-1', 'Name': 'Artist One'},
                    ],
                  },
                ],
                'album-1' => [
                  {'Id': 'track-1', 'Name': trackName, 'Type': 'Audio', 'AlbumId': 'album-1', 'Album': 'Album One'},
                ],
                _ => const <Map<String, Object?>>[],
              };
        return http.Response(
          jsonEncode({'Items': items, 'TotalRecordCount': items.length}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    final provider = testMultiServer(clients: [client]).provider;

    await tester.pumpWidget(
      ChangeNotifierProvider<MultiServerProvider>.value(
        value: provider,
        child: InputModeTracker(
          child: MaterialApp(
            theme: monoTheme(dark: true),
            home: Scaffold(
              body: CustomScrollView(
                slivers: const [
                  FolderTreeView(libraryKey: 'music-library', serverId: 'music-server', libraryKind: MediaKind.artist),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Artist One'), findsOneWidget);
    expect(find.text('Album One'), findsNothing);

    await tester.tap(find.text('Artist One'));
    await tester.pumpAndSettle();
    expect(find.text('Album One'), findsOneWidget);
    expect(find.text('Track One'), findsNothing);

    await tester.tap(find.text('Album One'));
    await tester.pumpAndSettle();
    expect(find.text('Track One'), findsOneWidget);
    final tree = tester.state<FolderTreeViewState>(find.byType(FolderTreeView));
    trackName = 'Updated';
    final refresh = tree.refresh();
    await tester.pumpAndSettle();
    expect(await refresh, isTrue);
    expect(find.text('Track One'), findsNothing);
    expect(find.text('Updated'), findsOneWidget);

    await tester.tap(find.text('Album One'));
    await tester.pumpAndSettle();
    trackName = 'Changed while collapsed';
    final nextRefresh = tree.refresh();
    await tester.pumpAndSettle();
    expect(await nextRefresh, isTrue);
    expect(find.text('Changed while collapsed'), findsNothing);
    await tester.tap(find.text('Album One'));
    await tester.pumpAndSettle();
    expect(find.text('Changed while collapsed'), findsOneWidget);
  });

  testWidgets('collapsing between child pages survives later pages and completion', (tester) async {
    final client = _PagedFoldersClient();
    final servers = testMultiServer(clients: [client]);
    await tester.pumpWidget(
      ChangeNotifierProvider<MultiServerProvider>.value(
        value: servers.provider,
        child: InputModeTracker(
          child: MaterialApp(
            theme: monoTheme(dark: true),
            home: const Scaffold(
              body: CustomScrollView(
                slivers: [FolderTreeView(libraryKey: 'lib', serverId: 'srv')],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Root'));
    await tester.pump();
    expect(find.text('First'), findsOneWidget);
    await tester.tap(find.text('Root'));
    await tester.pump();
    final all = [client.folder('First'), client.folder('Second')];
    client.onPage!(all);
    await tester.pump();
    expect(find.text('First'), findsNothing);
    client.finalPage.complete(all);
    await tester.pumpAndSettle();
    expect(find.text('Second'), findsNothing);
    await tester.tap(find.text('Root'));
    await tester.pumpAndSettle();
    expect(find.text('Second'), findsOneWidget);
    expect(client.loads, 1);
  });

  testWidgets('refresh reports whether the root listing landed', (tester) async {
    var failNext = false;
    final client = JellyfinClient.forTesting(
      connection: testJellyfinConnection(machineId: 'srv'),
      httpClient: MockClient((request) async {
        if (failNext) return http.Response('down', 500);
        final foldersOnly = request.url.queryParameters['IncludeItemTypes'] == 'Folder,CollectionFolder';
        final items = foldersOnly
            ? const <Map<String, Object?>>[]
            : const [
                {'Id': 'f1', 'Name': 'Folder One', 'Type': 'Folder', 'IsFolder': true},
              ];
        return http.Response(
          jsonEncode({'Items': items, 'TotalRecordCount': items.length}),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    final provider = testMultiServer(clients: [client]).provider;
    final key = GlobalKey<FolderTreeViewState>();

    await tester.pumpWidget(
      ChangeNotifierProvider<MultiServerProvider>.value(
        value: provider,
        child: InputModeTracker(
          child: MaterialApp(
            theme: monoTheme(dark: true),
            home: Scaffold(
              body: CustomScrollView(
                slivers: [FolderTreeView(key: key, libraryKey: 'lib', serverId: 'srv', libraryKind: MediaKind.movie)],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Folder One'), findsOneWidget);

    final refreshed = key.currentState!.refresh();
    await tester.pumpAndSettle();
    expect(await refreshed, isTrue);

    failNext = true;
    final failed = key.currentState!.refresh();
    await tester.pumpAndSettle();
    expect(await failed, isFalse);
  });
}

class _PagedFoldersClient extends HomeStartupClient {
  _PagedFoldersClient() : super('srv');

  final finalPage = Completer<List<MediaItem>>();
  void Function(List<MediaItem>)? onPage;
  int loads = 0;

  MediaItem folder(String id) => MediaItem(id: id, title: id, backend: MediaBackend.plex, kind: MediaKind.folder);

  @override
  Future<List<MediaItem>> fetchLibraryFolders(String libraryId, {void Function(List<MediaItem>)? onPage}) async => [
    folder('Root'),
  ];

  @override
  Future<List<MediaItem>> fetchFolderChildren(
    MediaItem folder, {
    String? libraryId,
    String? libraryTitle,
    void Function(List<MediaItem>)? onPage,
  }) {
    loads++;
    this.onPage = onPage;
    onPage!([this.folder('First')]);
    return finalPage.future;
  }
}
