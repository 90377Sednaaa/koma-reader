import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/widgets/mark_previous_read_icon.dart';

void main() {
  group('MarkPreviousReadIcon', () {
    testWidgets('renders CustomPaint with specified size and color', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: MarkPreviousReadIcon(
              size: 28,
              color: Colors.red,
            ),
          ),
        ),
      );

      final iconFinder = find.byType(MarkPreviousReadIcon);
      expect(iconFinder, findsOneWidget);

      final sizedBox = tester.widget<SizedBox>(
        find.descendant(of: iconFinder, matching: find.byType(SizedBox)),
      );
      expect(sizedBox.width, 28);
      expect(sizedBox.height, 28);

      final customPaint = tester.widget<CustomPaint>(
        find.descendant(of: iconFinder, matching: find.byType(CustomPaint)),
      );
      expect(customPaint.painter, isA<MarkPreviousReadPainter>());
      final painter = customPaint.painter as MarkPreviousReadPainter;
      expect(painter.color, Colors.red);
    });

    testWidgets('inherits color from IconTheme when color is null', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: IconTheme(
            data: IconThemeData(color: Colors.blue),
            child: Scaffold(
              body: MarkPreviousReadIcon(),
            ),
          ),
        ),
      );

      final iconFinder = find.byType(MarkPreviousReadIcon);
      final customPaint = tester.widget<CustomPaint>(
        find.descendant(of: iconFinder, matching: find.byType(CustomPaint)),
      );
      final painter = customPaint.painter as MarkPreviousReadPainter;
      expect(painter.color, Colors.blue);
    });
  });
}
