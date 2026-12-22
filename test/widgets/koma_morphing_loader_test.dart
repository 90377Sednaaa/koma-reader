import 'dart:math' as math;

import 'package:material_ui/material_ui.dart' hide MaterialShapes, RoundedPolygon;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/koma_morphing_loader.dart';
import 'package:koma/widgets/koma_shape_morph.dart';

KomaShapeMorphPainter painterOf(WidgetTester tester) {
  final paint = tester.widget<CustomPaint>(
    find.descendant(
      of: find.byType(KomaMorphingLoader),
      matching: find.byType(CustomPaint),
    ),
  );
  return paint.painter! as KomaShapeMorphPainter;
}

Morph _testMorph() => Morph(
  fitKomaShape(MaterialShapes.circle, const Size(20, 20)),
  fitKomaShape(MaterialShapes.cookie4Sided, const Size(20, 20)),
);

void main() {
  group('fitKomaShape', () {
    test('fills the box and stays centered', () {
      final fitted = fitKomaShape(MaterialShapes.circle, const Size(40, 40));
      final bounds = fitted.toPath().getBounds();

      expect(bounds.width, closeTo(40, 0.5));
      expect(bounds.height, closeTo(40, 0.5));
      expect(bounds.center.dx, closeTo(20, 0.5));
      expect(bounds.center.dy, closeTo(20, 0.5));
    });

    test('leaves the polygon untouched for an empty box', () {
      expect(
        fitKomaShape(MaterialShapes.square, Size.zero),
        same(MaterialShapes.square),
      );
    });
  });

  group('KomaShapeMorphPainter', () {
    test('repaints only when an input changes', () {
      final morph = _testMorph();
      final a = KomaShapeMorphPainter(
        morph: morph,
        progress: 0.2,
        color: Colors.white,
      );
      final b = KomaShapeMorphPainter(
        morph: morph,
        progress: 0.3,
        color: Colors.white,
      );

      expect(a.shouldRepaint(a), isFalse);
      expect(b.shouldRepaint(a), isTrue);
      expect(
        KomaShapeMorphPainter(
          morph: morph,
          progress: 0.2,
          color: Colors.white,
          rotation: 1,
        ).shouldRepaint(a),
        isTrue,
      );
    });
  });

  group('KomaMorphingLoader', () {
    testWidgets('renders one morphing painter at the requested size', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: const Center(child: KomaMorphingLoader(size: 44)),
        ),
      );

      expect(
        tester.getSize(find.byType(KomaMorphingLoader)),
        const Size(44, 44),
      );
      expect(find.bySemanticsLabel('Loading'), findsOneWidget);
      expect(painterOf(tester).color, AppTheme.pureDark.colorScheme.primary);

      await tester.pumpWidget(const SizedBox.shrink());
      semantics.dispose();
    });

    testWidgets('morphs and rotates while visible', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: const Center(child: KomaMorphingLoader()),
        ),
      );

      final first = painterOf(tester);
      await tester.pump(const Duration(milliseconds: 220));
      final second = painterOf(tester);

      expect(second.progress, isNot(equals(first.progress)));
      expect(second.rotation, isNot(equals(first.rotation)));
      expect(second.progress, inInclusiveRange(0.0, 1.0));

      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('honours an explicit color and semantics label', (
      tester,
    ) async {
      final semantics = tester.ensureSemantics();

      await tester.pumpWidget(
        MaterialApp(
          home: const Center(
            child: KomaMorphingLoader(
              size: 20,
              color: Color(0xFF00C853),
              semanticsLabel: 'Fetching page',
            ),
          ),
        ),
      );

      expect(find.bySemanticsLabel('Fetching page'), findsOneWidget);
      expect(painterOf(tester).color, const Color(0xFF00C853));

      await tester.pumpWidget(const SizedBox.shrink());
      semantics.dispose();
    });

    testWidgets('cycles through all 7 Material 3 Expressive shapes', (
      tester,
    ) async {
      expect(KomaMorphingLoader.shapeCount, 7);

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: const Center(
            child: KomaMorphingLoader(
              size: 40,
              period: Duration(milliseconds: 700),
            ),
          ),
        ),
      );

      final seenMorphs = <Morph>{};
      final initialMorph = painterOf(tester).morph;
      seenMorphs.add(initialMorph);

      for (int i = 1; i < 7; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        seenMorphs.add(painterOf(tester).morph);
      }
      expect(seenMorphs.length, 7);

      await tester.pump(const Duration(milliseconds: 100));
      expect(painterOf(tester).morph, same(initialMorph));

      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('wraps rotation seamlessly across full cycle (4*pi)', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: const Center(
            child: KomaMorphingLoader(
              size: 40,
              period: Duration(milliseconds: 700),
            ),
          ),
        ),
      );

      final start = painterOf(tester);
      expect(start.rotation, closeTo(0.0, 0.001));

      await tester.pump(const Duration(milliseconds: 699));
      final nearEnd = painterOf(tester);
      final mod2Pi = nearEnd.rotation % (2 * math.pi);
      expect(math.min(mod2Pi, 2 * math.pi - mod2Pi), lessThan(0.05));
      expect(nearEnd.rotation, greaterThan(4 * math.pi - 0.1));

      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets(
      'contained: true wraps the morphing shape inside a circular tinted container',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.pureDark,
            home: const Center(
              child: KomaMorphingLoader(size: 48, contained: true),
            ),
          ),
        );

        final loaderFinder = find.byType(KomaMorphingLoader);
        expect(tester.getSize(loaderFinder), const Size(48, 48));

        final boxFinder = find.descendant(
          of: loaderFinder,
          matching: find.byWidgetPredicate((widget) {
            if (widget is! DecoratedBox) return false;
            final dec = widget.decoration;
            return dec is BoxDecoration && dec.shape == BoxShape.circle;
          }),
        );
        expect(boxFinder, findsOneWidget);
        expect(tester.getSize(boxFinder), const Size(48, 48));
        expect(
          find.descendant(
            of: loaderFinder,
            matching: find.byType(CustomPaint),
          ),
          findsOneWidget,
        );
        expect(painterOf(tester), isA<KomaShapeMorphPainter>());

        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  });
}
