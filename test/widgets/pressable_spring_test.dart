import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/widgets/pressable.dart';

void main() {
  /// The uniform 2D scale applied by the press animation.
  double scaleOf(WidgetTester tester) {
    final transform = tester.widget<Transform>(
      find.descendant(
        of: find.byType(PressableScale),
        matching: find.byType(Transform),
      ),
    );
    // m00, not getMaxScaleOnAxis(): the untouched z-axis would report 1.0.
    return transform.transform.entry(0, 0);
  }

  Future<void> pumpPressable(WidgetTester tester) {
    return tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: PressableScale(
              onTap: () {},
              pressedScale: 0.9,
              child: const SizedBox(width: 80, height: 40),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('a held press compresses the child', (tester) async {
    await pumpPressable(tester);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PressableScale)),
    );
    // onTapDown fires after the 100ms press deadline; the spring's first tick
    // is the following frame, so pump the deadline and the progress separately.
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 120));

    expect(scaleOf(tester), lessThan(0.99));
    await gesture.up();
    await tester.pumpAndSettle();
  });

  testWidgets('release springs the child back to its resting scale',
      (tester) async {
    await pumpPressable(tester);

    final gesture = await tester.startGesture(
      tester.getCenter(find.byType(PressableScale)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    await tester.pump(const Duration(milliseconds: 120));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(scaleOf(tester), closeTo(1.0, 0.0001));
  });
}
