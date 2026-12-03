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
    test('page 1 is the newest 100 rows, newest-first', () {
      final chapters = sequential(250);
      final page = sliceChapterPage(chapters: chapters, page: 1);
      expect(page, hasLength(100));
      expect(page.first.number, 250);
      expect(page.last.number, 151);
      // Strictly descending display order.
      for (var i = 1; i < page.length; i++) {
        expect(page[i].number, lessThan(page[i - 1].number));
      }
    });

    test('middle pages walk backwards through the ascending list', () {
      final chapters = sequential(250);
      final page2 = sliceChapterPage(chapters: chapters, page: 2);
      expect(page2, hasLength(100));
      expect(page2.first.number, 150);
      expect(page2.last.number, 51);
    });

    test('last page holds the remainder', () {
      final chapters = sequential(250);
      final page3 = sliceChapterPage(chapters: chapters, page: 3);
      expect(page3, hasLength(50));
      expect(page3.first.number, 50);
      expect(page3.last.number, 1);
    });

    test('out-of-range pages clamp instead of going blank', () {
      final chapters = sequential(250);
      expect(
        sliceChapterPage(chapters: chapters, page: 0).first.number,
        250,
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
      expect(chapterPageCount(100), 1);
      expect(chapterPageCount(101), 2);
      expect(chapterPageCount(250), 3);
    });
  });

  group('chapterRangeLabel', () {
    test('uses real chapter numbers of the displayed range', () {
      final label = chapterRangeLabel(
        chapters: sequential(1000),
        page: 1,
      );
      expect(label, '901-1000');
      expect(chapterRangeLabel(chapters: sequential(1000), page: 10), '1-100');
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
      final label = chapterRangeLabel(chapters: sequential(101), page: 2);
      expect(label, '1');
    });

    test('falls back to row counts when numbers are all zero', () {
      final zeros = [
        for (var i = 1; i <= 250; i++) ch(0, id: 'z$i'),
      ];
      expect(chapterRangeLabel(chapters: zeros, page: 1), '151-250');
      expect(chapterRangeLabel(chapters: zeros, page: 3), '1-50');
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
      expect(pageForChapterIndex(249, 250, 100), 1); // newest
      expect(pageForChapterIndex(150, 250, 100), 1); // oldest of page 1
      expect(pageForChapterIndex(149, 250, 100), 2); // newest of page 2
      expect(pageForChapterIndex(0, 250, 100), 3); // oldest overall
    });

    test('single page and empty lists stay on page 1', () {
      expect(pageForChapterIndex(99, 100, 100), 1);
      expect(pageForChapterIndex(0, 0, 100), 1);
    });
  });

  group('round trip', () {
    test('every ascending index lands on a page that contains it', () {
      final chapters = sequential(250);
      for (var index = 0; index < chapters.length; index++) {
        final page = pageForChapterIndex(index, chapters.length, 100);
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
