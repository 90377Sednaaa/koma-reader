import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('reader mascot assets exist on disk in assets/reader', () {
    final assets = [
      'assets/reader/starting_page.png',
      'assets/reader/ending_page_1.png',
      'assets/reader/ending_page_2.png',
      'assets/reader/loading_manga.png',
    ];
    for (final path in assets) {
      expect(File(path).existsSync(), isTrue, reason: '$path should exist');
    }
  });
}
