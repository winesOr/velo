import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:plezy/i18n/strings.g.dart';
import 'package:plezy/models/transcode_quality_preset.dart';
import 'package:plezy/screens/settings/settings_utils.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/utils/quality_preset_labels.dart';
import 'package:plezy/widgets/setting_tile.dart';
import 'package:plezy/widgets/settings_section.dart';

import '../test_helpers/prefs.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    await SettingsService.getInstance();
  });

  for (final width in [480.0, 320.0]) {
    testWidgets('selection separates description and current value at ${width}dp', (tester) async {
      const title = '片头模式';
      const description = '按所选模式决定片头开始时如何处理当前剧集。';
      const value = '显示按钮';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MediaQuery(
              data: MediaQueryData(textScaler: TextScaler.linear(width == 320 ? 2 : 1)),
              child: SizedBox(
                width: width,
                child: SettingsGroup(
                  children: [
                    SettingSelectionTile<TranscodeQualityPreset?>(
                      pref: SettingsService.cellularQualityPreset,
                      icon: Icons.tune,
                      title: title,
                      descriptionBuilder: (_) => description,
                      subtitleBuilder: (_) => value,
                      options: const [],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );

      final heading = tester.getRect(find.text(title));
      final detail = tester.getRect(find.text(description));
      final current = tester.getRect(find.text(value));
      expect(detail.left, heading.left);
      expect(detail.top, greaterThanOrEqualTo(heading.bottom + 4));
      if (width == 480) {
        expect(current.left, greaterThan(heading.left));
        expect(current.center.dy, closeTo(heading.center.dy, 1));
        expect(detail.right, greaterThanOrEqualTo(current.right));
      } else {
        expect(current.left, detail.left);
        expect(current.top, greaterThanOrEqualTo(detail.bottom + 4));
      }
      expect(tester.takeException(), isNull);
    });
  }

  // The regression this defends: showSelectionDialog pops the picked
  // DialogOption rather than its raw value, so choosing a null-valued option
  // (the cellular tile's "Same as Default") stays distinguishable from
  // dismissing the dialog.
  group('SettingSelectionTile with a nullable pref', () {
    Widget buildTile() {
      return MaterialApp(
        home: Scaffold(
          body: SettingSelectionTile<TranscodeQualityPreset?>(
            pref: SettingsService.cellularQualityPreset,
            icon: Symbols.signal_cellular_alt_rounded,
            title: t.settings.cellularQualityTitle,
            subtitleBuilder: (p) => p == null ? t.settings.cellularQualitySameAsDefault : qualityPresetLabel(p),
            options: [
              DialogOption<TranscodeQualityPreset?>(value: null, title: t.settings.cellularQualitySameAsDefault),
              ...TranscodeQualityPreset.displayOrder.map(
                (p) => DialogOption<TranscodeQualityPreset?>(value: p, title: qualityPresetLabel(p)),
              ),
            ],
          ),
        ),
      );
    }

    testWidgets('picking a preset writes it, dismissing writes nothing', (tester) async {
      final settings = SettingsService.instance;
      await tester.pumpWidget(buildTile());

      await tester.tap(find.text(t.settings.cellularQualityTitle));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(qualityPresetLabel(TranscodeQualityPreset.p720_2mbps)).last);
      await tester.tap(find.text(qualityPresetLabel(TranscodeQualityPreset.p720_2mbps)).last);
      await tester.pumpAndSettle();

      expect(settings.read(SettingsService.cellularQualityPreset), TranscodeQualityPreset.p720_2mbps);

      // Dismissal via barrier must not touch the stored value.
      await tester.tap(find.text(t.settings.cellularQualityTitle));
      await tester.pumpAndSettle();
      await tester.tapAt(const Offset(1, 1));
      await tester.pumpAndSettle();

      expect(settings.read(SettingsService.cellularQualityPreset), TranscodeQualityPreset.p720_2mbps);
    });

    testWidgets('picking the null option clears the stored value', (tester) async {
      final settings = SettingsService.instance;
      await settings.write(SettingsService.cellularQualityPreset, TranscodeQualityPreset.p1080_8mbps);
      await tester.pumpWidget(buildTile());

      await tester.tap(find.text(t.settings.cellularQualityTitle));
      await tester.pumpAndSettle();
      await tester.tap(find.text(t.settings.cellularQualitySameAsDefault).last);
      await tester.pumpAndSettle();

      expect(settings.read(SettingsService.cellularQualityPreset), isNull);
      expect(settings.prefs.containsKey(SettingsService.cellularQualityPreset.key), isFalse);
    });
  });
}
