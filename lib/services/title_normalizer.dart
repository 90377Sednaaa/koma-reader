/// Title identity used for cross-source matching.
///
/// Lowercase, punctuation collapsed to single spaces, trimmed. Pure and
/// dependency-free so services can compare titles without importing a
/// provider (the provider re-exports it for existing callers).
String normalizeTitleForMatch(String value) =>
    value.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();
