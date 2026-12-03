/// A single readable chapter from external source.
class Chapter {
  const Chapter({
    required this.id,
    required this.number,
    this.title,
    this.pageCount = 0,
    this.publishedAt,
    this.official,
    this.scanlator,
    this.memo,
  });

  /// external source chapter id.
  final String id;

  /// Chapter number; `0` when external source reports none (one-shots etc.).
  final double number;

  final String? title;
  final int pageCount;
  final DateTime? publishedAt;

  /// Whether this release is an official one.
  ///
  /// `true` for an official release, `false` for a fan/unofficial
  /// scanlation and `null` when the source does not distinguish the two.
  /// Titles that publish every chapter twice - once official, once through
  /// a scanlation group - need this to tell the two rows apart.
  final bool? official;

  /// The scanlation group credited with this chapter, when the source
  /// reports one. Mihon extensions forward their `scanlator` string; the
  /// built-in external source source reports the release type instead.
  final String? scanlator;

  /// Opaque memo JSON the extension wrote while parsing this chapter.
  ///
  /// Some Mihon extensions stash state on `SChapter.memo` during parse and
  /// need it back to resolve the page list, so the adapter forwards it with
  /// every `getPages` call. Null when the extension wrote none; the string
  /// is the native host's own serialization and is never interpreted here.
  final String? memo;

  /// Short label for pickers and headers, e.g. "Ch. 12" or a fallback title.
  String get label {
    if (number > 0) return 'Ch. ${formatNumber(number)}';
    if (title != null && title!.trim().isNotEmpty) return title!;
    return 'Chapter';
  }

  /// Formats a chapter number for display: `12` or `12.5`.
  static String formatNumber(double n) {
    if (n == n.truncateToDouble()) return n.truncate().toString();
    return n.toStringAsFixed(1);
  }
}
