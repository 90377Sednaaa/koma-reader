import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/bookmark.dart';
import '../services/bookmark_source_entry.dart';
import '../services/chapter_source.dart';
import '../services/koma_feed_snapshot_store.dart';
import '../services/local_source.dart';
import '../services/manga_preferences.dart';
import '../services/recommendation_engine.dart';
import '../services/scraped_http_client.dart';
import '../services/title_normalizer.dart';
import '../services/metadata/manga_metadata_service.dart';
import '../services/mihon/mihon_extension_model.dart';
import '../services/mihon/mihon_extension_service.dart';
import '../services/mihon/mihon_source_adapter.dart';
import '../tracker/matching/title_matcher.dart'
    show cleanSearchQuery, foldTypographicPunctuation;

/// Collapses entries from multiple sources into one row per work.
///
/// Grouping is by [CatalogProvider.normalizeTitle]; the first-seen entry
/// wins (callers order sources by preference), so the displayed title/cover
/// comes from the preferred source.
List<SourceEntry> mergeSourceEntries(List<SourceEntry> entries) {
  final byTitle = <String, SourceEntry>{};
  final merged = <SourceEntry>[];
  for (final e in entries) {
    final key = CatalogProvider.normalizeTitle(e.title);
    if (key.isEmpty) continue;
    if (byTitle.containsKey(key)) continue;
    byTitle[key] = e;
    merged.add(e);
  }
  return merged;
}

/// Which See-All listing to open from the home rails.
enum CatalogSection {
  popularWeek,
  topMonth,
  topRated,
  recommended,
  newReleases,
  recentlyAdded,
}

/// Loads source-native catalog data and exposes it to the screens.
class CatalogProvider extends ChangeNotifier {
  CatalogProvider({
    List<ChapterSource>? chapterSources,
    MangaPreferencesStore? mangaPreferences,
    KomaFeedSnapshotStore? snapshotStore,
  }) : sources = List<ChapterSource>.from(
           chapterSources ?? [LocalSource()],
         ),
       _mangaPrefs = mangaPreferences,
       _snapshotStore = snapshotStore ?? KomaFeedSnapshotStore(),
       _metadataService = MangaMetadataService.instance {
    _primarySourceId =
        sources.isNotEmpty ? sources.first.id : LocalSource.sourceId;
    _sourcePreferenceReady = _readPrimarySource();
    _metadataService.addListener(_onMetadataUpdated);
  }

  final MangaPreferencesStore? _mangaPrefs;
  final MangaMetadataService _metadataService;

  /// Stale-while-revalidate store for the Home rails, so a cold boot or a
  /// source switch paints real covers before the network answers.
  final KomaFeedSnapshotStore _snapshotStore;

  /// Last painted rails per source id, kept in memory so switching back is
  /// synchronous (no prefs round trip inside the tap).
  final Map<String, KomaSourceSnapshot> _snapshotsBySource = {};

  /// Live store for the preferences screen. Null when the app never
  /// opted in - every filtered getter then behaves exactly as before.
  MangaPreferencesStore? get mangaPreferences => _mangaPrefs;
  static const primarySourcePreferenceKey = 'primary_source_id';
  static const sourceGenresCacheKey = 'koma_source_known_genres_v1';

  /// Persisted per-source genre vocabularies (`sourceId -> [genres]`) so
  /// Adaptive Comic Preferences renders real source tags immediately on cold
  /// start without waiting for every extension APK to initialize.
  final Map<String, List<String>> _persistedGenresBySource = {};

  final List<ChapterSource> sources;

  /// Non-extension sources (LocalSource by default).
  List<ChapterSource> get komaSources =>
      sources.where((s) => s is! MihonSourceAdapter).toList();

  /// Community extensions loaded via MihonExtensionManager (all enabled
  /// sources, regardless of the user's Enabled Languages browse filter, so
  /// existing library bookmarks, downloads, and chapter update sweeps keep
  /// resolving via [sourceFor]).
  List<MihonSourceAdapter> get extensionSources =>
      sources.whereType<MihonSourceAdapter>().toList();

  /// Community extensions visible in source pickers and search after applying
  /// [MihonExtensionService.isLanguageEnabled]. The active [primarySourceId]
  /// is always kept visible so the current selection never vanishes from the
  /// picker.
  List<MihonSourceAdapter> get visibleExtensionSources => extensionSources
      .where(
        (s) => s.id == _primarySourceId || s.service.isLanguageEnabled(s.lang),
      )
      .toList();

  /// Notifies listeners that extension visibility filters (such as Enabled
  /// Languages) changed without altering the registered adapter set.
  void notifyExtensionFilterChanged() {
    if (!_disposed) {
      notifyListeners();
    }
  }

  Future<void>? _extensionSyncInFlight;

  /// Awaits any in-flight [registerExtensionSources] reconciliation so cold-start
  /// consumers (like chapter update sweeps) see registered `mihon_*` adapters.
  Future<void> waitForExtensionSync() =>
      _extensionSyncInFlight ?? Future<void>.value();

  /// Updates registered community extensions from [MihonExtensionService].
  ///
  /// Reconciles existing adapters by [MihonSourceAdapter.id] in place so
  /// cached headers, Cloudflare solve state, and `supportsLatest` flags are
  /// preserved across resyncs.
  Future<void> registerExtensionSources(List<MihonSourceAdapter> adapters) {
    final future = _registerExtensionSourcesImpl(adapters);
    _extensionSyncInFlight = future;
    return future.whenComplete(() {
      if (identical(_extensionSyncInFlight, future)) {
        _extensionSyncInFlight = null;
      }
    });
  }

  Future<void> _registerExtensionSourcesImpl(
    List<MihonSourceAdapter> adapters,
  ) async {
    final existingById = <String, MihonSourceAdapter>{
      for (final s in extensionSources) s.id: s,
    };

    var changed = existingById.length != adapters.length;
    final reconciled = <MihonSourceAdapter>[];
    for (final incoming in adapters) {
      final existing = existingById[incoming.id];
      if (existing != null) {
        if (existing.sourceName != incoming.sourceName ||
            existing.baseUrl != incoming.baseUrl ||
            existing.lang != incoming.lang) {
          existing.updateMetadata(
            sourceName: incoming.sourceName,
            baseUrl: incoming.baseUrl,
            lang: incoming.lang,
          );
          changed = true;
        }
        reconciled.add(existing);
      } else {
        reconciled.add(incoming);
        changed = true;
      }
    }

    if (!changed) {
      final currentIds = extensionSources.map((s) => s.id).toList();
      final newIds = reconciled.map((s) => s.id).toList();
      if (listEquals(currentIds, newIds)) {
        return;
      }
    }

    sources.removeWhere((s) => s is MihonSourceAdapter);
    sources.addAll(reconciled);
    for (final adapter in reconciled) {
      final persisted = _persistedGenresBySource[adapter.id];
      if (persisted != null && persisted.isNotEmpty) {
        adapter.seedKnownGenres(persisted);
      }
    }

    final previousPrimary = _primarySourceId;
    if (!sources.any((s) => s.id == _primarySourceId)) {
      _primarySourceId =
          sources.isNotEmpty ? sources.first.id : LocalSource.sourceId;
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(primarySourcePreferenceKey, _primarySourceId);
      } catch (_) {}
    } else {
      try {
        final prefs = await SharedPreferences.getInstance();
        final saved = prefs.getString(primarySourcePreferenceKey);
        if (saved != null && sources.any((s) => s.id == saved)) {
          _primarySourceId = saved;
        }
      } catch (_) {}
    }

    if (_primarySourceId != previousPrimary) {
      _homeGeneration++;
      _restoreSnapshot(_primarySourceId);
    }
    notifyListeners();
  }
  late final Future<void> _sourcePreferenceReady;
  String _primarySourceId = LocalSource.sourceId;

  /// Bumped on every [notifyListeners] - the single invalidation signal for
  /// the memoized views below. Every feed landing, preference edit and
  /// source switch already ends in a notification, so a cached view can
  /// never go stale.
  int _revision = 0;

  @override
  void notifyListeners() {
    _revision++;
    super.notifyListeners();
  }

  int _orderedSourcesCacheRevision = -1;
  List<ChapterSource> _orderedSourcesCache = const [];
  int _visibleOrderedSourcesCacheRevision = -1;
  List<ChapterSource> _visibleOrderedSourcesCache = const [];
  int _homeViewRevision = -1;
  List<SourceEntry> _homeTrendingView = const [];
  List<SourceEntry> _homeNewReleasesView = const [];
  List<SourceEntry> _homeRecommendedView = const [];
  List<SourceEntry> _homeRecentlyAddedView = const [];

  String get primarySourceId => _primarySourceId;

  ChapterSource get primarySource =>
      sourceFor(_primarySourceId) ?? sources.first;

  List<ChapterSource> get orderedSources {
    if (_orderedSourcesCacheRevision != _revision) {
      final primary = primarySource;
      _orderedSourcesCache = List.unmodifiable([
        primary,
        for (final source in sources)
          if (source.id != primary.id) source,
      ]);
      _orderedSourcesCacheRevision = _revision;
    }
    return _orderedSourcesCache;
  }

  /// Like [orderedSources], but hides extension sources whose language is
  /// filtered out by Enabled Languages (while always preserving
  /// [primarySource] and non-extension sources).
  List<ChapterSource> get visibleOrderedSources {
    if (_visibleOrderedSourcesCacheRevision != _revision) {
      final primary = primarySource;
      _visibleOrderedSourcesCache = List.unmodifiable([
        primary,
        for (final source in sources)
          if (source.id != primary.id &&
              (source is! MihonSourceAdapter ||
                  source.service.isLanguageEnabled(source.lang)))
            source,
      ]);
      _visibleOrderedSourcesCacheRevision = _revision;
    }
    return _visibleOrderedSourcesCache;
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _metadataService.removeListener(_onMetadataUpdated);
    super.dispose();
  }

  void _onMetadataUpdated() {
    if (_disposed) return;
    final prefs = _mangaPrefs;
    if (prefs == null ||
        (prefs.hiddenTypes.isEmpty &&
            prefs.hiddenGenres.isEmpty &&
            prefs.showNsfw)) {
      return;
    }
    if (_homeTrending.isEmpty &&
        _homeNewReleases.isEmpty &&
        _homeRecommended.isEmpty &&
        _homeRecentlyAdded.isEmpty &&
        _unifiedResults.isEmpty) {
      return;
    }
    notifyListeners();
  }

  /// Whether [sourceId] belongs to an installed extension flagged as NSFW.
  bool isSourceNsfw(String sourceId) {
    if (!sourceId.startsWith('mihon_')) return false;
    final cleanId = sourceId.substring(6);
    for (final ext in MihonExtensionService.instance.installed) {
      if (!ext.isNsfw) continue;
      for (final s in ext.sources) {
        if (s.id == cleanId) return true;
      }
    }
    return false;
  }

  /// Explicit registration of a resolved fallback source. [fromBuild]
  /// defers the notification by one microtask: [sourceFor] is called from
  /// widget build methods, where a synchronous notifyListeners() would be
  /// a "setState during build" error. Previously the list was mutated
  /// during build with no notification at all, leaving derived caches
  /// invalidated but widgets stale.
  void registerSource(ChapterSource source, {bool fromBuild = false}) {
    if (sources.any((s) => s.id == source.id)) return;
    sources.add(source);
    _revision++;
    if (fromBuild) {
      Future.microtask(() {
        if (!_disposed) notifyListeners();
      });
    } else if (!_disposed) {
      notifyListeners();
    }
  }

  /// Resolves a source by id, backfilling an installed-but-not-registered
  /// community extension on demand so community bookmarks still open.
  ChapterSource? sourceFor(String id, {List<MihonExtension>? installedList}) {
    for (final source in sources) {
      if (source.id == id) return source;
    }
    // Resolve an installed-but-not-registered community source on demand.
    if (id.startsWith('mihon_')) {
      final cleanId = id.substring(6);
      final installed = installedList ?? MihonExtensionService.instance.installed;
      for (final ext in installed) {
        for (final s in ext.sources) {
          if (s.id == cleanId) {
            final adapter = MihonSourceAdapter(
              sourceId: s.id,
              sourceName: s.name,
              baseUrl: s.baseUrl,
              lang: s.lang,
              service: MihonExtensionService.instance,
            );
            if (MihonExtensionService.instance.isSourceEnabled(s.id)) {
              registerSource(adapter, fromBuild: true);
            }
            return adapter;
          }
        }
      }
    }
    return null;
  }

  Future<void> loadPrimarySource() => _sourcePreferenceReady;

  Future<void> _readPrimarySource() async {
    final prefs = await SharedPreferences.getInstance();
    final stored = prefs.getString(primarySourcePreferenceKey);
    if (stored != null && sourceFor(stored) != null) {
      _primarySourceId = stored;
    } else if (sources.isNotEmpty) {
      _primarySourceId = sources.first.id;
    } else {
      _primarySourceId = LocalSource.sourceId;
    }

    await _hydratePersistedSourceGenres(prefs);
    await _hydrateSnapshots();

    notifyListeners();
  }

  Future<void> _hydratePersistedSourceGenres(SharedPreferences prefs) async {
    try {
      final raw = prefs.getString(sourceGenresCacheKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        final sid = entry.key.toString();
        final list = entry.value;
        if (sid.isEmpty || list is! List) continue;
        final genres = [
          for (final item in list)
            if (item != null && item.toString().trim().isNotEmpty)
              item.toString().trim(),
        ];
        if (genres.isNotEmpty) {
          _persistedGenresBySource[sid] = genres;
        }
      }
      for (final adapter in extensionSources) {
        final persisted = _persistedGenresBySource[adapter.id];
        if (persisted != null && persisted.isNotEmpty) {
          adapter.seedKnownGenres(persisted);
        }
      }
    } catch (_) {}
  }

  Future<void> _persistSourceGenres() async {
    try {
      var changed = false;
      for (final adapter in extensionSources) {
        final genres = adapter.knownGenres;
        if (genres.isEmpty) continue;
        final existing = _persistedGenresBySource[adapter.id];
        if (existing == null || !listEquals(existing, genres)) {
          _persistedGenresBySource[adapter.id] = List<String>.of(genres);
          changed = true;
        }
      }
      if (!changed || _persistedGenresBySource.isEmpty) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        sourceGenresCacheKey,
        jsonEncode(_persistedGenresBySource),
      );
    } catch (_) {}
  }

  /// Loads the persisted rail snapshots and paints the primary source's one
  /// immediately, so the first Home build already has covers.
  Future<void> _hydrateSnapshots() async {
    try {
      final stored = await _snapshotStore.load();
      _snapshotsBySource.addAll(stored);
    } catch (_) {
      // A snapshot is an optimization; boot must never depend on it.
    }
    if (_homeTrending.isNotEmpty) return;
    final snapshot = _snapshotsBySource[_primarySourceId];
    if (snapshot == null) return;
    _homeTrending = snapshot.trending;
    _homeNewReleases = snapshot.newReleases;
    _homeRecommended = snapshot.recommended;
    _homeRecentlyAdded = snapshot.recentlyAdded;
    _revision++;
  }

  Future<void> setPrimarySource(String id) async {
    await _sourcePreferenceReady;
    if (sourceFor(id) == null || id == _primarySourceId) return;

    // Remember what the outgoing source painted before clearing, so switching
    // back later is a synchronous repaint instead of a skeleton.
    _rememberCurrentSnapshot();

    _primarySourceId = id;
    _revision++;
    // Home sections belong to the previous source and cannot be relabeled.
    // The bump also invalidates any section fetch still in flight for it.
    _homeGeneration++;
    _restoreSnapshot(id);
    _error = null;
    _refreshingInBackground = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(primarySourcePreferenceKey, id);
    notifyListeners();
  }

  /// Caches the rails currently on screen under the *outgoing* source id.
  void _rememberCurrentSnapshot() {
    final snapshot = KomaSourceSnapshot(
      trending: _homeTrending,
      newReleases: _homeNewReleases,
      recommended: _homeRecommended,
      recentlyAdded: _homeRecentlyAdded,
      savedAt: DateTime.now(),
    );
    if (snapshot.isEmpty) return;
    _snapshotsBySource[_primarySourceId] = snapshot;
    unawaited(_snapshotStore.saveSource(_primarySourceId, snapshot));
  }

  /// Paints [sourceId]'s cached rails, or clears Home when there is none.
  void _restoreSnapshot(String sourceId) {
    final snapshot = _snapshotsBySource[sourceId];
    _homeTrending = snapshot?.trending ?? const [];
    _homeNewReleases = snapshot?.newReleases ?? const [];
    _homeRecommended = snapshot?.recommended ?? const [];
    _homeRecentlyAdded = snapshot?.recentlyAdded ?? const [];
  }

  List<SourceEntry> _homeTrending = [];
  List<SourceEntry> _homeNewReleases = [];
  List<SourceEntry> _homeRecommended = [];
  List<SourceEntry> _homeRecentlyAdded = [];

  bool _loading = false;
  String? _error;

  /// True while a revalidation is running behind already-painted cards.
  /// Drives the Home switcher's Syncing caption without blanking the feed.
  bool _refreshingInBackground = false;

  /// Bumped on every [loadHome] call and source switch so an in-flight
  /// section fetch for a superseded source can never write stale results.
  int _homeGeneration = 0;

  List<SourceEntry> get homeTrending {
    _ensureHomeViews();
    return _homeTrendingView;
  }

  List<SourceEntry> get homeNewReleases {
    _ensureHomeViews();
    return _homeNewReleasesView;
  }

  List<SourceEntry> get homeRecommended {
    _ensureHomeViews();
    return _homeRecommendedView;
  }

  List<SourceEntry> get homeRecentlyAdded {
    _ensureHomeViews();
    return _homeRecentlyAddedView;
  }

  /// The preference-filtered views of the home feeds, memoized per revision.
  ///
  /// The filter pass copies the list, so doing it on every access put four
  /// filter+copy passes in EVERY build of the home screen (and of the
  /// search screen, which reads two of them).
  void _ensureHomeViews() {
    if (_homeViewRevision == _revision) return;
    _homeTrendingView = _filteredView(_homeTrending);
    _homeNewReleasesView = _filteredView(_homeNewReleases);
    _homeRecommendedView = _filteredView(_homeRecommended);
    _homeRecentlyAddedView = _filteredView(_homeRecentlyAdded);
    _homeViewRevision = _revision;
  }

  List<SourceEntry> _filteredView(List<SourceEntry> raw) =>
      List.unmodifiable(_applyMangaPrefs(raw));

  bool get loading => _loading;
  bool get refreshingInBackground => _refreshingInBackground;
  String? get error => _error;

  /// Pure preference pass over a cached list. Raw caches stay untouched so
  /// a preference edit only needs [notifyMangaPreferencesChanged] to
  /// re-emit - no refetch. Null store or default prefs short-circuits.
  List<SourceEntry> _applyMangaPrefs(List<SourceEntry> items) {
    final prefs = _mangaPrefs;
    if (prefs == null ||
        (prefs.hiddenTypes.isEmpty &&
            prefs.hiddenGenres.isEmpty &&
            prefs.showNsfw)) {
      return items;
    }
    return [
      for (final entry in items)
        if (isEntryVisible(
          entry,
          hiddenTypes: prefs.hiddenTypes,
          hiddenGenres: prefs.hiddenGenres,
          showNsfw: prefs.showNsfw,
          sourceIsNsfw: isSourceNsfw(entry.sourceId),
        ))
          entry,
    ];
  }

  /// Passes through query parameters for [sourceId]. Client-side preference
  /// filtering runs uniformly via [_applyMangaPrefs] across all sources.
  Map<String, dynamic> preferenceExtraParamsFor(
    String sourceId, {
    Map<String, dynamic> existing = const {},
  }) =>
      existing;

  /// Triggers a batched AniList lookup for entries whose format or genres
  /// cannot yet be verified locally when Manga Preferences are active.
  void _prefetchUntaggedForPreferences(
    List<SourceEntry> entries, {
    int? limit,
  }) {
    final prefs = _mangaPrefs;
    if (prefs == null ||
        (prefs.hiddenTypes.isEmpty && prefs.hiddenGenres.isEmpty) ||
        entries.isEmpty) {
      return;
    }
    final needMeta = <SourceEntry>[];
    for (final e in entries) {
      if (limit != null && needMeta.length >= limit) break;
      final cached = _metadataService.getFilterMetadataForEntry(e);
      if (cached != null && (cached.id > 0 || cached.format.isNotEmpty)) {
        // Cached rows saved before AniList tag support still need a 1-shot
        // `id_in` batch refresh so hidden adaptive tags (Isekai, Murim,
        // Martial Arts, Shounen, etc.) filter them accurately.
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
        _metadataService.prefetchForPreferences(
          needMeta,
          limit: limit,
          requireTags: prefs.hiddenGenres.isNotEmpty,
          sourceResolver: sourceFor,
        ),
      );
    }
  }

  /// Standard AniList/manga genre vocabulary so Manga Preferences always
  /// exposes genre toggles even when no remote extensions have populated
  /// cached entries yet.
  static const List<String> defaultPreferenceGenres = [
    'Action',
    'Adventure',
    "Boys' Love",
    'Comedy',
    'Drama',
    'Ecchi',
    'Fantasy',
    "Girls' Love",
    'Hentai',
    'Historical',
    'Horror',
    'Isekai',
    'Josei',
    'Mahou Shoujo',
    'Martial Arts',
    'Mecha',
    'Music',
    'Mystery',
    'Psychological',
    'Romance',
    'School',
    'Sci-Fi',
    'Seinen',
    'Shoujo',
    'Shounen',
    'Slice of Life',
    'Sports',
    'Supernatural',
    'Thriller',
  ];

  bool _loadingSourceGenres = false;

  /// True while [warmSourceGenreTags] is fetching filter vocabularies from
  /// installed community extensions.
  bool get loadingSourceGenres => _loadingSourceGenres;

  /// Fetches native genre/tag filter vocabularies from installed extensions
  /// (bounded timeout, lazy-load retry, disk persistence, non-throwing) so
  /// Comic Preferences reliably adapts to each source's real tag list.
  Future<void> warmSourceGenreTags({
    bool forceRefresh = false,
    Iterable<String>? sourceIds,
  }) async {
    await _sourcePreferenceReady;
    await waitForExtensionSync();
    if (_disposed) return;

    final targets = [
      for (final adapter in visibleExtensionSources)
        if (sourceIds == null || sourceIds.contains(adapter.id)) adapter,
    ];
    if (targets.isEmpty) return;

    // Seed any persisted tags immediately before deciding what still needs a
    // native MethodChannel fetch.
    for (final adapter in targets) {
      final persisted = _persistedGenresBySource[adapter.id];
      if (persisted != null && persisted.isNotEmpty) {
        adapter.seedKnownGenres(persisted);
      }
    }

    final needFetch = forceRefresh
        ? targets
        : [
            for (final adapter in targets)
              if (adapter.knownGenres.isEmpty) adapter,
          ];
    if (needFetch.isEmpty) {
      await _persistSourceGenres();
      if (!_disposed) notifyListeners();
      return;
    }

    _loadingSourceGenres = true;
    if (!_disposed) notifyListeners();
    try {
      await Future.wait([
        for (final adapter in needFetch)
          adapter.loadKnownGenres(forceRefresh: forceRefresh),
      ]);
      await _persistSourceGenres();
    } finally {
      _loadingSourceGenres = false;
      if (!_disposed) notifyListeners();
    }
  }

  /// Cached entries currently known for [sourceId] across live feeds, search
  /// results, and persisted feed snapshots.
  Iterable<SourceEntry> _cachedEntriesForSource(String sourceId) sync* {
    for (final entry in _homeTrending) {
      if (entry.sourceId == sourceId) yield entry;
    }
    for (final entry in _homeNewReleases) {
      if (entry.sourceId == sourceId) yield entry;
    }
    for (final entry in _homeRecommended) {
      if (entry.sourceId == sourceId) yield entry;
    }
    for (final entry in _homeRecentlyAdded) {
      if (entry.sourceId == sourceId) yield entry;
    }
    for (final entry in _unifiedResults) {
      if (entry.sourceId == sourceId) yield entry;
    }
    final snap = _snapshotsBySource[sourceId];
    if (snap != null) {
      for (final entry in snap.trending) {
        if (entry.sourceId == sourceId) yield entry;
      }
      for (final entry in snap.newReleases) {
        if (entry.sourceId == sourceId) yield entry;
      }
      for (final entry in snap.recommended) {
        if (entry.sourceId == sourceId) yield entry;
      }
      for (final entry in snap.recentlyAdded) {
        if (entry.sourceId == sourceId) yield entry;
      }
    }
  }

  /// Source-specific genre tags discovered for [sourceId] from its native
  /// [ChapterSource.knownGenres] plus genres seen on its cached entries.
  List<String> genreTagsForSource(String sourceId) {
    final byKey = <String, String>{};
    void absorbRaw(String raw) {
      for (final part in splitGenreTags(raw)) {
        final label = part.trim();
        if (label.isEmpty) continue;
        final key = MangaPreferencesStore.normalizeGenreKey(label);
        if (key.isEmpty) continue;
        byKey.putIfAbsent(key, () => label);
      }
    }

    final source = sourceFor(sourceId);
    if (source != null) {
      for (final genre in source.knownGenres) {
        absorbRaw(genre);
      }
    }
    for (final entry in _cachedEntriesForSource(sourceId)) {
      for (final genre in entry.genres) {
        absorbRaw(genre);
      }
    }
    return byKey.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  /// Visible sources that currently contribute genre tags (native filter tags
  /// or seen entry tags), ordered with [primarySource] first.
  List<ChapterSource> get genreTagSources {
    final out = <ChapterSource>[];
    for (final source in visibleOrderedSources) {
      if (genreTagsForSource(source.id).isNotEmpty) {
        out.add(source);
      }
    }
    return List.unmodifiable(out);
  }

  /// True when at least one visible source exposes native [ChapterSource.knownGenres]
  /// (e.g. Mihon extension filter tags), allowing Comic Preferences to adapt
  /// directly to source-published tags rather than the static default list.
  bool get hasSourceNativeGenres =>
      visibleOrderedSources.any((s) => s.knownGenres.isNotEmpty);

  /// Adaptive genre vocabulary for Comic Preferences.
  ///
  /// - When [sourceId] is given, returns that source's discovered tags (falling
  ///   back to [defaultPreferenceGenres] only when that source reports none).
  /// - When [sourceId] is null ("All sources") and installed sources expose
  ///   native [ChapterSource.knownGenres], returns the deduplicated union of
  ///   those sources' tags plus genres seen across cached entries.
  /// - Otherwise (e.g. only LocalSource or extensions with no genre filters),
  ///   unions [defaultPreferenceGenres] with any genres seen on cached entries.
  List<String> preferenceGenresForSource(String? sourceId) {
    if (sourceId != null && sourceId.isNotEmpty) {
      final tags = genreTagsForSource(sourceId);
      if (tags.isNotEmpty) return tags;
      return List<String>.from(defaultPreferenceGenres)
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    }

    final byKey = <String, String>{};
    void absorbRaw(String raw) {
      for (final part in splitGenreTags(raw)) {
        final label = part.trim();
        if (label.isEmpty) continue;
        final key = MangaPreferencesStore.normalizeGenreKey(label);
        if (key.isEmpty) continue;
        byKey.putIfAbsent(key, () => label);
      }
    }

    final activeSources = visibleOrderedSources;
    final useSourceNative = activeSources.any((s) => s.knownGenres.isNotEmpty);

    if (useSourceNative) {
      for (final source in activeSources) {
        for (final genre in source.knownGenres) {
          absorbRaw(genre);
        }
      }
    } else {
      for (final genre in defaultPreferenceGenres) {
        absorbRaw(genre);
      }
      for (final source in orderedSources) {
        for (final genre in source.knownGenres) {
          absorbRaw(genre);
        }
      }
    }

    for (final entry in [
      ..._homeTrending,
      ..._homeNewReleases,
      ..._homeRecommended,
      ..._homeRecentlyAdded,
      ..._unifiedResults,
    ]) {
      for (final genre in entry.genres) {
        absorbRaw(genre);
      }
    }
    for (final source in activeSources) {
      final snap = _snapshotsBySource[source.id];
      if (snap == null) continue;
      for (final entry in [
        ...snap.trending,
        ...snap.newReleases,
        ...snap.recommended,
        ...snap.recentlyAdded,
      ]) {
        for (final genre in entry.genres) {
          absorbRaw(genre);
        }
      }
    }

    if (byKey.isEmpty) {
      for (final genre in defaultPreferenceGenres) {
        absorbRaw(genre);
      }
    }

    return byKey.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  /// Vocabulary for the Manga Preferences genre chips across all active sources.
  /// Deduped by normalized key with the first contributor's spelling winning, so
  /// 'Sci-Fi' and 'Sci Fi' collapse into one chip.
  List<String> get preferenceGenres => preferenceGenresForSource(null);

  /// Call after [mangaPreferences] changes so every filtered getter
  /// re-emits against the raw cached data and enriches untagged entries.
  void notifyMangaPreferencesChanged() {
    _prefetchUntaggedForPreferences([
      ..._homeTrending,
      ..._homeNewReleases,
      ..._homeRecommended,
      ..._homeRecentlyAdded,
    ], limit: 120);
    notifyListeners();
  }

  /// Best-effort refresh of only the Recommended rail. Heals the cold-start
  /// race where [loadHome] raced Firestore and stored `[]` because
  /// `bookmarks` were still `[]`. Generation-guarded so a source switch
  /// still discards stale results.
  Future<void> refreshRecommended(List<Bookmark> bookmarks) async {
    final generation = _homeGeneration;
    await _loadRecommended(bookmarks, generation, null);
  }

  // ------------------------------------------------------------------- home

  /// Load the primary source's Home sections: trending (required), latest
  /// updates, recently added and library-driven picks (both best-effort).
  ///
  /// The four fetches run in parallel. Trending drives [loading]/[error]
  /// exactly as before; the secondary sections land independently and only
  /// when their own fetch succeeded - a dead feed never fails Home.
  /// Load the primary source's Home sections: trending (required), latest
  /// updates, recently added and library-driven picks (both best-effort).
  ///
  /// Trending is issued first so it claims slot #1 in the politeness queue;
  /// the three secondary rails start behind it (two on the background lane)
  /// and land independently. When a snapshot is already on screen the load is
  /// a revalidation: the cards stay up and only the Syncing caption reports
  /// progress.
  Future<void> loadHome({List<Bookmark> bookmarks = const []}) async {
    await _sourcePreferenceReady;
    final generation = ++_homeGeneration;
    final hasCached = _homeTrending.isNotEmpty;
    _loading = !hasCached;
    _refreshingInBackground = hasCached;
    _error = null;
    notifyListeners();

    final source = primarySource;
    final discoverParams = preferenceExtraParamsFor(source.id);
    final maxPages = (_mangaPrefs != null && !_mangaPrefs.isDefault) ? 4 : 3;

    // One completion counter for all four rails: the Syncing caption must
    // outlive the last secondary fetch, not just Trending.
    var pendingRails = 4;
    void railDone() {
      if (pendingRails > 0) pendingRails--;
      if (pendingRails > 0 || generation != _homeGeneration) return;
      _loading = false;
      _refreshingInBackground = false;
      notifyListeners();
    }

    // Creating this future is what claims slot #1: `discover` enqueues its
    // request synchronously, so starting the secondaries first would put
    // Trending behind them in the politeness queue.
    final firstTrending = source.discover(
      page: 1,
      feed: SourceFeed.trending,
      extraParams: discoverParams,
    );
    unawaited(_loadNewReleases(source, generation, railDone, bookmarks: bookmarks));
    unawaited(runWithScrapePriority(
      ScrapePriority.background,
      () => _loadRecentlyAdded(source, generation, railDone),
    ));
    unawaited(runWithScrapePriority(
      ScrapePriority.background,
      () => _loadRecommended(
        bookmarks,
        generation,
        railDone,
        firstTrending: firstTrending,
      ),
    ));

    try {
      final entries = <SourceEntry>[];
      var pageNum = 1;
      var page = await firstTrending;
      while (true) {
        if (generation != _homeGeneration) return;
        entries.addAll(page.entries);
        pageNum++;
        if (!page.hasMore || pageNum > maxPages) break;
        if (_applyMangaPrefs(entries).length >= 16) break;
        page = await source.discover(
          page: pageNum,
          feed: SourceFeed.trending,
          extraParams: discoverParams,
        );
      }
      // A newer load (source switch or refresh) superseded this one.
      if (generation != _homeGeneration) return;
      if (entries.isEmpty) {
        final reason = source.lastError;
        _error = reason != null
            ? 'Could not load ${source.name}: $reason'
            : 'No titles found from ${source.name}.';
        // A failed revalidation keeps the snapshot on screen; only a cold
        // Home falls back to the empty state.
        if (!hasCached) _homeTrending = const [];
      } else {
        _homeTrending = entries;
        if (_homeRecommended.isEmpty) {
          final fallback = _fallbackRecommended(bookmarks);
          if (fallback.isNotEmpty) {
            _homeRecommended = fallback;
          }
        }
        _prefetchUntaggedForPreferences(_homeTrending);
        unawaited(_metadataService
            .prefetch(_homeTrending.take(12).toList()));
        _persistSnapshot(source.id, generation);
      }
    } catch (catalogError) {
      if (generation != _homeGeneration) return;
      _error =
          'Could not load ${source.name}: '
          '${catalogError.toString().replaceFirst('Exception: ', '')}';
    } finally {
      railDone();
    }
  }

  /// Stores the rails currently painted for [sourceId] so the next cold boot
  /// or source switch can paint them on frame 0.
  void _persistSnapshot(String sourceId, int generation) {
    if (generation != _homeGeneration) return;
    final snapshot = KomaSourceSnapshot(
      trending: _homeTrending,
      newReleases: _homeNewReleases,
      recommended: _homeRecommended,
      recentlyAdded: _homeRecentlyAdded,
      savedAt: DateTime.now(),
    );
    if (snapshot.isEmpty) return;
    _snapshotsBySource[sourceId] = snapshot;
    unawaited(_snapshotStore.saveSource(sourceId, snapshot));
  }

  Future<void> _loadNewReleases(
    ChapterSource source,
    int generation,
    VoidCallback? onDone, {
    List<Bookmark> bookmarks = const [],
  }) async {
    try {
      final discoverParams = preferenceExtraParamsFor(source.id);
      final maxPages = (_mangaPrefs != null && !_mangaPrefs.isDefault) ? 4 : 3;
      final entries = <SourceEntry>[];
      var pageNum = 1;
      var hasMore = true;
      while (hasMore && pageNum <= maxPages) {
        final page = await source.discover(
          page: pageNum,
          feed: SourceFeed.latest,
          extraParams: discoverParams,
        );
        if (generation != _homeGeneration) return;
        entries.addAll(page.entries);
        hasMore = page.hasMore;
        pageNum++;
        if (_applyMangaPrefs(entries).length >= 16) break;
      }
      if (generation != _homeGeneration) return;
      _homeNewReleases = entries;
      // Score recommendations from the local Popular + Latest pool in memory
      // once Latest arrives without making extra network calls.
      if (bookmarks.isNotEmpty &&
          (_homeTrending.isNotEmpty || entries.isNotEmpty)) {
        final pool = [..._homeTrending, ...entries];
        final rescored = await buildRecommendations(
          bookmarks,
          candidatePool: pool,
        );
        if (generation != _homeGeneration) return;
        if (rescored.isNotEmpty) {
          _homeRecommended = rescored;
        }
      }
      notifyListeners();
      _prefetchUntaggedForPreferences(_homeNewReleases);
      unawaited(_metadataService.prefetch(_homeNewReleases.take(6).toList()));
      _persistSnapshot(source.id, generation);
    } catch (_) {
      // Best-effort: a dead feed just leaves its section as-is.
    } finally {
      onDone?.call();
    }
  }

  Future<void> _loadRecentlyAdded(
    ChapterSource source,
    int generation,
    VoidCallback? onDone,
  ) async {
    try {
      final discoverParams = preferenceExtraParamsFor(source.id);
      final maxPages = (_mangaPrefs != null && !_mangaPrefs.isDefault) ? 4 : 3;
      final entries = <SourceEntry>[];
      var pageNum = 1;
      var hasMore = true;
      while (hasMore && pageNum <= maxPages) {
        final page = await source.discover(
          page: pageNum,
          feed: SourceFeed.recentlyAdded,
          extraParams: discoverParams,
        );
        if (generation != _homeGeneration) return;
        entries.addAll(page.entries);
        hasMore = page.hasMore;
        pageNum++;
        if (_applyMangaPrefs(entries).length >= 16) break;
      }
      if (generation != _homeGeneration) return;
      _homeRecentlyAdded = entries;
      notifyListeners();
      _prefetchUntaggedForPreferences(_homeRecentlyAdded);
      unawaited(_metadataService.prefetch(_homeRecentlyAdded.take(6).toList()));
      _persistSnapshot(source.id, generation);
    } catch (_) {
      // Best-effort: a dead feed just leaves its section as-is.
    } finally {
      onDone?.call();
    }
  }

  Future<void> _loadRecommended(
    List<Bookmark> bookmarks,
    int generation,
    VoidCallback? onDone, {
    Future<SourceFeedPage>? firstTrending,
  }) async {
    try {
      List<SourceEntry>? sharedPool;
      if (firstTrending != null) {
        try {
          final firstPage = await firstTrending;
          if (generation != _homeGeneration) return;
          sharedPool = [...firstPage.entries, ..._homeNewReleases];
        } catch (_) {}
      }
      var entries = await buildRecommendations(
        bookmarks,
        candidatePool: sharedPool,
      ).timeout(
        const Duration(seconds: 14),
        onTimeout: () => throw TimeoutException('recommendations timed out'),
      );
      if (generation != _homeGeneration) return;
      if (entries.isEmpty) {
        entries = _fallbackRecommended(bookmarks);
      }
      _homeRecommended = entries;
      notifyListeners();
      _prefetchUntaggedForPreferences(_homeRecommended);
      unawaited(_metadataService.prefetch(_homeRecommended.take(6).toList()));
      _persistSnapshot(primarySource.id, generation);
    } catch (_) {
      if (generation != _homeGeneration) return;
      final fallback = _fallbackRecommended(bookmarks);
      if (fallback.isNotEmpty) {
        _homeRecommended = fallback;
        notifyListeners();
      }
    } finally {
      onDone?.call();
    }
  }

  List<SourceEntry> _fallbackRecommended(List<Bookmark> bookmarks) {
    final savedPairs = {
      for (final e in [
        for (final b in bookmarks) ?sourceEntryFromBookmark(b)
      ])
        '${e.sourceId}:${e.key}'
    };
    final savedNormTitles = {
      for (final b in bookmarks)
        if (normalizeTitleForMatch(b.title).isNotEmpty)
          normalizeTitleForMatch(b.title),
    };
    final seen = <String>{};
    final picks = <SourceEntry>[];
    for (final entry in _homeTrending) {
      final pair = '${entry.sourceId}:${entry.key}';
      if (savedPairs.contains(pair)) continue;
      final normTitle = normalizeTitleForMatch(entry.title);
      if (normTitle.isNotEmpty && savedNormTitles.contains(normTitle)) continue;
      if (!seen.add(pair)) continue;
      picks.add(entry);
      if (picks.length >= recommendationLimit) break;
    }
    return picks;
  }

  /// Library-driven picks for the signed-in reader.
  ///
  /// Seeds are the reader's most-common genres (cached AniList metadata and
  /// bookmark snapshots first, then the owning source's details on seed-capable
  /// sources); the primary source then browses or taste-scores titles matching
  /// those seeds. Bookmarked titles never reappear (matched by both source key
  /// and normalized title across sources), duplicates collapse by
  /// `sourceId:key`, and results cap at [recommendationLimit].
  Future<List<SourceEntry>> buildRecommendations(
    List<Bookmark> bookmarks, {
    List<SourceEntry>? candidatePool,
  }) async {
    await _sourcePreferenceReady;
    final savedBookmarks = <(Bookmark, SourceEntry)>[];
    for (final bookmark in bookmarks) {
      final entry = sourceEntryFromBookmark(bookmark);
      if (entry != null) {
        savedBookmarks.add((bookmark, entry));
      }
    }
    if (savedBookmarks.isEmpty) return const [];

    final source = primarySource;
    final genreLists = <List<String>>[];
    final authorLists = <List<String>>[];
    final formatCounts = <String, int>{};

    for (var i = 0; i < savedBookmarks.length; i++) {
      final (bookmark, entry) = savedBookmarks[i];
      final depthWeight =
          1 + (bookmark.completedChapterIds.length ~/ 10).clamp(0, 3);
      final recencyBoost = i < 5 ? 1 : 0;
      final weight = depthWeight + recencyBoost;

      // 0ms synchronous L1/L2 AniList metadata peek (direct key + normalized title).
      final cachedMeta =
          _metadataService.getCached(entry.sourceId, entry.key) ??
              _metadataService.getCachedForEntry(entry);

      List<String> genres = entry.genres.isNotEmpty
          ? entry.genres
          : (cachedMeta?.genres ?? const <String>[]);
      List<String> authors = entry.authors.isNotEmpty
          ? entry.authors
          : (cachedMeta?.authors ?? const <String>[]);
      String? format = entry.format ??
          (cachedMeta != null && cachedMeta.format.isNotEmpty
              ? cachedMeta.format.toLowerCase()
              : null);

      final prefs = _mangaPrefs;
      List<String> filteredGenres = genres;
      if (prefs != null && prefs.hiddenGenres.isNotEmpty) {
        final expandedHidden = expandHiddenGenreKeys(prefs.hiddenGenres);
        filteredGenres = [
          for (final g in genres)
            if (!expandedHidden
                .contains(MangaPreferencesStore.normalizeGenreKey(g)))
              g,
        ];
      }
      if (format != null &&
          prefs != null &&
          prefs.hiddenTypes.contains(format)) {
        continue;
      }
      for (var w = 0; w < weight; w++) {
        if (filteredGenres.isNotEmpty) genreLists.add(filteredGenres);
        if (authors.isNotEmpty) authorLists.add(authors);
      }
      if (format != null) {
        formatCounts[format] = (formatCounts[format] ?? 0) + weight;
      }
    }

    final seeds = topGenres(genreLists);
    final seedKeys = {
      for (final s in seeds) MangaPreferencesStore.normalizeGenreKey(s),
    };
    final allGenreKeys = {
      for (final list in genreLists)
        for (final g in list) MangaPreferencesStore.normalizeGenreKey(g),
    };

    String? dominantFormat;
    if (formatCounts.isNotEmpty) {
      final total = formatCounts.values.fold<int>(0, (a, b) => a + b);
      final top =
          formatCounts.entries.reduce((a, b) => a.value > b.value ? a : b);
      if (top.value / total >= 0.6) dominantFormat = top.key;
    }

    final List<SourceEntry> rawResults;
    if (candidatePool != null && candidatePool.isNotEmpty) {
      rawResults = candidatePool;
    } else if (_homeTrending.isNotEmpty || _homeNewReleases.isNotEmpty) {
      rawResults = [..._homeTrending, ..._homeNewReleases];
    } else {
      rawResults = (await source.discover(
        page: 1,
        feed: SourceFeed.trending,
        extraParams: preferenceExtraParamsFor(source.id),
      ))
          .entries;
    }

    final savedPairs = {
      for (final (_, e) in savedBookmarks) '${e.sourceId}:${e.key}',
    };
    final savedNormTitles = {
      for (final (b, e) in savedBookmarks) ...[
        if (normalizeTitleForMatch(b.title).isNotEmpty)
          normalizeTitleForMatch(b.title),
        if (normalizeTitleForMatch(e.title).isNotEmpty)
          normalizeTitleForMatch(e.title),
      ],
    };
    final authorSet = {
      for (final list in authorLists)
        for (final a in list) a.trim().toLowerCase(),
    };
    final seen = <String>{};
    final scored = <(SourceEntry, int)>[];
    for (final entry in rawResults) {
      final pair = '${entry.sourceId}:${entry.key}';
      if (savedPairs.contains(pair)) continue;
      final normTitle = normalizeTitleForMatch(entry.title);
      if (normTitle.isNotEmpty && savedNormTitles.contains(normTitle)) continue;
      if (!seen.add(pair)) continue;

      final candidateMeta = _metadataService.getCachedForEntry(entry);
      final candidateGenres = entry.genres.isNotEmpty
          ? entry.genres
          : (candidateMeta?.genres ?? const <String>[]);
      final candidateAuthors = entry.authors.isNotEmpty
          ? entry.authors
          : (candidateMeta?.authors ?? const <String>[]);
      final candidateFormat = entry.format ??
          (candidateMeta != null && candidateMeta.format.isNotEmpty
              ? candidateMeta.format.toLowerCase()
              : null);

      var score = 0;
      for (final g in candidateGenres) {
        final key = MangaPreferencesStore.normalizeGenreKey(g);
        if (seedKeys.contains(key)) {
          score += 2;
        } else if (allGenreKeys.contains(key)) {
          score += 1;
        }
      }
      if (candidateAuthors
          .any((a) => authorSet.contains(a.trim().toLowerCase()))) {
        score += 3;
      }
      if (dominantFormat != null && candidateFormat == dominantFormat) {
        score += 1;
      }
      scored.add((entry, score));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    final seenGenres = <String>{};
    final diverse = <SourceEntry>[];
    final fallback = <SourceEntry>[];
    for (final (entry, _) in scored) {
      final candidateMeta = _metadataService.getCachedForEntry(entry);
      final genres = entry.genres.isNotEmpty
          ? entry.genres
          : (candidateMeta?.genres ?? const <String>[]);
      final entryGenres = genres
          .map((g) => MangaPreferencesStore.normalizeGenreKey(g))
          .toSet();
      final addsNew = entryGenres.any((g) => !seenGenres.contains(g));
      if (addsNew && diverse.length < 6) {
        diverse.add(entry);
        seenGenres.addAll(entryGenres);
      } else {
        fallback.add(entry);
      }
    }
    final picks = [...diverse, ...fallback].take(recommendationLimit).toList();
    return _applyMangaPrefs(picks);
  }

  static const int recommendationLimit = 12;

  /// How many of the newest bookmarks may trigger a details() enrichment
  /// round trip when their snapshots carry no genres. Bookmarks beyond
  /// the cap still exclude their own keys from the results (and count for
  /// exclusion) - only genre enrichment is capped. Lowered to 8 and
  /// time-boxed to ~4s so the rail never stalls a cold start.
  static const int recommendationEnrichmentCap = 8;

  /// Paginated loader backing a See-All screen. Ranked sections browse the
  /// trending feed, newReleases the latest feed; `recommended` serves the
  /// cached rail on page 1 (building it from [bookmarks] when cold) and
  /// returns empty for deeper pages - recommendations are not paginated.
  /// `recentlyAdded` browses the recently-added feed.
  ///
  /// [SourceFeedPage.hasMore] is the source's own continuation signal and
  /// is passed through untouched: preference filtering shrinks [entries]
  /// but must never end the catalog, or a filter-heavy reader would stop
  /// scrolling mid-list.
  Future<SourceFeedPage> loadSection(
    CatalogSection section,
    int page, {
    List<Bookmark> bookmarks = const [],
  }) async {
    await _sourcePreferenceReady;
    SourceFeedPage buildFilteredPage(SourceFeedPage raw) {
      final pageError = raw.error ??
          (raw.entries.isEmpty ? primarySource.lastError : null);
      if (raw.entries.isEmpty && pageError != null) {
        return SourceFeedPage.failed(pageError);
      }
      _prefetchUntaggedForPreferences(raw.entries);
      final filtered = _applyMangaPrefs(raw.entries);
      return SourceFeedPage(
        entries: filtered,
        hasMore: raw.hasMore,
        error: pageError,
        filteredAll: raw.entries.isNotEmpty && filtered.isEmpty,
        rawEntries: raw.entries,
      );
    }

    switch (section) {
      case CatalogSection.popularWeek:
      case CatalogSection.topMonth:
      case CatalogSection.topRated:
        final result = await primarySource.discover(
          page: page,
          feed: SourceFeed.trending,
          extraParams: preferenceExtraParamsFor(primarySource.id),
        );
        return buildFilteredPage(result);
      case CatalogSection.newReleases:
        final result = await primarySource.discover(
          page: page,
          feed: SourceFeed.latest,
          extraParams: preferenceExtraParamsFor(primarySource.id),
        );
        return buildFilteredPage(result);
      case CatalogSection.recentlyAdded:
        final result = await primarySource.discover(
          page: page,
          feed: SourceFeed.recentlyAdded,
          extraParams: preferenceExtraParamsFor(primarySource.id),
        );
        return buildFilteredPage(result);
      case CatalogSection.recommended:
        if (page > 1) return const SourceFeedPage.empty();
        final picks = _homeRecommended.isNotEmpty
            ? _applyMangaPrefs(_homeRecommended)
            : _applyMangaPrefs(await buildRecommendations(bookmarks));
        return SourceFeedPage(
          // Defensive copy: callers must not mutate the live rail.
          entries: List.unmodifiable(picks),
          hasMore: false,
        );
    }
  }

  // ----------------------------------------------------------------- search

  List<SourceEntry> _unifiedResults = [];
  bool _unifiedSearching = false;

  /// Bumped on every unified search so a slower, older query can never
  /// overwrite the results (or clear the spinner) of a newer one.
  int _unifiedSearchGen = 0;

  List<SourceEntry> get unifiedResults => _applyMangaPrefs(_unifiedResults);
  bool get unifiedSearching => _unifiedSearching;

  /// Reason the last unified search failed, or null. Search surfaces show
  /// this with a Retry instead of a misleading "No results found".
  String? get unifiedError => _unifiedError;
  String? _unifiedError;

  /// Fans the query out to every enabled source in parallel and merges
  /// the hits into one deduped list. Sources fail independently - a dead
  /// source never blanks the results.
  ///
  /// Sources are queried in [orderedSources] order so the primary source's
  /// entry wins [mergeSourceEntries] when titles collide. [scope] limits
  /// which sources are queried.
  Future<void> unifiedSearch(
    String query, {
    Map<String, List<Map<String, dynamic>>>? mihonFilters,
    Set<String>? scope,
  }) async {
    final hasFilters =
        mihonFilters != null && mihonFilters.values.any((l) => l.isNotEmpty);
    if (query.trim().isEmpty && !hasFilters) {
      _unifiedSearchGen++; // invalidate any in-flight query
      _unifiedResults = const [];
      _unifiedError = null;
      _unifiedSearching = false;
      notifyListeners();
      return;
    }
    final gen = ++_unifiedSearchGen;
    _unifiedSearching = true;
    notifyListeners();

    try {
      final page = await searchPage(
        query,
        page: 1,
        mihonFilters: mihonFilters,
        scope: scope,
      );
      if (gen != _unifiedSearchGen) return;
      _unifiedResults = page.entries;
      _unifiedError = page.error;
    } catch (e) {
      if (gen != _unifiedSearchGen) return;
      _unifiedResults = const [];
      _unifiedError = 'Search couldn\'t complete right now. Please retry.';
    } finally {
      if (gen == _unifiedSearchGen) {
        _unifiedSearching = false;
        notifyListeners();
      }
    }
  }

  /// Paginated search backing the infinite filter grid. Returns one page
  /// of merged, deduped and preference-filtered results plus the source's
  /// own continuation signal. Empty query is allowed when filters are
  /// present so the filter sheet can browse without a text query.
  Future<SourceFeedPage> searchPage(
    String query, {
    int page = 1,
    Map<String, List<Map<String, dynamic>>>? mihonFilters,
    Set<String>? scope,
    SourceFeed browseFeed = SourceFeed.trending,
  }) async {
    await _sourcePreferenceReady;
    final hasFilters = mihonFilters != null &&
        (scope == null
            ? mihonFilters.values.any((l) => l.isNotEmpty)
            : scope.any((id) => (mihonFilters[id]?.isNotEmpty ?? false)));
    if (query.trim().isEmpty && !hasFilters) {
      ChapterSource? targetSource;
      if (scope != null && scope.length == 1) {
        targetSource = sourceFor(scope.first);
      } else if (scope == null) {
        final primary = primarySource;
        if (primary.id == LocalSource.sourceId &&
            visibleExtensionSources.isNotEmpty) {
          targetSource = visibleExtensionSources.first;
        } else {
          targetSource = primary;
        }
      }
      if (targetSource != null) {
        final result = await targetSource.discover(
          page: page,
          feed: browseFeed,
          extraParams: preferenceExtraParamsFor(targetSource.id),
        );
        final pageError = result.error ??
            (result.entries.isEmpty ? targetSource.lastError : null);
        if (scope == null &&
            page == 1 &&
            result.entries.isEmpty &&
            pageError == null &&
            _homeTrending.isNotEmpty) {
          final filtered = _applyMangaPrefs(_homeTrending);
          return SourceFeedPage(
            entries: filtered,
            hasMore: false,
            filteredAll: _homeTrending.isNotEmpty && filtered.isEmpty,
            rawEntries: _homeTrending,
          );
        }
        if (result.entries.isEmpty && pageError != null) {
          return SourceFeedPage.failed(pageError);
        }
        _prefetchUntaggedForPreferences(result.entries);
        final filtered = _applyMangaPrefs(result.entries);
        return SourceFeedPage(
          entries: filtered,
          hasMore: result.hasMore,
          error: pageError,
          filteredAll: result.entries.isNotEmpty && filtered.isEmpty,
          rawEntries: result.entries,
        );
      }
      return const SourceFeedPage.empty();
    }

    Future<SourceFeedPage> run(ChapterSource source) async {
      if (scope != null && !scope.contains(source.id)) {
        return const SourceFeedPage.empty();
      }
      try {
        final baseParams = source is MihonSourceAdapter
            ? <String, dynamic>{'filters': mihonFilters?[source.id] ?? const []}
            : const <String, dynamic>{};
        final params = preferenceExtraParamsFor(source.id, existing: baseParams);
        final folded = foldTypographicPunctuation(query).trim();
        final effectiveQuery = folded.isNotEmpty ? folded : query;
        var result = await source.searchPage(effectiveQuery,
            extraParams: params, page: page);
        if (result.entries.isEmpty && source.lastError != null) {
          return SourceFeedPage.failed(source.lastError!);
        }
        if (result.entries.isEmpty && effectiveQuery.isNotEmpty) {
          final cleaned = cleanSearchQuery(effectiveQuery);
          if (cleaned.isNotEmpty && cleaned != effectiveQuery) {
            final retryClean = await source.searchPage(cleaned,
                extraParams: params, page: page);
            if (retryClean.entries.isNotEmpty) {
              result = retryClean;
            } else if (source.lastError != null) {
              return SourceFeedPage.failed(source.lastError!);
            }
          }
        }
        if (result.entries.isEmpty && effectiveQuery.isNotEmpty) {
          final titleCaseQuery = toTitleCase(effectiveQuery);
          if (titleCaseQuery != effectiveQuery) {
            final retry = await source.searchPage(titleCaseQuery,
                extraParams: params, page: page);
            if (retry.entries.isNotEmpty) {
              result = retry;
            } else if (source.lastError != null) {
              return SourceFeedPage.failed(source.lastError!);
            }
          }
        }
        return result;
      } catch (e) {
        return SourceFeedPage.failed(_friendlyFeedError(e, source));
      }
    }

    final searchSources =
        scope != null ? orderedSources : visibleOrderedSources;
    final pages = await Future.wait([
      for (final s in searchSources) run(s),
    ]);

    final flat = [for (final p in pages) ...p.entries];
    final merged = mergeSourceEntries(flat);
    _prefetchUntaggedForPreferences(merged);
    final filtered = _applyMangaPrefs(merged);
    // Only report a failure when NOTHING usable came back. One dead source
    // must never blank the good results from the others.
    if (filtered.isEmpty && merged.isEmpty) {
      for (final p in pages) {
        if (p.error != null) return SourceFeedPage.failed(p.error!);
      }
    }
    final hasMore = pages.any((p) => p.hasMore);
    return SourceFeedPage(
      entries: filtered,
      hasMore: hasMore,
      filteredAll: merged.isNotEmpty && filtered.isEmpty,
      rawEntries: merged,
    );
  }

  /// Turns a raw exception into copy a reader can act on, without leaking
  /// stack traces or socket internals into the UI.
  static String _friendlyFeedError(Object error, ChapterSource source) {
    final raw = error.toString();
    if (raw.contains('TimeoutException')) {
      return '${source.name} took too long to respond. Please retry.';
    }
    if (raw.contains('SocketException') || raw.contains('Connection')) {
      return 'Can\'t reach ${source.name}. Check your connection and retry.';
    }
    return '${source.name} couldn\'t load titles right now. Please retry.';
  }

  void clearSearch() {
    _unifiedSearchGen++;
    _unifiedResults = const [];
    _unifiedError = null;
    notifyListeners();
  }

  /// Normalizes a title for cross-source comparison: lowercase, strip
  /// punctuation, collapse whitespace. Delegates to the pure helper so
  /// services can match titles without importing this provider.
  static String normalizeTitle(String value) => normalizeTitleForMatch(value);

  /// Converts a string into Title Case for case-sensitive search retry.
  static String toTitleCase(String text) {
    if (text.isEmpty) return text;
    return text.split(' ').map((word) {
      if (word.isEmpty) return word;
      return word[0].toUpperCase() + word.substring(1).toLowerCase();
    }).join(' ');
  }
}
