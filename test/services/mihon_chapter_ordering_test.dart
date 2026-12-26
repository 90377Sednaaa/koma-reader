import 'package:flutter_test/flutter_test.dart';
import 'package:koma/services/mihon/chapter_ordering.dart';

MihonChapterRow row(
  String name, {
  double? nativeNumber,
  int dateUpload = 0,
}) =>
    MihonChapterRow(
      url: '/series/$name',
      name: name,
      nativeNumber: nativeNumber,
      dateUpload: dateUpload,
    );

List<double> numbersOf(List<MihonChapterRow> rows) =>
    [for (final c in orderMihonChapters(rows)) c.number];

List<String> namesOf(List<MihonChapterRow> rows) =>
    [for (final c in orderMihonChapters(rows)) c.title ?? ''];

void main() {
  group('chapterNumberFromName', () {
    test('reads labelled chapter and episode tokens', () {
      expect(chapterNumberFromName('Chapter 12'), 12.0);
      expect(chapterNumberFromName('Ch. 12.5: The End'), 12.5);
      expect(chapterNumberFromName('CHAPTER 7'), 7.0);
      expect(chapterNumberFromName('Episode 9'), 9.0);
      expect(chapterNumberFromName('Ep. 3'), 3.0);
    });

    test('uses the last chapter token, not a leading volume or season', () {
      expect(chapterNumberFromName('Vol. 3 Chapter 12'), 12.0);
      expect(chapterNumberFromName('Season 2 Chapter 12'), 12.0);
      expect(chapterNumberFromName('S2 Ch. 5'), 5.0);
    });

    test('falls back to a bare number without volume markers', () {
      expect(chapterNumberFromName('12'), 12.0);
      expect(chapterNumberFromName('12.5'), 12.5);
      expect(chapterNumberFromName('12 (2024)'), 12.0);
      expect(chapterNumberFromName('Vol. 3 12'), 12.0);
      expect(chapterNumberFromName('第12話'), 12.0);
    });

    test('returns zero when there is no usable number', () {
      expect(chapterNumberFromName(''), 0.0);
      expect(chapterNumberFromName('Prologue'), 0.0);
      expect(chapterNumberFromName('The Finale'), 0.0);
    });
  });

  group('orderMihonChapters', () {
    test('returns an empty list unchanged', () {
      expect(orderMihonChapters(const []), isEmpty);
    });

    test('recovers numbers from names when the host sends the -1 sentinel', () {
      // This is the real-world case: SChapterImpl defaults chapter_number
      // to -1f because Mihon runs ChapterRecognition in the app layer.
      final rows = [
        row('Chapter 3', nativeNumber: -1.0, dateUpload: 3000),
        row('Chapter 1', nativeNumber: -1.0, dateUpload: 1000),
        row('Chapter 2', nativeNumber: -1.0, dateUpload: 2000),
      ];
      final chapters = orderMihonChapters(rows);
      expect(namesOf(rows), ['Chapter 1', 'Chapter 2', 'Chapter 3']);
      expect(numbersOf(rows), [1.0, 2.0, 3.0]);
      expect(chapters.map((c) => c.id),
          ['/series/Chapter 1', '/series/Chapter 2', '/series/Chapter 3']);
    });

    test('sorts a long scrambled list into a stable ascending sequence', () {
      final rows = <MihonChapterRow>[
        for (final n in [37, 5, 22, 1, 40, 13, 9, 31, 18, 2, 28, 7, 35, 11,
                25, 4, 20, 16, 39, 8, 33, 3, 14, 27, 6, 30, 12, 19, 24, 10,
                36, 15, 21, 29, 17, 26, 34, 23, 32, 38])
          row('Chapter $n', nativeNumber: -1.0, dateUpload: n * 1000),
      ];
      expect(numbersOf(rows), [
        for (var i = 1; i <= 40; i++) i.toDouble(),
      ]);
    });

    test('keeps decimal chapters and duplicate numbers deterministic', () {
      final rows = [
        row('Chapter 2 (Group B)', nativeNumber: 2.0, dateUpload: 2500),
        row('Chapter 1.5', nativeNumber: 1.5, dateUpload: 1500),
        row('Chapter 2 (Group A)', nativeNumber: 2.0, dateUpload: 2000),
        row('Chapter 1', nativeNumber: 1.0, dateUpload: 1000),
      ];
      final chapters = orderMihonChapters(rows);
      expect(numbersOf(rows), [1.0, 1.5, 2.0, 2.0]);
      // Same number: older upload first, never randomly shuffled.
      expect(chapters[2].title, 'Chapter 2 (Group A)');
      expect(chapters[3].title, 'Chapter 2 (Group B)');
    });

    test('prefers a valid native number over the name', () {
      final rows = [
        row('Vol. 2 Special', nativeNumber: 9.0),
        row('Chapter 1', nativeNumber: 1.0),
      ];
      expect(namesOf(rows), ['Chapter 1', 'Vol. 2 Special']);
      expect(numbersOf(rows), [1.0, 9.0]);
    });

    test('falls back to upload date when no numbers exist', () {
      final rows = [
        row('The Finale', nativeNumber: -1.0, dateUpload: 3000),
        row('Prologue', nativeNumber: -1.0, dateUpload: 1000),
        row('Interlude', nativeNumber: -1.0, dateUpload: 2000),
      ];
      expect(namesOf(rows), ['Prologue', 'Interlude', 'The Finale']);
      expect(numbersOf(rows), [0.0, 0.0, 0.0]);
    });

    test('never shuffles rows when there is no ordering signal at all', () {
      final rows = [
        for (var i = 0; i < 40; i++)
          row('Part ${i + 1} of the tale', nativeNumber: -1.0),
      ];
      // "Part 1" etc. must not be parsed as chapter numbers, and an
      // all-equal comparator must not permute the list.
      expect(numbersOf(rows), List<double>.filled(40, 0.0));
      expect(namesOf(rows).first, 'Part 1 of the tale');
      expect(namesOf(rows).last, 'Part 40 of the tale');
    });

    test('parks unnumbered extras after the numbered run', () {
      final rows = [
        row('Chapter 2', nativeNumber: 2.0),
        row('Bonus: Behind the scenes', nativeNumber: -1.0),
        row('Chapter 1', nativeNumber: 1.0),
      ];
      expect(namesOf(rows), [
        'Chapter 1',
        'Chapter 2',
        'Bonus: Behind the scenes',
      ]);
    });

    test('maps upload timestamps to publishedAt', () {
      final chapters = orderMihonChapters([
        row('Chapter 2', nativeNumber: 2.0, dateUpload: 2000),
        row('Chapter 1', nativeNumber: 1.0),
      ]);
      expect(chapters.first.publishedAt, isNull);
      expect(chapters.last.publishedAt,
          DateTime.fromMillisecondsSinceEpoch(2000));
    });

    test('orders Chapter 0 first instead of parking it after numbered chapters',
        () {
      final rows = [
        row('Chapter 3', nativeNumber: -1.0),
        row('Chapter 0: Prologue', nativeNumber: -1.0),
        row('Chapter 1', nativeNumber: -1.0),
        row('Chapter 2', nativeNumber: -1.0),
      ];
      expect(namesOf(rows), [
        'Chapter 0: Prologue',
        'Chapter 1',
        'Chapter 2',
        'Chapter 3',
      ]);
      expect(numbersOf(rows), [0.0, 1.0, 2.0, 3.0]);
    });

    test('orders scrambled Volume Chapter 0 releases ascending (Vol. 1..4)', () {
      final rows = [
        row('Vol. 4 Chapter 0: Volume 4', nativeNumber: 0.0, dateUpload: 1000),
        row('Vol. 1 Chapter 0: Volume 1', nativeNumber: 0.0, dateUpload: 1000),
        row('Vol. 3 Chapter 0: Volume 3', nativeNumber: 0.0, dateUpload: 1000),
        row('Vol. 2 Chapter 0: Volume 2', nativeNumber: 0.0, dateUpload: 1000),
      ];
      final ordered = orderMihonChapters(rows);
      expect(ordered.map((c) => c.label).toList(), [
        'Vol. 1',
        'Vol. 2',
        'Vol. 3',
        'Vol. 4',
      ]);
      expect(ordered.map((c) => c.volumeNumber).toList(), [1.0, 2.0, 3.0, 4.0]);
    });

    test('orders pure Volume releases without Chapter tokens', () {
      final rows = [
        row('Volume 3', nativeNumber: -1.0),
        row('Volume 1', nativeNumber: -1.0),
        row('Volume 2', nativeNumber: -1.0),
      ];
      expect(namesOf(rows), ['Volume 1', 'Volume 2', 'Volume 3']);
    });

    test('orders per-volume reset chapter numbering by volume then chapter', () {
      final rows = [
        row('Vol. 2 Ch. 1', nativeNumber: 1.0),
        row('Vol. 1 Ch. 2', nativeNumber: 2.0),
        row('Vol. 2 Ch. 2', nativeNumber: 2.0),
        row('Vol. 1 Ch. 1', nativeNumber: 1.0),
      ];
      expect(namesOf(rows), [
        'Vol. 1 Ch. 1',
        'Vol. 1 Ch. 2',
        'Vol. 2 Ch. 1',
        'Vol. 2 Ch. 2',
      ]);
    });
  });
}
