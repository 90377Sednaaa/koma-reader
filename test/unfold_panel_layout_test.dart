import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/unfold/unfold_m3_shapes.dart';
import 'package:koma/screens/unfold/unfold_panel_layout.dart';

void main() {
  group('UnfoldPanelLayout v4 Tankobon Stage', () {
    test('slides 0..5 carry 5-cover tankobon choreographies and slide 6 is null', () {
      for (final int i in <int>[0, 1, 2, 3, 4, 5]) {
        final layout = UnfoldPanelLayout.forSlide(i);
        expect(layout, isNotNull, reason: 'slide $i should have tankobon covers');
        expect(layout!.placements, hasLength(5));
      }
      expect(
        UnfoldPanelLayout.forSlide(6),
        isNull,
        reason: 'Finale slide 6 hides floating covers behind the poster',
      );
    });

    test('Obsession layout has 5 placements with 2:3 hero tankobon at index 0', () {
      final layout = UnfoldPanelLayout.forSlide(2);
      expect(layout, isNotNull);
      expect(layout!.placements.length, equals(5));
      expect(layout.placements[0].x, closeTo(0.50, 0.001));
      expect(layout.placements[0].y, closeTo(0.32, 0.001));
      expect(layout.placements[0].scale, closeTo(1.15, 0.001));
      expect(layout.placements[0].rotation, closeTo(-2.5, 0.001));
      expect(layout.placements[0].opacity, closeTo(1.0, 0.001));
      expect(layout.placements[0].zOrder, equals(5));
      for (int i = 1; i < 5; i++) {
        expect(layout.placements[i].blurSigma, greaterThan(0.0));
      }
    });

    test('Slide 4 Top Manga has 3D podium trio tags #1..#3 and hides #4..#5', () {
      final layout = UnfoldPanelLayout.forSlide(4)!;
      expect(layout.placements[0].tag, equals('#1'));
      expect(layout.placements[0].zOrder, equals(5));
      expect(layout.placements[1].tag, equals('#2'));
      expect(layout.placements[2].tag, equals('#3'));
      expect(layout.placements[3].opacity, equals(0.0));
      expect(layout.placements[4].opacity, equals(0.0));
    });

    test('Slide 5 Persona has distinct zOrder layering and zero TOP 1 badges', () {
      final layout = UnfoldPanelLayout.forSlide(5)!;
      final zOrders = layout.placements.map((p) => p.zOrder).toSet();
      expect(zOrders.length, equals(5));
      for (final p in layout.placements) {
        expect(p.tag, isEmpty, reason: 'Persona covers must have no TOP 1 badge');
      }
    });

    test('UnfoldPanelLayout.lerp interpolates tiltX, tiltY, blurSigma, and zOrder', () {
      final a = UnfoldPanelLayout.forSlide(0)!;
      final b = UnfoldPanelLayout.forSlide(1)!;
      final mid = UnfoldPanelLayout.lerp(a, b, 0.5)!;

      expect(mid.placements.length, equals(5));
      final p0 = mid.placements[0];
      expect(p0.tiltX.isFinite, isTrue);
      expect(p0.tiltY.isFinite, isTrue);
      expect(p0.blurSigma, greaterThan(a.placements[0].blurSigma));
      expect(mid.placements[0], isNot(equals(a.placements[0])));
    });

    test('every placement across slides 0..5 stays on stage with finite tilts and sane scale', () {
      for (final int i in <int>[0, 1, 2, 3, 4, 5]) {
        for (final UnfoldCoverPlacement p
            in UnfoldPanelLayout.forSlide(i)!.placements) {
          expect(p.x, inInclusiveRange(0.0, 1.0));
          expect(p.y, inInclusiveRange(0.0, 1.0));
          expect(p.scale, greaterThan(0.0));
          expect(p.opacity, inInclusiveRange(0.0, 1.0));
          expect(p.tiltX.isFinite, isTrue);
          expect(p.tiltY.isFinite, isTrue);
          expect(p.blurSigma, greaterThanOrEqualTo(0.0));
        }
      }
    });

    test('lerp hits both endpoints exactly', () {
      final UnfoldPanelLayout a = UnfoldPanelLayout.forSlide(2)!;
      final UnfoldPanelLayout b = UnfoldPanelLayout.forSlide(5)!;
      final int count = a.placements.length;

      final UnfoldPanelLayout start = UnfoldPanelLayout.lerp(a, b, 0)!;
      final UnfoldPanelLayout end = UnfoldPanelLayout.lerp(a, b, 1)!;

      for (int i = 0; i < count; i++) {
        expect(start.placements[i].x, closeTo(a.placements[i].x, 1e-9));
        expect(start.placements[i].y, closeTo(a.placements[i].y, 1e-9));
        expect(end.placements[i].x, closeTo(b.placements[i].x, 1e-9));
        expect(end.placements[i].y, closeTo(b.placements[i].y, 1e-9));
      }
    });

    test('lerp between a covers slide and Finale (null) fades out cleanly', () {
      final UnfoldPanelLayout a = UnfoldPanelLayout.forSlide(5)!;
      final UnfoldPanelLayout mid = UnfoldPanelLayout.lerp(a, null, 1)!;
      expect(mid.placements, isNotEmpty);
      for (final UnfoldCoverPlacement p in mid.placements) {
        expect(p.opacity, closeTo(0.0, 1e-9));
      }
    });

    test('lerp of two empty slides stays empty', () {
      expect(UnfoldPanelLayout.lerp(null, null, 0.5), isNull);
    });

    test('placement lerp clamps outside 0..1', () {
      const UnfoldCoverPlacement a = UnfoldCoverPlacement(
        x: 0,
        y: 0,
        blurSigma: 0.0,
      );
      const UnfoldCoverPlacement b = UnfoldCoverPlacement(
        x: 1,
        y: 1,
        opacity: 0,
        tiltX: 0.2,
        tiltY: -0.2,
        blurSigma: 4.0,
      );
      expect(UnfoldCoverPlacement.lerp(a, b, -3).x, 0);
      expect(UnfoldCoverPlacement.lerp(a, b, 9).x, 1);
      expect(UnfoldCoverPlacement.lerp(a, b, 0.5).tiltX, closeTo(0.1, 1e-9));
      expect(UnfoldCoverPlacement.lerp(a, b, 0.5).blurSigma, closeTo(2.0, 1e-9));
    });

    testWidgets('collage renders 2:3 UnfoldTankobonFrame cards and zero M3 shape frames', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 568,
              child: UnfoldCoverCollage(
                layout: UnfoldPanelLayout.forSlide(5)!,
                coverUrls: const <String>['', '', '', '', ''],
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(UnfoldCoverCollage), findsOneWidget);
      expect(find.byType(UnfoldTankobonFrame), findsNWidgets(5));
      expect(find.byType(UnfoldM3ShapeFrame), findsNothing);

      final firstFrame = tester.widget<UnfoldTankobonFrame>(
        find.byType(UnfoldTankobonFrame).first,
      );
      expect(firstFrame.height / firstFrame.width, closeTo(1.5, 0.01));
    });

    testWidgets('collage freezes float and 3D tilt when isPaused is true', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 320,
              height: 568,
              child: UnfoldCoverCollage(
                layout: UnfoldPanelLayout.forSlide(2)!,
                coverUrls: const <String>['', '', '', '', ''],
                enableFloaty: true,
                isPaused: true,
              ),
            ),
          ),
        ),
      );

      final beforeTops = tester
          .widgetList<Positioned>(find.byType(Positioned))
          .map((p) => p.top)
          .toList();
      final beforeMatrices = tester
          .widgetList<Transform>(
            find.descendant(
              of: find.byType(UnfoldCoverCollage),
              matching: find.byType(Transform),
            ),
          )
          .map((t) => t.transform.clone())
          .toList();

      await tester.pump(const Duration(milliseconds: 500));

      final afterTops = tester
          .widgetList<Positioned>(find.byType(Positioned))
          .map((p) => p.top)
          .toList();
      final afterMatrices = tester
          .widgetList<Transform>(
            find.descendant(
              of: find.byType(UnfoldCoverCollage),
              matching: find.byType(Transform),
            ),
          )
          .map((t) => t.transform.clone())
          .toList();

      expect(afterTops, equals(beforeTops));
      expect(afterMatrices, equals(beforeMatrices));
    });

    testWidgets('medallion renders without url', (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(
              child: UnfoldCoverMedallion(coverUrl: '', diameter: 150),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(find.byType(UnfoldCoverMedallion), findsOneWidget);
    });
  });
}
