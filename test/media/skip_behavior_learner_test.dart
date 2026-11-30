import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/media/skip_behavior_learner.dart';

void main() {
  SkipBehaviorStore intro(SkipBehaviorStore store, String season, String item, int end) =>
      store.recordIntroSeek(seasonKey: season, episodeKey: item, fromMs: 10000, toMs: end);

  test('requires two different episodes with similar boundaries from the same season', () {
    final first = intro(const SkipBehaviorStore(), 'season', '1', 60000);
    final unrelated = intro(intro(first, 'other', '2', 61000), 'season', '1', 62000);
    expect(unrelated.candidatesForEpisode(seasonKey: 'season', durationMs: 200000), isEmpty);
    final far = intro(first, 'season', '2', 66000);
    expect(far.candidatesForEpisode(seasonKey: 'season', durationMs: 200000), isEmpty);
    final pair = SkipBehaviorStore.decode(intro(first, 'season', '2', 64000).encode());
    final marker = pair.candidatesForEpisode(seasonKey: 'season', durationMs: 200000).single;
    expect(marker.endTimeOffset, 62000);
    expect(marker.autoSkipAllowed, isFalse);
  });

  test('credits candidates keep the offset relative to the current episode end', () {
    final store = const SkipBehaviorStore()
        .recordCreditsExit(seasonKey: 's', episodeKey: '1', positionMs: 200000, durationMs: 230000)
        .recordCreditsExit(seasonKey: 's', episodeKey: '2', positionMs: 210000, durationMs: 242000);
    final marker = store.candidatesForEpisode(seasonKey: 's', durationMs: 270000).single;
    expect((marker.startTimeOffset, marker.endTimeOffset, marker.autoSkipAllowed), (239000, 270000, false));
  });

  test('caps the number of stored seasons and episodes', () {
    var store = const SkipBehaviorStore();
    for (var season = 0; season <= maxStoredSeasons; season++) {
      for (var episode = 0; episode <= maxEpisodesPerSeason; episode++) {
        store = store.recordIntroSeek(
          seasonKey: 's$season',
          episodeKey: 'e$episode',
          fromMs: 0,
          toMs: 30000,
          nowMs: season * 100 + episode,
        );
      }
    }
    expect(store.encode(), isNot(contains('"s0":')));
    expect(store.encode(), isNot(contains('"e0":')));
    expect(store.candidatesForEpisode(seasonKey: 's$maxStoredSeasons', durationMs: 200000), hasLength(1));
  });
}
