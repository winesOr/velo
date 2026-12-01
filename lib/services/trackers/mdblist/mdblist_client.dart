import 'dart:async';

import 'package:http/http.dart' as http;

import '../../../media/media_kind.dart';
import '../../../media/media_rating.dart';
import '../../../utils/app_logger.dart';
import '../../../utils/external_ids.dart';
import '../../../utils/json_utils.dart';
import '../future_coalescer.dart';
import '../tracker.dart';
import '../tracker_constants.dart';
import '../tracker_exceptions.dart';
import '../tracker_http_client.dart';
import '../tracker_session.dart';
import 'mdblist_auth_service.dart';
import 'mdblist_constants.dart';

/// HTTP wrapper for the MDBList REST API.
///
/// Access tokens live 30 days and rotate through the refresh grant, so this
/// mirrors the MAL/Trakt shape: refresh shortly before expiry or on a 401,
/// with concurrent refreshes coalesced into one in-flight request.
class MdblistClient implements DisposableTrackerClient {
  /// `/scrobble/*` answers 201 on success; the sync endpoints answer 200.
  static const Set<int> _defaultAllowedStatuses = {200, 201, 204};
  static const _publicRatingSourceMap = {
    'imdb': 'imdb',
    'tmdb': 'tmdb',
    'tomatoes': 'rottenTomatoesCritic',
    'popcorn': 'rottenTomatoesAudience',
    'tomatoesaudience': 'rottenTomatoesAudience',
  };
  static final publicRatingSources = Set<String>.unmodifiable(_publicRatingSourceMap.values);
  static const _publicRatingCacheCapacity = 128;
  static final _imdbTitleId = RegExp(r'^tt[0-9]+$');

  TrackerSession _session;
  final TrackerHttpClient _http;
  final MdblistAuthService _auth;
  final void Function() onSessionInvalidated;
  final void Function(TrackerSession)? onSessionUpdated;
  final Duration publicRatingTtl;
  final Duration missingPublicRatingTtl;
  final DateTime Function() _now;

  final _refreshCoalescer = FutureCoalescer<TrackerSession>();
  final _publicRatingLoads = KeyedFutureCoalescer<String, List<MediaRatingSource>?>();
  final _publicRatingCache = <String, ({DateTime expiresAt, List<MediaRatingSource>? ratings})>{};
  DateTime? _publicRatingsResumeAt;

  MdblistClient(
    TrackerSession session, {
    required this.onSessionInvalidated,
    this.onSessionUpdated,
    http.Client? httpClient,
    MdblistAuthService? authService,
    this.publicRatingTtl = const Duration(days: 7),
    this.missingPublicRatingTtl = const Duration(minutes: 15),
    DateTime Function()? clock,
  }) : _session = session,
       _http = TrackerHttpClient(logLabel: 'MDBList', httpClient: httpClient),
       _auth = authService ?? MdblistAuthService(),
       _now = clock ?? DateTime.now;

  TrackerSession get session => _session;

  @override
  void dispose() {
    _http.dispose();
    _auth.dispose();
  }

  /// Current account. Used to populate the display name.
  Future<Map<String, dynamic>?> getUser() async {
    final res = await _request('GET', '/user');
    return res is Map ? res.cast<String, dynamic>() : null;
  }

  /// Mark items watched. Body shape:
  /// ```
  /// {"movies": [{"ids": {"imdb": "tt0372784"}, "watched_at": "..."}]}
  /// ```
  Future<void> addToWatched(Map<String, dynamic> body) => _request('POST', '/sync/watched', body: body);

  Future<void> removeFromWatched(Map<String, dynamic> body) => _request('POST', '/sync/watched/remove', body: body);

  /// Report real-time playback. [action] is `start`, `pause` or `stop`.
  Future<void> scrobble(String action, Map<String, dynamic> body) => _request('POST', '/scrobble/$action', body: body);

  Future<void> addRatings(Map<String, dynamic> body) => _request('POST', '/sync/ratings', body: body);

  Future<void> removeRatings(Map<String, dynamic> body) => _request('POST', '/sync/ratings/remove', body: body);

  /// All of the user's ratings, keyed by `movies` / `shows` / `seasons` /
  /// `episodes`. The caller filters this personal rating list by item ID.
  Future<List<dynamic>> getRatings(String type) async {
    final res = await _request('GET', '/sync/ratings');
    if (res is Map && res[type] is List) return res[type] as List<dynamic>;
    return const [];
  }

  Future<List<MediaRatingSource>> getPublicRatings(ExternalIds ids, {required MediaKind kind}) async {
    final type = switch (kind) {
      MediaKind.movie => 'movie',
      MediaKind.show => 'show',
      _ => null,
    };
    if (type == null) return const [];

    final tmdb = ids.tmdb;
    final imdb = ids.imdb?.trim().toLowerCase();
    for (final path in [
      if (tmdb != null && tmdb > 0) '/tmdb/$type/$tmdb/',
      if (imdb != null && _imdbTitleId.hasMatch(imdb)) '/imdb/$type/$imdb/',
    ]) {
      final ratings = await _publicRatingsFor(path);
      if (ratings != null) return ratings;
    }
    return const [];
  }

  Future<List<MediaRatingSource>?> _publicRatingsFor(String path) async {
    final cached = _publicRatingCache.remove(path);
    final now = _now();
    if (cached != null && now.isBefore(cached.expiresAt)) {
      _publicRatingCache[path] = cached;
      return cached.ratings;
    }
    if (_publicRatingsResumeAt?.isAfter(now) == true) return const [];

    return _publicRatingLoads.run(path, () async {
      List<MediaRatingSource>? ratings;
      try {
        final response = await _request('GET', path, allowStatuses: const {200});
        final entries = response is Map ? response['ratings'] : null;
        if (entries is! List) throw const FormatException('Invalid MDBList public ratings response');
        ratings = List.unmodifiable([
          for (final entry in entries)
            if (entry is Map) ?_parsePublicRating(entry),
        ]);
      } on TrackerApiException catch (error) {
        if (error.statusCode != 404) rethrow;
      } on TrackerRateLimitException catch (error) {
        final retryAfter = error.retryAfterSeconds;
        final resumeAt = _now().add(
          retryAfter != null && retryAfter > 0 ? Duration(seconds: retryAfter) : const Duration(minutes: 1),
        );
        if (_publicRatingsResumeAt?.isAfter(resumeAt) != true) _publicRatingsResumeAt = resumeAt;
        rethrow;
      }

      if (_publicRatingCache.length >= _publicRatingCacheCapacity) {
        _publicRatingCache.remove(_publicRatingCache.keys.first);
      }
      final ttl = ratings?.isNotEmpty == true ? publicRatingTtl : missingPublicRatingTtl;
      _publicRatingCache[path] = (expiresAt: _now().add(ttl), ratings: ratings);
      return ratings;
    });
  }

  static MediaRatingSource? _parsePublicRating(Map<dynamic, dynamic> entry) {
    final source = _publicRatingSourceMap[entry['source']];
    if (source == null) return null;
    final raw = flexibleDouble(entry['value']);
    final value = raw != null ? raw / (source == 'imdb' ? 1 : 10) : (flexibleDouble(entry['score']) ?? 0) / 10;
    if (!value.isFinite || value <= 0 || value > 10) return null;
    final votes = flexibleInt(entry['votes']);
    return MediaRatingSource(source: source, value: value, votes: votes != null && votes > 0 ? votes : null);
  }

  Future<Map<String, dynamic>> getWatchlist({int limit = 100, int offset = 0}) async {
    final res = await _request(
      'GET',
      '/watchlist/items',
      queryParameters: {
        'limit': '$limit',
        if (offset > 0) 'offset': '$offset',
        'append_to_response': 'genres,poster,description',
      },
    );
    return res is Map ? res.cast<String, dynamic>() : const {};
  }

  Future<Map<String, dynamic>> searchCatalog(String query, {int limit = 30}) async {
    final res = await _request('GET', '/search/any', queryParameters: {'query': query, 'limit': '$limit'});
    return res is Map ? res.cast<String, dynamic>() : const {};
  }

  Future<void> addToWatchlist(Map<String, dynamic> body) => _request('POST', '/watchlist/items/add', body: body);

  Future<void> removeFromWatchlist(Map<String, dynamic> body) =>
      _request('POST', '/watchlist/items/remove', body: body);

  /// Best-effort server-side revoke, mirroring Trakt's disconnect. Failure is
  /// non-fatal: the local session is already gone by the time this runs.
  Future<void> revoke() async {
    try {
      await _http.sendForm(
        'POST',
        Uri.parse(MdblistConstants.revokeUrl),
        headers: MdblistConstants.headers(),
        body: {'token': _session.accessToken, 'client_id': MdblistConstants.clientId},
        timeout: TrackerConstants.revokeTimeout,
        operation: 'MDBList token revoke',
        allowedMethods: const {'POST'},
      );
    } catch (e) {
      appLogger.d('MDBList: revoke failed (non-fatal)', error: e);
    }
  }

  Future<TrackerSession> _refresh() => _refreshCoalescer.run(_doRefresh);

  Future<TrackerSession> _doRefresh() async {
    try {
      final fresh = await _auth.refresh(_session);
      _session = fresh;
      onSessionUpdated?.call(fresh);
      return fresh;
    } catch (e) {
      appLogger.w('MDBList: refresh failed', error: e);
      // Only a terminally-invalid grant clears the session; transient 5xx and
      // network failures fall through so a later 401 can retry.
      if (e is TrackerAuthException && e.isPermanent) onSessionInvalidated();
      rethrow;
    }
  }

  /// Send an authenticated request, refreshing on 401 and retrying once.
  Future<dynamic> _request(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParameters,
    Set<int> allowStatuses = _defaultAllowedStatuses,
  }) async {
    if (_session.needsRefresh) {
      try {
        await _refresh();
      } catch (_) {
        // Fall through; the request will hit 401 naturally and retry.
      }
    }

    var res = await _send(method, path, body: body, queryParameters: queryParameters);

    if (res.statusCode == 401) {
      // A failed refresh propagates its TrackerAuthException, matching Trakt.
      await _refresh();
      res = await _send(method, path, body: body, queryParameters: queryParameters);
    }

    if (allowStatuses.contains(res.statusCode)) return TrackerHttpClient.decodeJson(res.body);

    if (res.statusCode == 429) {
      throw TrackerRateLimitException(
        service: TrackerService.mdblist,
        retryAfterSeconds: int.tryParse(res.headers['retry-after'] ?? ''),
      );
    }

    throw TrackerApiException(service: TrackerService.mdblist, statusCode: res.statusCode);
  }

  Future<http.Response> _send(
    String method,
    String path, {
    Map<String, dynamic>? body,
    Map<String, String>? queryParameters,
  }) {
    final uri = Uri.parse('${MdblistConstants.apiBase}$path').replace(queryParameters: queryParameters);
    return _http.sendJson(
      method,
      uri,
      headers: MdblistConstants.headers(accessToken: _session.accessToken),
      body: body,
      allowedMethods: const {'GET', 'POST'},
    );
  }
}
