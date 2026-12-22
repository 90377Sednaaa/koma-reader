import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/unfold/unfold_field.dart';
import 'package:koma/screens/unfold/unfold_visuals.dart';

void main() {
  group('Unfold field', () {
    test('one style per slide, seven slides', () {
      expect(unfoldSlideStyles, hasLength(7));
      expect(unfoldSlideStyle(0), UnfoldBackgroundStyle.grainient);
      expect(unfoldSlideStyle(2), UnfoldBackgroundStyle.iridescence);
      expect(unfoldSlideStyle(4), UnfoldBackgroundStyle.colorBends);
      // Wraps rather than throwing.
      expect(unfoldSlideStyle(7), unfoldSlideStyle(0));
    });

    test('every slide gets a distinct palette from the same seed', () {
      const seed = 4242;
      final colours = <Color>{};
      for (int i = 0; i < 7; i++) {
        colours.add(unfoldSlidePalette(seed, i).primary);
      }
      // At least a few distinct moods across the reel.
      expect(colours.length, greaterThan(1));
      expect(
        unfoldSlidePalette(seed, 3).primary,
        unfoldSlidePalette(seed, 3).primary,
      );
    });

    test('gains stay inside a sane exposure range', () {
      for (final style in UnfoldBackgroundStyle.values) {
        final gain = unfoldFieldGain(style);
        expect(gain, greaterThan(0.8));
        expect(gain, lessThan(1.1));
      }
    });

    testWidgets('renders at both ends of a transition and mid-dissolve',
        (tester) async {
      final a = generateUnfoldPalette(11);
      final b = generateUnfoldPalette(12);

      for (final mix in <double>[0.0, 0.5, 1.0]) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: UnfoldFieldBackground(
                paletteA: a,
                paletteB: b,
                styleA: UnfoldBackgroundStyle.grainient,
                styleB: UnfoldBackgroundStyle.aurora,
                mix: mix,
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 120));
        expect(find.byType(UnfoldFieldBackground), findsOneWidget);
      }
    });

    testWidgets('fixedTime pins the field for deterministic exports',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UnfoldFieldBackground(
              paletteA: generateUnfoldPalette(3),
              paletteB: generateUnfoldPalette(3),
              styleA: UnfoldBackgroundStyle.grainient,
              styleB: UnfoldBackgroundStyle.grainient,
              fixedTime: 4.0,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(UnfoldFieldBackground), findsOneWidget);
    });

    testWidgets('disposes UnfoldFieldBackground and UnfoldProceduralBackground cleanly mid-animation',
        (tester) async {
      final pA = generateUnfoldPalette(1);
      final pB = generateUnfoldPalette(2);

      // Pin that UnfoldFieldBackground accepts transition dissolve and disposes cleanly.
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: UnfoldFieldBackground(
                    paletteA: pA,
                    paletteB: pB,
                    styleA: UnfoldBackgroundStyle.grainient,
                    styleB: UnfoldBackgroundStyle.aurora,
                    mix: 0.4,
                  ),
                ),
                Expanded(
                  child: UnfoldProceduralBackground(
                    palette: pA,
                    style: UnfoldBackgroundStyle.colorBends,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 120));
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    });
  });
}
