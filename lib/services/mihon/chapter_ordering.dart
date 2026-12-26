import '../../models/chapter.dart';
import '../chapter_number.dart';

// Re-exported so existing callers/tests of this module keep working; the
// implementation lives in `chapter_number.dart` because the HTML scrapers
// need the same rules.
export '../chapter_number.dart'
    show chapterNumberFromName, tryChapterNumberFromName, volumeNumberFromName;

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
    final double? parsedFromName =
        hasNative ? native : tryChapterNumberFromName(row.name);
    final double? volume = volumeNumberFromName(row.name);
    final bool hasExplicitNumber = hasNative || parsedFromName != null;
    final double effectiveNumber =
        hasExplicitNumber ? (parsedFromName ?? 0.0) : 0.0;
    final bool hasOrderKey = hasExplicitNumber || volume != null;
    parsed.add(_Row(
      index: i,
      url: row.url,
      name: row.name,
      number: effectiveNumber,
      volume: volume,
      hasOrderKey: hasOrderKey,
      date: row.dateUpload > 0 ? row.dateUpload : 0,
      scanlator: row.scanlator,
      memo: row.memo,
    ));
  }

  final ordered = <_Row>[];
  final unnumbered = <_Row>[];
  for (final row in parsed) {
    (row.hasOrderKey ? ordered : unnumbered).add(row);
  }

  // Two or more usable chapter/volume numbers is enough signal to trust
  // numeric ordering.
  if (ordered.length >= 2) {
    // When every numbered entry carries a volume AND chapter numbers reset
    // across distinct volumes (e.g. Vol. 1 Ch. 1..5, Vol. 2 Ch. 1..5),
    // sort by volume first so volumes never interleave.
    final volumeFirst = _shouldSortByVolumeFirst(ordered);

    ordered.sort((a, b) {
      if (volumeFirst) {
        final byVol = _compareVolume(a.volume, b.volume);
        if (byVol != 0) return byVol;
        final byNumber = a.number.compareTo(b.number);
        if (byNumber != 0) return byNumber;
      } else {
        final byNumber = a.number.compareTo(b.number);
        if (byNumber != 0) return byNumber;
        final byVol = _compareVolume(a.volume, b.volume);
        if (byVol != 0) return byVol;
      }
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
      for (final row in ordered) row.toChapter(),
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

/// True when every row has a volume number and positive chapter numbers repeat
/// across distinct volumes (per-volume chapter numbering like Vol. 1 Ch. 1 and
/// Vol. 2 Ch. 1).
bool _shouldSortByVolumeFirst(List<_Row> rows) {
  if (rows.any((r) => r.volume == null)) return false;
  final volumeByChapter = <double, double>{};
  for (final r in rows) {
    if (r.number <= 0) continue;
    final seenVol = volumeByChapter[r.number];
    if (seenVol != null && seenVol != r.volume) {
      return true;
    }
    volumeByChapter[r.number] = r.volume!;
  }
  return false;
}

/// Non-volume rows (e.g. a standalone Chapter 0 prologue) sort before volume
/// rows with the same chapter number; volumes themselves sort ascending
/// (`Vol. 1 < Vol. 2 < Vol. 3`).
int _compareVolume(double? a, double? b) {
  if (a == b) return 0;
  if (a == null) return -1;
  if (b == null) return 1;
  return a.compareTo(b);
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
    required this.volume,
    required this.hasOrderKey,
    required this.date,
    this.scanlator,
    this.memo,
  });

  final int index;
  final String url;
  final String name;
  final double number;
  final double? volume;
  final bool hasOrderKey;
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
