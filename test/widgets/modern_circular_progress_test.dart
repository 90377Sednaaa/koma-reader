import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/widgets/modern_circular_progress.dart';

void main() {
  testWidgets('ModernCircularProgress renders with default size and animates',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: ModernCircularProgress(),
          ),
        ),
      ),
    );

    expect(find.byType(ModernCircularProgress), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(ModernCircularProgress),
        matching: find.byType(CustomPaint),
      ),
      findsOneWidget,
    );

    final size = tester.getSize(find.byType(ModernCircularProgress));
    expect(size.width, 32.0);
    expect(size.height, 32.0);

    // Advance frame
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byType(ModernCircularProgress), findsOneWidget);
  });

  testWidgets('ModernCircularProgress respects custom size and colors',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Center(
            child: ModernCircularProgress(
              size: 48.0,
              strokeWidth: 4.0,
              color: Colors.red,
              trackColor: Colors.black12,
            ),
          ),
        ),
      ),
    );

    final size = tester.getSize(find.byType(ModernCircularProgress));
    expect(size.width, 48.0);
    expect(size.height, 48.0);

    await tester.pump(const Duration(milliseconds: 600));
    expect(find.byType(ModernCircularProgress), findsOneWidget);
  });
}
