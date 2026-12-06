import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../models/unified_manga_metadata.dart';
import '../../services/chapter_source.dart';
import '../../services/koma_database.dart';
import '../../services/title_normalizer.dart';
import '../../tracker/anilist/anilist_api.dart';
import '../../tracker/matching/title_matcher.dart';

/// Service that resolves, normalizes, and caches rich metadata for manga titles
/// using public AniList GraphQL queries with 100% graceful fallback to source data.
class MangaMetadataService extends ChangeNotifier {
  MangaMetadataService({
    Future<List<UnifiedMangaMetadata>> Function(String query)? resolveRemote,
    Future<UnifiedMangaMetadata?> Function(int id)? resolveRemoteById,
    SharedPreferences? prefs,
    @visibleForTesting AniListApiClient? apiClient,
  })  : _resolveRemoteOverride = resolveRemote,
        _resolveRemoteByIdOverride = resolveRemoteById,
        _prefsOverride = prefs,
        _apiOverride = apiClient;

  static MangaMetadataService? _instance;
  static MangaMetadataService get instance => _instance ??= MangaMetadataService();

  @visibleForTesting
  static void resetInstanceForTesting() {
    _instance?.clearCache();
    _instance = null;
  }

  @visibleForTesting
  static set instanceForTesting(MangaMetadataService? service) {
    _instance = service;
  }

  int _prefetchGeneration = 0;

  /// Cancels any in-flight prefetch loops.
  void cancelPrefetch() {
    _prefetchGeneration++;
  }

  @visibleForTesting
  void clearCache() {
    cancelPrefetch();
    _memoryCache.clear();
    _titleCache.clear();
    _negativeTitleCache.clear();
    _inFlightNormTitles.clear();
    _inFlightResolve.clear();
    _preloaded = false;
    _useAniListMetadata = true;
    _prefs = null;
  }

  static const String _legacyStorageKey = 'unified_manga_metadata_cache_v1';
  static const String _storageKey = 'unified_manga_metadata_cache_v2';
  static const String _useAniListPrefKey = 'koma_use_anilist_metadata_v1';

  bool _useAniListMetadata = true;

  /// Whether AniList metadata enrichment is enabled. When `false`, Koma skips
  /// remote AniList metadata lookups and displays source-native metadata.
  bool get useAniListMetadata => _useAniListMetadata;

  /// Updates whether AniList metadata enrichment is enabled and persists the
  /// preference across restarts.
  Future<void> setUseAniListMetadata(bool enabled) async {
    if (_useAniListMetadata == enabled) return;
    _useAniListMetadata = enabled;
    if (!enabled) {
      cancelPrefetch();
    }
    notifyListeners();
    try {
      final prefs = await _ensurePrefs();
      await prefs.setBool(_useAniListPrefKey, enabled);
    } catch (_) {}
  }

  final Future<List<UnifiedMangaMetadata>> Function(String query)?
      _resolveRemoteOverride;
  final Future<UnifiedMangaMetadata?> Function(int id)?
      _resolveRemoteByIdOverride;
  final SharedPreferences? _prefsOverride;
  final AniListApiClient? _apiOverride;

  SharedPreferences? _prefs;
  bool _preloaded = false;
  late final AniListApiClient _api = _apiOverride ?? AniListApiClient.shared;

  /// Shared rate-limited AniList client for metadata & suggestion queries.
  AniListApiClient get apiClient => _api;

  /// True when constructed with an explicit test/custom [AniListApiClient].
  bool get hasCustomApiClient => _apiOverride != null;

  /// Seeds L1 in-memory cache for a pre-fetched AniList [metadata] entry so
  /// opening a suggested title renders on Frame 0 without another lookup.
  void seedMetadata(UnifiedMangaMetadata metadata) {
    if (metadata.id <= 0) return;
    _remember(
      'al:${metadata.id}',
      metadata,
      lookupTitle: metadata.displayTitle(),
    );
  }

  /// Insertion-ordered L1 cache. Browsing for an hour used to grow this
  /// map without bound; the disk tier was already capped at 500.
  final Map<String, UnifiedMangaMetadata> _memoryCache = {};
  static const int _maxMemoryEntries = 600;

  /// Cross-source secondary L1 index keyed by `normalizeTitleForMatch(title)`.
  /// Lets any source or community extension hit AniList metadata resolved on
  /// another source synchronously on Frame 0.
  final Map<String, UnifiedMangaMetadata> _titleCache = {};
  static const int _maxTitleEntries = 1200;

  /// Normalized titles that returned no AniList match this session, so
  /// repeated scroll/filter passes don't re-query unindexed works.
  final Set<String> _negativeTitleCache = {};
  final Set<String> _inFlightNormTitles = {};

  /// Single-flight registry for concurrent [resolveMetadata] calls on the same
  /// series key so parallel widgets share one AniList lookup.
  final Map<String, Future<UnifiedMangaMetadata>> _inFlightResolve = {};
  Future<void> _diskWriteTail = Future<void>.value();

  void _indexTitle(String? title, UnifiedMangaMetadata metadata) {
    if (title == null) return;
    final norm = normalizeTitleForMatch(title);
    if (norm.isEmpty) return;
    final existing = _titleCache[norm];
    if (existing != null && existing.id > 0 && metadata.id <= 0) {
      return;
    }
    _titleCache.remove(norm);
    _titleCache[norm] = metadata;
    while (_titleCache.length > _maxTitleEntries) {
      _titleCache.remove(_titleCache.keys.first);
    }
  }

  void _remember(
    String key,
    UnifiedMangaMetadata metadata, {
    String? lookupTitle,
  }) {
    _memoryCache.remove(key);
    _memoryCache[key] = metadata;
    while (_memoryCache.length > _maxMemoryEntries) {
      _memoryCache.remove(_memoryCache.keys.first);
    }
    if (metadata.id > 0 || metadata.format.isNotEmpty) {
      _indexTitle(lookupTitle, metadata);
      _indexTitle(metadata.titleEnglish, metadata);
      _indexTitle(metadata.titleRomaji, metadata);
      _indexTitle(metadata.titleUserPreferred, metadata);
      for (final syn in metadata.synonyms) {
        _indexTitle(syn, metadata);
      }
    }
  }

  static bool _isNovelMetadata(UnifiedMangaMetadata meta) =>
      meta.format.trim().toLowerCase() == 'novel';

  /// Synchronous L1 memory cache lookup for instant Frame-0 rendering.
  UnifiedMangaMetadata? getCached(String sourceId, String key) {
    final cached = _memoryCache['$sourceId:$key'];
    if (cached == null || _isNovelMetadata(cached)) return null;
    if (!_useAniListMetadata && cached.id > 0) return null;
    if (cached.id <= 0 &&
        cached.authors.isEmpty &&
        cached.description.isEmpty) {
      return null;
    }
    return cached;
  }

  /// Cross-source synchronous L1 cache lookup: checks `$sourceId:$key` first,
  /// preferring verified AniList entries (`id > 0`) in either the direct or
  /// normalized-title index before returning synthetic (`id <= 0`) fallbacks.
  UnifiedMangaMetadata? getCachedForEntry(SourceEntry entry) {
    if (!_useAniListMetadata) {
      return getCached(entry.sourceId, entry.key);
    }
    final direct = getCached(entry.sourceId, entry.key);
    if (direct != null && direct.id > 0) return direct;
    UnifiedMangaMetadata? titleFallback;
    for (final title in [entry.title, ...entry.altTitles]) {
      final norm = normalizeTitleForMatch(title);
      if (norm.isEmpty) continue;
      final hit = _titleCache[norm];
      if (hit != null && !_isNovelMetadata(hit)) {
        if (hit.id > 0) return hit;
        titleFallback ??= hit;
      }
    }
    return direct ?? titleFallback;
  }

  /// Updates memory cache and disk cache with enriched scraped metadata
  /// when AniList metadata is not available.
  Future<void> updateCached(SourceEntry enriched) async {
    final cacheKey = '${enriched.sourceId}:${enriched.key}';
    final current = _memoryCache[cacheKey];
    if (current != null && current.id > 0) return;

    final meta = UnifiedMangaMetadata.fromSourceEntry(enriched);
    await _cacheMetadata(cacheKey, meta, lookupTitle: enriched.title);
  }

  /// Pre-warms the in-memory cache from SharedPreferences at startup.
  Future<void> preload() async {
    try {
      final prefs = await _ensurePrefs();
      _useAniListMetadata = prefs.getBool(_useAniListPrefKey) ?? true;
      if (prefs.containsKey(_legacyStorageKey)) {
        await prefs.remove(_legacyStorageKey);
      }
      final raw = _prefsOverride != null
          ? prefs.getString(_storageKey)
          : await KomaDatabase.instance.readString(_storageKey, legacyPrefs: prefs);
      if (raw != null && raw.isNotEmpty) {
        final Map<String, dynamic> store = jsonDecode(raw);
        for (final entry in store.entries) {
          if (entry.value is Map) {
            final meta = UnifiedMangaMetadata.fromJson(
              Map<String, dynamic>.from(entry.value as Map),
            );
            _remember(entry.key, meta);
          }
        }
        notifyListeners();
      }
      _preloaded = true;
    } catch (_) {}
  }

  /// Prefetches canonical metadata for uncached feed entries in background.
  ///
  /// Uses batched aliased GraphQL queries (up to 8 distinct titles per HTTP
  /// POST) on the default AniList path and notifies listeners once per batch
  /// chunk so active browse/search views can prune newly-identified entries.
  Future<void> prefetch(List<SourceEntry> entries, {int? limit}) async {
    if (!_useAniListMetadata) return;
    if (Platform.environment.containsKey('FLUTTER_TEST') &&
        _resolveRemoteOverride == null &&
        _apiOverride == null) {
      return;
    }
    final gen = _prefetchGeneration;
    final count = limit ?? entries.length;
    final toFetch = <SourceEntry>[];
    for (final e in entries) {
      if (toFetch.length >= count) break;
      final existing = getCachedForEntry(e);
      if (existing != null &&
          (existing.id > 0 || existing.format.isNotEmpty)) {
        continue;
      }
      final norm = normalizeTitleForMatch(e.title);
      if (norm.isEmpty ||
          _negativeTitleCache.contains(norm) ||
          !_inFlightNormTitles.add(norm)) {
        continue;
      }
      toFetch.add(e);
    }
    if (toFetch.isEmpty) return;

    try {
      if (_resolveRemoteOverride != null) {
        for (final entry in toFetch) {
          if (_prefetchGeneration != gen) return;
          try {
            await resolveMetadata(entry, priority: false);
            if (_prefetchGeneration != gen) return;
            await Future<void>.delayed(const Duration(milliseconds: 250));
          } catch (_) {}
        }
        return;
      }

      // Fast-path: entries carrying an explicit AniList ID (external source /
      // external source) resolve in a single exact `id_in` batch instead of fuzzy
      // title search.
      final byIdEntries = <(SourceEntry, int)>[];
      final byTitleEntries = <SourceEntry>[];
      for (final e in toFetch) {
        final alId = int.tryParse(e.externalIds['al'] ?? '');
        if (alId != null && alId > 0) {
          byIdEntries.add((e, alId));
        } else {
          byTitleEntries.add(e);
        }
      }

      if (byIdEntries.isNotEmpty) {
        const idBatchSize = 50;
        for (var start = 0; start < byIdEntries.length; start += idBatchSize) {
          if (_prefetchGeneration != gen) return;
          final chunk = byIdEntries.sublist(
            start,
            start + idBatchSize > byIdEntries.length
                ? byIdEntries.length
                : start + idBatchSize,
          );
          try {
            final resolvedById = await _api.fetchMediaRichByIds(
              [for (final (_, id) in chunk) id],
              priority: false,
            );
            if (_prefetchGeneration != gen) return;
            final batchToPersist = <String, UnifiedMangaMetadata>{};
            final lookupTitles = <String, String>{};
            for (final (e, alId) in chunk) {
              final matched = resolvedById[alId];
              if (matched != null) {
                final cacheKey = '${e.sourceId}:${e.key}';
                batchToPersist[cacheKey] = matched;
                lookupTitles[cacheKey] = e.title;
              } else {
                byTitleEntries.add(e);
              }
            }
            if (batchToPersist.isNotEmpty) {
              await _cacheMetadataBatch(
                batchToPersist,
                lookupTitles: lookupTitles,
                notify: true,
              );
            }
          } on AniListRateLimitException {
            // Stop the background sweep immediately on 429 so we don't burn
            // additional requests into a rate-limited window.
            return;
          } catch (_) {
            // Best-effort sweep: a transient AniList error leaves items visible.
          }
        }
      }

      const batchSize = 8;
      for (var start = 0; start < byTitleEntries.length; start += batchSize) {
        if (_prefetchGeneration != gen) return;
        final chunk = byTitleEntries.sublist(
          start,
          start + batchSize > byTitleEntries.length
              ? byTitleEntries.length
              : start + batchSize,
        );
        final queryByKey = <String, String>{};
        final uniqueQueries = <String>[];
        final seenNorm = <String>{};
        for (final e in chunk) {
          final q = foldTypographicPunctuation(e.title).trim();
          if (q.isEmpty) continue;
          queryByKey['${e.sourceId}:${e.key}'] = q;
          final norm = normalizeTitleForMatch(e.title);
          if (seenNorm.add(norm)) {
            uniqueQueries.add(q);
          }
        }
        if (uniqueQueries.isEmpty) continue;

        try {
          final batchResults = await _api.searchMediaRichBatch(
            uniqueQueries,
            priority: false,
          );
          if (_prefetchGeneration != gen) return;
          final batchToPersist = <String, UnifiedMangaMetadata>{};
          final lookupTitles = <String, String>{};
          for (final e in chunk) {
            final q = queryByKey['${e.sourceId}:${e.key}'];
            if (q == null) continue;
            final candidates = batchResults[q] ?? const [];
            final matched =
                candidates.isEmpty ? null : _findBestMatch(e, candidates);
            if (matched != null) {
              final cacheKey = '${e.sourceId}:${e.key}';
              batchToPersist[cacheKey] = matched;
              lookupTitles[cacheKey] = e.title;
            } else {
              _negativeTitleCache.add(normalizeTitleForMatch(e.title));
            }
          }
          if (batchToPersist.isNotEmpty) {
            await _cacheMetadataBatch(
              batchToPersist,
              lookupTitles: lookupTitles,
              notify: true,
            );
          }
        } on AniListRateLimitException {
          return;
        } catch (_) {
          // Best-effort sweep: a transient AniList error leaves items visible.
        }
      }
    } finally {
      for (final e in toFetch) {
        _inFlightNormTitles.remove(normalizeTitleForMatch(e.title));
      }
    }
  }

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  Future<List<UnifiedMangaMetadata>> _defaultResolveRemote(
    String query, {
    bool priority = true,
  }) async {
    if (Platform.environment.containsKey('FLUTTER_TEST') &&
        _apiOverride == null) {
      return const [];
    }
    return _api.searchMediaRich(
      query: foldTypographicPunctuation(query),
      priority: priority,
    );
  }

  Future<UnifiedMangaMetadata?> _defaultResolveRemoteById(
    int id, {
    bool priority = true,
  }) async {
    if (Platform.environment.containsKey('FLUTTER_TEST') &&
        _apiOverride == null) {
      return null;
    }
    return _api.fetchMediaRichById(id: id, priority: priority);
  }

  /// Resolve metadata for a [SourceEntry] with L1 (memory) and L2 (disk) caching.
  Future<UnifiedMangaMetadata> resolveMetadata(
    SourceEntry entry, {
    ChapterSource? source,
    bool priority = true,
    bool rethrowNetworkError = false,
    bool bypassFallbackCache = false,
  }) {
    if (!_useAniListMetadata) {
      return Future.value(UnifiedMangaMetadata.fromSourceEntry(entry));
    }
    final cacheKey = '${entry.sourceId}:${entry.key}';

    // 1. Check L1 In-Memory Cache (direct + cross-source verified title hit)
    final direct = getCached(entry.sourceId, entry.key);
    if (direct != null && (!bypassFallbackCache || direct.id > 0)) {
      return Future.value(direct);
    }
    final crossCached = getCachedForEntry(entry);
    if (crossCached != null && crossCached.id > 0) {
      _remember(cacheKey, crossCached, lookupTitle: entry.title);
      return Future.value(crossCached);
    }

    if (!rethrowNetworkError && !bypassFallbackCache) {
      final pending = _inFlightResolve[cacheKey];
      if (pending != null) return pending;
    }

    final future = _resolveMetadataUncached(
      entry,
      cacheKey: cacheKey,
      priority: priority,
      rethrowNetworkError: rethrowNetworkError,
      bypassFallbackCache: bypassFallbackCache,
    );
    if (!rethrowNetworkError && !bypassFallbackCache) {
      _inFlightResolve[cacheKey] = future;
      return future.whenComplete(() {
        if (identical(_inFlightResolve[cacheKey], future)) {
          _inFlightResolve.remove(cacheKey);
        }
      });
    }
    return future;
  }

  Future<UnifiedMangaMetadata> _resolveMetadataUncached(
    SourceEntry entry, {
    required String cacheKey,
    required bool priority,
    bool rethrowNetworkError = false,
    bool bypassFallbackCache = false,
  }) async {
    // 2. Check L2 Disk Cache once per session (avoid re-decoding the whole
    // 500-entry JSON blob on the UI isolate on every cache miss).
    if (!_preloaded) {
      await preload();
      final hydrated = getCached(entry.sourceId, entry.key);
      if (hydrated != null && (!bypassFallbackCache || hydrated.id > 0)) {
        return hydrated;
      }
      final crossHydrated = getCachedForEntry(entry);
      if (crossHydrated != null && crossHydrated.id > 0) {
        _remember(cacheKey, crossHydrated, lookupTitle: entry.title);
        return crossHydrated;
      }
    }

    Object? lastNetworkError;

    // 3. Resolve via external AniList ID if reported by source (e.g. external source)
    final alIdStr = entry.externalIds['al'];
    if (alIdStr != null) {
      final alId = int.tryParse(alIdStr);
      if (alId != null) {
        try {
          final remote = _resolveRemoteByIdOverride != null
              ? await _resolveRemoteByIdOverride(alId)
              : await _defaultResolveRemoteById(alId, priority: priority);
          if (remote != null) {
            await _cacheMetadata(cacheKey, remote, lookupTitle: entry.title);
            return remote;
          }
        } catch (e) {
          lastNetworkError = e;
        }
      }
    }

    // 4. Resolve via title search & TitleCluster matching
    final titlesToSearch = <String>{
      entry.title,
      ...entry.altTitles,
    }.where((t) => t.trim().isNotEmpty).toList();

    for (final titleQuery in titlesToSearch) {
      try {
        final candidates = _resolveRemoteOverride != null
            ? await _resolveRemoteOverride(titleQuery)
            : await _defaultResolveRemote(titleQuery, priority: priority);
        if (candidates.isNotEmpty) {
          final matched = _findBestMatch(entry, candidates);
          if (matched != null) {
            await _cacheMetadata(cacheKey, matched, lookupTitle: entry.title);
            return matched;
          }
        }
      } catch (e) {
        lastNetworkError = e;
      }
    }

    if (lastNetworkError != null && rethrowNetworkError) {
      throw lastNetworkError;
    }

    // 5. Fallback to SourceEntry scraped metadata (do not poison L1 cache with
    // an id=0 fallback when the lookup failed due to a transient network error).
    final fallback = UnifiedMangaMetadata.fromSourceEntry(entry);
    if (lastNetworkError == null &&
        (fallback.authors.isNotEmpty || fallback.description.isNotEmpty)) {
      _remember(cacheKey, fallback);
    }
    return fallback;
  }

  /// Matches candidates against the entry's titles using TitleCluster,
  /// excluding Light Novels, breaking ties via author/format hints, and
  /// rejecting ambiguous fuzzy near-ties (< 0.05 margin).
  UnifiedMangaMetadata? _findBestMatch(
    SourceEntry entry,
    List<UnifiedMangaMetadata> candidates,
  ) {
    final eligible = [
      for (final c in candidates)
        if (!_isNovelMetadata(c)) c,
    ];
    if (eligible.isEmpty) return null;

    final sourceCluster = TitleCluster([
      entry.title,
      ...entry.altTitles,
    ]);

    // 1. Exact normalized match; break ties via author + format agreement.
    final exactMatches = <UnifiedMangaMetadata>[];
    for (final candidate in eligible) {
      final candidateCluster = TitleCluster([
        candidate.titleEnglish,
        candidate.titleRomaji,
        candidate.titleUserPreferred,
        ...candidate.synonyms,
      ]);
      if (sourceCluster.normalizedMatches(candidateCluster)) {
        exactMatches.add(candidate);
      }
    }
    if (exactMatches.length == 1) return exactMatches.single;
    if (exactMatches.length > 1) {
      exactMatches.sort((a, b) =>
          _tieBreakScore(entry, b).compareTo(_tieBreakScore(entry, a)));
      return exactMatches.first;
    }

    // 2. Fuzzy / typo-tolerant scoring with clear-winner margin (>= 0.05).
    const double fuzzyThreshold = 0.65;
    const double clearWinnerMargin = 0.05;

    final scored = <(UnifiedMangaMetadata, double)>[];
    for (final candidate in eligible) {
      final candidateCluster = TitleCluster([
        candidate.titleEnglish,
        candidate.titleRomaji,
        candidate.titleUserPreferred,
        ...candidate.synonyms,
      ]);
      final baseScore = sourceCluster.fuzzyScoreAgainst(candidateCluster);
      if (baseScore < fuzzyThreshold) continue;
      // Only disambiguate candidates that already clear the title threshold.
      final bonus = _tieBreakScore(entry, candidate) * 0.02;
      scored.add((candidate, baseScore + bonus));
    }
    if (scored.isEmpty) return null;
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    if (scored.length >= 2 &&
        (scored[0].$2 - scored[1].$2) < clearWinnerMargin) {
      return null;
    }
    return scored.first.$1;
  }

  /// Disambiguation score using author overlap, format match, and serialized
  /// preference (prefers serialized Manga/Manhwa/Manhua over One_shot).
  static int _tieBreakScore(SourceEntry entry, UnifiedMangaMetadata candidate) {
    var score = 0;
    if (_authorsOverlap(entry.authors, [...candidate.authors, ...candidate.artists])) {
      score += 3;
    }
    final entryFmt = entry.format?.trim().toLowerCase() ?? '';
    final candFmt = candidate.format.trim().toLowerCase();
    if (entryFmt.isNotEmpty && candFmt.isNotEmpty && entryFmt == candFmt) {
      score += 2;
    }
    if (candFmt == 'manga' || candFmt == 'manhwa' || candFmt == 'manhua') {
      score += 1;
    }
    return score;
  }

  static bool _authorsOverlap(List<String> a, List<String> b) {
    if (a.isEmpty || b.isEmpty) return false;
    Set<String> tokensOf(List<String> names) {
      final out = <String>{};
      for (final name in names) {
        for (final part in name.toLowerCase().split(RegExp(r'[^a-z0-9]+'))) {
          if (part.length >= 3) out.add(part);
        }
      }
      return out;
    }

    final setA = tokensOf(a);
    final setB = tokensOf(b);
    return setA.any(setB.contains);
  }

  Future<void> _cacheMetadata(
    String key,
    UnifiedMangaMetadata metadata, {
    String? lookupTitle,
    bool notify = true,
  }) =>
      _cacheMetadataBatch(
        {key: metadata},
        lookupTitles: lookupTitle == null ? null : {key: lookupTitle},
        notify: notify,
      );

  Future<void> _cacheMetadataBatch(
    Map<String, UnifiedMangaMetadata> entries, {
    Map<String, String>? lookupTitles,
    bool notify = true,
  }) async {
    if (entries.isEmpty) return;
    for (final entry in entries.entries) {
      _remember(
        entry.key,
        entry.value,
        lookupTitle: lookupTitles?[entry.key],
      );
    }
    if (notify) {
      notifyListeners();
    }
    final nextWrite = _diskWriteTail.then((_) async {
      try {
        final prefs = await _ensurePrefs();
        final raw = _prefsOverride != null
          ? prefs.getString(_storageKey)
          : await KomaDatabase.instance.readString(_storageKey, legacyPrefs: prefs);
        Map<String, dynamic> store = {};
        if (raw != null && raw.isNotEmpty) {
          store = Map<String, dynamic>.from(jsonDecode(raw) as Map);
        }
        for (final entry in entries.entries) {
          store[entry.key] = entry.value.toJson();
        }
        // Cap persistent cache at 500 items to bound storage
        if (store.length > 500) {
          final keysToRemove = store.keys.take(store.length - 500).toList();
          for (final k in keysToRemove) {
            store.remove(k);
          }
        }
        final encoded = jsonEncode(store);
        if (_prefsOverride != null) {
          await prefs.setString(_storageKey, encoded);
        } else {
          await KomaDatabase.instance.writeString(
            _storageKey,
            encoded,
            fallbackPrefs: prefs,
          );
        }
      } catch (_) {}
    });
    _diskWriteTail = nextWrite;
    await nextWrite;
  }
}
