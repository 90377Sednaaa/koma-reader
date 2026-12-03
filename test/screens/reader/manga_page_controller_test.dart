import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/screens/reader/manga_page_controller.dart';

void main() {
  const viewport = Size(400, 800);

  group('MangaPageController', () {
    test('starts at fitted 1.0x with zero offset and unlocked pager', () {
      final ctrl = MangaPageController();
      addTearDown(ctrl.dispose);

      expect(ctrl.zoom, 1.0);
      expect(ctrl.offset, Offset.zero);
      expect(ctrl.isZoomed, isFalse);
      expect(ctrl.isZoomedNotifier.value, isFalse);
      expect(ctrl.matrixNotifier.value, Matrix4.identity());
    });

    test('clampOffset prevents dead margins at any zoom level', () {
      expect(
        MangaPageController.clampOffset(const Offset(50, 80), 2.0, viewport),
        Offset.zero,
      );
      expect(
        MangaPageController.clampOffset(
            const Offset(-600, -1200), 2.0, viewport),
        const Offset(-400, -800),
      );
      expect(
        MangaPageController.clampOffset(const Offset(-120, -250), 2.0, viewport),
        const Offset(-120, -250),
      );
      expect(
        MangaPageController.clampOffset(const Offset(-50, -50), 1.0, viewport),
        Offset.zero,
      );
    });

    test('computeFocalOffset pins tapped viewport point within clamped bounds',
        () {
      // Tapping center at 2x shifts by (-200, -400) so center stays centered.
      final centerOffset = MangaPageController.computeFocalOffset(
        focal: const Offset(200, 400),
        fromZoom: 1.0,
        fromOffset: Offset.zero,
        toZoom: 2.0,
        viewportSize: viewport,
      );
      expect(centerOffset, const Offset(-200, -400));

      // Tapping top-left corner pins to (0, 0) without exposing dead margin.
      final topLeftOffset = MangaPageController.computeFocalOffset(
        focal: const Offset(10, 10),
        fromZoom: 1.0,
        fromOffset: Offset.zero,
        toZoom: 2.0,
        viewportSize: viewport,
      );
      expect(topLeftOffset, const Offset(-10, -10));

      // Tapping bottom-right corner clamps cleanly to (-400, -800).
      final bottomRightOffset = MangaPageController.computeFocalOffset(
        focal: const Offset(390, 790),
        fromZoom: 1.0,
        fromOffset: Offset.zero,
        toZoom: 2.0,
        viewportSize: viewport,
      );
      expect(bottomRightOffset, const Offset(-390, -790));

      // Zooming back to 1.0 always returns Offset.zero.
      final resetOffset = MangaPageController.computeFocalOffset(
        focal: const Offset(100, 200),
        fromZoom: 2.0,
        fromOffset: const Offset(-100, -200),
        toZoom: 1.0,
        viewportSize: viewport,
      );
      expect(resetOffset, Offset.zero);
    });

    test('setTransform updates matrix, lock state, and reset clears cleanly', () {
      final ctrl = MangaPageController();
      addTearDown(ctrl.dispose);

      ctrl.setTransform(
        zoom: 2.25,
        offset: const Offset(-150, -300),
        viewportSize: viewport,
      );
      expect(ctrl.zoom, 2.25);
      expect(ctrl.offset, const Offset(-150, -300));
      expect(ctrl.isZoomed, isTrue);
      expect(ctrl.isZoomedNotifier.value, isTrue);
      expect(ctrl.matrixNotifier.value.getMaxScaleOnAxis(), closeTo(2.25, 0.001));

      ctrl.reset();
      expect(ctrl.zoom, 1.0);
      expect(ctrl.offset, Offset.zero);
      expect(ctrl.isZoomed, isFalse);
      expect(ctrl.isZoomedNotifier.value, isFalse);
      expect(ctrl.matrixNotifier.value, Matrix4.identity());
    });

    test('pinchActive keeps interaction locked even at 1.0x', () {
      final ctrl = MangaPageController();
      addTearDown(ctrl.dispose);

      ctrl.setPinchActive(true);
      expect(ctrl.isZoomedNotifier.value, isTrue);

      ctrl.setPinchActive(false);
      expect(ctrl.isZoomedNotifier.value, isFalse);
    });

    test('onViewportResized resets active zoom and offset cleanly', () {
      final ctrl = MangaPageController();
      addTearDown(ctrl.dispose);

      ctrl.setTransform(
        zoom: 2.5,
        offset: const Offset(-120, -240),
        viewportSize: viewport,
      );
      expect(ctrl.isZoomed, isTrue);

      ctrl.onViewportResized(const Size(800, 400));
      expect(ctrl.zoom, 1.0);
      expect(ctrl.offset, Offset.zero);
      expect(ctrl.isZoomed, isFalse);
      expect(ctrl.isZoomedNotifier.value, isFalse);
    });

    test('clampOffset hugs fitted image edges and removes top/bottom letterbox when zoomed',
        () {
      // Portrait manga page (800x1140 -> fitted 400x570) on tall 400x900 phone:
      // 165px black letterbox top & bottom at 1.0x.
      const phone = Size(400, 900);
      const mangaImg = Size(800, 1140);

      // At 1.5x, scaled height is 855 <= 900 -> vertically locked centered (-225),
      // so user cannot pan into top/bottom black borders.
      final midZoom = MangaPageController.clampOffset(
        const Offset(-50, 0),
        1.5,
        phone,
        imageSize: mangaImg,
      );
      expect(midZoom.dy, closeTo(-225.0, 0.1));

      // At 2.0x, scaled height is 1140 > 900 -> top edge clamped to -330
      // (y_top = 165*2 - 330 = 0, flush with top of screen!) and bottom edge
      // clamped to -570 (y_bot = 735*2 - 570 = 900, flush with bottom!).
      final topFlush = MangaPageController.clampOffset(
        const Offset(0, 0),
        2.0,
        phone,
        imageSize: mangaImg,
      );
      expect(topFlush.dy, closeTo(-330.0, 0.1));

      final bottomFlush = MangaPageController.clampOffset(
        const Offset(-400, -900),
        2.0,
        phone,
        imageSize: mangaImg,
      );
      expect(bottomFlush.dy, closeTo(-570.0, 0.1));
    });
  });
}
