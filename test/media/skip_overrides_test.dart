import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/media/skip_overrides.dart';

void main() {
  test('round-trips item and series settings independently', () {
    final store = const SkipOverridesStore()
        .withSeriesOverride('series', const ScopedSkipOverride(intro: SkipSegmentOverride.seconds(30)))
        .withItemOverride('episode', const ScopedSkipOverride(intro: SkipSegmentOverride.disabled()));
    final restored = SkipOverridesStore.decode(store.encode());
    expect(restored.forSeries('series')!.intro.seconds, 30);
    expect(restored.forItem('episode')!.intro.mode, SkipOverrideMode.disabled);
    expect(restored.forItem('other'), isNull);
    expect(restored.withItemOverride('episode', const ScopedSkipOverride()).forItem('episode'), isNull);
  });

  test('bad data inherits while valid adjacent entries survive', () {
    expect(SkipOverridesStore.decode('{').items, isEmpty);
    final store = SkipOverridesStore.decode(
      '{"v":1,"items":{"e":{"intro":{"mode":"custom","seconds":"bad"},"credits":{"mode":"disabled"}}}}',
    );
    expect(store.forItem('e')!.intro.mode, SkipOverrideMode.inherit);
    expect(store.forItem('e')!.credits.mode, SkipOverrideMode.disabled);
  });

  test('marked ranges are clipped and incomplete intros produce no marker', () {
    final intro = const SkipSegmentOverride.range(
      startMs: 10000,
      endMs: 90000,
    ).toMarker(id: -11, type: 'intro', source: 'item_override', durationMs: 80000);
    expect((intro!.startTimeOffset, intro.endTimeOffset), (10000, 80000));
    final pending = const SkipSegmentOverride.range(
      startMs: 10000,
    ).toMarker(id: -11, type: 'intro', source: 'item_override', durationMs: 80000);
    expect(pending, isNull);
    final credits = const SkipSegmentOverride.range(
      startMs: 55000,
    ).toMarker(id: -12, type: 'credits', source: 'item_override', durationMs: 80000);
    expect((credits!.startTimeOffset, credits.endTimeOffset), (55000, 80000));
  });
}
