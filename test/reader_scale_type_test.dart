import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/reader_scale_type.dart';

void main() {
  test('ReaderScaleType has all 4 scale types with labels', () {
    expect(ReaderScaleType.values.length, 4);
    expect(ReaderScaleType.fitScreen.label, 'Fit screen');
    expect(ReaderScaleType.fitWidth.label, 'Fit width');
    expect(ReaderScaleType.fitHeight.label, 'Fit height');
    expect(ReaderScaleType.originalSize.label, 'Original size');
  });

  test('readerScaleTypeFromName maps correctly with default fallback', () {
    expect(readerScaleTypeFromName('fitScreen'), ReaderScaleType.fitScreen);
    expect(readerScaleTypeFromName('fitWidth'), ReaderScaleType.fitWidth);
    expect(readerScaleTypeFromName('fitHeight'), ReaderScaleType.fitHeight);
    expect(readerScaleTypeFromName('originalSize'), ReaderScaleType.originalSize);
    expect(readerScaleTypeFromName('invalid'), ReaderScaleType.fitScreen);
    expect(readerScaleTypeFromName(null), ReaderScaleType.fitScreen);
  });
}
