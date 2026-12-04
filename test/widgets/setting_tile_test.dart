import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/theme/mono_theme.dart';
import 'package:plezy/theme/settings_presentation.dart';
import 'package:plezy/utils/platform_detector.dart';
import 'package:plezy/widgets/focusable_list_tile.dart';
import 'package:plezy/widgets/setting_tile.dart';
import 'package:plezy/widgets/settings_section.dart';

/// SettingsGroup gives navigation, switch and information rows the shared
/// prototype scale. Other application lists keep their own presentation.
void main() {
  testWidgets('disabled navigation has no action and settings use device row heights', (tester) async {
    addTearDown(() => TvDetectionService.debugSetAppleTVOverride(null));
    for (final tv in [false, true]) {
      TvDetectionService.debugSetAppleTVOverride(tv);
      await tester.pumpWidget(
        MaterialApp(
          key: ValueKey(tv),
          theme: monoTheme(dark: true),
          home: const Scaffold(
            body: SettingsGroup(
              children: [SettingNavigationTile(icon: Icons.route, title: 'Add route', enabled: false)],
            ),
          ),
        ),
      );
      final tile = tester.widget<FocusableListTile>(find.byType(FocusableListTile));
      expect(tile.onTap, isNull);
      expect(tile.enabled, isFalse);
      expect(SettingsPresentation.rowHeight, tv ? 55 : 51);
      expect(ListTileTheme.of(tester.element(find.byType(FocusableListTile))).minTileHeight, tv ? 55 : 51);
      expect(tester.getSize(find.byType(FocusableListTile)).height, tv ? 55 : 51);
    }
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.macOS]) {
    testWidgets('settings rows share the prototype scale on $platform', (tester) async {
      await tester.pumpWidget(_harness(platform));

      final referenceTitle = _titleFontSize(tester, 'Clear Cache');
      final referenceSubtitle = _subtitleFontSize(tester, 'Clear cached data');
      final referenceHeight = tester.getSize(find.byKey(const ValueKey('reference'))).height;

      // Secondary copy gets its own readable size and breathing room.
      expect(referenceTitle, 15);
      expect(referenceSubtitle, 12);

      for (final title in ['View Logs', 'Enable Thing', 'View Mode', 'Account']) {
        expect(_titleFontSize(tester, title), referenceTitle, reason: '$title title size');
      }
      expect(_subtitleFontSize(tester, 'View application logs'), 13);
      for (final subtitle in ['Toggles the thing', 'signed in']) {
        expect(_subtitleFontSize(tester, subtitle), referenceSubtitle, reason: '$subtitle subtitle size');
      }
      expect(tester.getSize(find.byKey(const ValueKey('navigation'))).height, greaterThan(referenceHeight));
      for (final key in ['switch', 'plain']) {
        expect(tester.getSize(find.byKey(ValueKey(key))).height, referenceHeight, reason: '$key row height');
      }
    });
  }
}

double? _titleFontSize(WidgetTester tester, String text) {
  final finder = find.text(text);
  final inherited = DefaultTextStyle.of(tester.element(finder)).style;
  return inherited.merge(tester.widget<Text>(finder).style).fontSize;
}

double? _subtitleFontSize(WidgetTester tester, String text) =>
    DefaultTextStyle.of(tester.element(find.text(text))).style.fontSize;

Widget _harness(TargetPlatform platform) {
  return MaterialApp(
    theme: monoTheme(dark: false).copyWith(platform: platform),
    home: Scaffold(
      body: SettingsGroup(
        children: [
          SettingNavigationTile(
            key: const ValueKey('navigation'),
            icon: Icons.article,
            title: 'View Logs',
            subtitle: 'View application logs',
            onTap: () {},
          ),
          FocusableListTile(
            key: const ValueKey('reference'),
            leading: const Icon(Icons.cleaning_services),
            title: const Text('Clear Cache'),
            subtitle: const Text('Clear cached data'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () {},
          ),
          FocusableSwitchListTile(
            key: const ValueKey('switch'),
            secondary: const Icon(Icons.toggle_on),
            title: const Text('Enable Thing'),
            subtitle: const Text('Toggles the thing'),
            value: true,
            onChanged: (_) {},
          ),
          SegmentedSetting<String>(
            icon: Icons.view_list,
            title: 'View Mode',
            segments: const [
              ButtonSegment(value: 'grid', label: Text('Grid')),
              ButtonSegment(value: 'list', label: Text('List')),
            ],
            selected: 'grid',
            onChanged: (_) {},
          ),
          // Non-interactive info rows are plain ListTiles; the group hands them
          // the same geometry as their interactive siblings.
          const ListTile(key: ValueKey('plain'), title: Text('Account'), subtitle: Text('signed in')),
        ],
      ),
    ),
  );
}
