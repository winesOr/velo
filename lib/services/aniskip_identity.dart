import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../utils/app_logger.dart';
import '../utils/serial_future_queue.dart';
import 'settings_service.dart';

/// Remembers AniSkip MAL-id resolutions per series: successful bindings
/// forever, failed ones for [AniSkipIdentityResolver.retryAfter] so an
/// unmatchable library does not re-query Jikan on every playback.
class AniSkipBindings {
  static const version = 1;

  final Map<String, int> malIds;
  final Map<String, int> missAtMs;

  const AniSkipBindings({this.malIds = const {}, this.missAtMs = const {}});

  static AniSkipBindings decode(String? raw) {
    if (raw == null || raw.isEmpty) return const AniSkipBindings();
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const AniSkipBindings();
      final bindings = decoded['bindings'];
      final misses = decoded['misses'];
      return AniSkipBindings(
        malIds: bindings is Map ? {for (final e in bindings.entries) e.key: (e.value as num).toInt()} : const {},
        missAtMs: misses is Map ? {for (final e in misses.entries) e.key: (e.value as num).toInt()} : const {},
      );
    } catch (_) {
      return const AniSkipBindings();
    }
  }

  String encode() => jsonEncode({'v': version, 'bindings': malIds, 'misses': missAtMs});
}

/// Strips a trailing season marker from a series title — MAL keeps each
/// season as its own anime under its own name, so "Foo 第2季" / "Foo Season 2"
/// must search as "Foo".
String stripSeasonSuffix(String title) {
  var result = title.trim();
  for (final pattern in [
    RegExp(r'\s*第\s*[0-9一二三四五六七八九十]+\s*[季部]\s*$'),
    RegExp(r'\s*(season|s)\s*[0-9]+\s*$', caseSensitive: false),
    RegExp(r'\s*[0-9]+\s*(nd|rd|th)\s+season\s*$', caseSensitive: false),
  ]) {
    result = result.replaceFirst(pattern, '').trim();
  }
  return result;
}

/// Normalizes a title for comparison: case-folded, all spacing and common
/// CJK/Latin punctuation removed. "Sousou no Frieren" and "sousou no frieren:"
/// compare equal.
String normalizeTitle(String title) =>
    title.toLowerCase().replaceAll(RegExp(r'''[\s\-–—_:：·.,，。!！?？「」『』"'`~*&^%$#+;；/\\|<>\[\]{}()（）【】]'''), '');

/// Picks the Jikan (unofficial MAL API) entry whose any title form exactly
/// matches [queryTitle] after normalization. Exact-only on purpose: a wrong
/// MAL id produces confidently wrong skip ranges, which is worse than none —
/// non-exact candidates wait for a manual binding UI.
int? matchJikanResult(Object? jikanResponse, String queryTitle) {
  if (jikanResponse is! Map) return null;
  final data = jikanResponse['data'];
  if (data is! List || data.isEmpty) return null;

  final query = normalizeTitle(queryTitle);
  if (query.isEmpty) return null;

  for (final entry in data) {
    if (entry is! Map) continue;
    final malId = entry['mal_id'];
    if (malId is! num) continue;
    final titles = entry['titles'];
    if (titles is List) {
      for (final form in titles) {
        if (form is! Map) continue;
        final value = form['title'];
        if (value is String && normalizeTitle(value) == query) return malId.toInt();
      }
    }
    final plainTitle = entry['title'];
    if (plainTitle is String && normalizeTitle(plainTitle) == query) return malId.toInt();
  }
  return null;
}

class AniSkipCandidate {
  const AniSkipCandidate({
    required this.malId,
    required this.title,
    this.englishTitle,
    this.japaneseTitle,
    this.episodes,
    this.year,
  });

  final int malId;
  final String title;
  final String? englishTitle;
  final String? japaneseTitle;
  final int? episodes;
  final int? year;
}

/// Resolves a playing series to a MAL anime id using saved bindings or Jikan.
class AniSkipIdentityResolver {
  AniSkipIdentityResolver({
    http.Client? httpClient,
    this.jikanBaseUrl = 'https://api.jikan.moe/v4',
    this.timeout = const Duration(seconds: 4),
    DateTime Function()? now,
    this.settings,
  }) : _client = httpClient ?? http.Client(),
       _now = now ?? DateTime.now;

  static const retryAfter = Duration(days: 7);
  static final _writes = SerialFutureQueue();
  static final _manualRevisions = <String, int>{};
  final http.Client _client;
  final String jikanBaseUrl;
  final Duration timeout;
  final DateTime Function() _now;
  final SettingsService? settings;
  final _sessionCache = <String, int>{};

  static int? readBoundMalId(SettingsService settings, {required String seriesKey, String? seasonKey}) =>
      _bound(AniSkipBindings.decode(settings.read(SettingsService.aniskipBindings)), seriesKey, seasonKey);

  static int? _bound(AniSkipBindings bindings, String seriesKey, String? seasonKey) =>
      bindings.malIds[seasonKey] ?? bindings.malIds[seriesKey];

  Future<int?> resolveMalId({
    required String seriesKey,
    String? seasonKey,
    required String title,
    String? alternateTitle,
  }) async {
    final scope = seasonKey ?? seriesKey;
    final settings = this.settings ?? await SettingsService.getInstance();
    final bindings = AniSkipBindings.decode(settings.read(SettingsService.aniskipBindings));
    final remembered = _bound(bindings, seriesKey, seasonKey);
    if (remembered != null) return _sessionCache[scope] = remembered;
    _sessionCache.remove(scope);
    final missedAt = bindings.missAtMs[scope];
    if (missedAt != null && _now().millisecondsSinceEpoch - missedAt < retryAfter.inMilliseconds) return null;
    final revision = _manualRevisions[scope];
    final seriesRevision = _manualRevisions[seriesKey];
    final queries = <String, String>{};
    for (final raw in [title, ?alternateTitle]) {
      final query = stripSeasonSuffix(raw);
      final normalized = normalizeTitle(query);
      if (normalized.isNotEmpty) queries.putIfAbsent(normalized, () => query);
    }
    if (queries.isEmpty) return null;
    int? match;
    for (final query in queries.values) {
      match = matchJikanResult(await _fetchJikan(query), query);
      if (match != null) break;
    }
    return _writes.run(() async {
      final latest = AniSkipBindings.decode(settings.read(SettingsService.aniskipBindings));
      final bound = _bound(latest, seriesKey, seasonKey);
      if (bound != null || revision != _manualRevisions[scope] || seriesRevision != _manualRevisions[seriesKey]) {
        return bound;
      }
      final id = match;
      try {
        await settings.write(
          SettingsService.aniskipBindings,
          AniSkipBindings(
            malIds: id == null ? latest.malIds : {...latest.malIds, scope: id},
            missAtMs: id == null
                ? {...latest.missAtMs, scope: _now().millisecondsSinceEpoch}
                : ({...latest.missAtMs}..remove(scope)),
          ).encode(),
        );
      } catch (error) {
        appLogger.d('AniSkip bindings persist failed', error: error);
      }
      if (id != null) _sessionCache[scope] = id;
      return id;
    });
  }

  Future<List<AniSkipCandidate>> searchCandidates(String query) async {
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final payload = await _fetchJikan(trimmed);
    if (payload is! Map || payload['data'] is! List) return const [];
    final results = <AniSkipCandidate>[];
    for (final entry in payload['data'] as List) {
      if (entry is! Map) continue;
      final id = entry['mal_id'];
      final title = _text(entry['title']);
      if (id is! int || id <= 0 || title == null) continue;
      results.add(
        AniSkipCandidate(
          malId: id,
          title: title,
          englishTitle: _text(entry['title_english']),
          japaneseTitle: _text(entry['title_japanese']),
          episodes: _integer(entry['episodes']),
          year: _integer(entry['year']),
        ),
      );
    }
    return results;
  }

  Future<void> bindSeries({required String scopeKey, required int malId}) => _updateBinding(scopeKey, malId);

  Future<void> clearBinding({required String scopeKey}) => _updateBinding(scopeKey, null);

  Future<void> _updateBinding(String scope, int? id) => _writes.run(() async {
    final settings = this.settings ?? await SettingsService.getInstance();
    final current = AniSkipBindings.decode(settings.read(SettingsService.aniskipBindings));
    final ids = {...current.malIds};
    if (id == null) {
      ids.remove(scope);
      _sessionCache.remove(scope);
    } else {
      ids[scope] = _sessionCache[scope] = id;
    }
    _manualRevisions.update(scope, (revision) => revision + 1, ifAbsent: () => 1);
    await settings.write(
      SettingsService.aniskipBindings,
      AniSkipBindings(malIds: ids, missAtMs: {...current.missAtMs}..remove(scope)).encode(),
    );
  });

  static String? _text(Object? value) => value is String && value.trim().isNotEmpty ? value.trim() : null;
  static int? _integer(Object? value) => value is int ? value : null;

  Future<Object?> _fetchJikan(String query) async {
    final uri = Uri.parse('$jikanBaseUrl/anime').replace(queryParameters: {'q': query, 'limit': '10', 'sfw': 'true'});
    try {
      final response = await _client.get(uri, headers: {'User-Agent': 'Plezy/1.0'}).timeout(timeout);
      if (response.statusCode != 200) return null;
      return jsonDecode(utf8.decode(response.bodyBytes));
    } on TimeoutException {
      return null;
    } catch (error) {
      appLogger.d('AniSkip identity search failed', error: error);
      return null;
    }
  }
}
