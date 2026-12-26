import '../services/chapter_number.dart';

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

  /// Chapter number; `0` when external source reports none (one-shots,
  /// Chapter 0 prologues, or volume-only releases).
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

  /// Parsed volume number from [title], e.g. `3.0` for `"Vol. 3 Chapter 0: Volume 3"`
  /// or `"Vol. 3 Ch. 12"`, or `null` when no volume marker is present.
  double? get volumeNumber {
    final raw = title;
    if (raw == null || raw.isEmpty) return null;
    return volumeNumberFromName(raw);
  }

  /// True when this entry represents a full-volume release (has a volume
  /// number and no positive chapter number, e.g. `"Vol. 3 Chapter 0: Volume 3"`
  /// or `"Volume 3"`).
  bool get isVolumeRelease => volumeNumber != null && number <= 0;

  /// Short label for pickers, FABs, and headers, e.g. `"Ch. 12"`, `"Vol. 3"`,
  /// `"Ch. 0"`, or a fallback title.
  String get label => formatCompactChapterLabel(number: number, title: title);

  /// Formats a chapter number for display: `12` or `12.5`.
  static String formatNumber(double n) => formatChapterOrVolumeNumber(n);
}
