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
    this.error,
  });

  final FeedEntryConfig config;
  final List<SourceEntry> entries;
  final bool isLoading;
  final bool isStale;
  final String? error;

  FeedRailState copyWith({
    FeedEntryConfig? config,
    List<SourceEntry>? entries,
    bool? isLoading,
    bool? isStale,
    String? error,
    bool clearError = false,
  }) {
    return FeedRailState(
      config: config ?? this.config,
      entries: entries ?? this.entries,
      isLoading: isLoading ?? this.isLoading,
      isStale: isStale ?? this.isStale,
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
  Map<String, KomaSourceSnapshot> _snapshots = const {};
  bool _refreshing = false;
  int _generation = 0;
  bool _disposed = false;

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
      if (needMeta.length >= 32) break;
      final cached = metadata.getCachedForEntry(e);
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
        metadata.prefetch(
          needMeta,
          limit: 32,
          requireTags: prefs.hiddenGenres.isNotEmpty,
        ),
      );
    }
  }

  void _onFilterContextChanged() {
    if (_disposed || _rawEntriesByFeedId.isEmpty) return;
    var changed = false;
    final allRaw = <SourceEntry>[];
    for (final entry in _rawEntriesByFeedId.entries.toList()) {
      final state = _states[entry.key];
      if (state == null) continue;
      allRaw.addAll(entry.value);
      final filtered = _applyPreferences(entry.value);
      if (!listEquals(state.entries, filtered)) {
        _states[entry.key] = state.copyWith(entries: filtered);
        changed = true;
      }
    }
    _prefetchUntagged(allRaw);
    if (changed) _safeNotify();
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
      _states[cfg.id] = FeedRailState(
        config: cfg,
        entries: _applyPreferences(seedRaw),
        isLoading: true,
        isStale: seededStale,
      );
    }
    _safeNotify();

    final sourceById = {for (final s in sources) s.id: s};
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
    await _fetchOne(cfg, sourceById[cfg.sourceId], gen);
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
      final maxPages = hasActiveFilters ? 4 : 1;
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

      Future<SourceFeedPage> fetchPage(int pageNum) {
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

      final collected = <SourceEntry>[];
      final seenKeys = <String>{};
      var pageNum = 1;
      var hasMore = true;
      while (hasMore && pageNum <= maxPages) {
        final page = await fetchPage(pageNum);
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
