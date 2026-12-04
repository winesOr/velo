import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:plezy/services/glass_controller.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/theme/glass_policy.dart';
import 'package:plezy/widgets/app_menu.dart';
import 'package:plezy/widgets/app_glass_surface.dart';
import 'package:plezy/widgets/overlay_sheet.dart';

import '../test_helpers/prefs.dart';
import '../test_helpers/theme.dart';

void main() {
  testWidgets('open popup reacts to glass policy and keeps its content and focus', (tester) async {
    resetSharedPreferencesForTest();
    SettingsService.resetForTesting();
    addTearDown(SettingsService.resetForTesting);
    addTearDown(() => AppGlassController.debugSetInitializationFailed(false));
    final settings = await SettingsService.getInstance();
    await settings.write(SettingsService.glassMode, GlassRenderMode.off);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [testMonoTokens]),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showAppMenu<String>(
                context,
                position: const Offset(400, 300),
                focusFirstItem: true,
                entries: const [AppMenuItem(value: 'item', label: 'Menu item')],
              ),
              child: const Text('Open menu'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open menu'));
    await tester.pumpAndSettle();

    final list = find.byType(AppMenuList<String>);
    final listState = tester.state(list);
    final focus = tester.widget<AppMenuItemTile<String>>(find.byType(AppMenuItemTile<String>)).focusNode!;
    expect(focus.hasPrimaryFocus, isTrue);
    expect(find.byType(BackdropFilter), findsNothing);

    final fullscreenBlur = find.byWidgetPredicate(
      (widget) => widget is BackdropFilter && widget.filter == ImageFilter.blur(sigmaX: 5, sigmaY: 5),
    );
    await settings.write(SettingsService.glassMode, GlassRenderMode.minimal);
    await tester.pumpAndSettle();
    expect(fullscreenBlur, findsOneWidget);
    expect(tester.state(list), same(listState));
    expect(focus.hasPrimaryFocus, isTrue);

    AppGlassController.debugSetInitializationFailed(true);
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.state(list), same(listState));
    expect(focus.hasPrimaryFocus, isTrue);

    AppGlassController.debugSetInitializationFailed(false);
    await tester.pumpAndSettle();
    expect(fullscreenBlur, findsOneWidget);
    await settings.write(SettingsService.glassMode, GlassRenderMode.off);
    await tester.pumpAndSettle();
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.state(list), same(listState));
    expect(focus.hasPrimaryFocus, isTrue);

    await tester.tapAt(const Offset(12, 180));
    await tester.pumpAndSettle();
    expect(list, findsNothing);
  });

  testWidgets('home options has one title and opens below the right edge of its trigger', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final triggerKey = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(extensions: const [testMonoTokens]),
        home: Scaffold(
          body: Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: const EdgeInsets.only(top: 60, right: 24),
              child: Builder(
                builder: (context) => IconButton(
                  key: triggerKey,
                  icon: const Icon(Icons.more_horiz),
                  onPressed: () {
                    final box = triggerKey.currentContext!.findRenderObject()! as RenderBox;
                    showAppMenu<String>(
                      context,
                      title: 'Home options',
                      anchorRect: box.localToGlobal(Offset.zero) & box.size,
                      anchorAlignment: AppMenuAnchorAlignment.end,
                      entries: const [AppMenuItem(value: 'libraries', label: 'Browse all media')],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final trigger = tester.getRect(find.byKey(triggerKey));
    await tester.tap(find.byKey(triggerKey));
    await tester.pumpAndSettle();
    final panel = tester.getRect(find.byType(AppGlassSurface).last);
    expect(panel.top, trigger.bottom + 9);
    expect(panel.right, trigger.right);
    expect(find.text('Home options'), findsOneWidget);
    expect(find.text('Options'), findsNothing);
    expect(find.text('Browse all media'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('$platform adaptive menu opens beside the trigger and returns its real choice', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      String? selected;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: platform, extensions: const [testMonoTokens]),
          home: OverlaySheetHost(
            child: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: Padding(
                  padding: const EdgeInsets.only(top: 60, left: 16),
                  child: Builder(
                    builder: (context) => TextButton(
                      onPressed: () async {
                        selected = await showAdaptiveAppMenu<String>(
                          context,
                          entries: const [
                            AppMenuItem(value: 'emby', label: 'Emby'),
                            AppMenuItem(value: 'plex', label: 'Plex'),
                          ],
                        );
                      },
                      child: const Text('Sources'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Sources'));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('Emby')).dy, lessThan(200));
      expect(find.byType(AppMenuSheet<String>), findsNothing);
      await tester.tap(find.text('Plex'));
      await tester.pumpAndSettle();
      expect(selected, 'plex');
      expect(find.text('Emby'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
