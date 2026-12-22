import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/skeleton.dart';

void main() {
  testWidgets('SkeletonBox and ShimmerBox use pure black base when theme is mattBlack', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.mattBlack,
        home: const Scaffold(
          body: Column(
            children: [
              SkeletonBox(width: 100, height: 100),
              ShimmerBox(width: 100, height: 100),
            ],
          ),
        ),
      ),
    );

    final boxFinder = find.byType(SkeletonBox);
    expect(boxFinder, findsOneWidget);

    final decoratedBoxes = tester.widgetList<DecoratedBox>(
      find.descendant(
        of: find.byType(SkeletonBox),
        matching: find.byType(DecoratedBox),
      ),
    );
    // Find the background DecoratedBox (which specifies a solid color)
    final bgBox = decoratedBoxes.firstWhere(
      (d) => (d.decoration as BoxDecoration).color != null,
    );
    expect((bgBox.decoration as BoxDecoration).color, const Color(0xFF000000));
  });

  testWidgets('ShimmerBox uses surface color when theme is pureDark', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: const Scaffold(
          body: ShimmerBox(width: 100, height: 100),
        ),
      ),
    );

    final decoratedBoxes = tester.widgetList<DecoratedBox>(
      find.descendant(
        of: find.byType(ShimmerBox),
        matching: find.byType(DecoratedBox),
      ),
    );
    final bgBox = decoratedBoxes.firstWhere(
      (d) => (d.decoration as BoxDecoration).color != null,
    );
    expect((bgBox.decoration as BoxDecoration).color, AppTheme.pureDarkPalette.surface);
  });
}
