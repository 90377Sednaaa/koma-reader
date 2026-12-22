import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/widgets/marquee_text.dart';

void main() {
  testWidgets('MarqueeText renders static Text when text fits within container',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 300,
            child: MarqueeText(
              text: 'Short Title',
              style: TextStyle(fontSize: 14),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Short Title'), findsOneWidget);
    // When text fits, no scrollable view or scroll controller is actively animating
    final scrollable = find.byType(SingleChildScrollView);
    expect(scrollable, findsNothing);
  });

  testWidgets(
      'MarqueeText wraps in SingleChildScrollView and animates when text overflows',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 100, // Very narrow, will overflow
            child: MarqueeText(
              text: 'A Very Long Manga Title That Will Definitely Overflow The Container',
              style: TextStyle(fontSize: 14),
            ),
          ),
        ),
      ),
    );
    await tester.pump(); // Build initial frame

    expect(find.text('A Very Long Manga Title That Will Definitely Overflow The Container'), findsOneWidget);
    expect(find.byType(SingleChildScrollView), findsOneWidget);

    // Initial offset should be 0
    final scrollableState = tester.state<ScrollableState>(find.byType(Scrollable));
    expect(scrollableState.position.pixels, 0.0);

    // Pump past the pause duration to observe forward scroll motion
    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pump(const Duration(milliseconds: 500));

    expect(scrollableState.position.pixels, greaterThan(0.0));
  });
}
