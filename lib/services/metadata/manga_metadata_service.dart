import 'dart:async';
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
    @visibleForTesting Duration? sourceDetailDelay,
  })  : _resolveRemoteOverride = resolveRemote,
        _resolveRemoteByIdOverride = resolveRemoteById,
        _prefsOverride = prefs,
        _dbOverride = database,
        _apiOverride = apiClient,
        _sourceDetailDelayOverride = sourceDetailDelay;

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
  int _filterPrefetchGeneration = 0;

  /// Cancels any in-flight display-metadata pre-warming loops ([prefetch]).
  /// Does not cancel active Comic Preferences classification
  /// ([prefetchForPreferences]) so startup tracker syncs and Detail opens
  /// never abort format/genre filtering mid-sweep.
  void cancelPrefetch() {
    _prefetchGeneration++;
  }

  @visibleForTesting
  void clearCache() {
    cancelPrefetch();
    _filterPrefetchGeneration++;
    _memoryCache.clear();
    _titleCache.clear();
    _sourceFilterCache.clear();
    _filterCache.clear();
    _filterTitleCache.clear();
    _resolvedAniListIds.clear();
    _resolvedTitleAliases.clear();
    _negativeTitleCache.clear();
    _inFlightNormTitles.clear();
    _inFlightFilterNormTitles.clear();
    _attemptedSourceDetails.clear();
    _inFlightSourceDetails.clear();
    _inFlightSourceQueues.clear();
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
  final Duration? _sourceDetailDelayOverride;

  Duration get _effectiveSourceDetailDelay =>
      _sourceDetailDelayOverride ??
      (Platform.environment.containsKey('FLUTTER_TEST')
          ? Duration.zero
          : const Duration(milliseconds: 220));

  bool get _useDatabase => _dbOverride != null || _prefsOverride == null;
  KomaDatabase get _db => _dbOverride ?? KomaDatabase.instance;

  static const int _maxDiskEntries = 500;
  static const String _sourceFilterDiskPrefix = '__srcflt__:';
  static const String _filterDiskPrefix = '__flt__:';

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

  /// Authoritative source-native format/genre metadata discovered via
  /// `ChapterSource.details()` keyed by `'$sourceId:$key'`. Persisted under
  /// `src:$sourceId:$key` so Comic Preferences trusts the extension's own tags
  /// over mismatched external titles without overwriting display caches.
  final Map<String, UnifiedMangaMetadata> _sourceFilterCache = {};
  static const int _maxSourceFilterEntries = 1000;

  /// Filter-only classification cache populated when [useAniListMetadata] is
  /// disabled, so Comic Preferences still hides Manhwa/Manhua/hidden genres
  /// without ever surfacing AniList display assets in Detail or cards.
  final Map<String, UnifiedMangaMetadata> _filterCache = {};
  static const int _maxFilterEntries = 1000;
  final Map<String, UnifiedMangaMetadata> _filterTitleCache = {};
  static const int _maxFilterTitleEntries = 1500;

  /// Normalized titles that returned no AniList match this session, so
  /// repeated scroll/filter passes don't re-query unindexed works.
  final Set<String> _negativeTitleCache = {};
  final Set<String> _inFlightNormTitles = {};
  final Set<String> _inFlightFilterNormTitles = {};
  final Set<String> _attemptedSourceDetails = {};
  static const int _maxAttemptedSourceDetails = 1500;
  final Set<String> _inFlightSourceDetails = {};
  final Map<String, Future<void>> _inFlightSourceQueues = {};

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

  void _indexFilterTitle(String? title, UnifiedMangaMetadata metadata) {
    if (title == null) return;
    final norm = normalizeTitleForMatch(title);
    if (norm.isEmpty) return;
    final existing = _filterTitleCache[norm];
    if (existing != null && existing.id > 0 && metadata.id <= 0) {
      return;
    }
    _filterTitleCache.remove(norm);
    _filterTitleCache[norm] = metadata;
    while (_filterTitleCache.length > _maxFilterTitleEntries) {
      _filterTitleCache.remove(_filterTitleCache.keys.first);
    }
  }

  void _rememberSourceFilter(String key, UnifiedMangaMetadata metadata) {
    if (_isInvalidCacheKey(key)) return;
    if (metadata.format.isEmpty && metadata.genres.isEmpty) return;
    _sourceFilterCache.remove(key);
    _sourceFilterCache[key] = metadata;
    while (_sourceFilterCache.length > _maxSourceFilterEntries) {
      _sourceFilterCache.remove(_sourceFilterCache.keys.first);
    }
  }

  void _rememberFilterClassification(
    String key,
    UnifiedMangaMetadata metadata, {
    String? lookupTitle,
  }) {
    if (_isInvalidCacheKey(key)) return;
    _filterCache.remove(key);
    _filterCache[key] = metadata;
    while (_filterCache.length > _maxFilterEntries) {
      _filterCache.remove(_filterCache.keys.first);
    }
    if (metadata.id > 0 || metadata.format.isNotEmpty) {
      _indexFilterTitle(lookupTitle, metadata);
      if (lookupTitle != null && lookupTitle.isNotEmpty) {
        final strippedLookup = stripEditionTags(lookupTitle);
        if (strippedLookup.isNotEmpty && strippedLookup != lookupTitle) {
          _indexFilterTitle(strippedLookup, metadata);
        }
      }
      _indexFilterTitle(metadata.titleEnglish, metadata);
      _indexFilterTitle(metadata.titleRomaji, metadata);
      _indexFilterTitle(metadata.titleUserPreferred, metadata);
      for (final syn in metadata.synonyms) {
        _indexFilterTitle(syn, metadata);
      }
    }
  }

  void _rememberAttemptedSourceDetail(String cacheKey) {
    if (cacheKey.isEmpty) return;
    _attemptedSourceDetails.remove(cacheKey);
    _attemptedSourceDetails.add(cacheKey);
    while (_attemptedSourceDetails.length > _maxAttemptedSourceDetails) {
      _attemptedSourceDetails.remove(_attemptedSourceDetails.first);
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
        cached.genres.isEmpty &&
        cached.format.isEmpty) {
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

  /// Synchronous L1 classification lookup exclusively for Comic Preferences
  /// (`isEntryVisible` / `isEntryNsfw`).
  ///
  /// Works regardless of [useAniListMetadata] (never exposing AniList display
  /// data to Title Details) and prioritizes authoritative source-native format
  /// and genres recorded from `ChapterSource.details()` for this exact
  /// `(sourceId, key)` entry over conflicting cross-title external guesses.
  UnifiedMangaMetadata? getFilterMetadataForEntry(SourceEntry entry) {
    final directKey = '${entry.sourceId}:${entry.key}';
    final sourceMeta = _isInvalidCacheKey(directKey)
        ? null
        : _sourceFilterCache[directKey];
    final externalMeta = _lookupClassificationForEntry(entry);

    if (sourceMeta != null) {
      if (externalMeta == null) return sourceMeta;
      final effectiveFormat = sourceMeta.format.isNotEmpty
          ? sourceMeta.format
          : externalMeta.format;
      final mergedGenres = <String>[
        ...sourceMeta.genres,
        for (final g in externalMeta.genres)
          if (!sourceMeta.genres.any((s) => s.toLowerCase() == g.toLowerCase()))
            g,
      ];
      final mergedTags = <String>[
        ...sourceMeta.tags,
        for (final t in externalMeta.tags)
          if (!sourceMeta.tags.any((s) => s.toLowerCase() == t.toLowerCase()))
            t,
      ];
      return UnifiedMangaMetadata(
        id: externalMeta.id,
        malId: externalMeta.malId,
        titleEnglish: externalMeta.titleEnglish.isNotEmpty
            ? externalMeta.titleEnglish
            : sourceMeta.titleEnglish,
        titleRomaji: externalMeta.titleRomaji.isNotEmpty
            ? externalMeta.titleRomaji
            : sourceMeta.titleRomaji,
        titleNative: sourceMeta.titleNative.isNotEmpty
            ? sourceMeta.titleNative
            : externalMeta.titleNative,
        titleUserPreferred: externalMeta.titleUserPreferred.isNotEmpty
            ? externalMeta.titleUserPreferred
            : sourceMeta.titleUserPreferred,
        coverUrl: sourceMeta.coverUrl,
        description: sourceMeta.description,
        genres: mergedGenres,
        tags: mergedTags,
        tagsFetched: externalMeta.tagsFetched || sourceMeta.genres.isNotEmpty,
        authors: sourceMeta.authors,
        artists: sourceMeta.artists,
        status: sourceMeta.status,
        format: effectiveFormat,
        isOneShot: externalMeta.isOneShot,
        synonyms: externalMeta.synonyms,
      );
    }
    return externalMeta;
  }

  UnifiedMangaMetadata? _lookupClassificationForEntry(SourceEntry entry) {
    final directKey = '${entry.sourceId}:${entry.key}';
    UnifiedMangaMetadata? direct;
    if (!_isInvalidCacheKey(directKey)) {
      final mem = _memoryCache[directKey];
      if (mem != null &&
          !_isNovelMetadata(mem) &&
          (mem.id > 0 ||
              mem.format.isNotEmpty ||
              mem.genres.isNotEmpty ||
              mem.tags.isNotEmpty)) {
        direct = mem;
        if (direct.id > 0) return direct;
      }
      final flt = _filterCache[directKey];
      if (flt != null &&
          !_isNovelMetadata(flt) &&
          (flt.id > 0 ||
              flt.format.isNotEmpty ||
              flt.genres.isNotEmpty ||
              flt.tags.isNotEmpty)) {
        if (flt.id > 0) return flt;
        direct ??= flt;
      }
    }

    UnifiedMangaMetadata? titleFallback;
    for (final rawTitle in [entry.title, ...entry.altTitles]) {
      final stripped = stripEditionTags(rawTitle);
      final candidates = (stripped.isNotEmpty && stripped != rawTitle)
          ? [rawTitle, stripped]
          : [rawTitle];
      for (final title in candidates) {
        final norm = normalizeTitleForMatch(title);
        if (norm.isEmpty) continue;
        final hit = _titleCache[norm] ?? _filterTitleCache[norm];
        if (hit != null && !_isNovelMetadata(hit)) {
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
  /// source-specific tags (e.g. `Murim`, `Regression`, `System`, `Manhwa`)
  /// remain filterable in Comic Preferences.
  Future<void> updateCached(SourceEntry enriched) async {
    final cacheKey = '${enriched.sourceId}:${enriched.key}';
    if (_isInvalidCacheKey(cacheKey)) return;
    final sourceMeta = UnifiedMangaMetadata.fromSourceEntry(enriched);
    final hasSourceClassification =
        sourceMeta.format.isNotEmpty || sourceMeta.genres.isNotEmpty;
    var sourceFilterChanged = false;
    if (hasSourceClassification) {
      final prevSource = _sourceFilterCache[cacheKey];
      sourceFilterChanged = prevSource == null ||
          prevSource.format != sourceMeta.format ||
          !listEquals(prevSource.genres, sourceMeta.genres);
      _rememberSourceFilter(cacheKey, sourceMeta);
    }

    final current = _memoryCache[cacheKey];
    if (current != null && current.id > 0) {
      final existingKeys = {
        for (final g in current.genres) g.toLowerCase(),
        for (final t in current.tags) t.toLowerCase(),
      };
      final extraTags = [
        for (final g in enriched.genres)
          if (g.trim().isNotEmpty && existingKeys.add(g.trim().toLowerCase()))
            g.trim(),
      ];
      final diskWrites = <String, UnifiedMangaMetadata>{
        if (hasSourceClassification && sourceFilterChanged)
          '$_sourceFilterDiskPrefix$cacheKey': sourceMeta,
      };
      if (extraTags.isNotEmpty) {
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
          format: current.format.isNotEmpty ? current.format : sourceMeta.format,
          isOneShot: current.isOneShot,
          averageScore: current.averageScore,
          totalChapters: current.totalChapters,
          synonyms: current.synonyms,
        );
        _remember(cacheKey, merged, lookupTitle: enriched.title);
        diskWrites[cacheKey] = merged;
      }
      if (diskWrites.isEmpty) return;
      notifyListeners();
      await _persistEntriesToDisk(diskWrites);
      return;
    }

    final diskWrites = <String, UnifiedMangaMetadata>{
      cacheKey: sourceMeta,
    };
    _remember(cacheKey, sourceMeta, lookupTitle: enriched.title);
    notifyListeners();
    await _persistEntriesToDisk(diskWrites);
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

  bool _hydrateDiskEntry(String key, UnifiedMangaMetadata meta) {
    if (key.startsWith(_sourceFilterDiskPrefix)) {
      final realKey = key.substring(_sourceFilterDiskPrefix.length);
      if (realKey.isEmpty || _sourceFilterCache.containsKey(realKey)) {
        return false;
      }
      _rememberSourceFilter(realKey, meta);
      return true;
    }
    if (key.startsWith(_filterDiskPrefix)) {
      final realKey = key.substring(_filterDiskPrefix.length);
      if (realKey.isEmpty || _filterCache.containsKey(realKey)) {
        return false;
      }
      _rememberFilterClassification(realKey, meta);
      return true;
    }
    if (_memoryCache.containsKey(key)) return false;
    _remember(key, meta);
    if (meta.id <= 0 && (meta.format.isNotEmpty || meta.genres.isNotEmpty)) {
      _rememberSourceFilter(key, meta);
    }
    return true;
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
              try {
                final decoded = jsonDecode(payload);
                if (decoded is Map) {
                  final meta = UnifiedMangaMetadata.fromJson(
                    Map<String, dynamic>.from(decoded),
                  );
                  if (_isDiskRowExpired(meta, updatedAt, nowMs)) continue;
                  if (_hydrateDiskEntry(key, meta)) {
                    hydratedAny = true;
                  }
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
                    if (_hydrateDiskEntry(key, meta)) {
                      hydratedAny = true;
                    }
                    seed[key] = meta;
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
          if (entry.value is Map) {
            final meta = UnifiedMangaMetadata.fromJson(
              Map<String, dynamic>.from(entry.value as Map),
            );
            if (_hydrateDiskEntry(entry.key, meta)) {
              hydratedAny = true;
            }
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

  /// Classifies untagged browse/feed/search entries for **Comic Preferences**
  /// (Formats & Type + Hidden Genres + NSFW).
  ///
  /// Unlike [prefetch] (display-metadata pre-warming):
  /// 1. Runs regardless of [useAniListMetadata]. When display enrichment is
  ///    turned off, AniList results are fetched via the minimal filter-only
  ///    query and written strictly to the private filter cache (`flt:*`) so
  ///    Title Details never displays AniList assets.
  /// 2. Not cancelled by [cancelPrefetch] (startup tracker syncs or opening
  ///    Title Details / Suggestions never abort preference filtering mid-sweep).
  /// 3. Falls back to polite, per-source serialized `ChapterSource.details()`
  ///    enrichment (capped at [maxSourceDetailsPerSource] per source and cached
  ///    in SQLite as `src:*`) for entries AniList misses, matches ambiguously
  ///    (e.g. single-word titles or synonym-only anthology hits), or fails to
  ///    reach due to rate-limiting/offline conditions.
  Future<void> prefetchForPreferences(
    List<SourceEntry> entries, {
    int? limit,
    bool requireTags = false,
    ChapterSource? Function(String sourceId)? sourceResolver,
    int maxSourceDetailsPerSource = 12,
  }) async {
    if (entries.isEmpty) return;
    final gen = _filterPrefetchGeneration;
    if (!_preloaded) {
      await preload();
      if (_filterPrefetchGeneration != gen) return;
    }

    final count = limit ?? entries.length;
    final toFetch = <SourceEntry>[];
    final toUpgradeById = <(SourceEntry, int)>[];
    final needsSourceDetails = <SourceEntry>[];
    final queuedSourceKeys = <String>{};

    void queueForSourceDetails(SourceEntry e) {
      if (sourceResolver == null) return;
      final cacheKey = '${e.sourceId}:${e.key}';
      if (_isInvalidCacheKey(cacheKey) ||
          _sourceFilterCache.containsKey(cacheKey) ||
          _attemptedSourceDetails.contains(cacheKey) ||
          _inFlightSourceDetails.contains(cacheKey) ||
          !queuedSourceKeys.add(cacheKey)) {
        return;
      }
      needsSourceDetails.add(e);
    }

    for (final e in entries) {
      if (toFetch.length + toUpgradeById.length >= count) break;
      final cacheKey = '${e.sourceId}:${e.key}';
      if (_inFlightSourceDetails.contains(cacheKey) ||
          _attemptedSourceDetails.contains(cacheKey)) {
        continue;
      }
      final existing = getFilterMetadataForEntry(e);
      if (existing != null &&
          (existing.id > 0 || existing.format.isNotEmpty)) {
        if (requireTags && existing.id > 0 && !existing.tagsFetched) {
          final norm = normalizeTitleForMatch(e.title);
          if (norm.isNotEmpty && _inFlightFilterNormTitles.add(norm)) {
            toUpgradeById.add((e, existing.id));
          }
        }
        continue;
      }
      final norm = normalizeTitleForMatch(e.title);
      if (norm.isEmpty) {
        queueForSourceDetails(e);
        continue;
      }
      if (_negativeTitleCache.contains(norm)) {
        // AniList already reported no match this session; fall back to
        // source.details() directly instead of re-querying AniList.
        queueForSourceDetails(e);
        continue;
      }
      if (!_inFlightFilterNormTitles.add(norm)) {
        continue;
      }
      toFetch.add(e);
    }

    final skipRemoteAniList = Platform.environment.containsKey('FLUTTER_TEST') &&
        _resolveRemoteOverride == null &&
        _apiOverride == null;

    try {
      if (skipRemoteAniList) {
        for (final e in toFetch) {
          queueForSourceDetails(e);
        }
      } else if (toFetch.isNotEmpty || toUpgradeById.isNotEmpty) {
        if (_resolveRemoteOverride != null) {
          for (final entry in toFetch) {
            if (_filterPrefetchGeneration != gen) return;
            try {
              final stripped = stripEditionTags(entry.title);
              final q = foldTypographicPunctuation(
                stripped.isNotEmpty ? stripped : entry.title,
              ).trim();
              if (q.isEmpty) {
                queueForSourceDetails(entry);
                continue;
              }
              final candidates = await _resolveRemoteOverride(q);
              if (_filterPrefetchGeneration != gen) return;
              final matched = candidates.isEmpty
                  ? null
                  : _findBestMatch(entry, candidates);
              if (matched != null &&
                  isConfidentFilterMatch(entry, matched, candidates)) {
                final cacheKey = '${entry.sourceId}:${entry.key}';
                if (_useAniListMetadata) {
                  await _cacheMetadataBatch(
                    {cacheKey: matched},
                    lookupTitles: {cacheKey: entry.title},
                    notify: true,
                  );
                } else {
                  await _cacheFilterBatch(
                    {cacheKey: matched},
                    lookupTitles: {cacheKey: entry.title},
                    notify: true,
                  );
                }
              } else {
                if (candidates.isEmpty || matched == null) {
                  _rememberNegativeTitle(normalizeTitleForMatch(entry.title));
                }
                queueForSourceDetails(entry);
              }
            } catch (_) {
              queueForSourceDetails(entry);
            }
          }
        } else {
          // Stage 1A: Exact ID batches for entries carrying an AniList ID or
          // awaiting tag upgrades.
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
              if (_filterPrefetchGeneration != gen) return;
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
                if (_filterPrefetchGeneration != gen) return;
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
                  if (_useAniListMetadata) {
                    await _cacheMetadataBatch(
                      batchToPersist,
                      lookupTitles: lookupTitles,
                      notify: true,
                    );
                  } else {
                    await _cacheFilterBatch(
                      batchToPersist,
                      lookupTitles: lookupTitles,
                      notify: true,
                    );
                  }
                }
              } on AniListRateLimitException {
                for (final (e, _) in byIdEntries.sublist(start)) {
                  queueForSourceDetails(e);
                }
                break;
              } catch (_) {
                for (final (e, _) in chunk) {
                  queueForSourceDetails(e);
                }
              }
            }
          }

          // Stage 1B: Batched AniList title classification (8 per GraphQL POST).
          const batchSize = 8;
          for (var start = 0; start < byTitleEntries.length; start += batchSize) {
            if (_filterPrefetchGeneration != gen) return;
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
              if (q.isEmpty) {
                queueForSourceDetails(e);
                continue;
              }
              queryByKey['${e.sourceId}:${e.key}'] = q;
              final norm = normalizeTitleForMatch(q);
              if (seenNorm.add(norm)) {
                uniqueQueries.add(q);
              }
            }
            if (uniqueQueries.isEmpty) continue;

            try {
              final batchResults = _useAniListMetadata
                  ? await _api.searchMediaRichBatch(
                      uniqueQueries,
                      priority: false,
                    )
                  : await _api.searchMediaFilterBatch(
                      uniqueQueries,
                      priority: false,
                    );
              if (_filterPrefetchGeneration != gen) return;
              final batchToPersist = <String, UnifiedMangaMetadata>{};
              final lookupTitles = <String, String>{};
              for (final e in chunk) {
                final q = queryByKey['${e.sourceId}:${e.key}'];
                if (q == null) continue;
                final candidates = batchResults[q] ?? const [];
                final matched =
                    candidates.isEmpty ? null : _findBestMatch(e, candidates);
                if (matched != null &&
                    isConfidentFilterMatch(e, matched, candidates)) {
                  final cacheKey = '${e.sourceId}:${e.key}';
                  batchToPersist[cacheKey] = matched;
                  lookupTitles[cacheKey] = e.title;
                } else {
                  if (candidates.isEmpty || matched == null) {
                    _rememberNegativeTitle(normalizeTitleForMatch(e.title));
                  }
                  queueForSourceDetails(e);
                }
              }
              if (batchToPersist.isNotEmpty) {
                if (_useAniListMetadata) {
                  await _cacheMetadataBatch(
                    batchToPersist,
                    lookupTitles: lookupTitles,
                    notify: true,
                  );
                } else {
                  await _cacheFilterBatch(
                    batchToPersist,
                    lookupTitles: lookupTitles,
                    notify: true,
                  );
                }
              }
            } on AniListRateLimitException {
              for (final e in byTitleEntries.sublist(start)) {
                queueForSourceDetails(e);
              }
              break;
            } catch (_) {
              for (final e in chunk) {
                queueForSourceDetails(e);
              }
            }
          }
        }
      }
    } finally {
      for (final e in toFetch) {
        _inFlightFilterNormTitles.remove(normalizeTitleForMatch(e.title));
      }
      for (final (e, _) in toUpgradeById) {
        _inFlightFilterNormTitles.remove(normalizeTitleForMatch(e.title));
      }
    }

    // Stage 2: Polite, per-source serialized `source.details()` fallback for
    // titles AniList missed, matched ambiguously, or could not reach.
    if (sourceResolver != null &&
        needsSourceDetails.isNotEmpty &&
        _filterPrefetchGeneration == gen) {
      await _enrichFromSourceDetails(
        needsSourceDetails,
        sourceResolver: sourceResolver,
        gen: gen,
        maxPerSource: maxSourceDetailsPerSource,
      );
    }
  }

  Future<void> _enrichFromSourceDetails(
    List<SourceEntry> entries, {
    required ChapterSource? Function(String sourceId) sourceResolver,
    required int gen,
    required int maxPerSource,
  }) async {
    final bySource = <String, List<SourceEntry>>{};
    for (final entry in entries) {
      final list = bySource.putIfAbsent(entry.sourceId, () => <SourceEntry>[]);
      if (list.length < maxPerSource) {
        list.add(entry);
      }
    }

    final futures = <Future<void>>[];
    for (final group in bySource.entries) {
      final sourceId = group.key;
      final source = sourceResolver(sourceId);
      if (source == null || source.id == 'local') continue;
      final batch = <SourceEntry>[];
      final reservedKeys = <String>[];
      for (final entry in group.value) {
        final cacheKey = '${entry.sourceId}:${entry.key}';
        if (_sourceFilterCache.containsKey(cacheKey) ||
            _attemptedSourceDetails.contains(cacheKey) ||
            !_inFlightSourceDetails.add(cacheKey)) {
          continue;
        }
        batch.add(entry);
        reservedKeys.add(cacheKey);
      }
      if (batch.isEmpty) continue;
      final prev = _inFlightSourceQueues[sourceId] ?? Future<void>.value();
      final next = prev.catchError((_) {}).then((_) async {
        var consecutiveErrors = 0;
        try {
          for (var i = 0; i < batch.length; i++) {
            if (_filterPrefetchGeneration != gen) return;
            final entry = batch[i];
            final cacheKey = reservedKeys[i];
            if (_sourceFilterCache.containsKey(cacheKey) ||
                _attemptedSourceDetails.contains(cacheKey)) {
              continue;
            }
            _rememberAttemptedSourceDetail(cacheKey);
            try {
              final enriched = await source.details(entry);
              if (_filterPrefetchGeneration != gen) return;
              consecutiveErrors = 0;
              if (enriched.genres.isNotEmpty ||
                  (enriched.format?.trim().isNotEmpty ?? false)) {
                await updateCached(enriched);
              }
            } catch (_) {
              consecutiveErrors++;
              if (consecutiveErrors >= 2) break;
            }
            final delay = _effectiveSourceDetailDelay;
            if (delay > Duration.zero && i + 1 < batch.length) {
              await Future<void>.delayed(delay);
            }
          }
        } finally {
          for (final k in reservedKeys) {
            _inFlightSourceDetails.remove(k);
          }
        }
      });
      _inFlightSourceQueues[sourceId] = next;
      futures.add(next.whenComplete(() {
        if (identical(_inFlightSourceQueues[sourceId], next)) {
          _inFlightSourceQueues.remove(sourceId);
        }
      }));
    }
    if (futures.isNotEmpty) {
      await Future.wait(futures);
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

    // 1. Exact normalized match: primary titles (English/Romaji/userPreferred)
    // strictly outrank synonym-only hits so an anthology listing a single
    // chapter name in `synonyms` never beats a work with that primary title.
    final primaryExactMatches = <UnifiedMangaMetadata>[];
    final synonymExactMatches = <UnifiedMangaMetadata>[];
    for (final candidate in eligible) {
      final primaryCluster = TitleCluster([
        candidate.titleEnglish,
        candidate.titleRomaji,
        candidate.titleUserPreferred,
      ]);
      if (sourceCluster.normalizedMatches(primaryCluster)) {
        primaryExactMatches.add(candidate);
        continue;
      }
      if (candidate.synonyms.isNotEmpty) {
        final synonymCluster = TitleCluster(candidate.synonyms);
        if (sourceCluster.normalizedMatches(synonymCluster)) {
          synonymExactMatches.add(candidate);
        }
      }
    }
    final exactMatches = primaryExactMatches.isNotEmpty
        ? primaryExactMatches
        : synonymExactMatches;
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

  /// Whether [matched] is unambiguous enough to trust for automatic Comic
  /// Preferences classification without falling back to `source.details()`.
  ///
  /// Rejects short-title synonym-only hits (e.g. `"Mistake"` matching a chapter
  /// title in a Japanese anthology's `synonyms`), short-title one-shot matches
  /// when multiple candidates exist, and primary-title collisions across
  /// conflicting formats (`Manga` vs `Manhwa` vs `Manhua`).
  @visibleForTesting
  static bool isConfidentFilterMatch(
    SourceEntry entry,
    UnifiedMangaMetadata matched,
    List<UnifiedMangaMetadata> allCandidates,
  ) {
    if (entry.authors.isNotEmpty || (entry.format?.trim().isNotEmpty ?? false)) {
      return true;
    }
    final cleaned = stripEditionTags(entry.title);
    final normalizedTitle =
        normalizeMangaTitle(cleaned.isNotEmpty ? cleaned : entry.title);
    final wordCount = normalizedTitle.isEmpty
        ? 0
        : normalizedTitle.split(' ').where((w) => w.isNotEmpty).length;

    final sourceCluster = TitleCluster([entry.title, ...entry.altTitles]);
    final primaryCluster = TitleCluster([
      matched.titleEnglish,
      matched.titleRomaji,
      matched.titleUserPreferred,
    ]);
    final isPrimaryExact = sourceCluster.normalizedMatches(primaryCluster);

    if (!isPrimaryExact && wordCount <= 2) {
      return false;
    }

    final eligible = [
      for (final c in allCandidates)
        if (!_isNovelMetadata(c)) c,
    ];
    if (matched.isOneShot && wordCount <= 2 && eligible.length > 1) {
      return false;
    }

    final primaryFormats = <String>{};
    for (final candidate in eligible) {
      final cPrimary = TitleCluster([
        candidate.titleEnglish,
        candidate.titleRomaji,
        candidate.titleUserPreferred,
      ]);
      if (!sourceCluster.normalizedMatches(cPrimary)) continue;
      final fmt = candidate.format.trim().toLowerCase();
      if (fmt.isNotEmpty) primaryFormats.add(fmt);
    }
    if (primaryFormats.length > 1) {
      return false;
    }
    return true;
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
    if (!candidate.isOneShot &&
        (candFmt == 'manga' || candFmt == 'manhwa' || candFmt == 'manhua')) {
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
    await _persistEntriesToDisk(entries);
  }

  Future<void> _cacheFilterBatch(
    Map<String, UnifiedMangaMetadata> entries, {
    Map<String, String>? lookupTitles,
    bool notify = true,
  }) async {
    if (entries.isEmpty) return;
    final diskWrites = <String, UnifiedMangaMetadata>{};
    for (final entry in entries.entries) {
      _rememberFilterClassification(
        entry.key,
        entry.value,
        lookupTitle: lookupTitles?[entry.key],
      );
      diskWrites['$_filterDiskPrefix${entry.key}'] = entry.value;
    }
    if (notify) {
      notifyListeners();
    }
    await _persistEntriesToDisk(diskWrites);
  }

  Future<void> _persistEntriesToDisk(
    Map<String, UnifiedMangaMetadata> entries,
  ) async {
    if (entries.isEmpty) return;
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
        // Cap persistent cache to bound storage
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
