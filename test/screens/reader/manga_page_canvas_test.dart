import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/screens/reader/manga_page_canvas.dart';
import 'package:koma/screens/reader/manga_page_controller.dart';
import 'package:koma/screens/reader/reader_page_image.dart';

void main() {
  testWidgets(
    'MangaPageCanvas renders with FilterQuality.medium and no RepaintBoundary inside Transform',
    (tester) async {
      final controller = MangaPageController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 800,
              child: MangaPageCanvas(
                imageProvider: MemoryImage(kTransparentPixel),
                controller: controller,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      final image = tester.widget<Image>(find.byType(Image));
      expect(image.filterQuality, FilterQuality.medium);

      final transformFinder = find.descendant(
        of: find.byType(MangaPageCanvas),
        matching: find.byType(Transform),
      );
      expect(transformFinder, findsOneWidget);
      expect(
        find.descendant(
          of: transformFinder,
          matching: find.byType(RepaintBoundary),
        ),
        findsNothing,
      );
    },
  );

  testWidgets(
    'MangaPageCanvas zoomed pan flick glides responsively with inertial physics',
    (tester) async {
      final controller = MangaPageController();
      addTearDown(controller.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 400,
              height: 800,
              child: MangaPageCanvas(
                imageProvider: MemoryImage(kTransparentPixel),
                controller: controller,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      // Zoom to 3x and start near the top-left of the zoomed canvas so there
      // is ample room to glide both horizontally and vertically.
      controller.setTransform(
        zoom: 3.0,
        offset: const Offset(-50, -50),
        viewportSize: const Size(400, 800),
      );
      await tester.pump();

      // Fast upward-left flick (~1500 px/s).
      await tester.fling(
        find.byType(MangaPageCanvas),
        const Offset(-60, -120),
        1500.0,
      );
      final offsetAtRelease = controller.offset;

      // Pump frame 0 to start the physics ticker, then settle the glide.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final offsetAfterGlide = controller.offset;

      final glideDistance = (offsetAfterGlide - offsetAtRelease).distance;
      // With FrictionSimulation(0.035), a ~1500 px/s flick glides ~350-450px
      // (vs ~150px with the old 0.11 cap). Assert a generous, responsive glide.
      expect(glideDistance, greaterThan(220.0));
    },
  );
}
