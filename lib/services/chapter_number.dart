/// Best-effort chapter and volume number parsing shared by every source.
///
/// Kept free of Flutter imports so the rules can be driven by plain Dart
/// tests and by parsers that run inside an isolate.
final RegExp _labelledNumber = RegExp(
  r'\b(?:ch(?:apter)?|episode|ep)\.?\s*[:#\-]?\s*(\d+(?:\.\d+)?)',
  caseSensitive: false,
);

final RegExp _explicitVolumeMarker = RegExp(
  r'\bvol(?:ume)?\.?\s*[:#\-]?\s*(\d+(?:\.\d+)?)',
  caseSensitive: false,
);

final RegExp _leadingShortVolumeMarker = RegExp(
  r'^\s*v\.?\s*(\d+(?:\.\d+)?)\b',
  caseSensitive: false,
);

final RegExp _volumeMarker = RegExp(
  r'\b(?:vol(?:ume)?|season|part|pt|v|s)\s*\.?\s*\d+(?:\.\d+)?',
  caseSensitive: false,
);

final RegExp _bareNumber = RegExp(r'\d+(?:\.\d+)?');

/// Extracts an explicit volume number from a chapter/volume title, or `null`
/// when none is present.
///
/// Matches `Vol. 3`, `Volume 12`, `Vol. 3 Chapter 0: Volume 3`, `Vol. 2.5`,
/// and leading `v1` / `v.2`, while avoiding false positives on chapter
/// revision tags like `Chapter 10 v2` or `Part 1`.
double? volumeNumberFromName(String name) {
  if (name.isEmpty) return null;
  final explicit = _explicitVolumeMarker.firstMatch(name);
  if (explicit != null) {
    return double.tryParse(explicit.group(1) ?? '');
  }
  final leading = _leadingShortVolumeMarker.firstMatch(name);
  if (leading != null) {
    return double.tryParse(leading.group(1) ?? '');
  }
  return null;
}

/// Best-effort chapter number from a human label, returning `null` when no
/// usable number is present.
///
/// Preserves explicit `Chapter 0` / `Ch. 0` as `0.0` (distinct from `null`)
/// so prologues and Chapter 0 stay sorted first instead of being treated as
/// unnumbered extras. Prefers an explicit `Chapter` / `Ch` / `Episode` token
/// and takes the LAST one, so `Vol. 3 Ch. 12` resolves to 12 rather than 3.
/// Without a label, volume/season/part markers are stripped before taking the
/// first number, so `Vol. 3 12` stays 12 and `12 (2024)` does not become 2024.
double? tryChapterNumberFromName(String name) {
  if (name.isEmpty) return null;
  final labelled = _labelledNumber.allMatches(name).toList();
  if (labelled.isNotEmpty) {
    return double.tryParse(labelled.last.group(1) ?? '');
  }
  final cleaned = name.replaceAll(_volumeMarker, ' ');
  final match = _bareNumber.firstMatch(cleaned);
  if (match == null) return null;
  final value = double.tryParse(match.group(0) ?? '');
  if (value == null || value < 0) return null;
  return value;
}

/// Best-effort chapter number from a human label.
///
/// Returns `0` (the `Chapter` convention for "no number") when the label
/// carries no usable number.
double chapterNumberFromName(String name) =>
    tryChapterNumberFromName(name) ?? 0.0;

/// Formats a compact number string (`3` or `3.5`).
String formatChapterOrVolumeNumber(double n) {
  if (n == n.truncateToDouble()) return n.truncate().toString();
  return n.toStringAsFixed(1);
}

/// Normalizes a raw chapter/volume label (including persisted bookmark labels
/// like `"Vol. 3 Chapter 0: Volume 3"`) into compact pill/FAB text such as
/// `"Ch. 12"`, `"Vol. 3"`, or `"Ch. 0"`.
String formatCompactChapterLabel({
  required double number,
  String? title,
}) {
  if (number > 0) return 'Ch. ${formatChapterOrVolumeNumber(number)}';
  final raw = title?.trim();
  if (raw != null && raw.isNotEmpty) {
    final vol = volumeNumberFromName(raw);
    final parsedCh = tryChapterNumberFromName(raw);
    if (vol != null && (parsedCh == null || parsedCh <= 0)) {
      return 'Vol. ${formatChapterOrVolumeNumber(vol)}';
    }
    if (parsedCh != null && parsedCh == 0.0 && vol == null) {
      return 'Ch. 0';
    }
    return raw;
  }
  return 'Chapter';
}
