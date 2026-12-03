import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/screens/reader/stacked_page_provider.dart';

/// Builds a solid-colour image of the given size.
Future<ui.Image> solidImage(int width, int height, ui.Color color) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = color,
  );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(width, height);
  } finally {
    picture.dispose();
  }
}

void main() {
  group('stackImages', () {
    test('stacks chunks into one page as wide as the widest chunk', () async {
      final head = await solidImage(1125, 1500, const ui.Color(0xFFFFFFFF));
      final tail = await solidImage(1125, 100, const ui.Color(0xFF000000));

      final merged = await stackImages([head, tail]);

      expect(merged.width, 1125);
      expect(merged.height, 1600);
      merged.dispose();
      head.dispose();
      tail.dispose();
    });

    test('keeps the widest chunk width when the chunks differ', () async {
      final head = await solidImage(100, 40, const ui.Color(0xFFFFFFFF));
      final tail = await solidImage(140, 20, const ui.Color(0xFF000000));

      final merged = await stackImages([head, tail]);

      expect(merged.width, 140);
      expect(merged.height, 60);
      merged.dispose();
      head.dispose();
      tail.dispose();
    });

    test('a single chunk keeps its own size', () async {
      final only = await solidImage(64, 96, const ui.Color(0xFFFFFFFF));

      final merged = await stackImages([only]);

      expect(merged.width, 64);
      expect(merged.height, 96);
      merged.dispose();
      only.dispose();
    });

    test('rejects an empty chunk list', () {
      expect(() => stackImages(const []), throwsArgumentError);
    });
  });

  group('StackedPageImageProvider', () {
    test('keys on the urls and the reload generation', () async {
      const a = StackedPageImageProvider(
        urls: ['https://example.com/0.webp', 'https://example.com/1.webp'],
      );
      const b = StackedPageImageProvider(
        urls: ['https://example.com/0.webp', 'https://example.com/1.webp'],
      );
      const retried = StackedPageImageProvider(
        urls: ['https://example.com/0.webp', 'https://example.com/1.webp'],
        generation: 1,
      );

      expect(a, b);
      expect(a.hashCode, b.hashCode);
      expect(a, isNot(retried));

      expect(await a.obtainKey(ImageConfiguration.empty), a);
    });
  });
}
