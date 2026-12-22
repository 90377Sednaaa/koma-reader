import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/unfold/unfold_visuals.dart';

void main() {
  group('Unfold Visuals', () {
    test('generateUnfoldPalette is deterministic for the same seed', () {
      final p1 = generateUnfoldPalette(12345);
      final p2 = generateUnfoldPalette(12345);
      final p3 = generateUnfoldPalette(12346);

      expect(p1.primary, equals(p2.primary));
      expect(p1.secondary, equals(p2.secondary));
      expect(p1.primary, isNot(equals(p3.primary)));
    });

    test('generateUnfoldPalette provides 8 distinct Replay primary colors across seeds 0..7', () {
      final primaries = {
        for (int seed = 0; seed < 8; seed++)
          generateUnfoldPalette(seed).primary,
      };
      expect(primaries, hasLength(8));
    });

    test('generateUnfoldPalette produces eye-friendly low-strain palettes', () {
      for (int seed = 0; seed < 30; seed++) {
        final p = generateUnfoldPalette(seed);
        // Canvas background must be deep and comfortable
        expect(p.background.computeLuminance(), lessThan(0.12));
        // Pigment colors must not be harsh white or ultra-neon
        expect(p.primary.computeLuminance(), lessThan(0.65));
        expect(p.secondary.computeLuminance(), lessThan(0.70));
      }
    });

    testWidgets('LiquidPaintBackground renders across various slide modes without crashing',
        (tester) async {
      final palette = generateUnfoldPalette(77);
      for (int slideMode = 0; slideMode < 7; slideMode++) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: LiquidPaintBackground(
                palette: palette,
                slideIndex: slideMode,
              ),
            ),
          ),
        );

        await tester.pump(const Duration(milliseconds: 150));
        expect(find.byType(LiquidPaintBackground), findsOneWidget);
      }
    });

    testWidgets('UnfoldGradientMesh remains backwards compatible',
        (tester) async {
      final palette = generateUnfoldPalette(42);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UnfoldGradientMesh(palette: palette),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(UnfoldGradientMesh), findsOneWidget);
    });
  });
}
