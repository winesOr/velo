import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/media/media_source_info.dart';
import 'package:plezy/media/skip_marker_resolver.dart';
import 'package:plezy/media/skip_overrides.dart';

void main() {
  MediaMarker marker(String type, int startMs, int endMs, {String source = 'server'}) =>
      MediaMarker(id: 0, type: type, startTimeOffset: startMs, endTimeOffset: endMs, source: source);

  group('resolveSkipMarkers priority', () {
    test('server marker wins over aniskip and custom for the same type', () {
      final resolved = resolveSkipMarkers(
        serverMarkers: [marker('intro', 30000, 120000)],
        aniskipMarkers: [marker('intro', 34540, 124540, source: 'aniskip')],
        customIntroSeconds: 90,
        durationMs: 1420000,
      );
      expect(resolved.where((m) => m.type == 'intro').single.source, 'server');
      expect(resolved.where((m) => m.type == 'intro').single.startTimeOffset, 30000);
    });

    test('keeps distinct valid intervals from the winning source in order', () {
      final first = marker('credits', 60, 70);
      final second = marker('credits', 90, 100);
      final recap = marker('recap', 0, 10, source: 'aniskip');
      final resolved = resolveSkipMarkers(
        serverMarkers: [second, marker('credits', 90, 100), first, marker('recap', 10, 10)],
        aniskipMarkers: [
          marker('credits', 70, 90, source: 'aniskip'),
          recap,
        ],
      );
      expect(resolved, [recap, first, second]);
    });

    test('aniskip fills a type the server did not provide', () {
      final resolved = resolveSkipMarkers(
        serverMarkers: [marker('intro', 30000, 120000)],
        aniskipMarkers: [marker('credits', 1330583, 1421210, source: 'aniskip')],
      );
      expect(resolved.where((m) => m.type == 'credits').single.source, 'aniskip');
    });

    test('aniskip wins over custom seconds, custom beats nothing', () {
      final resolved = resolveSkipMarkers(
        aniskipMarkers: [marker('intro', 34540, 124540, source: 'aniskip')],
        customIntroSeconds: 90,
        customEndSeconds: 30,
        durationMs: 1420000,
      );
      expect(resolved.where((m) => m.type == 'intro').single.source, 'aniskip');
      expect(resolved.where((m) => m.type == 'credits').single.source, 'custom');
    });

    test('aniskip-only types pass through untouched', () {
      final resolved = resolveSkipMarkers(
        serverMarkers: [marker('intro', 30000, 120000)],
        aniskipMarkers: [marker('recap', 0, 20000, source: 'aniskip')],
      );
      expect(resolved.where((m) => m.type == 'recap'), hasLength(1));
    });

    test('all-empty input returns the server list unchanged', () {
      const server = <MediaMarker>[];
      expect(resolveSkipMarkers(serverMarkers: server), isEmpty);
      expect(resolveSkipMarkers(serverMarkers: server), same(server));
    });

    test('result is sorted by start time across types', () {
      final resolved = resolveSkipMarkers(
        serverMarkers: [marker('credits', 1300000, 1400000)],
        customIntroSeconds: 60,
        durationMs: 1400000,
      );
      expect(resolved.map((m) => m.startTimeOffset), [0, 1300000]);
    });
  });

  test('server and scoped overrides precede the detection and community sources', () {
    final high = marker('intro', 0, 15000, source: 'detected_high');
    final low = marker('intro', 0, 16000, source: 'detected_candidate');
    final community = marker('intro', 0, 17000, source: 'aniskip');
    final behavior = marker('intro', 0, 18000, source: 'behavior');
    const item = ScopedSkipOverride(intro: SkipSegmentOverride.seconds(20));
    const series = ScopedSkipOverride(intro: SkipSegmentOverride.seconds(30));
    expect(resolveSkipMarkers(serverMarkers: [marker('intro', 0, 9000)], itemOverride: item).single.source, 'server');
    expect(
      resolveSkipMarkers(itemOverride: item, seriesOverride: series, detectedMarkers: [high]).single.source,
      'item_override',
    );
    expect(resolveSkipMarkers(seriesOverride: series, detectedMarkers: [high]).single.source, 'series_override');
    expect(resolveSkipMarkers(detectedMarkers: [low, high], aniskipMarkers: [community]).single, high);
    expect(
      resolveSkipMarkers(detectedMarkers: [low], behaviorMarkers: [behavior], aniskipMarkers: [community]).single,
      community,
    );
    expect(resolveSkipMarkers(detectedMarkers: [low], behaviorMarkers: [behavior], customIntroSeconds: 20).single, low);
    expect(resolveSkipMarkers(behaviorMarkers: [behavior], customIntroSeconds: 20).single, behavior);
  });

  test('item disable only suppresses manual sources for that type', () {
    final community = marker('intro', 0, 17000, source: 'aniskip');
    final markers = resolveSkipMarkers(
      itemOverride: const ScopedSkipOverride(intro: SkipSegmentOverride.disabled()),
      seriesOverride: const ScopedSkipOverride(intro: SkipSegmentOverride.seconds(30)),
      aniskipMarkers: [community],
      customIntroSeconds: 20,
      customEndSeconds: 15,
      durationMs: 180000,
    );
    expect(markers.first, community);
    expect(markers.last.source, 'custom');
    expect(
      resolveSkipMarkers(isEpisode: false, customIntroSeconds: 20, customEndSeconds: 15, durationMs: 180000),
      isEmpty,
    );
  });

  group('global fallback synthesis', () {
    test('intro spans [0, N) and credits spans [duration - M, duration)', () {
      final markers = resolveSkipMarkers(customIntroSeconds: 90, customEndSeconds: 30, durationMs: 1420000);
      expect(markers, hasLength(2));
      expect(markers[0].type, 'intro');
      expect(markers[0].source, 'custom');
      expect(markers[0].startTimeOffset, 0);
      expect(markers[0].endTimeOffset, 90000);
      expect(markers[1].type, 'credits');
      expect(markers[1].startTimeOffset, 1420000 - 30000);
      expect(markers[1].endTimeOffset, 1420000);
    });

    test('zero seconds produce no marker on that side', () {
      expect(resolveSkipMarkers(customIntroSeconds: 0, customEndSeconds: 0, durationMs: 1000), isEmpty);
      expect(resolveSkipMarkers(customIntroSeconds: 90, customEndSeconds: 0, durationMs: 1000), hasLength(1));
      expect(resolveSkipMarkers(customIntroSeconds: 0, customEndSeconds: 30, durationMs: 1000), hasLength(1));
    });

    test('credits needs a known duration', () {
      expect(resolveSkipMarkers(customIntroSeconds: 0, customEndSeconds: 30), isEmpty);
    });

    test('clamps when seconds exceed the duration', () {
      final markers = resolveSkipMarkers(customIntroSeconds: 500, customEndSeconds: 500, durationMs: 60000);
      expect(markers[0].endTimeOffset, 60000);
      expect(markers[1].startTimeOffset, 0);
      expect(markers[1].endTimeOffset, 60000);
    });

    test('synthetic ids never collide with server index ids', () {
      final markers = resolveSkipMarkers(customIntroSeconds: 10, customEndSeconds: 10, durationMs: 60000);
      expect(markers.every((m) => m.id < 0), isTrue);
    });
  });
}
