import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:koma/models/reader_scale_type.dart';
import 'package:koma/screens/reader/reader_image_decode.dart';
import 'package:koma/screens/reader/reader_page_image.dart';
import 'package:koma/screens/reader/stacked_page_provider.dart';

Future<ui.Image> _solidImage(int width, int height) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

void main() {
  group('readerDecodeWidthForMetrics', () {
    test('clamps between the min and max decode width for bounded scale types',
        () {
      expect(
        readerDecodeWidthForMetrics(logicalWidth: 320, devicePixelRatio: 1.0),
        kReaderMinDecodeWidth,
      );
      expect(
        readerDecodeWidthForMetrics(logicalWidth: 400, devicePixelRatio: 2.0),
        1200,
      );
      expect(
        readerDecodeWidthForMetrics(logicalWidth: 412, devicePixelRatio: 3.5),
        kReaderMaxDecodeWidth,
      );
    });

    test('returns null for ReaderScaleType.originalSize', () {
      expect(
        readerDecodeWidthForMetrics(
          logicalWidth: 400,
          devicePixelRatio: 3.0,
          scaleType: ReaderScaleType.originalSize,
        ),
        isNull,
      );
    });
  });

  group('wrapReaderImageProvider', () {
    test('wraps network providers in ResizeImage with matching equality', () {
      const a = CachedNetworkImageProvider('https://example.com/1.webp');
      const b = CachedNetworkImageProvider('https://example.com/1.webp');

      final wrappedA = wrapReaderImageProvider(a, maxWidth: 1600);
      final wrappedB = wrapReaderImageProvider(b, maxWidth: 1600);

      expect(wrappedA, isA<ResizeImage>());
      expect(wrappedA, equals(wrappedB));
      expect(wrappedA.hashCode, equals(wrappedB.hashCode));
    });

    test('leaves MemoryImage and null maxWidth unwrapped', () {
      final mem = MemoryImage(kTransparentPixel);
      expect(wrapReaderImageProvider(mem, maxWidth: 1600), same(mem));

      const net = CachedNetworkImageProvider('https://example.com/2.webp');
      expect(wrapReaderImageProvider(net, maxWidth: null), same(net));
    });
  });

  group('stackImages bounded dimensions', () {
    test('scales down stacked images exceeding maxWidth', () async {
      final a = await _solidImage(3200, 1600);
      final b = await _solidImage(3200, 1600);
      final merged = await stackImages([a, b], maxWidth: 1600);
      expect(merged.width, 1600);
      expect(merged.height, 1600);
      merged.dispose();
      a.dispose();
      b.dispose();
    });

    test('scales down stacked images exceeding maxHeight', () async {
      final a = await _solidImage(1000, 3000);
      final b = await _solidImage(1000, 3000);
      final merged = await stackImages([a, b], maxHeight: 3000);
      expect(merged.width, 500);
      expect(merged.height, 3000);
      merged.dispose();
      a.dispose();
      b.dispose();
    });
  });

  testWidgets('ReaderPageImage sets memCacheWidth for fitScreen and omits it for originalSize',
      (tester) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ReaderPageImage(
            urls: ['https://example.com/p1.jpg'],
            scaleType: ReaderScaleType.fitScreen,
            fit: BoxFit.contain,
            retryButtonKey: Key('r1'),
          ),
        ),
      ),
    );
    var img = tester.widget<Image>(find.byType(Image));
    // 400 physical / 2 dpr = 200 logical * 2 dpr * 1.5 headroom = 600 -> min 1080.
    expect(img.image, isA<ResizeImage>());
    expect((img.image as ResizeImage).width, 1080);

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: ReaderPageImage(
            urls: ['https://example.com/p1.jpg'],
            scaleType: ReaderScaleType.originalSize,
            fit: BoxFit.none,
            retryButtonKey: Key('r2'),
          ),
        ),
      ),
    );
    img = tester.widget<Image>(find.byType(Image));
    expect(img.image, isA<CachedNetworkImageProvider>());
  });
}
