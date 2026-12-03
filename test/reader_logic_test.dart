import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/chapter.dart';

void main() {
  group('Chapter.label', () {
    test('uses the chapter number when present', () {
      const chapter = Chapter(id: 'c1', number: 12);
      expect(chapter.label, 'Ch. 12');
    });

    test('keeps decimal numbers tidy', () {
      const chapter = Chapter(id: 'c2', number: 10.5);
      expect(chapter.label, 'Ch. 10.5');
    });

    test('falls back to a title or generic name', () {
      const titled = Chapter(id: 'c3', number: 0, title: 'Oneshot');
      const blank = Chapter(id: 'c4', number: 0);
      expect(titled.label, 'Oneshot');
      expect(blank.label, 'Chapter');
    });
  });
}
