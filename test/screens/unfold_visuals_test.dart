import 'dart:ui';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/unfold/unfold_visuals.dart';

void main() {
  final palette = generateUnfoldPalette(12345);

  group('UnfoldBackgroundStyle', () {
    test('backgroundStyleForSeed returns deterministic styles across seeds', () {
      final s0 = backgroundStyleForSeed(0);
      final s1 = backgroundStyleForSeed(1);
      final s2 = backgroundStyleForSeed(2);
      final s3 = backgroundStyleForSeed(3);

      expect(UnfoldBackgroundStyle.values.contains(s0), isTrue);
      expect(UnfoldBackgroundStyle.values.contains(s1), isTrue);
      expect(UnfoldBackgroundStyle.values.contains(s2), isTrue);
      expect(UnfoldBackgroundStyle.values.contains(s3), isTrue);

      // Deterministic
      expect(backgroundStyleForSeed(12345), equals(backgroundStyleForSeed(12345)));
    });

    test('UnfoldShaderStore returns correct asset paths for all styles', () {
      expect(UnfoldShaderStore.assetFor(UnfoldBackgroundStyle.grainient), equals('shaders/grainient.frag'));
      expect(UnfoldShaderStore.assetFor(UnfoldBackgroundStyle.iridescence), equals('shaders/iridescence.frag'));
      expect(UnfoldShaderStore.assetFor(UnfoldBackgroundStyle.aurora), equals('shaders/aurora.frag'));
      expect(UnfoldShaderStore.assetFor(UnfoldBackgroundStyle.colorBends), equals('shaders/color_bends.frag'));
    });
  });

  group('Procedural Background Painters', () {
    test('GrainientPainter paints without errors', () {
      final painter = GrainientPainter(
        palette: palette,
        progress: 0.35,
        slideIndex: 1,
      );

      final recorder = PictureRecorder();
      final canvas = Canvas(recorder);
      const size = Size(390, 844);

      painter.paint(canvas, size);
      final picture = recorder.endRecording();
      expect(picture, isNotNull);
    });

    test('IridescencePainter paints without errors', () {
      final painter = IridescencePainter(
        palette: palette,
        progress: 0.5,
        slideIndex: 2,
      );

      final recorder = PictureRecorder();
      final canvas = Canvas(recorder);
      const size = Size(390, 844);

      painter.paint(canvas, size);
      final picture = recorder.endRecording();
      expect(picture, isNotNull);
    });

    test('AuroraPainter paints without errors', () {
      final painter = AuroraPainter(
        palette: palette,
        progress: 0.6,
        slideIndex: 0,
      );

      final recorder = PictureRecorder();
      final canvas = Canvas(recorder);
      const size = Size(390, 844);

      painter.paint(canvas, size);
      final picture = recorder.endRecording();
      expect(picture, isNotNull);
    });

    test('ColorBendsPainter paints without errors', () {
      final painter = ColorBendsPainter(
        palette: palette,
        progress: 0.8,
        slideIndex: 3,
      );

      final recorder = PictureRecorder();
      final canvas = Canvas(recorder);
      const size = Size(390, 844);

      painter.paint(canvas, size);
      final picture = recorder.endRecording();
      expect(picture, isNotNull);
    });
  });

  group('UnfoldProceduralBackground Widget', () {
    testWidgets('renders within a RepaintBoundary and animates', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UnfoldProceduralBackground(
              palette: palette,
              style: UnfoldBackgroundStyle.grainient,
              slideIndex: 0,
            ),
          ),
        ),
      );

      expect(find.byType(UnfoldProceduralBackground), findsOneWidget);
      expect(find.byType(RepaintBoundary), findsWidgets);

      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump(const Duration(milliseconds: 600));
    });

    testWidgets('respects isPaused prop', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UnfoldProceduralBackground(
              palette: palette,
              style: UnfoldBackgroundStyle.iridescence,
              slideIndex: 0,
              isPaused: true,
            ),
          ),
        ),
      );

      expect(find.byType(UnfoldProceduralBackground), findsOneWidget);
      await tester.pump(const Duration(milliseconds: 200));
    });
  });

  group('Unfold palette & compat backgrounds', () {
    test('generateUnfoldPalette is deterministic for the same seed', () {
      final p1 = generateUnfoldPalette(12345);
      final p2 = generateUnfoldPalette(12345);
      final p3 = generateUnfoldPalette(12346);

      expect(p1.primary, equals(p2.primary));
      expect(p1.secondary, equals(p2.secondary));
      expect(p1.primary, isNot(equals(p3.primary)));
    });

    test(
        'generateUnfoldPalette provides 8 distinct Replay primary colors across seeds 0..7',
        () {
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

    testWidgets(
        'LiquidPaintBackground renders across various slide modes without crashing',
        (tester) async {
      final p = generateUnfoldPalette(77);
      for (int slideMode = 0; slideMode < 7; slideMode++) {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: LiquidPaintBackground(
                palette: p,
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
      final p = generateUnfoldPalette(42);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: UnfoldGradientMesh(palette: p),
          ),
        ),
      );

      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(UnfoldGradientMesh), findsOneWidget);
    });
  });
}
