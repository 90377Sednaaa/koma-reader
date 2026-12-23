import 'package:flutter_test/flutter_test.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/koma_nav_icon.dart';
import 'package:koma/widgets/pill_nav_bar.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets(
      'PillNavBar active pill expands concentrically with horizontal breathing room on 360px screen',
      (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: Scaffold(
          bottomNavigationBar: PillNavBar(
            index: 2,
            onSelect: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final row = find.descendant(
      of: find.byType(PillNavBar),
      matching: find.byType(Row),
    );
    final slotWidth = tester.getSize(row).width / 4;
    final pillFinder = find.byKey(const Key('pill_nav_active_pill'));
    final pillSize = tester.getSize(pillFinder);

    // Must be wider than the legacy 0.74 * slot capsule (60.3px on 360dp) so
    // the "Updates" label in Poppins (~50px) has generous side breathing room,
    // while keeping a clean gap inside the slot.
    expect(pillSize.width, closeTo((slotWidth - 10).clamp(64.0, slotWidth * 0.90), 0.5));
    expect(pillSize.width, greaterThan(slotWidth * 0.85));
    expect(pillSize.height, 58.0);

    final pillBox = tester.widget<DecoratedBox>(pillFinder);
    final decoration = pillBox.decoration as BoxDecoration;
    // Concentric corner radius: outer 28 - vertical inset 6 = 22.
    expect(decoration.borderRadius, BorderRadius.circular(22));
  });

  testWidgets('KomaNavIcon animates on select and settles with no lingering ticker',
      (tester) async {
    final theme = AppTheme.pureDark;
    Widget buildIcon({required bool selected, bool disableAnimations = false}) {
      return MaterialApp(
        theme: theme,
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: disableAnimations,
            ),
            child: Scaffold(
              body: Center(
                child: KomaNavIcon(
                  kind: KomaNavIconKind.updates,
                  selected: selected,
                  color: theme.colorScheme.primary,
                  size: 24,
                ),
              ),
            ),
          ),
        ),
      );
    }

    await tester.pumpWidget(buildIcon(selected: false));
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);

    await tester.pumpWidget(buildIcon(selected: true));
    await tester.pump();
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await tester.pump(const Duration(milliseconds: 120));
    final settledFrames = await tester.pumpAndSettle();
    expect(settledFrames, greaterThan(0));
    expect(tester.binding.transientCallbackCount, 0);

    // Respects Reduced Motion (snaps immediately with zero active tickers).
    await tester.pumpWidget(buildIcon(selected: false, disableAnimations: true));
    await tester.pumpAndSettle();
    expect(tester.binding.transientCallbackCount, 0);

    await tester.pumpWidget(buildIcon(selected: true, disableAnimations: true));
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('KomaNavIcon replays on active tab re-tap and paints all 4 kinds cleanly',
      (tester) async {
    final theme = AppTheme.pureDark;
    for (final kind in KomaNavIconKind.values) {
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Center(
              child: KomaNavIcon(
                kind: kind,
                selected: true,
                color: theme.colorScheme.primary,
                knockoutColor: theme.colorScheme.surface,
                replayTick: 0,
                size: 24,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          home: Scaffold(
            body: Center(
              child: KomaNavIcon(
                kind: kind,
                selected: true,
                color: theme.colorScheme.primary,
                knockoutColor: theme.colorScheme.surface,
                replayTick: 1,
                size: 24,
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(tester.binding.transientCallbackCount, greaterThan(0));
      await tester.pumpAndSettle();
      expect(tester.binding.transientCallbackCount, 0);
      expect(tester.takeException(), isNull);
    }
  });
}
