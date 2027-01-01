import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../providers/catalog_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/crash_log_service.dart';
import '../../services/manga_preferences.dart';
import '../../services/metadata/manga_metadata_service.dart';
import '../../tracker/matching/title_matcher.dart'
    show cleanSearchQuery, foldTypographicPunctuation;

enum GlobalRailStatus {
  loading,
  success,
  empty,
  error,

  /// The source answered, but Manga Preferences hid every entry. It is NOT
  /// "no results found": the source has results, this device chose not to
  /// show them, and the reader deserves to know which one happened.
  filtered,
}

@immutable
class GlobalSourceResult {
  const GlobalSourceResult({
    required this.status,
    this.rawEntries = const [],
    this.entries = const [],
    this.errorMessage,
  });

  const GlobalSourceResult.loading()
      : status = GlobalRailStatus.loading,
        rawEntries = const [],
        entries = const [],
        errorMessage = null;

  const GlobalSourceResult.empty()
      : status = GlobalRailStatus.empty,
        rawEntries = const [],
        entries = const [],
        errorMessage = null;

  final GlobalRailStatus status;
  final List<SourceEntry> rawEntries;
  final List<SourceEntry> entries;
  final String? errorMessage;

  @override
  bool operator ==(Object other) =>
      other is GlobalSourceResult &&
      other.status == status &&
      other.errorMessage == errorMessage &&
      listEquals(other.entries, entries) &&
      listEquals(other.rawEntries, rawEntries);

  @override
  int get hashCode => Object.hash(
        status,
        errorMessage,
        Object.hashAll(entries),
        Object.hashAll(rawEntries),
      );
}

/// Centralized global-search coordinator modeled on Mihon's `SearchViewModel`:
///
/// - Enforces bounded concurrency ([maxConcurrency], default 5) across sources
///   instead of widget-driven per-rail fetching.
/// - Cancels/ignores stale in-flight completions immediately via a monotonic
///   generation token when the query changes.
/// - Floats non-empty sources to the top, followed by loading sources, then
///   empty/filtered/errored sources (hidden when [hideEmpty] is enabled),
///   respecting pinned sources within each group.
/// - Toggling [hideEmpty] or [pinnedOnly] reuses already-resolved results
///   without re-querying extensions.
class GlobalSearchController extends ChangeNotifier {
  GlobalSearchController({
    this.maxConcurrency = defaultMaxConcurrency,
    this.requestTimeout = const Duration(seconds: 12),
    CatalogProvider? catalog,
    MangaMetadataService? metadataService,
    Future<SharedPreferences> Function()? prefsLoader,
  })  : assert(maxConcurrency > 0),
        _metadataService = metadataService ?? MangaMetadataService.instance,
        _prefsLoader = prefsLoader ?? SharedPreferences.getInstance {
    _catalog = catalog;
    _hideEmpty = hideEmptyNotifier.value;
    hideEmptyNotifier.addListener(_onGlobalHideEmptyChanged);
    _metadataService?.addListener(_onFilterContextChanged);
    _catalog?.addListener(_onFilterContextChanged);
  }

  static const int defaultMaxConcurrency = 5;
  static const String prefKeyPinnedOnly = 'global_search_pinned_only_v1';
  static const String prefKeyHideEmpty = 'global_search_hide_empty_v1';
  static const String prefKeyPinnedSources = 'global_search_pinned_sources_v1';

  /// Shared notifier synced with [prefKeyHideEmpty] so toggling "Hide empty
  /// search results" in Settings immediately updates any active Search view.
  static final ValueNotifier<bool> hideEmptyNotifier = ValueNotifier<bool>(false);

  static Future<bool> loadHideEmptyPreference({
    Future<SharedPreferences> Function()? prefsLoader,
  }) async {
    try {
      final prefs = await (prefsLoader ?? SharedPreferences.getInstance)();
      final val = prefs.getBool(prefKeyHideEmpty) ?? false;
      if (hideEmptyNotifier.value != val) {
        hideEmptyNotifier.value = val;
      }
      return val;
    } catch (_) {
      return hideEmptyNotifier.value;
    }
  }

  static Future<void> setHideEmptyGlobal(
    bool value, {
    Future<SharedPreferences> Function()? prefsLoader,
  }) async {
    if (hideEmptyNotifier.value != value) {
      hideEmptyNotifier.value = value;
    }
    try {
      final prefs = await (prefsLoader ?? SharedPreferences.getInstance)();
      await prefs.setBool(prefKeyHideEmpty, value);
    } catch (_) {}
  }

  final int maxConcurrency;
  final Duration requestTimeout;
  final Future<SharedPreferences> Function() _prefsLoader;

  CatalogProvider? _catalog;
  final MangaMetadataService? _metadataService;

  String _query = '';
  bool _pinnedOnly = false;
  bool _hideEmpty = false;
  Set<String> _pinnedSourceIds = {};
  List<ChapterSource> _sources = const [];
  final Map<String, GlobalSourceResult> _resultsBySourceId = {};
  int _generation = 0;
  bool _disposed = false;

  String get query => _query;
  bool get pinnedOnly => _pinnedOnly;
  bool get hideEmpty => _hideEmpty;
  Set<String> get pinnedSourceIds => Set.unmodifiable(_pinnedSourceIds);
  List<ChapterSource> get sources => _sources;

  bool isPinned(String sourceId) => _pinnedSourceIds.contains(sourceId);

  GlobalSourceResult resultFor(String sourceId) =>
      _resultsBySourceId[sourceId] ?? const GlobalSourceResult.loading();

  /// Total number of sources queried in the current global search.
  int get totalCount => _sources.length;

  /// Number of sources that have finished (non-loading) for the current query.
  int get completedCount {
    var done = 0;
    for (final source in _sources) {
      if (resultFor(source.id).status != GlobalRailStatus.loading) {
        done++;
      }
    }
    return done;
  }

  /// True while at least one source in the active global search is still loading.
  bool get isSearching =>
      _query.trim().isNotEmpty && totalCount > 0 && completedCount < totalCount;

  /// Total number of sources currently hidden by [hideEmpty].
  int get hiddenEmptyCount {
    if (!_hideEmpty) return 0;
    var count = 0;
    for (final source in _sources) {
      if (_pinnedOnly && !_pinnedSourceIds.contains(source.id)) continue;
      final status = resultFor(source.id).status;
      if (_isEmptyBucket(status)) count++;
    }
    return count;
  }

  /// Dynamically sorted visible sources:
  /// 1. Non-empty `success` results first (pinned before unpinned)
  /// 2. `loading` sources next (pinned before unpinned)
  /// 3. `empty` / `filtered` / `error` last (omitted when [hideEmpty] is true)
  /// 4. Case-insensitive alphabetical tie-breaker by source name.
  List<ChapterSource> get orderedSources {
    final visible = <ChapterSource>[];
    for (final source in _sources) {
      if (_pinnedOnly && !_pinnedSourceIds.contains(source.id)) continue;
      final status = resultFor(source.id).status;
      if (_hideEmpty && _isEmptyBucket(status)) continue;
      visible.add(source);
    }

    visible.sort((a, b) {
      final tierA = _tierFor(resultFor(a.id).status);
      final tierB = _tierFor(resultFor(b.id).status);
      if (tierA != tierB) return tierA.compareTo(tierB);

      final pinA = _pinnedSourceIds.contains(a.id) ? 0 : 1;
      final pinB = _pinnedSourceIds.contains(b.id) ? 0 : 1;
      if (pinA != pinB) return pinA.compareTo(pinB);

      final nameCmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
      if (nameCmp != 0) return nameCmp;
      return a.id.compareTo(b.id);
    });

    return List.unmodifiable(visible);
  }

  static bool _isEmptyBucket(GlobalRailStatus status) =>
      status == GlobalRailStatus.empty ||
      status == GlobalRailStatus.filtered ||
      status == GlobalRailStatus.error;

  static int _tierFor(GlobalRailStatus status) => switch (status) {
        GlobalRailStatus.success => 0,
        GlobalRailStatus.loading => 1,
        GlobalRailStatus.empty ||
        GlobalRailStatus.filtered ||
        GlobalRailStatus.error =>
          2,
      };

  void attachCatalog(CatalogProvider? catalog) {
    if (identical(_catalog, catalog)) return;
    _catalog?.removeListener(_onFilterContextChanged);
    _catalog = catalog;
    _catalog?.addListener(_onFilterContextChanged);
  }

  void _onGlobalHideEmptyChanged() {
    if (_disposed) return;
    final next = hideEmptyNotifier.value;
    if (_hideEmpty == next) return;
    _hideEmpty = next;
    notifyListeners();
  }

  Future<void> loadPreferences() async {
    try {
      final prefs = await _prefsLoader();
      if (_disposed) return;
      _pinnedOnly = prefs.getBool(prefKeyPinnedOnly) ?? false;
      _hideEmpty = prefs.getBool(prefKeyHideEmpty) ?? false;
      if (hideEmptyNotifier.value != _hideEmpty) {
        hideEmptyNotifier.value = _hideEmpty;
      }
      _pinnedSourceIds =
          (prefs.getStringList(prefKeyPinnedSources) ?? const []).toSet();
      notifyListeners();
    } catch (_) {
      // Fall back to defaults when SharedPreferences is unavailable.
    }
  }

  Future<void> setPinnedOnly(bool value) async {
    if (_pinnedOnly == value) return;
    _pinnedOnly = value;
    notifyListeners();
    try {
      final prefs = await _prefsLoader();
      await prefs.setBool(prefKeyPinnedOnly, value);
    } catch (_) {}
  }

  Future<void> setHideEmpty(bool value) async {
    if (_hideEmpty == value && hideEmptyNotifier.value == value) return;
    _hideEmpty = value;
    if (hideEmptyNotifier.value != value) {
      hideEmptyNotifier.value = value;
    }
    notifyListeners();
    try {
      final prefs = await _prefsLoader();
      await prefs.setBool(prefKeyHideEmpty, value);
    } catch (_) {}
  }

  Future<void> togglePinSource(String sourceId) async {
    if (!_pinnedSourceIds.remove(sourceId)) {
      _pinnedSourceIds.add(sourceId);
    }
    notifyListeners();
    try {
      final prefs = await _prefsLoader();
      await prefs.setStringList(
        prefKeyPinnedSources,
        _pinnedSourceIds.toList(growable: false),
      );
    } catch (_) {}
  }

  /// Starts a new global search across [sources] for [query].
  ///
  /// Cancels/ignores any in-flight work from an earlier generation.
  Future<void> search(String query, List<ChapterSource> sources) async {
    final trimmed = query.trim();
    final gen = ++_generation;
    _query = trimmed;
    _sources = List.unmodifiable(sources);
    _resultsBySourceId.clear();

    if (trimmed.isEmpty || _sources.isEmpty) {
      notifyListeners();
      return;
    }

    for (final source in _sources) {
      _resultsBySourceId[source.id] = const GlobalSourceResult.loading();
    }
    notifyListeners();

    // Schedule pinned sources first so favorite sources populate earliest.
    final queue = List<ChapterSource>.from(_sources)
      ..sort((a, b) {
        final pinA = _pinnedSourceIds.contains(a.id) ? 0 : 1;
        final pinB = _pinnedSourceIds.contains(b.id) ? 0 : 1;
        return pinA.compareTo(pinB);
      });

    var nextIndex = 0;
    final workerCount =
        queue.length < maxConcurrency ? queue.length : maxConcurrency;

    Future<void> worker() async {
      while (true) {
        if (_disposed || gen != _generation) return;
        final idx = nextIndex++;
        if (idx >= queue.length) return;
        await _fetchOne(queue[idx], trimmed, gen);
      }
    }

    await Future.wait(List.generate(workerCount, (_) => worker()));
  }

  /// Re-queries a single source under the current generation without touching
  /// other sources' cached results.
  Future<void> retrySource(ChapterSource source) async {
    if (_disposed || _query.isEmpty) return;
    final gen = _generation;
    _resultsBySourceId[source.id] = const GlobalSourceResult.loading();
    notifyListeners();
    await _fetchOne(source, _query, gen);
  }

  /// Clears active search state and invalidates any in-flight requests.
  void clear() {
    _generation++;
    _query = '';
    _sources = const [];
    _resultsBySourceId.clear();
    if (!_disposed) notifyListeners();
  }

  Future<void> _fetchOne(
    ChapterSource source,
    String query,
    int gen,
  ) async {
    if (_disposed || gen != _generation) return;
    final params = _catalog?.preferenceExtraParamsFor(
          source.id,
          existing: const <String, dynamic>{},
        ) ??
        const <String, dynamic>{};

    try {
      final folded = foldTypographicPunctuation(query).trim();
      final effectiveQuery = folded.isNotEmpty ? folded : query;
      var result = await source
          .searchPage(effectiveQuery, extraParams: params, page: 1)
          .timeout(requestTimeout);
      if (_disposed || gen != _generation) return;

      if (result.entries.isEmpty &&
          (source.lastError == null || source.lastError!.trim().isEmpty) &&
          effectiveQuery.isNotEmpty) {
        final cleaned = cleanSearchQuery(effectiveQuery);
        if (cleaned.isNotEmpty && cleaned != effectiveQuery) {
          final retryClean = await source
              .searchPage(cleaned, extraParams: params, page: 1)
              .timeout(requestTimeout);
          if (_disposed || gen != _generation) return;
          if (retryClean.entries.isNotEmpty) {
            result = retryClean;
          }
        }
      }

      if (result.entries.isEmpty &&
          (source.lastError == null || source.lastError!.trim().isEmpty) &&
          effectiveQuery.isNotEmpty) {
        final titleCase = _toTitleCase(effectiveQuery);
        if (titleCase != effectiveQuery) {
          final retry = await source
              .searchPage(titleCase, extraParams: params, page: 1)
              .timeout(requestTimeout);
          if (_disposed || gen != _generation) return;
          if (retry.entries.isNotEmpty) {
            result = retry;
          }
        }
      }

      final failure = source.lastError;
      if (result.entries.isEmpty &&
          failure != null &&
          failure.trim().isNotEmpty) {
        _resultsBySourceId[source.id] = GlobalSourceResult(
          status: GlobalRailStatus.error,
          errorMessage: failure,
        );
      } else {
        final rawEntries = result.entries;
        _prefetchUntagged(rawEntries);
        final filtered = _applyPreferences(rawEntries);
        if (filtered.isEmpty) {
          _resultsBySourceId[source.id] = GlobalSourceResult(
            status: rawEntries.isEmpty
                ? GlobalRailStatus.empty
                : GlobalRailStatus.filtered,
            rawEntries: rawEntries,
          );
        } else {
          _resultsBySourceId[source.id] = GlobalSourceResult(
            status: GlobalRailStatus.success,
            rawEntries: rawEntries,
            entries: filtered,
          );
        }
      }
    } catch (e, stack) {
      CrashLogService.instance.recordError(
        e,
        stack,
        tag: 'GlobalSearchController',
        context: 'searchPage(${source.id})',
      );
      if (_disposed || gen != _generation) return;
      _resultsBySourceId[source.id] = GlobalSourceResult(
        status: GlobalRailStatus.error,
        errorMessage: source.lastError ?? e.toString(),
      );
    }

    if (!_disposed && gen == _generation) {
      notifyListeners();
    }
  }

  void _onFilterContextChanged() {
    if (_disposed || _resultsBySourceId.isEmpty) return;
    var changed = false;
    for (final entry in _resultsBySourceId.entries.toList()) {
      final current = entry.value;
      if (current.status != GlobalRailStatus.success &&
          current.status != GlobalRailStatus.filtered) {
        continue;
      }
      _prefetchUntagged(current.rawEntries);
      final filtered = _applyPreferences(current.rawEntries);
      final nextStatus = current.rawEntries.isEmpty
          ? GlobalRailStatus.empty
          : (filtered.isEmpty
              ? GlobalRailStatus.filtered
              : GlobalRailStatus.success);
      if (nextStatus != current.status ||
          !listEquals(filtered, current.entries)) {
        _resultsBySourceId[entry.key] = GlobalSourceResult(
          status: nextStatus,
          rawEntries: current.rawEntries,
          entries: filtered,
        );
        changed = true;
      }
    }
    if (changed) notifyListeners();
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
      if (needMeta.length >= 48) break;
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
          limit: 48,
          requireTags: prefs.hiddenGenres.isNotEmpty,
          sourceResolver: _catalog?.sourceFor,
        ),
      );
    }
  }

  static String _toTitleCase(String text) {
    if (text.isEmpty) return text;
    return text
        .split(' ')
        .map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1)}')
        .join(' ');
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    hideEmptyNotifier.removeListener(_onGlobalHideEmptyChanged);
    _metadataService?.removeListener(_onFilterContextChanged);
    _catalog?.removeListener(_onFilterContextChanged);
    super.dispose();
  }
}
