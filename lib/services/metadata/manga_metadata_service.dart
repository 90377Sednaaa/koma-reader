import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../../models/unified_manga_metadata.dart';
import '../../services/chapter_source.dart';
import '../../services/koma_database.dart';
import '../../services/title_normalizer.dart';
import '../../tracker/anilist/anilist_api.dart';
import '../../tracker/matching/title_matcher.dart';

/// Matching-only alternate titles (English, Romaji, userPreferred, synonyms)
/// and cross-tracker IDs resolved for suggestions and tracker bridging without
/// populating AniList display metadata caches.
@immutable
class TitleAliasLookup {
  const TitleAliasLookup({
    this.anilistId,
    this.malId,
    this.titleEnglish = '',
    this.titleRomaji = '',
    this.titleUserPreferred = '',
    this.synonyms = const [],
    this.coverUrl = '',
    this.totalChapters,
  });

  final int? anilistId;
  final int? malId;
  final String titleEnglish;
  final String titleRomaji;
  final String titleUserPreferred;
  final List<String> synonyms;
  final String coverUrl;
  final int? totalChapters;

  bool get isEmpty =>
      (anilistId == null || anilistId! <= 0) &&
      (malId == null || malId! <= 0) &&
      titleEnglish.trim().isEmpty &&
      titleRomaji.trim().isEmpty &&
      titleUserPreferred.trim().isEmpty &&
      synonyms.isEmpty;

  /// All distinct non-empty title variants (Romaji, English, userPreferred,
  /// and synonyms) suitable for cross-language search and [TitleCluster].
  List<String> get allTitles => {
        titleRomaji,
        titleEnglish,
        titleUserPreferred,
        ...synonyms,
      }.where((t) => t.trim().isNotEmpty).toList(growable: false);
}

/// Service that resolves, normalizes, and caches rich metadata for manga titles
/// using public AniList GraphQL queries with 100% graceful fallback to source data.
class MangaMetadataService extends ChangeNotifier {
  MangaMetadataService({
    Future<List<UnifiedMangaMetadata>> Function(String query)? resolveRemote,
    Future<UnifiedMangaMetadata?> Function(int id)? resolveRemoteById,
    SharedPreferences? prefs,
    KomaDatabase? database,
    @visibleForTesting AniListApiClient? apiClient,
  })  : _resolveRemoteOverride = resolveRemote,
        _resolveRemoteByIdOverride = resolveRemoteById,
        _prefsOverride = prefs,
        _dbOverride = database,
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
    _resolvedAniListIds.clear();
    _resolvedTitleAliases.clear();
    _negativeTitleCache.clear();
    _inFlightNormTitles.clear();
    _inFlightResolve.clear();
    _preloaded = false;
    _useAniListMetadata = true;
    _prefs = null;
  }

  /// Lightweight AniList media ID cache used by features decoupled from
  /// metadata enrichment (such as Suggestions) when `_useAniListMetadata` is
  /// disabled. Never exposes full metadata or triggers UI rebuilds.
  static const int _maxResolvedIdEntries = 1200;
  static const int _maxResolvedAliasEntries = 200;
  static const int _maxNegativeTitleEntries = 1000;
  static const int _maxTitleSearchVariants = 5;

  final Map<String, int> _resolvedAniListIds = {};
  final Map<String, TitleAliasLookup> _resolvedTitleAliases = {};

  void _rememberResolvedAliases(String normTitle, TitleAliasLookup aliases) {
    if (normTitle.isEmpty) return;
    _resolvedTitleAliases.remove(normTitle);
    _resolvedTitleAliases[normTitle] = aliases;
    while (_resolvedTitleAliases.length > _maxResolvedAliasEntries) {
      _resolvedTitleAliases.remove(_resolvedTitleAliases.keys.first);
    }
  }

  void _rememberResolvedId(String key, int id) {
    if (key.isEmpty || id <= 0) return;
    _resolvedAniListIds.remove(key);
    _resolvedAniListIds[key] = id;
    while (_resolvedAniListIds.length > _maxResolvedIdEntries) {
      _resolvedAniListIds.remove(_resolvedAniListIds.keys.first);
    }
  }

  void _rememberNegativeTitle(String normTitle) {
    if (normTitle.isEmpty) return;
    _negativeTitleCache.remove(normTitle);
    _negativeTitleCache.add(normTitle);
    while (_negativeTitleCache.length > _maxNegativeTitleEntries) {
      _negativeTitleCache.remove(_negativeTitleCache.first);
    }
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
  final KomaDatabase? _dbOverride;
  final AniListApiClient? _apiOverride;

  bool get _useDatabase => _dbOverride != null || _prefsOverride == null;
  KomaDatabase get _db => _dbOverride ?? KomaDatabase.instance;

  static const int _maxDiskEntries = 500;

  SharedPreferences? _prefs;
  bool _preloaded = false;
  Future<void>? _preloadInFlight;
  static const Duration _ongoingDiskTtl = Duration(days: 14);
  static const Duration _finishedDiskTtl = Duration(days: 45);
  late final AniListApiClient _api = _apiOverride ?? AniListApiClient.shared;

  /// Shared rate-limited AniList client for metadata & suggestion queries.
  AniListApiClient get apiClient => _api;

  /// True when constructed with an explicit test/custom [AniListApiClient].
  bool get hasCustomApiClient => _apiOverride != null;

  static bool _isInvalidCacheKey(String key) =>
      key == 'mal:0' || key == 'al:0' || key.endsWith(':');

  /// Seeds L1 in-memory cache for a pre-fetched [metadata] entry so opening a
  /// suggested title renders on Frame 0 without another lookup.
  void seedMetadata(UnifiedMangaMetadata metadata) {
    if (metadata.id > 0) {
      _remember(
        'al:${metadata.id}',
        metadata,
        lookupTitle: metadata.displayTitle(),
      );
      return;
    }
    if (metadata.coverUrl.isNotEmpty ||
        metadata.description.isNotEmpty ||
        metadata.synonyms.isNotEmpty) {
      final display = metadata.displayTitle();
      if (display.isNotEmpty) _indexTitle(display, metadata);
      _indexTitle(metadata.titleEnglish, metadata);
      _indexTitle(metadata.titleRomaji, metadata);
      _indexTitle(metadata.titleUserPreferred, metadata);
      for (final syn in metadata.synonyms) {
        _indexTitle(syn, metadata);
      }
    }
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
    if (_isInvalidCacheKey(key)) return;
    _memoryCache.remove(key);
    _memoryCache[key] = metadata;
    while (_memoryCache.length > _maxMemoryEntries) {
      _memoryCache.remove(_memoryCache.keys.first);
    }
    if (metadata.id > 0 || metadata.format.isNotEmpty) {
      _indexTitle(lookupTitle, metadata);
      if (lookupTitle != null && lookupTitle.isNotEmpty) {
        final strippedLookup = stripEditionTags(lookupTitle);
        if (strippedLookup.isNotEmpty && strippedLookup != lookupTitle) {
          _indexTitle(strippedLookup, metadata);
        }
      }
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
    final fullKey = '$sourceId:$key';
    if (_isInvalidCacheKey(fullKey)) return null;
    final cached = _memoryCache[fullKey];
    if (cached == null || _isNovelMetadata(cached)) return null;
    if (!_useAniListMetadata && cached.id > 0) return null;
    if (cached.id <= 0 &&
        cached.authors.isEmpty &&
        cached.description.isEmpty &&
        cached.genres.isEmpty) {
      return null;
    }
    // Refresh LRU recency on hit.
    _memoryCache.remove(fullKey);
    _memoryCache[fullKey] = cached;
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
    for (final rawTitle in [entry.title, ...entry.altTitles]) {
      final stripped = stripEditionTags(rawTitle);
      final candidates = (stripped.isNotEmpty && stripped != rawTitle)
          ? [rawTitle, stripped]
          : [rawTitle];
      for (final title in candidates) {
        final norm = normalizeTitleForMatch(title);
        if (norm.isEmpty) continue;
        final hit = _titleCache[norm];
        if (hit != null && !_isNovelMetadata(hit)) {
          // Refresh LRU recency on hit.
          _titleCache.remove(norm);
          _titleCache[norm] = hit;
          if (hit.id > 0) return hit;
          titleFallback ??= hit;
        }
      }
    }
    return direct ?? titleFallback;
  }

  /// Synchronous AniList media ID lookup for [entry] that works regardless of
  /// [useAniListMetadata], so features like Suggestions remain functional even
  /// when AniList metadata enrichment is disabled.
  int? getCachedAniListIdForEntry(SourceEntry entry) {
    final extId = int.tryParse(entry.externalIds['al'] ?? '');
    if (extId != null && extId > 0) return extId;

    final directKey = '${entry.sourceId}:${entry.key}';
    final directMeta = _memoryCache[directKey];
    if (directMeta != null &&
        !_isNovelMetadata(directMeta) &&
        directMeta.id > 0) {
      return directMeta.id;
    }
    final directId = _resolvedAniListIds[directKey];
    if (directId != null && directId > 0) return directId;

    for (final title in [entry.title, ...entry.altTitles]) {
      final norm = normalizeTitleForMatch(title);
      if (norm.isEmpty) continue;
      final hit = _titleCache[norm];
      if (hit != null && !_isNovelMetadata(hit) && hit.id > 0) {
        return hit.id;
      }
      final idHit = _resolvedAniListIds[norm];
      if (idHit != null && idHit > 0) return idHit;
    }
    return null;
  }

  /// Resolves the AniList media ID for [entry] even when [useAniListMetadata]
  /// is `false`. When metadata enrichment is disabled, only the integer ID is
  /// retained in memory — full AniList metadata is never written to L1/L2
  /// display caches and [notifyListeners] is never called.
  Future<int?> resolveAniListId(
    SourceEntry entry, {
    bool priority = true,
    bool rethrowNetworkError = false,
    bool forceRefresh = false,
  }) async {
    final extId = int.tryParse(entry.externalIds['al'] ?? '');
    if (extId != null && extId > 0) return extId;

    if (!forceRefresh) {
      final cachedId = getCachedAniListIdForEntry(entry);
      if (cachedId != null && cachedId > 0) return cachedId;
    }

    if (!_preloaded) {
      await preload();
      if (!forceRefresh) {
        final hydratedId = getCachedAniListIdForEntry(entry);
        if (hydratedId != null && hydratedId > 0) return hydratedId;
      }
    }

    if (_useAniListMetadata) {
      final meta = await resolveMetadata(
        entry,
        priority: priority,
        rethrowNetworkError: rethrowNetworkError,
        bypassFallbackCache: true,
      );
      return meta.id > 0 ? meta.id : null;
    }

    // Metadata enrichment is disabled: resolve only the AniList ID for
    // suggestions without populating display metadata caches.
    Object? lastNetworkError;
    final titlesToSearch = <String>{
      entry.title,
      ...entry.altTitles,
    }.where((t) {
      final trimmed = t.trim();
      if (trimmed.isEmpty) return false;
      final norm = normalizeTitleForMatch(trimmed);
      return norm.isEmpty || !_negativeTitleCache.contains(norm);
    }).take(_maxTitleSearchVariants).toList();

    for (final titleQuery in titlesToSearch) {
      try {
        final candidates = _resolveRemoteOverride != null
            ? await _resolveRemoteOverride(titleQuery)
            : await _defaultResolveRemote(titleQuery, priority: priority);
        if (candidates.isNotEmpty) {
          final matched = _findBestMatch(entry, candidates);
          if (matched != null && matched.id > 0) {
            final directKey = '${entry.sourceId}:${entry.key}';
            _rememberResolvedId(directKey, matched.id);
            final norm = normalizeTitleForMatch(entry.title);
            if (norm.isNotEmpty) {
              _rememberResolvedId(norm, matched.id);
            }
            return matched.id;
          }
        } else {
          _rememberNegativeTitle(normalizeTitleForMatch(titleQuery));
        }
      } catch (e) {
        lastNetworkError = e;
      }
    }

    if (lastNetworkError != null && rethrowNetworkError) {
      throw lastNetworkError;
    }
    return null;
  }

  /// Synchronous L1 cache lookup returning cross-language title aliases and
  /// tracker IDs (`anilistId`, `malId`) regardless of [useAniListMetadata].
  TitleAliasLookup? getCachedTitleBridge({
    required String title,
    String? sourceId,
    String? sourceKey,
    List<String> altTitles = const [],
  }) {
    TitleAliasLookup? fromMeta(UnifiedMangaMetadata? meta) {
      if (meta == null || _isNovelMetadata(meta) || meta.id <= 0) return null;
      final lookup = TitleAliasLookup(
        anilistId: meta.id,
        malId: meta.malId,
        titleEnglish: meta.titleEnglish,
        titleRomaji: meta.titleRomaji,
        titleUserPreferred: meta.titleUserPreferred,
        synonyms: meta.synonyms,
        coverUrl: meta.coverUrl,
        totalChapters: meta.totalChapters,
      );
      return lookup.isEmpty ? null : lookup;
    }

    if (sourceId != null &&
        sourceId.isNotEmpty &&
        sourceKey != null &&
        sourceKey.isNotEmpty) {
      final direct = fromMeta(_memoryCache['$sourceId:$sourceKey']);
      if (direct != null) return direct;
    }

    for (final raw in [title, stripEditionTags(title), ...altTitles]) {
      final norm = normalizeTitleForMatch(raw);
      if (norm.isEmpty) continue;
      final aliasHit = _resolvedTitleAliases[norm];
      if (aliasHit != null && !aliasHit.isEmpty) return aliasHit;
      final titleHit = fromMeta(_titleCache[norm]);
      if (titleHit != null) return titleHit;
    }
    return null;
  }

  /// Resolves English/Romaji/synonym title aliases (and official `anilistId` /
  /// `malId` cross-walk IDs) for matching single-title suggestions or bridging
  /// English <-> Romaji titles on trackers like MyAnimeList.
  ///
  /// Works even when [useAniListMetadata] is `false`, and intentionally never
  /// writes to L1/L2 display metadata caches or notifies UI listeners.
  Future<TitleAliasLookup?> resolveTitleAliases(
    String title, {
    bool priority = true,
    String? sourceId,
    String? sourceKey,
  }) async {
    final trimmed = title.trim();
    if (trimmed.isEmpty) return null;
    final cleaned = stripEditionTags(trimmed);
    final effectiveTitle = cleaned.isNotEmpty ? cleaned : trimmed;
    final norm = normalizeTitleForMatch(effectiveTitle);
    if (norm.isEmpty) return null;

    final cachedBridge = getCachedTitleBridge(
      title: effectiveTitle,
      sourceId: sourceId,
      sourceKey: sourceKey,
      altTitles: trimmed == effectiveTitle ? const [] : [trimmed],
    );
    if (cachedBridge != null) {
      _rememberResolvedAliases(norm, cachedBridge);
      return cachedBridge;
    }

    if (_negativeTitleCache.contains(norm)) return null;

    final queries = <String>[
      effectiveTitle,
      ?subtitlePrefixOf(effectiveTitle),
    ];
    for (final query in queries) {
      try {
        final candidates = _resolveRemoteOverride != null
            ? await _resolveRemoteOverride(query)
            : await _defaultResolveRemote(query, priority: priority);
        if (candidates.isEmpty) continue;
        final probe = SourceEntry(
          sourceId: 'suggestion',
          key: norm,
          title: effectiveTitle,
          altTitles: trimmed == effectiveTitle ? const [] : [trimmed],
          coverUrl: '',
        );
        final matched = _findBestMatch(probe, candidates);
        if (matched == null) continue;
        final aliases = TitleAliasLookup(
          anilistId: matched.id > 0 ? matched.id : null,
          malId: matched.malId,
          titleEnglish: matched.titleEnglish,
          titleRomaji: matched.titleRomaji,
          titleUserPreferred: matched.titleUserPreferred,
          synonyms: matched.synonyms,
          coverUrl: matched.coverUrl,
          totalChapters: matched.totalChapters,
        );
        if (!aliases.isEmpty) {
          _rememberResolvedAliases(norm, aliases);
          for (final t in aliases.allTitles) {
            final tNorm = normalizeTitleForMatch(t);
            if (tNorm.isNotEmpty) _rememberResolvedAliases(tNorm, aliases);
          }
          return aliases;
        }
      } catch (_) {
        return null;
      }
    }
    _rememberNegativeTitle(norm);
    return null;
  }

  /// Updates memory cache and disk cache with enriched scraped metadata
  /// when AniList metadata is not available, or merges source-native genre
  /// tags into an existing AniList entry's [UnifiedMangaMetadata.tags] so
  /// source-specific tags (e.g. `Murim`, `Regression`, `System`) remain
  /// filterable in Comic Preferences.
  Future<void> updateCached(SourceEntry enriched) async {
    final cacheKey = '${enriched.sourceId}:${enriched.key}';
    final current = _memoryCache[cacheKey];
    if (current != null && current.id > 0) {
      if (enriched.genres.isEmpty) return;
      final existingKeys = {
        for (final g in current.genres) g.toLowerCase(),
        for (final t in current.tags) t.toLowerCase(),
      };
      final extraTags = [
        for (final g in enriched.genres)
          if (g.trim().isNotEmpty && existingKeys.add(g.trim().toLowerCase()))
            g.trim(),
      ];
      if (extraTags.isEmpty) return;
      final merged = UnifiedMangaMetadata(
        id: current.id,
        malId: current.malId,
        titleEnglish: current.titleEnglish,
        titleRomaji: current.titleRomaji,
        titleNative: current.titleNative,
        titleUserPreferred: current.titleUserPreferred,
        coverUrl: current.coverUrl,
        bannerUrl: current.bannerUrl,
        description: current.description,
        genres: current.genres,
        tags: [...current.tags, ...extraTags],
        tagsFetched: current.tagsFetched,
        authors: current.authors,
        artists: current.artists,
        status: current.status,
        format: current.format,
        averageScore: current.averageScore,
        totalChapters: current.totalChapters,
        synonyms: current.synonyms,
      );
      await _cacheMetadata(cacheKey, merged, lookupTitle: enriched.title);
      return;
    }

    final meta = UnifiedMangaMetadata.fromSourceEntry(enriched);
    await _cacheMetadata(cacheKey, meta, lookupTitle: enriched.title);
  }

  /// Pre-warms the in-memory cache from SQLite (`manga_metadata` table, v6)
  /// or `SharedPreferences` fallback at startup. Idempotent and single-flight;
  /// fresher in-memory writes arriving during the read are preserved.
  Future<void> preload() {
    if (_preloaded) return Future<void>.value();
    return _preloadInFlight ??=
        _preloadInternal().whenComplete(() => _preloadInFlight = null);
  }

  bool _isDiskRowExpired(UnifiedMangaMetadata meta, int? updatedAtMs, int nowMs) {
    if (updatedAtMs == null || updatedAtMs <= 0) return false;
    final ageMs = nowMs - updatedAtMs;
    if (ageMs <= 0) return false;
    final status = meta.status.trim().toUpperCase();
    final ttl = (status == 'FINISHED' || status == 'CANCELLED')
        ? _finishedDiskTtl
        : _ongoingDiskTtl;
    return ageMs > ttl.inMilliseconds;
  }

  Future<void> _preloadInternal() async {
    try {
      final prefs = await _ensurePrefs();
      _useAniListMetadata = prefs.getBool(_useAniListPrefKey) ?? true;
      if (prefs.containsKey(_legacyStorageKey)) {
        await prefs.remove(_legacyStorageKey);
      }

      var hydratedAny = false;
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      if (_useDatabase) {
        final db = await _db.open();
        if (db != null) {
          final rows = await db.query(
            KomaDatabase.tableMangaMetadata,
            columns: const ['cache_key', 'payload', 'updated_at_ms'],
            orderBy: 'updated_at_ms ASC',
          );
          if (rows.isNotEmpty) {
            for (final row in rows) {
              final key = row['cache_key'];
              final payload = row['payload'];
              final updatedAt = row['updated_at_ms'] as int?;
              if (key is! String || payload is! String || payload.isEmpty) {
                continue;
              }
              if (_isInvalidCacheKey(key)) continue;
              if (_memoryCache.containsKey(key)) continue;
              try {
                final decoded = jsonDecode(payload);
                if (decoded is Map) {
                  final meta = UnifiedMangaMetadata.fromJson(
                    Map<String, dynamic>.from(decoded),
                  );
                  if (_isDiskRowExpired(meta, updatedAt, nowMs)) continue;
                  _remember(key, meta);
                  hydratedAny = true;
                }
              } catch (_) {}
            }
          } else {
            // One-time fallback migration if legacy SharedPreferences still
            // holds a pre-SQLite metadata cache blob.
            final legacyRaw = prefs.getString(_storageKey);
            if (legacyRaw != null && legacyRaw.isNotEmpty) {
              final decoded = jsonDecode(legacyRaw);
              if (decoded is Map) {
                final seed = <String, UnifiedMangaMetadata>{};
                for (final entry in decoded.entries) {
                  if (entry.key is String && entry.value is Map) {
                    final key = entry.key as String;
                    if (_isInvalidCacheKey(key)) continue;
                    final meta = UnifiedMangaMetadata.fromJson(
                      Map<String, dynamic>.from(entry.value as Map),
                    );
                    if (!_memoryCache.containsKey(key)) {
                      _remember(key, meta);
                    }
                    seed[key] = meta;
                    hydratedAny = true;
                  }
                }
                if (seed.isNotEmpty) {
                  await _writeTableBatch(db, seed);
                }
              }
              try {
                await prefs.remove(_storageKey);
              } catch (_) {}
            }
          }
          if (hydratedAny) {
            notifyListeners();
          }
          _preloaded = true;
          return;
        }
      }

      final raw = prefs.getString(_storageKey);
      if (raw != null && raw.isNotEmpty) {
        final Map<String, dynamic> store = jsonDecode(raw);
        for (final entry in store.entries) {
          if (_isInvalidCacheKey(entry.key)) continue;
          if (entry.value is Map && !_memoryCache.containsKey(entry.key)) {
            final meta = UnifiedMangaMetadata.fromJson(
              Map<String, dynamic>.from(entry.value as Map),
            );
            _remember(entry.key, meta);
            hydratedAny = true;
          }
        }
        if (hydratedAny) {
          notifyListeners();
        }
      }
      _preloaded = true;
    } catch (_) {}
  }

  Future<void> _writeTableBatch(
    Database db,
    Map<String, UnifiedMangaMetadata> entries,
  ) async {
    if (entries.isEmpty) return;
    await db.transaction((txn) async {
      var stamp = DateTime.now().millisecondsSinceEpoch;
      final batch = txn.batch();
      for (final entry in entries.entries) {
        batch.insert(
          KomaDatabase.tableMangaMetadata,
          {
            'cache_key': entry.key,
            'payload': jsonEncode(entry.value.toJson()),
            'updated_at_ms': stamp++,
          },
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
      await batch.commit(noResult: true);
      // Bounded SQL LRU eviction: retain only the newest [_maxDiskEntries] rows.
      await txn.rawDelete(
        'DELETE FROM ${KomaDatabase.tableMangaMetadata} '
        'WHERE cache_key NOT IN ('
        '  SELECT cache_key FROM ${KomaDatabase.tableMangaMetadata} '
        '  ORDER BY updated_at_ms DESC '
        '  LIMIT ?'
        ')',
        const [_maxDiskEntries],
      );
    });
  }

  /// Prefetches canonical metadata for uncached feed entries in background.
  ///
  /// Uses batched aliased GraphQL queries (up to 8 distinct titles per HTTP
  /// POST) on the default AniList path and notifies listeners once per batch
  /// chunk so active browse/search views can prune newly-identified entries.
  ///
  /// When [requireTags] is true, cached AniList entries whose [UnifiedMangaMetadata.tagsFetched]
  /// is still false are refreshed in a single 50-ID `id_in` batch so adaptive
  /// Comic Preferences tags (e.g. `Isekai`, `Martial Arts`, `Regression`,
  /// `Shounen`) filter cached titles accurately too.
  Future<void> prefetch(
    List<SourceEntry> entries, {
    int? limit,
    bool requireTags = false,
  }) async {
    if (!_useAniListMetadata) return;
    if (Platform.environment.containsKey('FLUTTER_TEST') &&
        _resolveRemoteOverride == null &&
        _apiOverride == null) {
      return;
    }
    final gen = _prefetchGeneration;
    final count = limit ?? entries.length;
    final toFetch = <SourceEntry>[];
    final toUpgradeById = <(SourceEntry, int)>[];
    for (final e in entries) {
      if (toFetch.length + toUpgradeById.length >= count) break;
      final existing = getCachedForEntry(e);
      if (existing != null &&
          (existing.id > 0 || existing.format.isNotEmpty)) {
        if (requireTags && existing.id > 0 && !existing.tagsFetched) {
          final norm = normalizeTitleForMatch(e.title);
          if (norm.isNotEmpty && _inFlightNormTitles.add(norm)) {
            toUpgradeById.add((e, existing.id));
          }
        }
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
    if (toFetch.isEmpty && toUpgradeById.isEmpty) return;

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

      // Fast-path: entries carrying an explicit AniList ID (or cached rows
      // awaiting tag upgrade) resolve in a single exact `id_in` batch.
      final byIdEntries = <(SourceEntry, int)>[...toUpgradeById];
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
          final stripped = stripEditionTags(e.title);
          final q = foldTypographicPunctuation(
            stripped.isNotEmpty ? stripped : e.title,
          ).trim();
          if (q.isEmpty) continue;
          queryByKey['${e.sourceId}:${e.key}'] = q;
          final norm = normalizeTitleForMatch(q);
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
      for (final (e, _) in toUpgradeById) {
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

    // 4. Resolve via title search & TitleCluster matching (capped to avoid
    // multi-minute sequential POST storms on entries with 15-30 alt titles).
    final titlesToSearch = <String>{
      entry.title,
      ...entry.altTitles,
    }.where((t) {
      final trimmed = t.trim();
      if (trimmed.isEmpty) return false;
      final norm = normalizeTitleForMatch(trimmed);
      return norm.isEmpty || !_negativeTitleCache.contains(norm);
    }).take(_maxTitleSearchVariants).toList();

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
        } else {
          _rememberNegativeTitle(normalizeTitleForMatch(titleQuery));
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
        if (_useDatabase) {
          final db = await _db.open();
          if (db != null) {
            await _writeTableBatch(db, entries);
            return;
          }
        }
        final prefs = await _ensurePrefs();
        final raw = prefs.getString(_storageKey);
        Map<String, dynamic> store = {};
        if (raw != null && raw.isNotEmpty) {
          store = Map<String, dynamic>.from(jsonDecode(raw) as Map);
        }
        for (final entry in entries.entries) {
          store[entry.key] = entry.value.toJson();
        }
        // Cap persistent cache at 500 items to bound storage
        if (store.length > _maxDiskEntries) {
          final keysToRemove =
              store.keys.take(store.length - _maxDiskEntries).toList();
          for (final k in keysToRemove) {
            store.remove(k);
          }
        }
        await prefs.setString(_storageKey, jsonEncode(store));
      } catch (_) {}
    });
    _diskWriteTail = nextWrite;
    await nextWrite;
  }
}
