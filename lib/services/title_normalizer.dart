/// Title identity used for cross-source matching.
///
/// Lowercase, non-letter/non-digit characters collapsed to single spaces,
/// trimmed. Preserves Unicode letters/digits so Japanese, Korean, Chinese, and
/// other non-Latin titles remain matchable instead of collapsing to empty.
String normalizeTitleForMatch(String value) => value
    .toLowerCase()
    .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), ' ')
    .trim();
