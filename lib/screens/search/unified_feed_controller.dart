import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../../services/chapter_source.dart';
import '../../services/feed_config_store.dart';
import '../../services/koma_feed_snapshot_store.dart';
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
    int maxConcurrency = 4,
  })  : feedConfig = feedConfigStore ?? FeedConfigStore.instance,
        savedSearches = savedSearchStore ?? SavedSearchStore.instance,
        snapshotStore = snapshotStore ?? KomaFeedSnapshotStore(),
        maxConcurrency = maxConcurrency.clamp(3, 5);

  final FeedConfigStore feedConfig;
  final SavedSearchStore savedSearches;
  final KomaFeedSnapshotStore snapshotStore;
  final int maxConcurrency;

  final Map<String, FeedRailState> _states = {};
  Map<String, KomaSourceSnapshot> _snapshots = const {};
  bool _refreshing = false;
  int _generation = 0;
  bool _disposed = false;

  bool get isRefreshing => _refreshing;

  List<FeedRailState> get rails => [
        for (final cfg in feedConfig.items)
          _states[cfg.id] ?? FeedRailState(config: cfg),
      ];

  FeedRailState stateFor(String feedId, FeedEntryConfig fallback) =>
      _states[feedId] ?? FeedRailState(config: fallback);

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

    for (final cfg in configs) {
      final prev = _states[cfg.id];
      List<SourceEntry> seedEntries = prev?.entries ?? const [];
      var seededStale = prev?.isStale ?? false;
      if (seedEntries.isEmpty) {
        final snap = _snapshots[cfg.sourceId];
        if (snap != null) {
          if (cfg.kind == FeedKind.popular && snap.trending.isNotEmpty) {
            seedEntries = snap.trending;
            seededStale = true;
          } else if (cfg.kind == FeedKind.latest && snap.newReleases.isNotEmpty) {
            seedEntries = snap.newReleases;
            seededStale = true;
          }
        }
      }
      _states[cfg.id] = FeedRailState(
        config: cfg,
        entries: seedEntries,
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
      final SourceFeedPage page;
      switch (cfg.kind) {
        case FeedKind.popular:
          page = await source.discover(feed: SourceFeed.trending, page: 1);
          break;
        case FeedKind.latest:
          page = await source.discover(feed: SourceFeed.latest, page: 1);
          break;
        case FeedKind.savedSearch:
          final saved = cfg.savedSearchId != null
              ? savedSearches.byId(cfg.savedSearchId!)
              : null;
          if (saved == null) {
            if (_disposed || gen != _generation) return;
            _states[cfg.id] =
                (_states[cfg.id] ?? FeedRailState(config: cfg)).copyWith(
              isLoading: false,
              error: 'Saved search was removed',
            );
            _safeNotify();
            return;
          }
          page = await source.searchPage(
            saved.query,
            page: 1,
            extraParams: saved.filters.isNotEmpty
                ? {'filters': saved.filters}
                : const {},
          );
          break;
      }

      if (_disposed || gen != _generation) return;
      final sourceErr = page.entries.isEmpty ? source.lastError : null;
      _states[cfg.id] = FeedRailState(
        config: cfg,
        entries: page.entries.isNotEmpty
            ? page.entries
            : (_states[cfg.id]?.entries ?? const []),
        isLoading: false,
        isStale: page.entries.isEmpty &&
            (_states[cfg.id]?.entries.isNotEmpty ?? false),
        error: sourceErr != null && sourceErr.trim().isNotEmpty
            ? sourceErr.trim()
            : null,
      );
      _safeNotify();

      // Persist SWR snapshot for Popular/Latest rails when live data arrives.
      if (page.entries.isNotEmpty &&
          (cfg.kind == FeedKind.popular || cfg.kind == FeedKind.latest)) {
        final existing = _snapshots[cfg.sourceId] ?? const KomaSourceSnapshot();
        final updated = cfg.kind == FeedKind.popular
            ? existing.copyWith(
                trending: page.entries,
                savedAt: DateTime.now(),
              )
            : existing.copyWith(
                newReleases: page.entries,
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
    super.dispose();
  }
}
