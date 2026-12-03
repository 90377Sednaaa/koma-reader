/// Best-effort chapter number parsing shared by every source.
///
/// Kept free of Flutter imports so the rules can be driven by plain Dart
/// tests and by parsers that run inside an isolate.
final RegExp _labelledNumber = RegExp(
  r'\b(?:ch(?:apter)?|episode|ep)\.?\s*[:#\-]?\s*(\d+(?:\.\d+)?)',
  caseSensitive: false,
);

final RegExp _volumeMarker = RegExp(
  r'\b(?:vol(?:ume)?|season|part|pt|v|s)\s*\.?\s*\d+(?:\.\d+)?',
  caseSensitive: false,
);

final RegExp _bareNumber = RegExp(r'\d+(?:\.\d+)?');

/// Best-effort chapter number from a human label.
///
/// Returns `0` (the `Chapter` convention for "no number") when the label
/// carries no usable number. Prefers an explicit `Chapter` / `Ch` /
/// `Episode` token and takes the LAST one, so `Vol. 3 Ch. 12` resolves to
/// 12 rather than 3. Without a label, volume/season/part markers are
/// stripped before taking the first number, so `Vol. 3 12` stays 12 and
/// `12 (2024)` does not become 2024.
double chapterNumberFromName(String name) {
  if (name.isEmpty) return 0.0;
  final labelled = _labelledNumber.allMatches(name).toList();
  if (labelled.isNotEmpty) {
    return double.tryParse(labelled.last.group(1) ?? '') ?? 0.0;
  }
  final cleaned = name.replaceAll(_volumeMarker, ' ');
  final match = _bareNumber.firstMatch(cleaned);
  if (match == null) return 0.0;
  final value = double.tryParse(match.group(0) ?? '') ?? 0.0;
  return value > 0 ? value : 0.0;
}
