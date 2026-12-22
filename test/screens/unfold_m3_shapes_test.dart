import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/unfold/unfold_m3_shapes.dart';

void main() {
  group('UnfoldM3Shape', () {
    test('all 12 shapes build non-empty bounded paths inside box size', () {
      expect(UnfoldM3Shape.values, hasLength(12));
      const box = Size(80, 80);

      for (final shape in UnfoldM3Shape.values) {
        final path = unfoldBuildM3ShapePath(shape: shape, size: box);
        final bounds = path.getBounds();
        expect(bounds.isEmpty, isFalse, reason: '${shape.name} must not be empty');
        expect(bounds.left, greaterThanOrEqualTo(-0.5));
        expect(bounds.top, greaterThanOrEqualTo(-0.5));
        expect(bounds.right, lessThanOrEqualTo(box.width + 0.5));
        expect(bounds.bottom, lessThanOrEqualTo(box.height + 0.5));
      }
    });

    test('empty or zero size yields empty Path without throwing', () {
      final path = unfoldBuildM3ShapePath(
        shape: UnfoldM3Shape.cookie9Sided,
        size: Size.zero,
      );
      expect(path.getBounds().isEmpty, isTrue);
    });

    test('morphProgress 0.5 differs from 0.0 and 1.0 endpoints', () {
      const box = Size(80, 80);
      final atStart = unfoldBuildM3ShapePath(
        shape: UnfoldM3Shape.cookie9Sided,
        fromShape: UnfoldM3Shape.arch,
        size: box,
        morphProgress: 0.0,
      );
      final atMid = unfoldBuildM3ShapePath(
        shape: UnfoldM3Shape.cookie9Sided,
        fromShape: UnfoldM3Shape.arch,
        size: box,
        morphProgress: 0.5,
      );
      final atEnd = unfoldBuildM3ShapePath(
        shape: UnfoldM3Shape.cookie9Sided,
        fromShape: UnfoldM3Shape.arch,
        size: box,
        morphProgress: 1.0,
      );

      expect(atMid.getBounds().isEmpty, isFalse);
      expect(atMid.getBounds(), isNot(equals(atStart.getBounds())));
      expect(atMid.getBounds(), isNot(equals(atEnd.getBounds())));
    });

    test('UnfoldM3Clipper.shouldReclip checks shape, fromShape, and morphProgress', () {
      const a = UnfoldM3Clipper(
        shape: UnfoldM3Shape.cookie9Sided,
        fromShape: UnfoldM3Shape.arch,
        morphProgress: 0.5,
      );
      const same = UnfoldM3Clipper(
        shape: UnfoldM3Shape.cookie9Sided,
        fromShape: UnfoldM3Shape.arch,
        morphProgress: 0.5,
      );
      const diffShape = UnfoldM3Clipper(
        shape: UnfoldM3Shape.flower,
        fromShape: UnfoldM3Shape.arch,
        morphProgress: 0.5,
      );
      const diffProgress = UnfoldM3Clipper(
        shape: UnfoldM3Shape.cookie9Sided,
        fromShape: UnfoldM3Shape.arch,
        morphProgress: 0.75,
      );

      expect(a.shouldReclip(same), isFalse);
      expect(a.shouldReclip(diffShape), isTrue);
      expect(a.shouldReclip(diffProgress), isTrue);
    });

    testWidgets('UnfoldM3ShapeFrame clips child and paints contour stroke', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: UnfoldM3ShapeFrame(
                shape: UnfoldM3Shape.clover4Leaf,
                size: Size(96, 96),
                borderWidth: 2.5,
                child: ColoredBox(color: Colors.deepPurple),
              ),
            ),
          ),
        ),
      );

      final frameFinder = find.byType(UnfoldM3ShapeFrame);
      expect(frameFinder, findsOneWidget);
      expect(
        find.descendant(of: frameFinder, matching: find.byType(ClipPath)),
        findsOneWidget,
      );
      expect(
        find.descendant(of: frameFinder, matching: find.byType(CustomPaint)),
        findsAtLeastNWidgets(1),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('UnfoldM3BackdropMotifs renders 3 motifs cleanly without exception', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 300,
              height: 400,
              child: UnfoldM3BackdropMotifs(
                color: Colors.amber,
                motifs: <UnfoldM3BackdropMotifSpec>[
                  UnfoldM3BackdropMotifSpec(
                    shape: UnfoldM3Shape.softBurst,
                    x: 0.2,
                    y: 0.2,
                    sizeFraction: 0.4,
                    rotationDegrees: 15,
                    filled: true,
                    alpha: 0.14,
                  ),
                  UnfoldM3BackdropMotifSpec(
                    shape: UnfoldM3Shape.flower,
                    x: 0.85,
                    y: 0.35,
                    sizeFraction: 0.32,
                    rotationDegrees: -22,
                    filled: false,
                    alpha: 0.22,
                  ),
                  UnfoldM3BackdropMotifSpec(
                    shape: UnfoldM3Shape.puffyDiamond,
                    x: 0.5,
                    y: 0.82,
                    sizeFraction: 0.36,
                    rotationDegrees: 8,
                    filled: false,
                    alpha: 0.18,
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      expect(find.byType(UnfoldM3BackdropMotifs), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
