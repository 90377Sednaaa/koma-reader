import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../../providers/catalog_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/feed_config_store.dart';
import '../../services/koma_feed_snapshot_store.dart';
import '../../services/manga_preferences.dart';
import '../../services/metadata/manga_metadata_service.dart';
import '../../services/saved_search_store.dart';

/// Live state for one rail in the Unified Feed view.
@immutable
class FeedRailState {
  const FeedRailState({
    required this.config,
    this.entries = const [],
    this.isLoading = false,
    this.isStale = false,
    this.filteredAll = false,
    this.error,
  });

  final FeedEntryConfig config;
  final List<SourceEntry> entries;
  final bool isLoading;
  final bool isStale;
  final bool filteredAll;
  final String? error;

  FeedRailState copyWith({
    FeedEntryConfig? config,
    List<SourceEntry>? entries,
    bool? isLoading,
    bool? isStale,
    bool? filteredAll,
    String? error,
    bool clearError = false,
  }) {
    return FeedRailState(
      config: config ?? this.config,
      entries: entries ?? this.entries,
      isLoading: isLoading ?? this.isLoading,
      isStale: isStale ?? this.isStale,
      filteredAll: filteredAll ?? this.filteredAll,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

/// Coordinates SWR snapshot hydration and bounded-concurrency live fetches
/// across the user's configured Feed rails.
class UnifiedFeedController extends ChangeNotifier {
  UnifiedFeedController({
    FeedConfigStore? feedConfigStore,
    SavedSearchStore? savedSearchStore,
    KomaFeedSnapshotStore? snapshotStore,
    CatalogProvider? catalog,
    MangaMetadataService? metadataService,
    int maxConcurrency = 4,
  })  : feedConfig = feedConfigStore ?? FeedConfigStore.instance,
        savedSearches = savedSearchStore ?? SavedSearchStore.instance,
        snapshotStore = snapshotStore ?? KomaFeedSnapshotStore(),
        _metadataService = metadataService ?? MangaMetadataService.instance,
        maxConcurrency = maxConcurrency.clamp(3, 5) {
    _catalog = catalog;
    _catalog?.addListener(_onFilterContextChanged);
    _metadataService?.addListener(_onFilterContextChanged);
  }

  final FeedConfigStore feedConfig;
  final SavedSearchStore savedSearches;
  final KomaFeedSnapshotStore snapshotStore;
  final MangaMetadataService? _metadataService;
  final int maxConcurrency;

  CatalogProvider? _catalog;
  final Map<String, FeedRailState> _states = {};
  final Map<String, List<SourceEntry>> _rawEntriesByFeedId = {};
  final Map<String, int> _nextPageByFeedId = {};
  final Map<String, bool> _hasMoreByFeedId = {};
  final Set<String> _toppingUpFeedIds = {};
  Map<String, ChapterSource> _sourcesById = const {};
  Map<String, KomaSourceSnapshot> _snapshots = const {};
  bool _refreshing = false;
  int _generation = 0;
  bool _disposed = false;

  static const int _maxFilteredPages = 4;
  static const int _topUpMinVisibleCount = 8;

  ChapterSource? _resolveSource(String sourceId) =>
      _sourcesById[sourceId] ?? _catalog?.sourceFor(sourceId);

  void attachCatalog(CatalogProvider? catalog) {
    if (identical(_catalog, catalog)) return;
    _catalog?.removeListener(_onFilterContextChanged);
    _catalog = catalog;
    _catalog?.addListener(_onFilterContextChanged);
    _onFilterContextChanged();
  }

  List<SourceEntry> _applyPreferences(List<SourceEntry> entries) {
    final prefs = _catalog?.mangaPreferences;
    if (prefs == null ||
        (prefs.hiddenTypes.isEmpty &&
            prefs.hiddenGenres.isEmpty &&
            prefs.showNsfw)) {
      return entries;
    }
    return [
      for (final entry in entries)
        if (isEntryVisible(
          entry,
          hiddenTypes: prefs.hiddenTypes,
          hiddenGenres: prefs.hiddenGenres,
          showNsfw: prefs.showNsfw,
          sourceIsNsfw: _catalog?.isSourceNsfw(entry.sourceId) ?? false,
        ))
          entry,
    ];
  }

  void _prefetchUntagged(List<SourceEntry> entries) {
    final metadata = _metadataService;
    final prefs = _catalog?.mangaPreferences;
    if (entries.isEmpty ||
        metadata == null ||
        prefs == null ||
        (prefs.hiddenTypes.isEmpty && prefs.hiddenGenres.isEmpty)) {
      return;
    }
    final needMeta = <SourceEntry>[];
    for (final e in entries) {
      if (needMeta.length >= 96) break;
      final cached = metadata.getFilterMetadataForEntry(e);
      if (cached != null && (cached.id > 0 || cached.format.isNotEmpty)) {
        if (prefs.hiddenGenres.isNotEmpty &&
            cached.id > 0 &&
            !cached.tagsFetched) {
          needMeta.add(e);
        }
        continue;
      }
      final needsFormat =
          prefs.hiddenTypes.isNotEmpty && inferEntryFormat(e) == null;
      final needsGenres = prefs.hiddenGenres.isNotEmpty && e.genres.isEmpty;
      if (needsFormat || needsGenres) {
        needMeta.add(e);
      }
    }
    if (needMeta.isNotEmpty) {
      unawaited(
        metadata.prefetchForPreferences(
          needMeta,
          limit: 96,
          requireTags: prefs.hiddenGenres.isNotEmpty,
          sourceResolver: _resolveSource,
        ),
      );
    }
  }

  void _onFilterContextChanged() {
    if (_disposed || _rawEntriesByFeedId.isEmpty) return;
    final prefs = _catalog?.mangaPreferences;
    final hasActiveFilters = prefs != null && !prefs.isDefault;
    var changed = false;
    final allRaw = <SourceEntry>[];
    final toTopUp = <FeedEntryConfig>[];
    for (final entry in _rawEntriesByFeedId.entries.toList()) {
      final state = _states[entry.key];
      if (state == null) continue;
      allRaw.addAll(entry.value);
      final filtered = _applyPreferences(entry.value);
      final filteredAll = entry.value.isNotEmpty && filtered.isEmpty;
      if (!listEquals(state.entries, filtered) ||
          state.filteredAll != filteredAll) {
        _states[entry.key] = state.copyWith(
          entries: filtered,
          filteredAll: filteredAll,
        );
        changed = true;
      }
      if (hasActiveFilters &&
          !state.isLoading &&
          state.error == null &&
          filtered.length < _topUpMinVisibleCount &&
          (_hasMoreByFeedId[entry.key] ?? false) &&
          (_nextPageByFeedId[entry.key] ?? _maxFilteredPages + 1) <=
              _maxFilteredPages &&
          !_toppingUpFeedIds.contains(entry.key)) {
        toTopUp.add(state.config);
      }
    }
    _prefetchUntagged(allRaw);
    if (changed) _safeNotify();
    final gen = _generation;
    for (final cfg in toTopUp) {
      unawaited(_topUpRail(cfg, gen));
    }
  }

  List<FeedRailState> get rails => [
        for (final cfg in feedConfig.items)
          _states[cfg.id] ?? FeedRailState(config: cfg),
      ];

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> refresh(
    List<ChapterSource> sources, {
    bool force = false,
  }) async {
    if (_refreshing && !force) return;
    final gen = ++_generation;
    _refreshing = true;

    await Future.wait([
      feedConfig.load(),
      savedSearches.load(),
    ]);
    if (_disposed || gen != _generation) return;

    final configs = feedConfig.items;
    if (configs.isEmpty) {
      _states.clear();
      _rawEntriesByFeedId.clear();
      _refreshing = false;
      _safeNotify();
      return;
    }

    // Hydrate frame-0 SWR snapshots for Popular and Latest rails.
    try {
      _snapshots = await snapshotStore.load();
    } catch (_) {
      _snapshots = const {};
    }
    if (_disposed || gen != _generation) return;

    final validIds = {for (final c in configs) c.id};
    _states.removeWhere((id, _) => !validIds.contains(id));
    _rawEntriesByFeedId.removeWhere((id, _) => !validIds.contains(id));
    _nextPageByFeedId.clear();
    _hasMoreByFeedId.clear();
    _toppingUpFeedIds.clear();
    _sourcesById = {for (final s in sources) s.id: s};

    for (final cfg in configs) {
      final prev = _states[cfg.id];
      List<SourceEntry> seedRaw =
          _rawEntriesByFeedId[cfg.id] ?? prev?.entries ?? const [];
      var seededStale = prev?.isStale ?? false;
      if (seedRaw.isEmpty) {
        final snap = _snapshots[cfg.sourceId];
        if (snap != null) {
          if (cfg.kind == FeedKind.popular && snap.trending.isNotEmpty) {
            seedRaw = snap.trending;
            seededStale = true;
          } else if (cfg.kind == FeedKind.latest && snap.newReleases.isNotEmpty) {
            seedRaw = snap.newReleases;
            seededStale = true;
          }
        }
      }
      _rawEntriesByFeedId[cfg.id] = seedRaw;
      _prefetchUntagged(seedRaw);
      final seededFiltered = _applyPreferences(seedRaw);
      _states[cfg.id] = FeedRailState(
        config: cfg,
        entries: seededFiltered,
        isLoading: true,
        isStale: seededStale,
        filteredAll: seedRaw.isNotEmpty && seededFiltered.isEmpty,
      );
    }
    _safeNotify();

    final sourceById = _sourcesById;
    final queue = Queue<FeedEntryConfig>.from(configs);

    Future<void> worker() async {
      while (queue.isNotEmpty) {
        if (_disposed || gen != _generation) return;
        final cfg = queue.removeFirst();
        await _fetchOne(cfg, sourceById[cfg.sourceId], gen);
      }
    }

    final workerCount =
        configs.length < maxConcurrency ? configs.length : maxConcurrency;
    await Future.wait([
      for (var i = 0; i < workerCount; i++) worker(),
    ]);

    if (_disposed || gen != _generation) return;
    _refreshing = false;
    _safeNotify();
  }

  Future<void> retryFeed(
    String feedId,
    List<ChapterSource> sources,
  ) async {
    FeedEntryConfig? cfg;
    for (final item in feedConfig.items) {
      if (item.id == feedId) {
        cfg = item;
        break;
      }
    }
    if (cfg == null) return;
    final gen = _generation;
    final prev = _states[feedId] ?? FeedRailState(config: cfg);
    _states[feedId] = prev.copyWith(isLoading: true, clearError: true);
    _safeNotify();
    final sourceById = {for (final s in sources) s.id: s};
    _sourcesById = {..._sourcesById, ...sourceById};
    await _fetchOne(cfg, sourceById[cfg.sourceId], gen);
  }

  Future<SourceFeedPage> _fetchRailPage(
    FeedEntryConfig cfg,
    ChapterSource source,
    int pageNum,
    SavedSearch? saved,
  ) {
    switch (cfg.kind) {
      case FeedKind.popular:
        return source.discover(feed: SourceFeed.trending, page: pageNum);
      case FeedKind.latest:
        return source.discover(feed: SourceFeed.latest, page: pageNum);
      case FeedKind.savedSearch:
        return source.searchPage(
          saved!.query,
          page: pageNum,
          extraParams: saved.filters.isNotEmpty
              ? {'filters': saved.filters}
              : const {},
        );
    }
  }

  Future<void> _topUpRail(FeedEntryConfig cfg, int gen) async {
    if (_disposed || gen != _generation) return;
    if (!_toppingUpFeedIds.add(cfg.id)) return;
    try {
      final source = _resolveSource(cfg.sourceId);
      if (source == null) return;
      final saved = cfg.kind == FeedKind.savedSearch && cfg.savedSearchId != null
          ? savedSearches.byId(cfg.savedSearchId!)
          : null;
      if (cfg.kind == FeedKind.savedSearch && saved == null) return;

      final nextPage = _nextPageByFeedId[cfg.id] ?? (_maxFilteredPages + 1);
      if (nextPage > _maxFilteredPages || !(_hasMoreByFeedId[cfg.id] ?? false)) {
        return;
      }

      final page = await _fetchRailPage(cfg, source, nextPage, saved);
      if (_disposed || gen != _generation) return;

      final existingRaw = List<SourceEntry>.of(
        _rawEntriesByFeedId[cfg.id] ?? const [],
      );
      final seenKeys = {
        for (final e in existingRaw) '${e.sourceId}:${e.key}',
      };
      final newlyAdded = <SourceEntry>[];
      for (final entry in page.entries) {
        final dedupeKey = '${entry.sourceId}:${entry.key}';
        if (seenKeys.add(dedupeKey)) {
          existingRaw.add(entry);
          newlyAdded.add(entry);
        }
      }
      _nextPageByFeedId[cfg.id] = nextPage + 1;
      _hasMoreByFeedId[cfg.id] = page.hasMore && page.entries.isNotEmpty;
      if (newlyAdded.isEmpty) return;

      _rawEntriesByFeedId[cfg.id] = existingRaw;
      _prefetchUntagged(newlyAdded);
      final filteredEntries = _applyPreferences(existingRaw);
      final prev = _states[cfg.id] ?? FeedRailState(config: cfg);
      _states[cfg.id] = prev.copyWith(
        entries: filteredEntries,
        filteredAll: existingRaw.isNotEmpty && filteredEntries.isEmpty,
      );
      _safeNotify();
    } catch (_) {
      // Best-effort top-up: leave existing cards intact on transient error.
    } finally {
      _toppingUpFeedIds.remove(cfg.id);
    }
  }

  Future<void> _fetchOne(
    FeedEntryConfig cfg,
    ChapterSource? source,
    int gen,
  ) async {
    if (source == null) {
      if (_disposed || gen != _generation) return;
      _states[cfg.id] = (_states[cfg.id] ?? FeedRailState(config: cfg)).copyWith(
        isLoading: false,
        error: 'Source not installed',
      );
      _safeNotify();
      return;
    }

    try {
      final prefs = _catalog?.mangaPreferences;
      final hasActiveFilters = prefs != null && !prefs.isDefault;
      final maxPages = hasActiveFilters ? _maxFilteredPages : 1;
      const targetFilteredCount = 16;

      final saved = cfg.kind == FeedKind.savedSearch && cfg.savedSearchId != null
          ? savedSearches.byId(cfg.savedSearchId!)
          : null;
      if (cfg.kind == FeedKind.savedSearch && saved == null) {
        if (_disposed || gen != _generation) return;
        _states[cfg.id] =
            (_states[cfg.id] ?? FeedRailState(config: cfg)).copyWith(
          isLoading: false,
          error: 'Saved search was removed',
        );
        _safeNotify();
        return;
      }

      final collected = <SourceEntry>[];
      final seenKeys = <String>{};
      var pageNum = 1;
      var hasMore = true;
      while (hasMore && pageNum <= maxPages) {
        final page = await _fetchRailPage(cfg, source, pageNum, saved);
        if (_disposed || gen != _generation) return;
        for (final entry in page.entries) {
          final dedupeKey = '${entry.sourceId}:${entry.key}';
          if (seenKeys.add(dedupeKey)) {
            collected.add(entry);
          }
        }
        hasMore = page.hasMore && page.entries.isNotEmpty;
        pageNum++;
        if (_applyPreferences(collected).length >= targetFilteredCount) break;
      }

      if (_disposed || gen != _generation) return;
      _nextPageByFeedId[cfg.id] = pageNum;
      _hasMoreByFeedId[cfg.id] = hasMore;
      final sourceErr = collected.isEmpty ? source.lastError : null;
      final rawEntries = collected.isNotEmpty
          ? collected
          : (_rawEntriesByFeedId[cfg.id] ?? const []);
      _rawEntriesByFeedId[cfg.id] = rawEntries;
      _prefetchUntagged(rawEntries);
      final filteredEntries = _applyPreferences(rawEntries);
      _states[cfg.id] = FeedRailState(
        config: cfg,
        entries: filteredEntries,
        isLoading: false,
        isStale: collected.isEmpty && rawEntries.isNotEmpty,
        filteredAll: rawEntries.isNotEmpty && filteredEntries.isEmpty,
        error: sourceErr != null && sourceErr.trim().isNotEmpty
            ? sourceErr.trim()
            : null,
      );
      _safeNotify();

      // Persist SWR snapshot for Popular/Latest rails when live data arrives.
      if (collected.isNotEmpty &&
          (cfg.kind == FeedKind.popular || cfg.kind == FeedKind.latest)) {
        final existing = _snapshots[cfg.sourceId] ?? const KomaSourceSnapshot();
        final updated = cfg.kind == FeedKind.popular
            ? existing.copyWith(
                trending: collected,
                savedAt: DateTime.now(),
              )
            : existing.copyWith(
                newReleases: collected,
                savedAt: DateTime.now(),
              );
        unawaited(snapshotStore.saveSource(cfg.sourceId, updated));
      }
    } catch (e) {
      if (_disposed || gen != _generation) return;
      _states[cfg.id] = (_states[cfg.id] ?? FeedRailState(config: cfg)).copyWith(
        isLoading: false,
        error: e.toString().replaceFirst('Exception: ', ''),
      );
      _safeNotify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _catalog?.removeListener(_onFilterContextChanged);
    _metadataService?.removeListener(_onFilterContextChanged);
    super.dispose();
  }
}
