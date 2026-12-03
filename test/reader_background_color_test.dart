import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/reader_background_color.dart';

void main() {
  test('ReaderBackgroundColor has all 4 colors with hex and labels', () {
    expect(ReaderBackgroundColor.values.length, 4);
    expect(ReaderBackgroundColor.black.color, const Color(0xFF000000));
    expect(ReaderBackgroundColor.charcoal.color, const Color(0xFF1E1E22));
    expect(ReaderBackgroundColor.sepia.color, const Color(0xFF2A241F));
    expect(ReaderBackgroundColor.white.color, const Color(0xFFF5F5F7));

    expect(ReaderBackgroundColor.black.label, 'Pitch Black (OLED)');
    expect(ReaderBackgroundColor.charcoal.label, 'Charcoal');
    expect(ReaderBackgroundColor.sepia.label, 'Sepia');
    expect(ReaderBackgroundColor.white.label, 'White');
  });

  test('readerBackgroundColorFromName maps correctly with default fallback', () {
    expect(readerBackgroundColorFromName('black'), ReaderBackgroundColor.black);
    expect(readerBackgroundColorFromName('charcoal'), ReaderBackgroundColor.charcoal);
    expect(readerBackgroundColorFromName('sepia'), ReaderBackgroundColor.sepia);
    expect(readerBackgroundColorFromName('white'), ReaderBackgroundColor.white);
    expect(readerBackgroundColorFromName('unknown'), ReaderBackgroundColor.black);
    expect(readerBackgroundColorFromName(null), ReaderBackgroundColor.black);
  });
}
