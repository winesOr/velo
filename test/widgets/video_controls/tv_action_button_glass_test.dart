import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:plezy/services/device_performance.dart';
import 'package:plezy/services/settings_service.dart';
import 'package:plezy/theme/glass_policy.dart';
import 'package:plezy/widgets/video_controls/widgets/tv_action_button.dart';

import '../../test_helpers/prefs.dart';

void main() {
  for (final reduced in [false, true]) {
    testWidgets('player action skips blur when ${reduced ? 'effects are reduced' : 'glass is off'}', (tester) async {
      resetSharedPreferencesForTest();
      SettingsService.resetForTesting();
      DevicePerformance.debugReset(autoReduced: reduced);
      addTearDown(SettingsService.resetForTesting);
      addTearDown(DevicePerformance.debugReset);
      final settings = await SettingsService.getInstance();
      if (!reduced) await settings.write(SettingsService.glassMode, GlassRenderMode.off);
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: TvActionButton(icon: Symbols.settings_rounded, label: 'Settings', focusNode: null, onPressed: () {}),
          ),
        ),
      );
      expect(find.byType(BackdropFilter), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }
}
