import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/splash_screen.dart';

void main() {
  testWidgets('SplashScreen renders inside edge-to-edge fitted box covering phone canvas', (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: SplashScreen(),
      ),
    );

    expect(find.byType(SplashScreen), findsOneWidget);
    final coverFinder = find.byWidgetPredicate(
      (widget) => widget is FittedBox && widget.fit == BoxFit.cover,
    );
    expect(coverFinder, findsOneWidget);

    // Pump frames to verify animation advances without throwing
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 1200));
  });
}
