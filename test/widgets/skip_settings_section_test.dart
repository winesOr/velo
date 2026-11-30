import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/focus/input_mode_tracker.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/media/media_kind.dart';
import 'package:plezy/media/skip_overrides.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/widgets/video_controls/sheets/skip_settings_section.dart';

import '../test_helpers/media_items.dart';
import '../test_helpers/prefs.dart';
import '../test_helpers/theme.dart';
import '../test_helpers/watch_together_fakes.dart';

void main() {
  testWidgets('position markers can be saved for this video and this series independently', (tester) async {
    resetSharedPreferencesForTest();
    LocaleSettings.setLocaleSync(AppLocale.en);
    final settings = await SettingsService.getInstance();
    await settings.write(SettingsService.aniskipEnabled, false);
    final player = FakeSyncPlayer(position: const Duration(seconds: 45));
    addTearDown(player.dispose);
    final episode = testMediaItem(id: 'episode', kind: MediaKind.episode, serverId: 'server', grandparentId: 'series');
    await tester.pumpWidget(
      InputModeTracker(
        child: MaterialApp(
          theme: ThemeData(extensions: const [testMonoTokens]),
          home: Scaffold(
            body: SkipSettingsSection(player: player, metadata: episode),
          ),
        ),
      ),
    );
    final labels = t.videoControls.skipSettings;
    await tester.tap(find.text(labels.thisVideo));
    await tester.pumpAndSettle();
    await tester.tap(find.text(labels.intro));
    await tester.pumpAndSettle();
    await tester.tap(find.text(labels.markIntroEnd));
    await tester.pumpAndSettle();
    var stored = SkipOverridesStore.decode(settings.read(SettingsService.skipOverrides));
    expect(stored.forItem(episode.globalKey)!.intro.endMs, 45000);
    expect(stored.forSeries(episode.seriesGlobalKey), isNull);

    await tester.tap(find.text(labels.thisSeries));
    await tester.pumpAndSettle();
    await tester.tap(find.text(labels.credits));
    await tester.pumpAndSettle();
    await tester.tap(find.text(labels.markCreditsStart));
    await tester.pumpAndSettle();
    stored = SkipOverridesStore.decode(settings.read(SettingsService.skipOverrides));
    expect(stored.forSeries(episode.seriesGlobalKey)!.credits.startMs, 45000);
    expect(stored.forItem(episode.globalKey)!.credits.mode, SkipOverrideMode.inherit);
  });
}
