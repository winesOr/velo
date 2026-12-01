import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plezy/media/media_kind.dart';
import 'package:plezy/services/trackers/mdblist/mdblist_client.dart';
import 'package:plezy/services/trackers/tracker_exceptions.dart';
import 'package:plezy/services/trackers/tracker_session.dart';
import 'package:plezy/utils/external_ids.dart';

const _titleIds = ExternalIds(tmdb: 603, imdb: 'tt0133093');
const _imdbRating = {'source': 'imdb', 'value': 8.7, 'votes': 2100};

http.Response _ratings(List<Object?> entries) => http.Response(jsonEncode({'ratings': entries}), 200);

void main() {
  late DateTime now;
  late List<http.Request> requests;
  late FutureOr<http.Response> Function(http.Request) respond;
  late MdblistClient client;

  setUp(() {
    now = DateTime.utc(2026, 11, 23);
    requests = [];
    respond = (_) => _ratings([_imdbRating]);
    client = MdblistClient(
      const TrackerSession(accessToken: 'access', createdAt: 1900000000, expiresAt: 4000000000),
      onSessionInvalidated: () => fail('unexpected sign-out'),
      clock: () => now,
      httpClient: MockClient((request) async {
        requests.add(request);
        return respond(request);
      }),
    );
  });

  tearDown(() => client.dispose());

  test('requests public movie ratings with the user session and preserves source scales', () async {
    respond = (_) => _ratings([
      _imdbRating,
      {'source': 'tmdb', 'value': '84.5', 'votes': '32'},
      {'source': 'tomatoes', 'value': 9},
      {'source': 'popcorn', 'score': 95},
      {'source': 'metacritic', 'value': 95},
      {'source': 'imdb', 'value': 90},
      {'source': 'tmdb', 'value': 'NaN'},
      {'source': 'popcorn', 'value': 0},
      null,
    ]);

    final result = await client.getPublicRatings(_titleIds, kind: MediaKind.movie);

    expect(requests.single.method, 'GET');
    expect(requests.single.url.path, '/tmdb/movie/603/');
    expect(requests.single.url.queryParameters, isEmpty);
    expect(requests.single.headers['authorization'], 'Bearer access');
    expect(result.map((rating) => (rating.source, rating.value, rating.votes)), [
      ('imdb', 8.7, 2100),
      ('tmdb', 8.45, 32),
      ('rottenTomatoesCritic', 0.9, null),
      ('rottenTomatoesAudience', 9.5, null),
    ]);
  });

  test('caches a TMDB miss and falls back to IMDb for a show', () async {
    respond = (request) => request.url.path.startsWith('/tmdb/')
        ? http.Response('{}', 404)
        : _ratings([
            {'source': 'tomatoesaudience', 'value': 89},
          ]);

    final first = await client.getPublicRatings(_titleIds, kind: MediaKind.show);
    final second = await client.getPublicRatings(_titleIds, kind: MediaKind.show);
    expect(first.single.source, 'rottenTomatoesAudience');
    expect(second.single.value, 8.9);
    expect(requests.map((request) => request.url.path), ['/tmdb/show/603/', '/imdb/show/tt0133093/']);

    now = now.add(const Duration(minutes: 15));
    await client.getPublicRatings(_titleIds, kind: MediaKind.show);
    expect(requests.last.url.path, '/tmdb/show/603/');
    expect(requests, hasLength(3));
  });

  test('coalesces concurrent title requests and refreshes expired scores', () async {
    final gate = Completer<http.Response>();
    respond = (_) => gate.future;
    final first = client.getPublicRatings(_titleIds, kind: MediaKind.movie);
    final second = client.getPublicRatings(_titleIds, kind: MediaKind.movie);
    gate.complete(_ratings([_imdbRating]));

    await Future.wait([first, second]);
    await client.getPublicRatings(_titleIds, kind: MediaKind.movie);
    expect(requests, hasLength(1));

    now = now.add(const Duration(days: 7));
    await client.getPublicRatings(_titleIds, kind: MediaKind.movie);
    expect(requests, hasLength(2));
  });

  test('rejects unsupported kinds and invalid IDs without sending requests', () async {
    expect(await client.getPublicRatings(_titleIds, kind: MediaKind.episode), isEmpty);
    expect(await client.getPublicRatings(_titleIds, kind: MediaKind.season), isEmpty);
    expect(await client.getPublicRatings(const ExternalIds(imdb: 'tt1/2', tmdb: -1), kind: MediaKind.movie), isEmpty);
    expect(requests, isEmpty);
  });

  test('backs off after 429 without caching the refusal as a missing title', () async {
    respond = (_) => http.Response('{}', 429, headers: {'retry-after': '45'});
    await expectLater(
      client.getPublicRatings(_titleIds, kind: MediaKind.movie),
      throwsA(isA<TrackerRateLimitException>()),
    );

    const anotherTitle = ExternalIds(tmdb: 604);
    expect(await client.getPublicRatings(anotherTitle, kind: MediaKind.movie), isEmpty);
    expect(requests, hasLength(1));

    now = now.add(const Duration(seconds: 45));
    respond = (_) => _ratings([_imdbRating]);
    expect(await client.getPublicRatings(anotherTitle, kind: MediaKind.movie), hasLength(1));
    expect(requests, hasLength(2));
  });

  test('retries a failed response on the next lookup', () async {
    respond = (_) => http.Response('{}', 503);
    await expectLater(client.getPublicRatings(_titleIds, kind: MediaKind.movie), throwsA(isA<TrackerApiException>()));

    respond = (_) => _ratings([_imdbRating]);
    expect(await client.getPublicRatings(_titleIds, kind: MediaKind.movie), hasLength(1));
    expect(requests, hasLength(2));
  });
}
