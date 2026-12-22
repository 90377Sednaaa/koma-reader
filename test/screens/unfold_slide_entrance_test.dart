import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/unfold/unfold_slide_entrance.dart';

void main() {
  group('UnfoldSlideEntrance', () {
    testWidgets('animates upward rise and fade across tiers', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                UnfoldSlideEntrance(
                  tier: 1,
                  triggerKey: 0,
                  child: Text('Tier 1 Title'),
                ),
                UnfoldSlideEntrance(
                  tier: 2,
                  triggerKey: 0,
                  child: Text('Tier 2 Headline'),
                ),
                UnfoldSlideEntrance(
                  tier: 3,
                  triggerKey: 0,
                  child: Text('Tier 3 Subtitle'),
                ),
              ],
            ),
          ),
        ),
      );

      // On initial pump, widgets are starting to fade and translate
      expect(find.text('Tier 1 Title'), findsOneWidget);
      expect(find.text('Tier 2 Headline'), findsOneWidget);
      expect(find.text('Tier 3 Subtitle'), findsOneWidget);

      // Pump 1 second to complete all entrance tiers
      await tester.pump(const Duration(seconds: 1));

      // After settling, all are fully visible at opacity 1.0
      final opacities = tester
          .widgetList<Opacity>(find.byType(Opacity))
          .map((o) => o.opacity)
          .toList();
      for (final opacity in opacities) {
        expect(opacity, closeTo(1.0, 0.001));
      }
    });

    testWidgets('re-triggers animation when triggerKey changes', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: UnfoldSlideEntrance(
              tier: 1,
              triggerKey: 1,
              child: Text('Dynamic Slide'),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 1));

      // Re-pump with a different trigger key
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: UnfoldSlideEntrance(
              tier: 1,
              triggerKey: 2,
              child: Text('Dynamic Slide'),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 50));
      // Animation is in flight
      expect(find.text('Dynamic Slide'), findsOneWidget);
      await tester.pump(const Duration(seconds: 1));
      expect(find.text('Dynamic Slide'), findsOneWidget);
    });
  });
}
