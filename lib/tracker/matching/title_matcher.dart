/// Pure title normalization and comparison for tracker matching.
///
/// Trackers and sources disagree about capitalization, punctuation,
/// subtitles, and articles. Everything funnels through [normalizeMangaTitle]
/// so matching stays deterministic and unit-testable.
library;

final RegExp _leadingArticle = RegExp(r'^(?:the|a|an)\s+');
final RegExp _punctuation = RegExp(r'[^\p{L}\p{N}\s]+', unicode: true);
final RegExp _whitespace = RegExp(r'\s+');
final RegExp _editionTagRe = RegExp(
  r'\s*(?:[\(\[](?:official|full\s*color|colored|colour|color|digital|webtoon|manga|manhwa|manhua|hq|raw|uncensored|simulpub|serialization|remastered|remake|special|viz|tapas|tappytoon|pocket\s*comics|manta|k\s*manga|bato|line\s*webtoon|\d{4})[^\)\]]*[\)\]]|\s+-\s*official(?:\s+translation)?$)',
  caseSensitive: false,
);
final RegExp _sequelTailTokenRe = RegExp(
  r'^(?:2|3|4|5|ii|iii|iv|part|season|s2|s3|re|zero|ragnarok|shippuden|gaiden|anthology|doujinshi|novel|spin|side|after|next|extra|omake|pilot|prologue|special)\b',
  caseSensitive: false,
);

/// Strips parenthetical/bracketed edition and publisher tags such as
/// `(Official)`, `(Full Color)`, `[Webtoon]`, `(Tapas)`, or `(2024)` so
/// source and tracker titles compare cleanly.
String stripEditionTags(String title) {
  var s = foldTypographicPunctuation(title).trim();
  while (true) {
    final next =
        s.replaceAll(_editionTagRe, ' ').replaceAll(_whitespace, ' ').trim();
    if (next == s || next.isEmpty) break;
    s = next;
  }
  return s;
}

/// Extracts the main title before a subtitle separator (`:`, ` - `, ` ~ `, ` / `)
/// when the prefix is meaningful (>= 4 chars and strictly shorter than input).
String? subtitlePrefixOf(String title) {
  final folded = foldTypographicPunctuation(title).trim();
  if (folded.isEmpty) return null;
  for (final sep in const [': ', ' - ', ' ~ ', ' / ']) {
    final idx = folded.indexOf(sep);
    if (idx >= 4) {
      final prefix = folded.substring(0, idx).trim();
      if (prefix.length >= 4 && prefix.length < folded.length) {
        return prefix;
      }
    }
  }
  return null;
}

/// Secondary phonetic/possessive folding used only inside [TitleCluster] to
/// bridge harmless romanization and possessive drift (`Sousou` <-> `Soso`,
/// `Toukyou` <-> `Tokyo`, `Kusunoki's` <-> `Kusunokis`) without changing
/// [normalizeMangaTitle]'s canonical output.
String _foldRomanizationAndPossessive(String normalized) {
  if (normalized.isEmpty) return '';
  return normalized
      .replaceAll(RegExp(r'\b(\w{3,})\s+s\b'), r'$1s')
      .replaceAll('ou', 'o')
      .replaceAll('oo', 'o')
      .replaceAll('uu', 'u')
      .replaceAll(_whitespace, ' ')
      .trim();
}

/// Accented Latin letters that appear in romanized manga titles, folded to
/// their ASCII base letter. Covers the practical cases without adding a
/// unicode-normalization dependency; unknown characters pass through.
const Map<String, String> _accentFold = {
  '\u00E0': 'a', '\u00E1': 'a', '\u00E2': 'a', '\u00E3': 'a', '\u00E4': 'a', '\u00E5': 'a',
  '\u00E8': 'e', '\u00E9': 'e', '\u00EA': 'e', '\u00EB': 'e',
  '\u00EC': 'i', '\u00ED': 'i', '\u00EE': 'i', '\u00EF': 'i',
  '\u00F2': 'o', '\u00F3': 'o', '\u00F4': 'o', '\u00F5': 'o', '\u00F6': 'o',
  '\u00F9': 'u', '\u00FA': 'u', '\u00FB': 'u', '\u00FC': 'u',
  '\u00FD': 'y', '\u00FF': 'y',
  '\u00C0': 'a', '\u00C1': 'a', '\u00C2': 'a', '\u00C3': 'a', '\u00C4': 'a', '\u00C5': 'a',
  '\u00C8': 'e', '\u00C9': 'e', '\u00CA': 'e', '\u00CB': 'e',
  '\u00CC': 'i', '\u00CD': 'i', '\u00CE': 'i', '\u00CF': 'i',
  '\u00D2': 'o', '\u00D3': 'o', '\u00D4': 'o', '\u00D5': 'o', '\u00D6': 'o',
  '\u00D9': 'u', '\u00DA': 'u', '\u00DB': 'u', '\u00DC': 'u',
  '\u0153': 'oe', '\u00E6': 'ae', '\u0152': 'oe', '\u00C6': 'ae',
};

/// Lowercases, folds accents, maps '&' to 'and', replaces punctuation with
/// spaces, drops a leading article, and collapses whitespace. Deterministic.
String normalizeMangaTitle(String title) {
  var t = title.trim().toLowerCase().replaceAll('&', ' and ');
  final folded = StringBuffer();
  for (final rune in t.runes) {
    final ch = String.fromCharCode(rune);
    folded.write(_accentFold[ch] ?? ch);
  }
  t = folded.toString();
  t = t.replaceAllMapped(_punctuation, (m) => ' ');
  t = t.replaceFirst(_leadingArticle, '');
  return t.replaceAll(_whitespace, ' ').trim();
}

/// Typographic punctuation that breaks remote full-text search engines
/// (AniList returns ZERO results for U+2019 queries - verified live).
/// Folded to ASCII equivalents before a query is transmitted; never used
/// for comparisons, where [normalizeMangaTitle] already strips
/// punctuation.
String foldTypographicPunctuation(String value) => value
    .replaceAll('\u2018', "'")
    .replaceAll('\u2019', "'")
    .replaceAll('\u201C', '"')
    .replaceAll('\u201D', '"')
    .replaceAll('\u2013', '-')
    .replaceAll('\u2014', '-')
    .replaceAll('\u00A0', ' ');

/// Short fallback query for source search engines that return ZERO results
/// for valid full titles (external source misses "Kusunoki's ..." - possessives
/// and subtitles alike - while finding the series via "Kusunoki"; verified
/// live). The first token of at least three letters/digits, skipping a
/// leading article, or null when the title offers none.
String? shortSearchQuery(String title) {
  const articles = {'the', 'a', 'an'};
  final words = foldTypographicPunctuation(title)
      .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true));
  for (final word in words) {
    if (word.length < 3) continue;
    if (articles.contains(word.toLowerCase())) continue;
    return word;
  }
  return null;
}

/// Bounded fallbacks for titles whose leading or trailing token is spelled
/// differently by a source (external source's "Deliheal ..." vs AniList's
/// "Deriheru ..."). Returns at most [maxQueries] variants: the title with
/// its first token dropped, then with its last token dropped. Titles with
/// fewer than three tokens are never shortened, and the original query is
/// never returned.
List<String> shortenedSearchQueries(String title, {int maxQueries = 2}) {
  final folded = foldTypographicPunctuation(title).trim();
  final tokens = folded
      .split(RegExp(r'\s+'))
      .where((token) => token.trim().isNotEmpty)
      .toList(growable: false);
  if (tokens.length < 3 || maxQueries <= 0) return const [];
  final variants = <String>[
    tokens.sublist(1).join(' '),
    tokens.sublist(0, tokens.length - 1).join(' '),
  ];
  final seen = <String>{folded.toLowerCase()};
  final out = <String>[];
  for (final variant in variants) {
    if (!seen.add(variant.toLowerCase())) continue;
    out.add(variant);
    if (out.length >= maxQueries) break;
  }
  return out;
}

/// One side of a comparison: every title variant a tracker or a source knows
/// for a manga (official titles plus synonyms/alt titles).
class TitleCluster {
  TitleCluster(Iterable<String> titles) : _normalized = _buildNormalized(titles) {
    _folded = [
      for (final n in _normalized)
        if (n.isNotEmpty) _foldRomanizationAndPossessive(n),
    ];
  }

  static List<String> _buildNormalized(Iterable<String> titles) {
    final out = <String>[];
    final seen = <String>{};
    void add(String raw) {
      if (raw.trim().isEmpty) return;
      final norm = normalizeMangaTitle(raw);
      if (norm.isNotEmpty && seen.add(norm)) out.add(norm);
    }

    for (final title in titles) {
      add(title);
      final cleaned = stripEditionTags(title);
      if (cleaned.isNotEmpty && cleaned != title) add(cleaned);
    }
    return out;
  }

  final List<String> _normalized;
  late final List<String> _folded;

  bool get isEmpty => _normalized.isEmpty;

  /// Whether any pair of variants matches exactly after normalization
  /// (including harmless romanization/possessive folding like `Sousou` vs `Soso`).
  bool normalizedMatches(TitleCluster other) {
    for (final mine in _normalized) {
      for (final theirs in other._normalized) {
        if (mine == theirs && mine.isNotEmpty) return true;
      }
    }
    for (final mine in _folded) {
      for (final theirs in other._folded) {
        if (mine == theirs && mine.length >= 4) return true;
      }
    }
    return false;
  }

  /// Best fuzzy score against [other]: containment/prefix/token/typo similarity
  /// in `[0, 1]`. Exact equality would score 1.0 but callers should prefer
  /// [normalizedMatches] for that case.
  double fuzzyScoreAgainst(TitleCluster other) {
    var best = 0.0;
    for (final mine in _normalized) {
      for (final theirs in other._normalized) {
        if (mine.isEmpty || theirs.isEmpty) continue;
        final score = _pairScore(mine, theirs);
        if (score > best) best = score;
      }
    }
    for (final mine in _folded) {
      for (final theirs in other._folded) {
        if (mine.isEmpty || theirs.isEmpty) continue;
        final score = _pairScore(mine, theirs);
        if (score > best) best = score;
      }
    }
    return best;
  }

  static bool _isSequelTail(String tail) {
    final trimmed = tail.trim();
    if (trimmed.isEmpty) return false;
    return _sequelTailTokenRe.hasMatch(trimmed);
  }

  static double _pairScore(String a, String b) {
    if (a == b) return 1.0;
    if (a.isEmpty || b.isEmpty) return 0.0;
    final shorter = a.length <= b.length ? a : b;
    final longer = a.length <= b.length ? b : a;

    // Whole-word prefix match: "pick me up" vs "pick me up infinite gacha",
    // "one piece" vs "one piece official manga".
    // Guard against sequel/spinoff tails ("solo leveling" vs "solo leveling ragnarok",
    // "tokyo ghoul" vs "tokyo ghoul re") so sequels never falsely auto-merge.
    if (longer.startsWith('$shorter ')) {
      final tail = longer.substring(shorter.length + 1);
      final coverage = shorter.length / longer.length;
      if (_isSequelTail(tail)) {
        return (0.5 + 0.2 * coverage).clamp(0.0, 0.70);
      }
      final shorterTokens = shorter.split(' ').length;
      if (shorter.length >= 6 && (shorterTokens >= 2 || shorter.length >= 7)) {
        return 0.76 + 0.24 * coverage;
      }
      return 0.5 + 0.5 * coverage;
    }

    if (longer.contains(shorter)) {
      return 0.5 + 0.5 * (shorter.length / longer.length);
    }

    // Token overlap (Sørensen–Dice) catches reordered or minor translation
    // differences while staying below auto-track thresholds on spin-offs.
    final tokensA = a.split(' ').toSet();
    final tokensB = b.split(' ').toSet();
    final intersection = tokensA.intersection(tokensB).length;
    final dice = (tokensA.length + tokensB.length) == 0
        ? 0.0
        : (2.0 * intersection) / (tokensA.length + tokensB.length);
    final hasDigitMismatch = _digitTokens(tokensA).join(',') !=
        _digitTokens(tokensB).join(',');
    final overlapScale =
        (!hasDigitMismatch && intersection >= 3 && tokensA.length >= 4 && tokensB.length >= 4)
            ? 0.84
            : 0.65;
    final overlap = overlapScale * dice;

    // Character-level similarity rescues a single misspelled token that a
    // source spells differently ("Deliheal" vs "Deriheru") while every other
    // token is identical. Genuinely different sequel/subtitle words are
    // rejected by [_typoScore], not merely by the caller's threshold.
    final typo = _typoScore(a, b);
    return typo > overlap ? typo : overlap;
  }

  static List<String> _digitTokens(Set<String> tokens) {
    final digits = [
      for (final t in tokens)
        if (RegExp(r'^\d+$').hasMatch(t)) t,
    ]..sort();
    return digits;
  }

  /// Similarity for a title pair that differs in exactly one token (or one
  /// single-word title's spelling). Only near-identical spellings qualify.
  static double _typoScore(String a, String b) {
    final tokensA = a.split(' ');
    final tokensB = b.split(' ');
    if (tokensA.length != tokensB.length) return 0.0;
    if (tokensA.length == 1) {
      final similarity = _editSimilarity(a, b);
      return a.length >= 8 && similarity >= 0.85 ? similarity : 0.0;
    }
    var differences = 0;
    var changedTokenSimilarity = 1.0;
    for (var i = 0; i < tokensA.length; i++) {
      if (tokensA[i] == tokensB[i]) continue;
      differences++;
      if (differences > 1) return 0.0;
      changedTokenSimilarity = _editSimilarity(tokensA[i], tokensB[i]);
    }
    if (differences != 1) return 0.0;
    var changedIndex = 0;
    while (changedIndex < tokensA.length &&
        tokensA[changedIndex] == tokensB[changedIndex]) {
      changedIndex++;
    }
    // Short words are too ambiguous for typo tolerance: "hero" vs "zero" is
    // one edit but a different subtitle, not a misspelling. Require the
    // changed token to be long enough to carry a recognizable spelling.
    final changedLength = tokensA[changedIndex].length <
            tokensB[changedIndex].length
        ? tokensA[changedIndex].length
        : tokensB[changedIndex].length;
    if (changedLength < 6) return 0.0;
    // Two-token titles have little context, so their changed token must be a
    // near miss ("leveling" vs "levelling"). Longer titles tolerate the
    // relatively noisier single-word transliteration differences.
    final minTokenSimilarity = tokensA.length == 2 ? 0.75 : 0.6;
    if (changedTokenSimilarity < minTokenSimilarity) return 0.0;
    return _editSimilarity(a, b);
  }

  static double _editSimilarity(String a, String b) {
    final maxLength = a.length > b.length ? a.length : b.length;
    if (maxLength == 0) return 1.0;
    return 1 - _editDistance(a, b) / maxLength;
  }

  static int _editDistance(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var previous = List<int>.generate(b.length + 1, (i) => i);
    var current = List<int>.filled(b.length + 1, 0);
    for (var i = 0; i < a.length; i++) {
      current[0] = i + 1;
      for (var j = 0; j < b.length; j++) {
        final substitution =
            previous[j] + (a.codeUnitAt(i) == b.codeUnitAt(j) ? 0 : 1);
        final deletion = previous[j + 1] + 1;
        final insertion = current[j] + 1;
        current[j + 1] = substitution < deletion
            ? (substitution < insertion ? substitution : insertion)
            : (deletion < insertion ? deletion : insertion);
      }
      final swap = previous;
      previous = current;
      current = swap;
    }
    return previous[b.length];
  }
}
