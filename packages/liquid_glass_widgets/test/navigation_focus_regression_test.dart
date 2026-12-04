import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:liquid_glass_widgets/src/widgets/surfaces/tab_bar_bottom_internal.dart';
import 'package:liquid_glass_widgets/src/widgets/surfaces/tab_bar_searchable_internal.dart';
import 'package:liquid_glass_widgets/widgets/shared/glass_focus_region.dart';

Widget _host(Widget child, {TextDirection direction = TextDirection.rtl}) {
  return MaterialApp(
    home: Directionality(
      textDirection: direction,
      child: Center(child: SizedBox(width: 300, child: child)),
    ),
  );
}

Future<void> _dragTo(
  WidgetTester tester,
  Offset start,
  Offset end,
) async {
  final gesture = await tester.startGesture(start);
  await gesture.moveTo(Offset.lerp(start, end, 0.5)!);
  await tester.pump(const Duration(milliseconds: 100));
  await gesture.moveTo(end);
  await tester.pump(const Duration(milliseconds: 200));
  await gesture.up();
  await tester.pumpAndSettle();
}

void main() {
  for (final searchable in [false, true]) {
    testWidgets(
      'RTL ${searchable ? 'searchable' : 'inline'} drag selects the visible tab',
      (tester) async {
        const tabs = [
          GlassTab(label: 'First'),
          GlassTab(label: 'Second'),
          GlassTab(label: 'Third'),
        ];
        final selections = <int>[];
        await tester.pumpWidget(
          _host(
            searchable
                ? GlassTabBar.searchable(
                    tabs: tabs,
                    selectedIndex: 0,
                    onTabSelected: selections.add,
                    searchConfig: GlassSearchBarConfig(onSearchToggle: (_) {}),
                    quality: GlassQuality.minimal,
                  )
                : GlassTabBar.inline(
                    tabs: tabs,
                    selectedIndex: 0,
                    onTabSelected: selections.add,
                    quality: GlassQuality.minimal,
                    indicatorPosition: 0.5,
                  ),
          ),
        );
        await tester.pumpAndSettle();
        final finder =
            find.byType(searchable ? SearchableTabIndicator : TabIndicator);
        if (!searchable) {
          expect(tester.widget<TabIndicator>(finder).indicatorPosition, 1.5);
        }
        final rect = tester.getRect(finder);
        await _dragTo(
          tester,
          rect.centerRight - Offset(rect.width / 6, 0),
          rect.centerLeft + Offset(rect.width / 6, 0),
        );

        expect(selections, [2]);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets('a drag ending at the center of one tab is valid',
      (tester) async {
    final selections = <int>[];
    await tester.pumpWidget(
      _host(
        GlassTabBar.inline(
          tabs: const [GlassTab(label: 'Only tab')],
          selectedIndex: 0,
          onTabSelected: selections.add,
          quality: GlassQuality.minimal,
        ),
        direction: TextDirection.ltr,
      ),
    );
    final rect = tester.getRect(find.byType(TabIndicator));
    await _dragTo(tester, rect.centerLeft + const Offset(30, 0), rect.center);
    expect(selections, [0]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the focus region rebinds nodes and only disposes its own node',
      (tester) async {
    final first = FocusNode();
    final second = FocusNode(canRequestFocus: false);
    addTearDown(first.dispose);
    addTearDown(second.dispose);

    Future<void> buildWith(FocusNode? node) => tester.pumpWidget(
          _host(
            GlassFocusRegion(
              enabled: true,
              focusNode: node,
              child: const Text('Action'),
            ),
          ),
        );

    final detector = find.byType(FocusableActionDetector);
    await buildWith(null);
    final owned = tester.widget<FocusableActionDetector>(detector).focusNode!;
    await buildWith(first);
    expect(owned.parent, isNull);
    first.requestFocus();
    await tester.pump();
    expect(first.hasPrimaryFocus, isTrue);

    await buildWith(second);
    expect(first.parent, isNull);
    second.requestFocus();
    await tester.pump();
    expect(second.hasPrimaryFocus, isTrue);

    await buildWith(null);
    expect(second.parent, isNull);
    expect(tester.widget<FocusableActionDetector>(detector).focusNode,
        same(owned));
    await tester.pumpWidget(const SizedBox.shrink());
    expect(ChangeNotifier.debugAssertNotDisposed(first), isTrue);
    expect(ChangeNotifier.debugAssertNotDisposed(second), isTrue);
    expect(
        () => ChangeNotifier.debugAssertNotDisposed(owned), throwsFlutterError);
  });
}
