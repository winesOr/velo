import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plezy/exceptions/media_server_exceptions.dart';
import 'package:plezy/utils/media_server_http_client.dart';

void main() {
  const credentials = {
    'X-Plex-Token': 'plex',
    'X-Emby-Token': 'emby',
    'X-MediaBrowser-Token': 'mb',
    'Authorization': 'auth',
    'Cookie': 'session',
  };

  test('same-origin hops retain credentials and crossing ports permanently drops them', () async {
    final hops = <http.Request>[];
    final client = MediaServerHttpClient(
      baseUrl: 'https://media.test',
      defaultHeaders: credentials,
      client: MockClient((request) async {
        hops.add(request);
        final location = switch (request.url.path) {
          '/one' => '/two',
          '/two' => 'https://media.test:8443/three',
          '/three' => 'https://media.test/final',
          _ => null,
        };
        return location == null ? http.Response('ok', 200) : http.Response('', 302, headers: {'Location': location});
      }),
    );
    addTearDown(client.close);
    final response = await client.get('/one', headers: {'Accept': 'application/json'});
    expect(response.requestUri.toString(), 'https://media.test/one');
    expect(response.effectiveUri.toString(), 'https://media.test/final');
    expect(hops, hasLength(4));
    for (final (idx, request) in hops.indexed) {
      expect(request.followRedirects, isFalse);
      expect(request.headers['Accept'], 'application/json');
      for (final entry in credentials.entries) {
        expect(request.headers[entry.key], idx < 2 ? entry.value : isNull);
      }
    }
  });

  test('native transport isolates credentials on an absolute URL and a redirected port', () async {
    final origin = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final other = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => origin.close(force: true));
    addTearDown(() => other.close(force: true));
    final base = 'http://127.0.0.1:${origin.port}';
    final target = Uri.parse('http://127.0.0.1:${other.port}/image');
    final seen = <String?>[];
    origin.listen((request) async {
      seen.add(request.headers.value('x-plex-token'));
      await request.response.redirect(target);
    });
    other.listen((request) async {
      seen.add(request.headers.value('x-plex-token'));
      request.response.write('ok');
      await request.response.close();
    });
    final client = MediaServerHttpClient(baseUrl: base, defaultHeaders: credentials);
    addTearDown(client.close);
    expect((await client.get('/start')).effectiveUri, target);
    expect((await client.get(target.toString())).data, 'ok');
    expect(seen, ['plex', null, null]);
  });

  test('redirect loops are bounded and a cancelled redirect never sends the next hop', () async {
    final abort = AbortController();
    var requests = 0;
    var cancel = false;
    final client = MediaServerHttpClient(
      baseUrl: 'http://example.test',
      client: MockClient((request) async {
        requests++;
        if (cancel) abort.abort();
        return http.Response('', 307, headers: {'Location': '/again'});
      }),
    );
    addTearDown(client.close);
    await expectLater(client.get('/one'), throwsA(isA<MediaServerHttpException>()));
    expect(requests, 6);
    requests = 0;
    cancel = true;
    await expectLater(
      client.get('/one', abort: abort),
      throwsA(isA<MediaServerHttpException>().having((e) => e.isCancellation, 'cancelled', true)),
    );
    expect(requests, 1);
  });
}
