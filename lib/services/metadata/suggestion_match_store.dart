import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../koma_database.dart';
import '../title_normalizer.dart';

/// One source entry the reader picked by hand for a title.
@immutable
class RememberedSourceMatch {
  const RememberedSourceMatch({
    required this.sourceId,
    required this.key,
    required this.title,
  });

  final String sourceId;
  final String key;
  final String title;

  Map<String, Object?> toJson() => {
        'sourceId': sourceId,
        'key': key,
        'title': title,
      };

  static RememberedSourceMatch? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final sourceId = raw['sourceId']?.toString() ?? '';
    final key = raw['key']?.toString() ?? '';
    if (sourceId.isEmpty || key.isEmpty) return null;
    return RememberedSourceMatch(
      sourceId: sourceId,
      key: key,
      title: raw['title']?.toString() ?? '',
    );
  }
}

/// Remembers which source entry a reader chose for a title whose automatic
/// match came back empty.
///
/// Suggestions come from AniList, so their titles are often a translation of
/// what the source actually lists - "Omniscient Reader" against the source's
/// "Omniscient Reader's Viewpoint", say. No amount of fuzzy scoring should
/// guess that, so the detail screen offers the search hits for a manual pick.
/// This store is what makes the pick stick: the next visit resolves the
/// remembered entry before it searches at all, and the title opens straight
/// into its chapter list.
///
/// Keyed by `sourceId` + normalized title, because the same title can live
/// under a different key on every installed source.
class SuggestionMatchStore {
  SuggestionMatchStore({
    KomaDatabase? database,
    @visibleForTesting Map<String, RememberedSourceMatch>? seed,
  })  : _dbOverride = database,
        _entries = seed == null
            ? <String, RememberedSourceMatch>{}
            : Map<String, RememberedSourceMatch>.from(seed),
        _loaded = seed != null;

  static SuggestionMatchStore? _instance;
  static SuggestionMatchStore get instance =>
      _instance ??= SuggestionMatchStore();

  @visibleForTesting
  static set instanceForTesting(SuggestionMatchStore? store) {
    _instance = store;
  }

  static const String storageKey = 'suggestion_source_matches_v1';

  /// Enough for a library's worth of hand-matched titles without letting a
  /// pathological session grow the row forever.
  static const int _maxEntries = 240;

  final KomaDatabase? _dbOverride;
  KomaDatabase get _db => _dbOverride ?? KomaDatabase.instance;

  final Map<String, RememberedSourceMatch> _entries;
  bool _loaded;
  Future<void>? _loading;

  static String _keyFor(String sourceId, String title) =>
      '$sourceId|${normalizeTitleForMatch(title)}';

  /// Reads the persisted map once. Safe to call from every lookup.
  Future<void> ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loading ??= _read().whenComplete(() => _loading = null);
  }

  Future<void> _read() async {
    try {
      final raw = await _db.readString(storageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final match = RememberedSourceMatch.fromJson(entry.value);
            if (match == null) continue;
            _entries[entry.key.toString()] = match;
          }
        }
      }
    } catch (_) {
      // A malformed row must not break title resolution - it only costs the
      // reader one extra manual pick.
    }
    _loaded = true;
  }

  /// The entry remembered for [title] on [sourceId], or null.
  RememberedSourceMatch? lookup({
    required String sourceId,
    required String title,
  }) {
    if (sourceId.isEmpty || title.trim().isEmpty) return null;
    return _entries[_keyFor(sourceId, title)];
  }

  /// Remembers [entryKey] as the right entry for [title] on [sourceId].
  Future<void> remember({
    required String sourceId,
    required String title,
    required String entryKey,
    String entryTitle = '',
  }) =>
      rememberForTitles(
        sourceId: sourceId,
        titles: [title],
        entryKey: entryKey,
        entryTitle: entryTitle,
      );

  /// Remembers one entry under every title a suggestion is known by, with a
  /// single write: a source can list the same work under its English, Romaji
  /// and preferred title, and the next visit may start from any of them.
  Future<void> rememberForTitles({
    required String sourceId,
    required Iterable<String> titles,
    required String entryKey,
    String entryTitle = '',
  }) async {
    if (sourceId.isEmpty || entryKey.isEmpty) return;
    // Persisting rewrites the whole row, so the stored map has to be in memory
    // first or an unloaded store would drop every earlier pick.
    await ensureLoaded();
    var changed = false;
    for (final title in titles) {
      final norm = normalizeTitleForMatch(title);
      if (norm.isEmpty) continue;
      final key = '$sourceId|$norm';
      _entries.remove(key);
      _entries[key] = RememberedSourceMatch(
        sourceId: sourceId,
        key: entryKey,
        title: entryTitle,
      );
      changed = true;
    }
    if (!changed) return;
    while (_entries.length > _maxEntries) {
      _entries.remove(_entries.keys.first);
    }
    await _persist();
  }

  Future<void> _persist() async {
    try {
      await _db.writeString(
        storageKey,
        jsonEncode({
          for (final entry in _entries.entries) entry.key: entry.value.toJson(),
        }),
      );
    } catch (_) {
      // Losing the memory only means the next visit asks again.
    }
  }

  @visibleForTesting
  Map<String, RememberedSourceMatch> get entries => Map.unmodifiable(_entries);
}
