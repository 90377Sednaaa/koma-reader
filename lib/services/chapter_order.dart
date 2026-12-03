/// Normalizes source rows into the ascending (oldest-first) order the
/// `ChapterSource` contract promises.
///
/// Site markup is usually newest-first, but that is a presentation choice
/// that can flip (sort toggles, A/B layouts, an account setting), so the
/// data is trusted before the DOM: chapter numbers first, upload dates
/// second, and only when neither signal exists does [domIsNewestFirst]
/// decide. A blind `reversed` inverts the whole chapter list the moment a
/// site renders ascending, which corrupts next/prev and reading progress.
///
/// Numbered rows sort before unnumbered ones, matching the app-wide
/// convention that a missing number is "extra", not "chapter zero".
List<T> oldestFirst<T>(
  List<T> rows, {
  required bool domIsNewestFirst,
  required double Function(T row) numberOf,
  required DateTime? Function(T row) dateOf,
}) {
  if (rows.length < 2) return rows;

  final indexed = <(int, T)>[
    for (var i = 0; i < rows.length; i++) (i, rows[i]),
  ];
  final numbered = indexed.where((entry) => numberOf(entry.$2) > 0).toList();
  final unnumbered = indexed.where((entry) => numberOf(entry.$2) <= 0).toList();

  if (numbered.length >= 2) {
    numbered.sort((a, b) {
      final byNumber = numberOf(a.$2).compareTo(numberOf(b.$2));
      if (byNumber != 0) return byNumber;
      final byDate = _compareDate(dateOf(a.$2), dateOf(b.$2));
      return byDate != 0 ? byDate : a.$1.compareTo(b.$1);
    });
    unnumbered.sort((a, b) {
      final byDate = _compareDate(dateOf(a.$2), dateOf(b.$2));
      return byDate != 0 ? byDate : a.$1.compareTo(b.$1);
    });
    return [
      for (final entry in numbered) entry.$2,
      for (final entry in unnumbered) entry.$2,
    ];
  }

  if (indexed.where((entry) => dateOf(entry.$2) != null).length >= 2) {
    indexed.sort((a, b) {
      final byDate = _compareDate(dateOf(a.$2), dateOf(b.$2));
      return byDate != 0 ? byDate : a.$1.compareTo(b.$1);
    });
    return [for (final entry in indexed) entry.$2];
  }

  return domIsNewestFirst ? rows.reversed.toList() : rows;
}

/// Missing dates sort last, so rows with real dates stay in sequence.
int _compareDate(DateTime? a, DateTime? b) {
  if (a == null && b == null) return 0;
  if (a == null) return 1;
  if (b == null) return -1;
  return a.compareTo(b);
}
