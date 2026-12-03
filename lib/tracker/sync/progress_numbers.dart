/// Pure chapter-number extraction for tracker synchronization.
///
/// Progress travels between the app (labels like "Ch. 25") and trackers
/// (integers). Parsing lives here so both sync directions share one rule.
library;

final RegExp _numberPattern = RegExp(r'\d+(?:\.\d+)?');

/// Extracts the chapter number from a display label, taking the LAST number
/// present ("Vol. 3 Ch. 12" -> 12). Returns null when the label carries no
/// number at all.
double? parseChapterNumber(String? label) {
  if (label == null) return null;
  final matches = _numberPattern.allMatches(label).toList();
  if (matches.isEmpty) return null;
  return double.tryParse(matches.last.group(0)!);
}

/// Formats a chapter number the way the app renders labels ("25", "25.5").
String formatChapterNumber(double number) =>
    number == number.truncateToDouble()
        ? number.truncate().toString()
        : number.toStringAsFixed(1);
