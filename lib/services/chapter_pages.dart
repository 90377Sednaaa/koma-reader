import '../models/chapter.dart';

/// Newest-first pagination over a source's ascending chapter list.
///
/// Sources return chapters oldest-first; readers think in "newest at the
/// top". Page 1 is therefore the LAST [chapterPageSize] rows of the
/// ascending list reversed for display, page 2 the hundred before that,
/// and so on. Pure math only - no Flutter imports - so detail-screen and
/// tests share one definition of a page.

/// Rows shown per chapter page.
const int chapterPageSize = 30;

int _normalizedPageSize(int pageSize) => pageSize < 1 ? 1 : pageSize;

/// How many pages a list of [length] chapters spans.
int chapterPageCount(int length, {int pageSize = chapterPageSize}) {
  if (length <= 0) return 0;
  final size = _normalizedPageSize(pageSize);
  return (length + size - 1) ~/ size;
}

/// The display rows for 1-based [page]: the newest-first slice of
/// [chapters] (ascending). Out-of-range pages clamp to the valid range so
/// selector taps can never blank the list.
List<Chapter> sliceChapterPage({
  required List<Chapter> chapters,
  required int page,
  int pageSize = chapterPageSize,
}) {
  if (chapters.isEmpty) return const [];
  final size = _normalizedPageSize(pageSize);
  final count = chapterPageCount(chapters.length, pageSize: size);
  final safePage = page.clamp(1, count);
  // Exclusive end of this block within the ascending list.
  final end = chapters.length - (safePage - 1) * size;
  final start = (end - size).clamp(0, chapters.length);
  if (end <= start) return const [];
  return [...chapters.getRange(start, end)].reversed.toList();
}

/// Ascending index of row [row] (0-based, newest-first) on [page] of a
/// [length]-chapter list. Inverse of [sliceChapterPage]'s ordering.
int ascendingIndexOfRow({
  required int row,
  required int page,
  required int length,
  int pageSize = chapterPageSize,
}) {
  final size = _normalizedPageSize(pageSize);
  final end = length - (page.clamp(1, 1 << 31) - 1) * size;
  return end - 1 - row;
}

/// Human label for the displayed range on [page], built from the real
/// chapter numbers (e.g. `901-1000`, decimals kept as `1.5-3`). When the
/// endpoints carry no usable numbers (`0`) it falls back to count-based
/// ordinals (e.g. `151-250`).
String chapterRangeLabel({
  required List<Chapter> chapters,
  required int page,
  int pageSize = chapterPageSize,
}) {
  if (chapters.isEmpty) return '';
  final slice = sliceChapterPage(
    chapters: chapters,
    page: page,
    pageSize: pageSize,
  );
  if (slice.isEmpty) return '';
  final newest = slice.first;
  final oldest = slice.last;
  if (newest.isVolumeRelease && oldest.isVolumeRelease) {
    final high = _formatNumber(newest.volumeNumber!);
    final low = _formatNumber(oldest.volumeNumber!);
    return low == high ? 'Vol. $high' : 'Vol. $low-$high';
  }
  final hasNumbers = newest.number > 0 && oldest.number > 0;
  if (!hasNumbers) {
    // Ordinals in the ascending list: position + 1 for both endpoints.
    final length = chapters.length;
    final highOrdinal =
        ascendingIndexOfRow(row: 0, page: page, length: length, pageSize: pageSize) + 1;
    final lowOrdinal = ascendingIndexOfRow(
      row: slice.length - 1,
      page: page,
      length: length,
      pageSize: pageSize,
    ) + 1;
    return lowOrdinal == highOrdinal
        ? '$lowOrdinal'
        : '$lowOrdinal-$highOrdinal';
  }
  final high = _formatNumber(newest.number);
  final low = _formatNumber(oldest.number);
  return identical(newest, oldest) || newest == oldest ? high : '$low-$high';
}

String _formatNumber(double n) {
  if (n == n.truncateToDouble()) return n.truncate().toString();
  return n.toStringAsFixed(1);
}

/// Which 1-based page displays the chapter at ascending [index].
int pageForChapterIndex(int index, int length, int pageSize) {
  if (length <= 0) return 1;
  final size = _normalizedPageSize(pageSize);
  // Newer chapters living above this index fill whole pages first.
  final newerPages = (length - 1 - index) ~/ size;
  return newerPages + 1;
}
