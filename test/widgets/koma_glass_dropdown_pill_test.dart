import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/glass/glass.dart';
import 'package:koma/widgets/pressable.dart';

void main() {
  testWidgets(
    'KomaGlassDropdownPill uses PressableScale (no PopupMenuButton), animates chevron rotation on open/select, and resets on outside dismiss',
    (tester) async {
      var selected = 2026;
      var openedCount = 0;
      var canceledCount = 0;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: StatefulBuilder(
            builder: (context, setState) => Scaffold(
              body: Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: KomaGlassDropdownPill<int>(
                    key: const Key('test_dropdown_pill'),
                    label: '$selected',
                    tooltip: 'Select year',
                    onOpened: () => openedCount++,
                    onCanceled: () => canceledCount++,
                    onSelected: (value) => setState(() => selected = value),
                    itemBuilder: (_) => const [
                      PopupMenuItem<int>(value: 2026, child: Text('2026')),
                      PopupMenuItem<int>(value: 2025, child: Text('2025')),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      // Must NOT use Material's PopupMenuButton (which draws an unclipped
      // rectangular white active highlight behind rounded pills).
      expect(find.byType(PopupMenuButton<int>), findsNothing);
      expect(find.byType(PressableScale), findsOneWidget);

      AnimatedRotation chevron() =>
          tester.widget<AnimatedRotation>(find.byType(AnimatedRotation));

      expect(chevron().turns, 0.0);

      // Tap pill -> menu opens, onOpened fires, chevron rotates to 0.5 turns.
      await tester.tap(find.byKey(const Key('test_dropdown_pill')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      expect(openedCount, 1);
      expect(chevron().turns, 0.5);
      expect(find.text('2025'), findsOneWidget);

      // Select 2025 -> onSelected fires and chevron rotates back to 0.0.
      await tester.tap(find.text('2025'));
      await tester.pumpAndSettle();

      expect(selected, 2025);
      expect(canceledCount, 0);
      expect(chevron().turns, 0.0);

      // Open again and dismiss by tapping outside -> onCanceled fires and
      // chevron rotates back to 0.0.
      await tester.tap(find.byKey(const Key('test_dropdown_pill')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(openedCount, 2);
      expect(chevron().turns, 0.5);

      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      expect(canceledCount, 1);
      expect(chevron().turns, 0.0);
    },
  );

  testWidgets(
    'KomaGlassDropdownPill does not invoke callbacks if unmounted while menu is open',
    (tester) async {
      var callbackFired = false;
      var showPill = true;
      late StateSetter setHostState;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: StatefulBuilder(
            builder: (context, setState) {
              setHostState = setState;
              return Scaffold(
                body: showPill
                    ? KomaGlassDropdownPill<int>(
                        key: const Key('dispose_dropdown_pill'),
                        label: '2026',
                        onSelected: (_) => callbackFired = true,
                        onCanceled: () => callbackFired = true,
                        itemBuilder: (_) => const [
                          PopupMenuItem<int>(value: 2026, child: Text('2026')),
                        ],
                      )
                    : const SizedBox.shrink(),
              );
            },
          ),
        ),
      );

      await tester.tap(find.byKey(const Key('dispose_dropdown_pill')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));

      // Remove the pill from the tree while its menu is still open.
      setHostState(() => showPill = false);
      await tester.pump();

      // Dismiss the open menu -> callbacks must NOT fire on the disposed pill.
      await tester.tapAt(const Offset(10, 10));
      await tester.pumpAndSettle();

      expect(callbackFired, isFalse);
    },
  );
}
