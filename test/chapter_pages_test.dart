import 'package:flutter_test/flutter_test.dart';

import 'package:koma/models/chapter.dart';
import 'package:koma/services/chapter_pages.dart';

Chapter ch(double number, {String? id}) => Chapter(
      id: id ?? 'c$number',
      number: number,
    );

/// 250 sequential chapters numbered 1..250 in ascending order.
List<Chapter> sequential(int count) => [
      for (var i = 1; i <= count; i++) ch(i.toDouble(), id: 'id$i'),
    ];

void main() {
  group('sliceChapterPage', () {
    test('page 1 is the newest 30 rows, newest-first', () {
      final chapters = sequential(75);
      final page = sliceChapterPage(chapters: chapters, page: 1);
      expect(page, hasLength(30));
      expect(page.first.number, 75);
      expect(page.last.number, 46);
      // Strictly descending display order.
      for (var i = 1; i < page.length; i++) {
        expect(page[i].number, lessThan(page[i - 1].number));
      }
    });

    test('middle pages walk backwards through the ascending list', () {
      final chapters = sequential(75);
      final page2 = sliceChapterPage(chapters: chapters, page: 2);
      expect(page2, hasLength(30));
      expect(page2.first.number, 45);
      expect(page2.last.number, 16);
    });

    test('last page holds the remainder', () {
      final chapters = sequential(75);
      final page3 = sliceChapterPage(chapters: chapters, page: 3);
      expect(page3, hasLength(15));
      expect(page3.first.number, 15);
      expect(page3.last.number, 1);
    });

    test('out-of-range pages clamp instead of going blank', () {
      final chapters = sequential(75);
      expect(
        sliceChapterPage(chapters: chapters, page: 0).first.number,
        75,
      );
      expect(
        sliceChapterPage(chapters: chapters, page: 99),
        sliceChapterPage(chapters: chapters, page: 3),
      );
    });

    test('empty list yields an empty page', () {
      expect(
        sliceChapterPage(chapters: const <Chapter>[], page: 1),
        isEmpty,
      );
    });

    test('does not mutate the input list', () {
      final chapters = sequential(4);
      sliceChapterPage(chapters: chapters, page: 1);
      expect(chapters.first.number, 1);
      expect(chapters, hasLength(4));
    });
  });

  group('chapterPageCount', () {
    test('basic math', () {
      expect(chapterPageCount(0), 0);
      expect(chapterPageCount(1), 1);
      expect(chapterPageCount(30), 1);
      expect(chapterPageCount(31), 2);
      expect(chapterPageCount(75), 3);
    });
  });

  group('chapterRangeLabel', () {
    test('uses real chapter numbers of the displayed range', () {
      final label = chapterRangeLabel(
        chapters: sequential(300),
        page: 1,
      );
      expect(label, '271-300');
      expect(chapterRangeLabel(chapters: sequential(300), page: 10), '1-30');
    });

    test('formats decimal numbers with one fraction digit', () {
      final chapters = [
        ch(1.5, id: 'a'),
        ch(2.5, id: 'b'),
        ch(3, id: 'c'),
      ];
      expect(chapterRangeLabel(chapters: chapters, page: 1), '1.5-3');
    });

    test('single-row range drops the dash', () {
      final label = chapterRangeLabel(chapters: sequential(31), page: 2);
      expect(label, '1');
    });

    test('falls back to row counts when numbers are all zero', () {
      final zeros = [
        for (var i = 1; i <= 75; i++) ch(0, id: 'z$i'),
      ];
      expect(chapterRangeLabel(chapters: zeros, page: 1), '46-75');
      expect(chapterRangeLabel(chapters: zeros, page: 3), '1-15');
    });

    test('falls back when an endpoint number is zero', () {
      final chapters = [
        ch(0, id: 'one-shot'),
        ch(2, id: 'b'),
        ch(3, id: 'c'),
      ];
      expect(chapterRangeLabel(chapters: chapters, page: 1), '1-3');
    });
  });

  group('pageForChapterIndex', () {
    test('ascending index maps to the page holding its row', () {
      expect(pageForChapterIndex(74, 75, 30), 1); // newest
      expect(pageForChapterIndex(45, 75, 30), 1); // oldest of page 1
      expect(pageForChapterIndex(44, 75, 30), 2); // newest of page 2
      expect(pageForChapterIndex(0, 75, 30), 3); // oldest overall
    });

    test('single page and empty lists stay on page 1', () {
      expect(pageForChapterIndex(29, 30, 30), 1);
      expect(pageForChapterIndex(0, 0, 30), 1);
    });
  });

  group('round trip', () {
    test('every ascending index lands on a page that contains it', () {
      final chapters = sequential(75);
      for (var index = 0; index < chapters.length; index++) {
        final page = pageForChapterIndex(index, chapters.length, chapterPageSize);
        final rows = sliceChapterPage(chapters: chapters, page: page);
        expect(
          rows.map((c) => c.id),
          contains(chapters[index].id),
          reason: 'index $index should appear on page $page',
        );
      }
    });
  });
}
