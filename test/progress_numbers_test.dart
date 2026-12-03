import 'package:koma/tracker/sync/progress_numbers.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses common chapter label shapes', () {
    expect(parseChapterNumber('Ch. 25'), 25.0);
    expect(parseChapterNumber('Chapter 1150'), 1150.0);
    expect(parseChapterNumber('1150'), 1150.0);
    expect(parseChapterNumber('Ch. 25.5'), 25.5);
    // Volume-prefixed labels: the chapter number is the LAST number.
    expect(parseChapterNumber('Vol. 3 Ch. 12'), 12.0);
    // Extra decoration around the number.
    expect(parseChapterNumber('Episode 42 [Final]'), 42.0);
  });

  test('returns null when there is no usable number', () {
    expect(parseChapterNumber(null), isNull);
    expect(parseChapterNumber(''), isNull);
    expect(parseChapterNumber('Extras'), isNull);
    expect(parseChapterNumber('One-shot'), isNull);
  });

  test('is case insensitive', () {
    expect(parseChapterNumber('CH. 7'), 7.0);
    expect(parseChapterNumber('chapter 9'), 9.0);
  });
}
