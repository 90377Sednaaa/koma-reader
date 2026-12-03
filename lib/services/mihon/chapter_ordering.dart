import '../../models/chapter.dart';
import '../chapter_number.dart';

// Re-exported so existing callers/tests of this module keep working; the
// implementation lives in `chapter_number.dart` because the HTML scrapers
// need the same rules.
export '../chapter_number.dart' show chapterNumberFromName;

/// Raw chapter fields exactly as the native extension host serializes
/// `SChapter`. Kept free of Flutter imports so the ordering rules can be
/// driven by plain Dart tests and fixtures.
///
/// [nativeNumber] is the extension's `chapter_number`. Many extensions
/// leave it at the `-1` default: Mihon runs `ChapterRecognition` in the
/// *app* layer, which this in-process host does not replicate. In that
/// case the number has to be recovered from [name].
class MihonChapterRow {
  const MihonChapterRow({
    required this.url,
    required this.name,
    this.nativeNumber,
    this.dateUpload = 0,
    this.scanlator,
    this.memo,
  });

  final String url;
  final String name;
  final double? nativeNumber;
  final int dateUpload;

  /// The scanlation group the extension credits, when it reports one.
  final String? scanlator;

  /// The extension's opaque memo JSON for this chapter, forwarded verbatim
  /// into [Chapter.memo] so the page-list call can hand it back.
  final String? memo;
}

/// Normalizes extension chapters into the ascending (oldest-first) list
/// promised by `ChapterSource.chapters`.
///
/// The comparator is deliberately a TOTAL order: every pair resolves via
/// the original index, so Dart's unstable `List.sort` can never shuffle
/// rows it considers equal. The previous comparator returned `0` whenever
/// either operand had no number, which jumbled lists wholesale when every
/// `chapter_number` came back as the `-1` sentinel.
List<Chapter> orderMihonChapters(List<MihonChapterRow> rows) {
  if (rows.isEmpty) return const <Chapter>[];

  final parsed = <_Row>[];
  for (var i = 0; i < rows.length; i++) {
    final row = rows[i];
    final native = row.nativeNumber;
    final bool hasNative = native != null && native >= 0;
    final double recovered = hasNative ? native : chapterNumberFromName(row.name);
    final bool hasNumber = hasNative || recovered > 0;
    parsed.add(_Row(
      index: i,
      url: row.url,
      name: row.name,
      number: hasNumber ? recovered : 0.0,
      hasNumber: hasNumber,
      date: row.dateUpload > 0 ? row.dateUpload : 0,
      scanlator: row.scanlator,
      memo: row.memo,
    ));
  }

  final numbered = <_Row>[];
  final unnumbered = <_Row>[];
  for (final row in parsed) {
    (row.hasNumber ? numbered : unnumbered).add(row);
  }

  // Two or more usable numbers is enough signal to trust numeric ordering.
  if (numbered.length >= 2) {
    numbered.sort((a, b) {
      final byNumber = a.number.compareTo(b.number);
      if (byNumber != 0) return byNumber;
      final byDate = _compareDate(a.date, b.date);
      return byDate != 0 ? byDate : a.index.compareTo(b.index);
    });
    unnumbered.sort((a, b) {
      final byDate = _compareDate(a.date, b.date);
      return byDate != 0 ? byDate : a.index.compareTo(b.index);
    });
    // Genuine one-shots and extras carry no number; park them after the
    // numbered run instead of scattering them through it.
    return <Chapter>[
      for (final row in numbered) row.toChapter(),
      for (final row in unnumbered) row.toChapter(),
    ];
  }

  // No usable numbers: fall back to upload date (ascending), then to the
  // extension's own order. Never run a comparator that can return 0 for
  // every pair - that is what produced the jumbled list in the first place.
  final byDate = <_Row>[...parsed];
  if (byDate.where((row) => row.date > 0).length >= 2) {
    byDate.sort((a, b) {
      final cmp = _compareDate(a.date, b.date);
      return cmp != 0 ? cmp : a.index.compareTo(b.index);
    });
  }
  return <Chapter>[for (final row in byDate) row.toChapter()];
}

/// Missing dates sort last, so rows with real dates stay in sequence.
int _compareDate(int a, int b) {
  if (a == b) return 0;
  if (a == 0) return 1;
  if (b == 0) return -1;
  return a.compareTo(b);
}

class _Row {
  const _Row({
    required this.index,
    required this.url,
    required this.name,
    required this.number,
    required this.hasNumber,
    required this.date,
    this.scanlator,
    this.memo,
  });

  final int index;
  final String url;
  final String name;
  final double number;
  final bool hasNumber;
  final int date;

  /// The scanlation group the extension credits, when it reports one.
  final String? scanlator;

  /// The extension's opaque memo JSON, carried through untouched.
  final String? memo;

  Chapter toChapter() => Chapter(
        id: url,
        number: number,
        title: name.isNotEmpty ? name : null,
        publishedAt:
            date > 0 ? DateTime.fromMillisecondsSinceEpoch(date) : null,
        scanlator:
            scanlator != null && scanlator!.trim().isNotEmpty
                ? scanlator!.trim()
                : null,
        memo: (memo == null || memo!.isEmpty) ? null : memo,
      );
}
