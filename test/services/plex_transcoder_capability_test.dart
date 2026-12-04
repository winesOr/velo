import 'dart:convert';
import 'package:plezy/media/ids.dart';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:plezy/database/app_database.dart';
import 'package:plezy/services/plex_api_cache.dart';
import 'package:plezy/services/plex_client.dart';

import '../test_helpers/backend_client_fixtures.dart';

void main() {
  late AppDatabase db;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    PlexApiCache.initialize(db);
  });

  tearDown(() async {
    await db.close();
  });

  group('Plex transcoder capability', () {
    test('client probe fails open when transcoderVideo is absent', () async {
      final client = _makeClient({'friendlyName': 'Plex'});
      addTearDown(client.close);

      final supported = await client.serverSupportsVideoTranscoding();

      expect(supported, isTrue);
      expect(client.capabilities.videoTranscoding, isTrue);
    });

    test('client probe preserves explicit transcoderVideo false', () async {
      final client = _makeClient({'transcoderVideo': false});
      addTearDown(client.close);

      final supported = await client.serverSupportsVideoTranscoding();

      expect(supported, isFalse);
      expect(client.capabilities.videoTranscoding, isFalse);
    });

    test('connection probe keeps absent transcoderVideo unknown', () async {
      final server = await _startRootServer({'friendlyName': 'Plex'});
      addTearDown(() async => server.close(force: true));

      final result = await PlexClient.testConnectionWithLatency(
        _serverBaseUrl(server),
        'token',
        expectedMachineId: 'server-id',
        timeout: const Duration(seconds: 2),
        clientIdentifier: 'client-id',
      );

      expect(result.success, isTrue);
      expect(result.transcoderVideo, isNull);
    });

    test('mismatched public identity prevents authenticated latency probes', () async {
      final requests = <String>[];
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen((request) async {
        requests.add(request.uri.path);
        expect(request.headers.value('X-Plex-Token'), isNull);
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode({
            'MediaContainer': {'machineIdentifier': 'other'},
          }),
        );
        await request.response.close();
      });
      final result = await PlexClient.testConnectionWithAverageLatency(
        _serverBaseUrl(server),
        'token',
        expectedMachineId: 'server-id',
      );
      expect(result.success, isFalse);
      expect(requests, ['/identity']);
    });

    test('connection probe preserves explicit transcoderVideo false', () async {
      final server = await _startRootServer({'transcoderVideo': false});
      addTearDown(() async => server.close(force: true));

      final result = await PlexClient.testConnectionWithLatency(
        _serverBaseUrl(server),
        'token',
        expectedMachineId: 'server-id',
        timeout: const Duration(seconds: 2),
        clientIdentifier: 'client-id',
      );

      expect(result.success, isTrue);
      expect(result.transcoderVideo, isFalse);
    });
  });
}

PlexClient _makeClient(Map<String, dynamic> rootContainer) {
  return testPlexClient(
    serverId: ServerId('server-id'),
    handler: (request) async {
      expect(request.url.path, '/');
      return http.Response(
        jsonEncode({'MediaContainer': rootContainer}),
        200,
        headers: {'content-type': 'application/json'},
      );
    },
  );
}

Future<HttpServer> _startRootServer(Map<String, dynamic> rootContainer) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    if (request.uri.path == '/identity') {
      expect(request.headers.value('X-Plex-Token'), isNull);
      request.response.headers.contentType = ContentType.json;
      request.response.write(
        jsonEncode({
          'MediaContainer': {'machineIdentifier': 'server-id'},
        }),
      );
      await request.response.close();
      return;
    }
    if (request.uri.path != '/') {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    request.response.statusCode = HttpStatus.ok;
    request.response.headers.contentType = ContentType.json;
    expect(request.headers.value('X-Plex-Token'), 'token');
    request.response.write(
      jsonEncode({
        'MediaContainer': {'machineIdentifier': 'server-id', ...rootContainer},
      }),
    );
    await request.response.close();
  });
  return server;
}

String _serverBaseUrl(HttpServer server) => 'http://${server.address.host}:${server.port}';
