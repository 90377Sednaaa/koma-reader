/// Global browse-filter preferences and the pure visibility rule.
///
/// Device-local (SharedPreferences) like the theme and primary source:
/// these control what THIS device shows while browsing. The library is
/// never filtered.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/unified_manga_metadata.dart';
import 'chapter_source.dart';
import 'metadata/manga_metadata_service.dart';

class MangaPreferencesStore {
  MangaPreferencesStore({SharedPreferences? prefs}) : _prefsOverride = prefs;

  static const String storageKey = 'manga_preferences';

  /// Canonical match key for a genre label: lowercase, accent-folded Latin,
  /// preserving Unicode letters & digits (`[^\p{L}\p{N}]+` stripped).
  ///
  /// Sources spell the same genre differently ('Sci-Fi' vs 'Sci Fi' vs
  /// 'scifi', 'Shōnen' vs 'Shonen') and international extensions publish
  /// non-Latin tags ('アクション', '판타지', '热血'); normalizing both sides
  /// preserves every script while collapsing punctuation/spacing drift.
  static String normalizeGenreKey(String value) {
    final lower = value.toLowerCase();
    final folded = StringBuffer();
    for (final rune in lower.runes) {
      final ch = String.fromCharCode(rune);
      folded.write(_kGenreAccentFold[ch] ?? ch);
    }
    return folded
        .toString()
        .replaceAll(RegExp(r'[^\p{L}\p{N}]+', unicode: true), '');
  }

  static const Map<String, String> _kGenreAccentFold = {
    '\u00E0': 'a', '\u00E1': 'a', '\u00E2': 'a', '\u00E3': 'a', '\u00E4': 'a', '\u00E5': 'a', '\u0101': 'a',
    '\u00E8': 'e', '\u00E9': 'e', '\u00EA': 'e', '\u00EB': 'e', '\u0113': 'e',
    '\u00EC': 'i', '\u00ED': 'i', '\u00EE': 'i', '\u00EF': 'i', '\u012B': 'i',
    '\u00F2': 'o', '\u00F3': 'o', '\u00F4': 'o', '\u00F5': 'o', '\u00F6': 'o', '\u014D': 'o',
    '\u00F9': 'u', '\u00FA': 'u', '\u00FB': 'u', '\u00FC': 'u', '\u016B': 'u',
    '\u00FD': 'y', '\u00FF': 'y', '\u00F1': 'n', '\u00E7': 'c',
    '\u0153': 'oe', '\u00E6': 'ae',
  };

  final SharedPreferences? _prefsOverride;
  SharedPreferences? _prefs;

  Set<String> _hiddenTypes = {};
  Set<String> _hiddenGenres = {};
  bool _showNsfw = false;
  bool _hasPersistedShowNsfw = false;

  Set<String> get hiddenTypes => Set.unmodifiable(_hiddenTypes);
  Set<String> get hiddenGenres => Set.unmodifiable(_hiddenGenres);
  bool get showNsfw => _showNsfw;
  bool get hasPersistedShowNsfw => _hasPersistedShowNsfw;
  bool get isDefault =>
      _hiddenTypes.isEmpty && _hiddenGenres.isEmpty && !_showNsfw;

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  Future<void> load() async {
    final prefs = await _ensurePrefs();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      _hiddenTypes = {
        for (final v in (decoded['types'] as List?) ?? const [])
          if (v != null && v.toString().trim().isNotEmpty)
            v.toString().trim().toLowerCase(),
      };
      _hiddenGenres = {
        for (final v in (decoded['genres'] as List?) ?? const [])
          if (v != null && v.toString().trim().isNotEmpty)
            normalizeGenreKey(v.toString()),
      };
      if (decoded['showNsfw'] is bool) {
        _showNsfw = decoded['showNsfw'] as bool;
        _hasPersistedShowNsfw = true;
      }
    } catch (_) {
      // Corrupt payloads degrade to defaults; next save re-serializes.
    }
  }

  Future<void> setTypeHidden(String format, {required bool hidden}) =>
      _mutate(_hiddenTypes, format.toLowerCase(), hidden);

  Future<void> setGenreHidden(String genre, {required bool hidden}) =>
      _mutate(_hiddenGenres, normalizeGenreKey(genre), hidden);

  Future<void> setShowNsfw(bool value) async {
    _hasPersistedShowNsfw = true;
    if (_showNsfw == value) return;
    _showNsfw = value;
    await _persist();
  }

  Future<void> reset() async {
    _hiddenTypes = {};
    _hiddenGenres = {};
    _showNsfw = false;
    await _persist();
  }

  /// Restore path: replace the whole hidden-set state from a backup blob
  /// ({'types': [...], 'genres': [...], 'showNsfw': bool}); anything unparsable is ignored.
  Future<void> replaceFromJson(String blob) async {
    try {
      final decoded = jsonDecode(blob);
      if (decoded is! Map) return;
      final types = decoded['types'];
      final genres = decoded['genres'];
      final showNsfw = decoded['showNsfw'] is bool
          ? decoded['showNsfw'] as bool
          : false;
      final prefs = await _ensurePrefs();
      await prefs.setString(
        storageKey,
        jsonEncode({
          'types': types is List
              ? [
                  for (final t in types)
                    if (t != null && t.toString().trim().isNotEmpty)
                      t.toString().trim().toLowerCase(),
                ]
              : const <String>[],
          'genres': genres is List ? genres : const <String>[],
          'showNsfw': showNsfw,
        }),
      );
      await load();
    } catch (_) {
      // Corrupt blobs leave current preferences untouched.
    }
  }

  Future<void> _mutate(Set<String> set, String value, bool hidden) async {
    if (hidden) {
      set.add(value);
    } else {
      set.remove(value);
    }
    await _persist();
  }

  Future<void> _persist() async {
    try {
      final prefs = await _ensurePrefs();
      await prefs.setString(storageKey, jsonEncode({
        'types': _hiddenTypes.toList(),
        'genres': _hiddenGenres.toList(),
        'showNsfw': _showNsfw,
      }));
    } catch (_) {
      // Memory keeps serving this session when disk fails.
    }
  }
}

/// Splits one raw tag value into the individual tags it carries.
///
/// Extensions are inconsistent: a well-behaved one reports
/// `['Action', 'Drama']`, another stuffs `"Action, Drama"` into a single
/// genre string, and some use `|`, `;`, `/` or `•` as the separator. Filtering
/// has to see the same tags either way, otherwise a hidden genre silently
/// never matches on exactly the sources that need it most.
List<String> splitGenreTags(String raw) {
  var value = raw.trim();
  if (value.isEmpty) return const [];
  // JSON-ish payloads arrive wrapped: "[Action, Drama]" / "{Drama}".
  while (value.isNotEmpty && '[]{}"\''.contains(value[0])) {
    value = value.substring(1).trimLeft();
  }
  while (value.isNotEmpty && '[]{}"\''.contains(value[value.length - 1])) {
    value = value.substring(0, value.length - 1).trimRight();
  }
  if (value.isEmpty) return const [];
  return [
    for (final part in value.split(RegExp(r'\s*[,;|/\u2022]\s*')))
      if (part.trim().isNotEmpty) part.trim(),
  ];
}

/// Lowercase word tokens of a tag: 'Webtoon (Korean)' -> [webtoon, korean].
///
/// Format hints are matched against these tokens instead of the whole
/// normalized string, so decorated spellings ('Manhwa - Full Color',
/// 'Korean Webtoon', 'Web Comic') are recognized without also matching
/// unrelated words that merely contain the hint.
List<String> _formatWords(String tag) => tag
    .toLowerCase()
    .split(RegExp(r'[^a-z0-9]+'))
    .where((word) => word.isNotEmpty)
    .toList();

/// Whether [tag] is evidence that the title is [format].
bool _tagImpliesFormat(String tag, String format, {bool includeGenericWeb = true}) {
  final words = _formatWords(tag);
  if (words.isEmpty) return false;

  bool has(String word) => words.contains(word);
  bool pair(String first, String second) {
    for (var i = 0; i + 1 < words.length; i++) {
      if (words[i] == first && words[i + 1] == second) return true;
    }
    return false;
  }

  switch (format) {
    case 'manhwa':
      return has('manhwa') ||
          has('koreancomic') ||
          pair('korean', 'comic') ||
          has('murim') ||
          (includeGenericWeb &&
              (has('webtoon') ||
                  has('webtoons') ||
                  has('webcomic') ||
                  has('webcomics') ||
                  pair('web', 'comic') ||
                  pair('long', 'strip')));
    case 'manhua':
      return has('manhua') ||
          has('chinesecomic') ||
          pair('chinese', 'comic') ||
          has('wuxia') ||
          has('xianxia') ||
          has('cultivation');
    case 'manga':
      return has('manga') ||
          has('japanesecomic') ||
          pair('japanese', 'comic');
  }
  return false;
}

final RegExp _hangulPattern = RegExp(r'[\uAC00-\uD7AF\u1100-\u11FF\u3130-\u318F]');
final RegExp _kanaPattern = RegExp(r'[\u3040-\u309F\u30A0-\u30FF]');

String? _normalizeCanonicalFormat(String? raw) {
  if (raw == null) return null;
  final f = raw.trim().toLowerCase();
  return switch (f) {
    'manga' ||
    'one_shot' ||
    'oneshot' ||
    'one-shot' ||
    'doujinshi' ||
    'japanese comic' =>
      'manga',
    'manhwa' || 'webtoon' || 'korean comic' || 'korean' => 'manhwa',
    'manhua' || 'chinese comic' || 'chinese' => 'manhua',
    _ => null,
  };
}

/// Whether a title or alt-title carries a bracketed or delimited format marker
/// such as '(manhwa)', '[webtoon]', or '- manhwa'. Titles without a marker are
/// never hidden on a guess.
bool _titleCarriesFormat(String title, List<String> formats) {
  final lower = title.toLowerCase();
  for (final format in formats) {
    if (lower.contains('($format)') ||
        lower.contains('[$format]') ||
        lower.contains('{$format}')) {
      return true;
    }
    if (RegExp(r'(?:^|\s)[-|]\s*' + RegExp.escape(format) + r'\s*$')
        .hasMatch(lower)) {
      return true;
    }
  }
  return false;
}

/// Infers the canonical publication format (`'manga'`, `'manhwa'`, `'manhua'`),
/// or `null` when the entry carries no reliable format evidence.
String? inferEntryFormat(
  SourceEntry entry, {
  UnifiedMangaMetadata? metadata,
}) {
  final directFormat = _normalizeCanonicalFormat(entry.format);
  if (directFormat != null) return directFormat;

  // Explicit non-Manga origin tags declared directly on the source entry
  // ('Manhwa' / 'Manhua') take precedence over cross-title external guesses so
  // an ambiguous title (e.g. 'Mistake') cannot be misclassified as 'Manga'.
  for (final raw in entry.genres) {
    for (final tag in splitGenreTags(raw)) {
      final words = _formatWords(tag);
      if (words.contains('manhua') ||
          words.contains('chinesecomic') ||
          _pairIn(words, 'chinese', 'comic')) {
        return 'manhua';
      }
      if (words.contains('manhwa') ||
          words.contains('koreancomic') ||
          _pairIn(words, 'korean', 'comic')) {
        return 'manhwa';
      }
    }
  }

  final metaFormat = _normalizeCanonicalFormat(metadata?.format);
  if (metaFormat != null) return metaFormat;

  final tags = <String>[
    for (final raw in entry.genres) ...splitGenreTags(raw),
    if (metadata != null) ...[
      for (final raw in metadata.genres) ...splitGenreTags(raw),
      for (final raw in metadata.tags) ...splitGenreTags(raw),
    ],
  ];

  // Pass A1: explicit non-Manga origin tags win first, so multi-format lists
  // like ['Manga', 'Manhwa'] or ['Webtoon', 'Manhua'] classify by origin.
  for (final tag in tags) {
    final words = _formatWords(tag);
    if (words.contains('manhua') ||
        words.contains('chinesecomic') ||
        _pairIn(words, 'chinese', 'comic')) {
      return 'manhua';
    }
    if (words.contains('manhwa') ||
        words.contains('koreancomic') ||
        _pairIn(words, 'korean', 'comic')) {
      return 'manhwa';
    }
  }

  // Pass A2: unambiguous thematic origin tags.
  for (final tag in tags) {
    if (_tagImpliesFormat(tag, 'manhua', includeGenericWeb: false)) {
      return 'manhua';
    }
    if (_tagImpliesFormat(tag, 'manhwa', includeGenericWeb: false)) {
      return 'manhwa';
    }
  }

  // Pass B1: generic web-format tags (when no Manhua origin was claimed).
  for (final tag in tags) {
    if (_tagImpliesFormat(tag, 'manhwa')) {
      return 'manhwa';
    }
  }

  // Pass B2: explicit 'Manga' tag when no non-Manga origin/webtoon tag matched.
  for (final tag in tags) {
    final words = _formatWords(tag);
    if (words.contains('manga') ||
        words.contains('japanesecomic') ||
        _pairIn(words, 'japanese', 'comic')) {
      return 'manga';
    }
  }

  // Title & alt-title explicit markers before Hangul script heuristic.
  final titleCandidates = <String>[
    entry.title,
    ...entry.altTitles,
    if (metadata != null && metadata.titleNative.isNotEmpty)
      metadata.titleNative,
  ];
  for (final t in titleCandidates) {
    if (_titleCarriesFormat(t, const ['manhua'])) return 'manhua';
    if (_titleCarriesFormat(t, const ['manhwa', 'webtoon'])) return 'manhwa';
    if (_titleCarriesFormat(t, const ['manga'])) return 'manga';
  }
  for (final t in titleCandidates) {
    if (_hangulPattern.hasMatch(t)) return 'manhwa';
  }
  for (final t in titleCandidates) {
    if (_kanaPattern.hasMatch(t)) return 'manga';
  }

  // URL / slug tokens on entry.key.
  final keyTokens = entry.key
      .toLowerCase()
      .split(RegExp(r'[^a-z0-9]+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (keyTokens.contains('manhua')) return 'manhua';
  if (keyTokens.contains('manhwa') || keyTokens.contains('webtoon')) {
    return 'manhwa';
  }

  return null;
}

bool _pairIn(List<String> words, String first, String second) {
  for (var i = 0; i + 1 < words.length; i++) {
    if (words[i] == first && words[i + 1] == second) return true;
  }
  return false;
}

const Map<String, Set<String>> _kGenreFilterAliases = <String, Set<String>>{
  'boyslove': {'boyslove', 'bl', 'yaoi', 'shounenai', 'shonenai'},
  'bl': {'boyslove', 'bl', 'yaoi', 'shounenai', 'shonenai'},
  'yaoi': {'boyslove', 'bl', 'yaoi', 'shounenai', 'shonenai'},
  'shounenai': {'boyslove', 'bl', 'yaoi', 'shounenai', 'shonenai'},
  'shonenai': {'boyslove', 'bl', 'yaoi', 'shounenai', 'shonenai'},
  'girlslove': {'girlslove', 'gl', 'yuri', 'shoujoai', 'shojoai'},
  'gl': {'girlslove', 'gl', 'yuri', 'shoujoai', 'shojoai'},
  'yuri': {'girlslove', 'gl', 'yuri', 'shoujoai', 'shojoai'},
  'shoujoai': {'girlslove', 'gl', 'yuri', 'shoujoai', 'shojoai'},
  'shojoai': {'girlslove', 'gl', 'yuri', 'shoujoai', 'shojoai'},
  'shounen': {'shounen', 'shonen'},
  'shonen': {'shounen', 'shonen'},
  'shoujo': {'shoujo', 'shojo'},
  'shojo': {'shoujo', 'shojo'},
  'school': {'school', 'schoollife'},
  'schoollife': {'school', 'schoollife'},
  'scifi': {'scifi', 'sciencefiction'},
  'sciencefiction': {'scifi', 'sciencefiction'},
  'sliceoflife': {'sliceoflife', 'sol'},
  'sol': {'sliceoflife', 'sol'},
  'mahoushoujo': {'mahoushoujo', 'magicalgirls', 'magicalgirl'},
  'magicalgirls': {'mahoushoujo', 'magicalgirls', 'magicalgirl'},
  'magicalgirl': {'mahoushoujo', 'magicalgirls', 'magicalgirl'},
  'oneshot': {'oneshot', 'oneshots'},
  'oneshots': {'oneshot', 'oneshots'},
  'superpower': {'superpower', 'superpowers'},
  'superpowers': {'superpower', 'superpowers'},
  'demon': {'demon', 'demons'},
  'demons': {'demon', 'demons'},
  'monster': {'monster', 'monsters'},
  'monsters': {'monster', 'monsters'},
  'vampire': {'vampire', 'vampires'},
  'vampires': {'vampire', 'vampires'},
  'zombie': {'zombie', 'zombies'},
  'zombies': {'zombie', 'zombies'},
  'ghost': {'ghost', 'ghosts'},
  'ghosts': {'ghost', 'ghosts'},
  'alien': {'alien', 'aliens'},
  'aliens': {'alien', 'aliens'},
  'animal': {'animal', 'animals'},
  'animals': {'animal', 'animals'},
  'ninja': {'ninja', 'ninjas'},
  'ninjas': {'ninja', 'ninjas'},
  'samurai': {'samurai', 'samurais'},
  'samurais': {'samurai', 'samurais'},
  'delinquent': {'delinquent', 'delinquents'},
  'delinquents': {'delinquent', 'delinquents'},
  'videogame': {'videogame', 'videogames'},
  'videogames': {'videogame', 'videogames'},
  'postapocalyptic': {'postapocalyptic', 'postapocalypse'},
  'postapocalypse': {'postapocalyptic', 'postapocalypse'},
  'genderswap': {'genderswap', 'genderbender', 'genderbending'},
  'genderbender': {'genderswap', 'genderbender', 'genderbending'},
  'genderbending': {'genderswap', 'genderbender', 'genderbending'},
  'harem': {'harem', 'femaleharem', 'maleharem', 'mixedgenderharem'},
  'femaleharem': {'harem', 'femaleharem'},
  'maleharem': {'harem', 'reverseharem', 'maleharem'},
  'reverseharem': {'reverseharem', 'maleharem'},
  'mixedgenderharem': {'harem', 'mixedgenderharem'},
};

/// Expands normalized hidden genre keys with common cross-source aliases
/// (e.g. hiding `Boys' Love` also hides `BL`, `Yaoi`, and `Shounen Ai`;
/// hiding `Girls' Love` also hides `GL`, `Yuri`, and `Shoujo Ai`).
Set<String> expandHiddenGenreKeys(Iterable<String> hiddenGenres) {
  final expanded = <String>{};
  for (final raw in hiddenGenres) {
    final key = MangaPreferencesStore.normalizeGenreKey(raw);
    if (key.isEmpty) continue;
    expanded.add(key);
    final aliases = _kGenreFilterAliases[key];
    if (aliases != null) {
      expanded.addAll(aliases);
    }
  }
  return expanded;
}

const Set<String> _kNsfwGenreKeys = <String>{
  'hentai',
  'erotica',
  'adult',
  'smut',
  'pornographic',
  'nsfw',
  '18',
  'r18',
  'explicit',
};

/// Returns `true` when [entry] or its cached [metadata] carries explicit NSFW /
/// 18+ tags or comes from an NSFW-flagged extension ([sourceIsNsfw]).
bool isEntryNsfw(
  SourceEntry entry, {
  UnifiedMangaMetadata? metadata,
  bool sourceIsNsfw = false,
}) {
  if (sourceIsNsfw) return true;
  final meta =
      metadata ?? MangaMetadataService.instance.getFilterMetadataForEntry(entry);
  final tags = [
    for (final raw in entry.genres) ...splitGenreTags(raw),
    if (meta != null) ...[
      for (final raw in meta.genres) ...splitGenreTags(raw),
      for (final raw in meta.tags) ...splitGenreTags(raw),
    ],
  ];
  for (final tag in tags) {
    if (_kNsfwGenreKeys.contains(MangaPreferencesStore.normalizeGenreKey(tag))) {
      return true;
    }
  }
  return false;
}

bool isEntryVisible(
  SourceEntry entry, {
  required Set<String> hiddenTypes,
  required Set<String> hiddenGenres,
  bool showNsfw = true,
  bool sourceIsNsfw = false,
  UnifiedMangaMetadata? metadata,
}) {
  final meta =
      metadata ?? MangaMetadataService.instance.getFilterMetadataForEntry(entry);
  if (!showNsfw &&
      isEntryNsfw(entry, metadata: meta, sourceIsNsfw: sourceIsNsfw)) {
    return false;
  }
  if (hiddenTypes.isEmpty && hiddenGenres.isEmpty) return true;

  // 1. Direct format match from SourceEntry (case-insensitive)
  final directFormat = _normalizeCanonicalFormat(entry.format) ??
      entry.format?.trim().toLowerCase();
  if (directFormat != null && hiddenTypes.contains(directFormat)) {
    return false;
  }

  // 2. Canonical format inference (source explicit origin tags -> cached
  // filter/AniList format -> thematic/web/manga tags -> title markers ->
  // Hangul/Kana scripts -> URL slug).
  if (hiddenTypes.isNotEmpty) {
    final inferred = inferEntryFormat(entry, metadata: meta);
    if (inferred != null) {
      if (hiddenTypes.contains(inferred)) return false;
    } else if (meta != null && meta.format.isNotEmpty) {
      final rawMetaFormat = meta.format.trim().toLowerCase();
      if (hiddenTypes.contains(rawMetaFormat)) return false;
    }
    // When no explicit format property is declared, also hide if any tag implies
    // a hidden format (keeping generic Webtoon/Long Strip safe when inferred as Manhua).
    if (_normalizeCanonicalFormat(meta?.format) == null &&
        _normalizeCanonicalFormat(entry.format) == null) {
      final tags = [
        for (final raw in entry.genres) ...splitGenreTags(raw),
        if (meta != null) ...[
          for (final raw in meta.genres) ...splitGenreTags(raw),
          for (final raw in meta.tags) ...splitGenreTags(raw),
        ],
      ];
      for (final format in hiddenTypes) {
        if (format != 'manhwa' && format != 'manhua' && format != 'manga') {
          continue;
        }
        final includeWeb = format == 'manhwa' && inferred != 'manhua';
        if (tags.any((t) => _tagImpliesFormat(t, format, includeGenericWeb: includeWeb))) {
          return false;
        }
      }
    }
  }

  // 4. Hidden genres check across SourceEntry genres plus cached AniList
  // genres & tags (expanding cross-source aliases so Boys' Love/BL/Yaoi,
  // Girls' Love/GL/Yuri, Shounen/Shonen, etc. stay filtered consistently).
  if (hiddenGenres.isNotEmpty) {
    final tags = [
      for (final raw in entry.genres) ...splitGenreTags(raw),
      if (meta != null) ...[
        for (final raw in meta.genres) ...splitGenreTags(raw),
        for (final raw in meta.tags) ...splitGenreTags(raw),
      ],
    ];
    final normalized = expandHiddenGenreKeys(hiddenGenres);
    for (final genre in tags) {
      if (normalized.contains(MangaPreferencesStore.normalizeGenreKey(genre))) {
        return false;
      }
    }
  }
  return true;
}
