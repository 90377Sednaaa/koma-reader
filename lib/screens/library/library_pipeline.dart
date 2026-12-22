/// Pure search/sort/filter pipeline and persisted display preferences for the
/// library grids.
library;

import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

import '../../models/bookmark.dart';

enum LibrarySort {
  recentlyUpdated,
  latestChapterUpdate,
  title,
  totalChapters,
  unreadCount,
  progress,
  dateAdded,
  trackerMean,
  random,
}

enum LibraryFilterState { off, include, exclude }

enum LibraryGroupBy {
  defaultCategories,
  status,
  source,
  tracker,
  ungrouped,
}

enum LibraryDisplayMode {
  compactGrid,
  comfortableGrid,
  coverOnlyGrid,
  list,
}

/// Natural default direction when a sort is first chosen.
bool defaultAscendingForSort(LibrarySort sort) => switch (sort) {
      LibrarySort.title => true,
      LibrarySort.recentlyUpdated ||
      LibrarySort.latestChapterUpdate ||
      LibrarySort.totalChapters ||
      LibrarySort.unreadCount ||
      LibrarySort.progress ||
      LibrarySort.dateAdded ||
      LibrarySort.trackerMean ||
      LibrarySort.random =>
        false,
    };

class LibraryQuery {
  const LibraryQuery({
    this.search = '',
    this.sort = LibrarySort.recentlyUpdated,
    this.ascending,
    this.statusFilters = const {},
    bool downloadedOnly = false,
    bool unreadOnly = false,
    bool startedOnly = false,
    bool trackedOnly = false,
    bool newChaptersOnly = false,
    LibraryFilterState? downloadedFilter,
    LibraryFilterState? unreadFilter,
    LibraryFilterState? startedFilter,
    LibraryFilterState? trackedFilter,
    LibraryFilterState? newChaptersFilter,
    this.groupBy = LibraryGroupBy.defaultCategories,
    this.randomSeed = 1,
  })  : downloadedFilter = downloadedFilter ??
            (downloadedOnly ? LibraryFilterState.include : LibraryFilterState.off),
        unreadFilter = unreadFilter ??
            (unreadOnly ? LibraryFilterState.include : LibraryFilterState.off),
        startedFilter = startedFilter ??
            (startedOnly ? LibraryFilterState.include : LibraryFilterState.off),
        trackedFilter = trackedFilter ??
            (trackedOnly ? LibraryFilterState.include : LibraryFilterState.off),
        newChaptersFilter = newChaptersFilter ??
            (newChaptersOnly ? LibraryFilterState.include : LibraryFilterState.off);

  final String search;
  final LibrarySort sort;
  final bool? ascending;
  final Set<String> statusFilters;
  final LibraryFilterState downloadedFilter;
  final LibraryFilterState unreadFilter;
  final LibraryFilterState startedFilter;
  final LibraryFilterState trackedFilter;
  final LibraryFilterState newChaptersFilter;
  final LibraryGroupBy groupBy;
  final int randomSeed;

  bool get downloadedOnly => downloadedFilter == LibraryFilterState.include;
  bool get unreadOnly => unreadFilter == LibraryFilterState.include;
  bool get startedOnly => startedFilter == LibraryFilterState.include;
  bool get trackedOnly => trackedFilter == LibraryFilterState.include;
  bool get newChaptersOnly => newChaptersFilter == LibraryFilterState.include;

  bool get isAscending => ascending ?? defaultAscendingForSort(sort);

  bool get hasActiveFilters =>
      statusFilters.isNotEmpty ||
      downloadedFilter != LibraryFilterState.off ||
      unreadFilter != LibraryFilterState.off ||
      startedFilter != LibraryFilterState.off ||
      trackedFilter != LibraryFilterState.off ||
      newChaptersFilter != LibraryFilterState.off;

  bool get isFiltering => search.trim().isNotEmpty || hasActiveFilters;

  bool get hasNonDefaultSort =>
      sort != LibrarySort.recentlyUpdated ||
      isAscending != defaultAscendingForSort(LibrarySort.recentlyUpdated);

  static const _kSort = 'koma_lib_query_sort';
  static const _kAscending = 'koma_lib_query_ascending';
  static const _kStatuses = 'koma_lib_query_statuses';
  static const _kDownloadedOnly = 'koma_lib_query_downloaded_only';
  static const _kUnreadOnly = 'koma_lib_query_unread_only';
  static const _kStartedOnly = 'koma_lib_query_started_only';
  static const _kTrackedOnly = 'koma_lib_query_tracked_only';
  static const _kNewChaptersOnly = 'koma_lib_query_new_chapters_only';
  static const _kDownloadedFilter = 'koma_lib_query_downloaded_filter';
  static const _kUnreadFilter = 'koma_lib_query_unread_filter';
  static const _kStartedFilter = 'koma_lib_query_started_filter';
  static const _kTrackedFilter = 'koma_lib_query_tracked_filter';
  static const _kNewChaptersFilter = 'koma_lib_query_new_chapters_filter';
  static const _kGroupBy = 'koma_lib_query_group_by';

  /// True when any persisted (non-search) field differs from [other].
  bool differsInPersistedFieldsFrom(LibraryQuery other) =>
      sort != other.sort ||
      ascending != other.ascending ||
      groupBy != other.groupBy ||
      downloadedFilter != other.downloadedFilter ||
      unreadFilter != other.unreadFilter ||
      startedFilter != other.startedFilter ||
      trackedFilter != other.trackedFilter ||
      newChaptersFilter != other.newChaptersFilter ||
      statusFilters.length != other.statusFilters.length ||
      !statusFilters.containsAll(other.statusFilters);

  static LibraryFilterState _readFilter(
    SharedPreferences prefs,
    String stateKey,
    String legacyBoolKey,
  ) {
    final raw = prefs.getString(stateKey);
    if (raw != null) {
      for (final f in LibraryFilterState.values) {
        if (f.name == raw) return f;
      }
    }
    return (prefs.getBool(legacyBoolKey) ?? false)
        ? LibraryFilterState.include
        : LibraryFilterState.off;
  }

  static Future<LibraryQuery> load() async {
    final prefs = await SharedPreferences.getInstance();
    final sortName = prefs.getString(_kSort);
    final sort = LibrarySort.values.firstWhere(
      (s) => s.name == sortName,
      orElse: () => LibrarySort.recentlyUpdated,
    );
    final groupName = prefs.getString(_kGroupBy);
    final groupBy = LibraryGroupBy.values.firstWhere(
      (g) => g.name == groupName,
      orElse: () => LibraryGroupBy.defaultCategories,
    );
    final ascending = prefs.containsKey(_kAscending)
        ? prefs.getBool(_kAscending)
        : null;
    final statuses = prefs.getStringList(_kStatuses) ?? const <String>[];
    return LibraryQuery(
      sort: sort,
      ascending: ascending,
      statusFilters: statuses.toSet(),
      downloadedFilter:
          _readFilter(prefs, _kDownloadedFilter, _kDownloadedOnly),
      unreadFilter: _readFilter(prefs, _kUnreadFilter, _kUnreadOnly),
      startedFilter: _readFilter(prefs, _kStartedFilter, _kStartedOnly),
      trackedFilter: _readFilter(prefs, _kTrackedFilter, _kTrackedOnly),
      newChaptersFilter:
          _readFilter(prefs, _kNewChaptersFilter, _kNewChaptersOnly),
      groupBy: groupBy,
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    final futures = <Future<bool>>[
      prefs.setString(_kSort, sort.name),
      prefs.setString(_kGroupBy, groupBy.name),
      if (ascending == null)
        prefs.remove(_kAscending)
      else
        prefs.setBool(_kAscending, ascending!),
      prefs.setStringList(_kStatuses, statusFilters.toList()..sort()),
      prefs.setString(_kDownloadedFilter, downloadedFilter.name),
      prefs.setString(_kUnreadFilter, unreadFilter.name),
      prefs.setString(_kStartedFilter, startedFilter.name),
      prefs.setString(_kTrackedFilter, trackedFilter.name),
      prefs.setString(_kNewChaptersFilter, newChaptersFilter.name),
      prefs.setBool(_kDownloadedOnly, downloadedOnly),
      prefs.setBool(_kUnreadOnly, unreadOnly),
      prefs.setBool(_kStartedOnly, startedOnly),
      prefs.setBool(_kTrackedOnly, trackedOnly),
      prefs.setBool(_kNewChaptersOnly, newChaptersOnly),
    ];
    await Future.wait(futures);
  }

  LibraryQuery copyWith({
    String? search,
    LibrarySort? sort,
    bool? ascending,
    bool clearAscending = false,
    Set<String>? statusFilters,
    bool? downloadedOnly,
    bool? unreadOnly,
    bool? startedOnly,
    bool? trackedOnly,
    bool? newChaptersOnly,
    LibraryFilterState? downloadedFilter,
    LibraryFilterState? unreadFilter,
    LibraryFilterState? startedFilter,
    LibraryFilterState? trackedFilter,
    LibraryFilterState? newChaptersFilter,
    LibraryGroupBy? groupBy,
    int? randomSeed,
  }) =>
      LibraryQuery(
        search: search ?? this.search,
        sort: sort ?? this.sort,
        ascending: clearAscending ? null : (ascending ?? this.ascending),
        statusFilters: statusFilters ?? this.statusFilters,
        downloadedFilter: downloadedFilter ??
            (downloadedOnly != null
                ? (downloadedOnly
                    ? LibraryFilterState.include
                    : LibraryFilterState.off)
                : this.downloadedFilter),
        unreadFilter: unreadFilter ??
            (unreadOnly != null
                ? (unreadOnly
                    ? LibraryFilterState.include
                    : LibraryFilterState.off)
                : this.unreadFilter),
        startedFilter: startedFilter ??
            (startedOnly != null
                ? (startedOnly
                    ? LibraryFilterState.include
                    : LibraryFilterState.off)
                : this.startedFilter),
        trackedFilter: trackedFilter ??
            (trackedOnly != null
                ? (trackedOnly
                    ? LibraryFilterState.include
                    : LibraryFilterState.off)
                : this.trackedFilter),
        newChaptersFilter: newChaptersFilter ??
            (newChaptersOnly != null
                ? (newChaptersOnly
                    ? LibraryFilterState.include
                    : LibraryFilterState.off)
                : this.newChaptersFilter),
        groupBy: groupBy ?? this.groupBy,
        randomSeed: randomSeed ?? this.randomSeed,
      );
}

bool _matchesFilterState(LibraryFilterState state, bool value) =>
    switch (state) {
      LibraryFilterState.off => true,
      LibraryFilterState.include => value,
      LibraryFilterState.exclude => !value,
    };

bool _matchesRichSearch(
  String haystackLower,
  List<String> positiveTerms,
  List<String> excludedTerms,
) {
  for (final term in positiveTerms) {
    if (!haystackLower.contains(term)) return false;
  }
  for (final term in excludedTerms) {
    if (haystackLower.contains(term)) return false;
  }
  return true;
}

List<Bookmark> applyLibraryPipeline(
  List<Bookmark> items,
  LibraryQuery query, {
  bool Function(Bookmark)? isDownloaded,
  bool Function(Bookmark)? isTracked,
  int Function(Bookmark)? newChaptersCount,
  DateTime? Function(Bookmark)? lastChapterUpdateAt,
  DateTime? Function(Bookmark)? dateAddedAt,
  double? Function(Bookmark)? trackerScore,
  String Function(Bookmark)? searchableMeta,
}) {
  final tokens = query.search
      .trim()
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty)
      .toList();
  final positiveTerms = <String>[];
  final excludedTerms = <String>[];
  for (final token in tokens) {
    if (token.startsWith('-') && token.length > 1) {
      excludedTerms.add(token.substring(1));
    } else {
      positiveTerms.add(token);
    }
  }
  final hasSearch = positiveTerms.isNotEmpty || excludedTerms.isNotEmpty;

  final out = <Bookmark>[
    for (final b in items)
      if ((!hasSearch ||
              _matchesRichSearch(
                '${b.title} ${b.sourceId} ${searchableMeta?.call(b) ?? ''}'
                    .toLowerCase(),
                positiveTerms,
                excludedTerms,
              )) &&
          (query.statusFilters.isEmpty ||
              query.statusFilters.contains(b.status)) &&
          _matchesFilterState(
              query.downloadedFilter, isDownloaded?.call(b) ?? false) &&
          _matchesFilterState(query.unreadFilter, b.unreadCount > 0) &&
          _matchesFilterState(query.startedFilter, b.hasProgress) &&
          _matchesFilterState(
              query.trackedFilter, isTracked?.call(b) ?? false) &&
          _matchesFilterState(query.newChaptersFilter,
              (newChaptersCount?.call(b) ?? 0) > 0))
        b,
  ];

  int compareTitle(Bookmark a, Bookmark b) =>
      a.title.toLowerCase().compareTo(b.title.toLowerCase());

  if (query.sort == LibrarySort.random) {
    final rng = math.Random(query.randomSeed);
    out.shuffle(rng);
    return out;
  }

  final dir = query.isAscending ? 1 : -1;
  switch (query.sort) {
    case LibrarySort.recentlyUpdated:
      out.sort((a, b) {
        final cmp = a.updatedAt.compareTo(b.updatedAt) * dir;
        return cmp != 0 ? cmp : compareTitle(a, b);
      });
    case LibrarySort.latestChapterUpdate:
      out.sort((a, b) {
        final aAt = lastChapterUpdateAt?.call(a) ?? a.updatedAt;
        final bAt = lastChapterUpdateAt?.call(b) ?? b.updatedAt;
        final cmp = aAt.compareTo(bAt) * dir;
        return cmp != 0 ? cmp : compareTitle(a, b);
      });
    case LibrarySort.title:
      out.sort((a, b) => compareTitle(a, b) * dir);
    case LibrarySort.totalChapters:
      out.sort((a, b) {
        final cmp = a.chapterCount.compareTo(b.chapterCount) * dir;
        return cmp != 0 ? cmp : compareTitle(a, b);
      });
    case LibrarySort.progress:
      out.sort((a, b) {
        final cmp = a.lastChapterIndex.compareTo(b.lastChapterIndex) * dir;
        return cmp != 0 ? cmp : compareTitle(a, b);
      });
    case LibrarySort.unreadCount:
      out.sort((a, b) {
        final aZero = a.unreadCount <= 0;
        final bZero = b.unreadCount <= 0;
        if (aZero != bZero) return aZero ? 1 : -1;
        final cmp = a.unreadCount.compareTo(b.unreadCount) * dir;
        return cmp != 0 ? cmp : compareTitle(a, b);
      });
    case LibrarySort.dateAdded:
      out.sort((a, b) {
        final aAt = dateAddedAt?.call(a) ?? a.updatedAt;
        final bAt = dateAddedAt?.call(b) ?? b.updatedAt;
        final cmp = aAt.compareTo(bAt) * dir;
        return cmp != 0 ? cmp : compareTitle(a, b);
      });
    case LibrarySort.trackerMean:
      out.sort((a, b) {
        final aScore = trackerScore?.call(a) ?? a.score100.toDouble();
        final bScore = trackerScore?.call(b) ?? b.score100.toDouble();
        final aZero = aScore <= 0;
        final bZero = bScore <= 0;
        if (aZero != bZero) return aZero ? 1 : -1;
        final cmp = aScore.compareTo(bScore) * dir;
        return cmp != 0 ? cmp : compareTitle(a, b);
      });
    case LibrarySort.random:
      break;
  }
  return out;
}

/// Persisted display preferences for the Library screen (Mihon-style Display tab).
class LibraryDisplayPrefs {
  const LibraryDisplayPrefs({
    this.displayMode = LibraryDisplayMode.comfortableGrid,
    this.itemsPerRow = 2,
    this.showDownloadedBadge = true,
    this.showUnreadBadge = true,
    this.showTrackerBadge = true,
    this.showNewChaptersBadge = true,
    this.showCategoryTabs = true,
    this.showItemCount = true,
    this.showContinueButton = true,
  });

  final LibraryDisplayMode displayMode;
  final int itemsPerRow;
  final bool showDownloadedBadge;
  final bool showUnreadBadge;
  final bool showTrackerBadge;
  final bool showNewChaptersBadge;
  final bool showCategoryTabs;
  final bool showItemCount;
  final bool showContinueButton;

  static const _kMode = 'koma_lib_display_mode';
  static const _kColumns = 'koma_lib_items_per_row';
  static const _kShowDownloaded = 'koma_lib_show_downloaded_badge';
  static const _kShowUnread = 'koma_lib_show_unread_badge';
  static const _kShowTracker = 'koma_lib_show_tracker_badge';
  static const _kShowNewChapters = 'koma_lib_show_new_chapters_badge';
  static const _kShowCategories = 'koma_lib_show_category_tabs';
  static const _kShowItemCount = 'koma_lib_show_item_count';
  static const _kShowContinueButton = 'koma_lib_show_continue_button';

  LibraryDisplayPrefs copyWith({
    LibraryDisplayMode? displayMode,
    int? itemsPerRow,
    bool? showDownloadedBadge,
    bool? showUnreadBadge,
    bool? showTrackerBadge,
    bool? showNewChaptersBadge,
    bool? showCategoryTabs,
    bool? showItemCount,
    bool? showContinueButton,
  }) =>
      LibraryDisplayPrefs(
        displayMode: displayMode ?? this.displayMode,
        itemsPerRow: (itemsPerRow ?? this.itemsPerRow).clamp(2, 5),
        showDownloadedBadge: showDownloadedBadge ?? this.showDownloadedBadge,
        showUnreadBadge: showUnreadBadge ?? this.showUnreadBadge,
        showTrackerBadge: showTrackerBadge ?? this.showTrackerBadge,
        showNewChaptersBadge:
            showNewChaptersBadge ?? this.showNewChaptersBadge,
        showCategoryTabs: showCategoryTabs ?? this.showCategoryTabs,
        showItemCount: showItemCount ?? this.showItemCount,
        showContinueButton: showContinueButton ?? this.showContinueButton,
      );

  Map<String, dynamic> toMap() => {
        'displayMode': displayMode.name,
        'itemsPerRow': itemsPerRow,
        'showDownloadedBadge': showDownloadedBadge,
        'showUnreadBadge': showUnreadBadge,
        'showTrackerBadge': showTrackerBadge,
        'showNewChaptersBadge': showNewChaptersBadge,
        'showCategoryTabs': showCategoryTabs,
        'showItemCount': showItemCount,
        'showContinueButton': showContinueButton,
      };

  static LibraryDisplayPrefs fromMap(Map<String, dynamic> raw) {
    final modeName = raw['displayMode']?.toString();
    final mode = LibraryDisplayMode.values.firstWhere(
      (m) => m.name == modeName,
      orElse: () => LibraryDisplayMode.comfortableGrid,
    );
    return LibraryDisplayPrefs(
      displayMode: mode,
      itemsPerRow: ((raw['itemsPerRow'] as num?)?.toInt() ?? 2).clamp(2, 5),
      showDownloadedBadge: (raw['showDownloadedBadge'] as bool?) ?? true,
      showUnreadBadge: (raw['showUnreadBadge'] as bool?) ?? true,
      showTrackerBadge: (raw['showTrackerBadge'] as bool?) ?? true,
      showNewChaptersBadge: (raw['showNewChaptersBadge'] as bool?) ?? true,
      showCategoryTabs: (raw['showCategoryTabs'] as bool?) ?? true,
      showItemCount: (raw['showItemCount'] as bool?) ?? true,
      showContinueButton: (raw['showContinueButton'] as bool?) ?? true,
    );
  }

  static Future<LibraryDisplayPrefs> load() async {
    final prefs = await SharedPreferences.getInstance();
    final modeName = prefs.getString(_kMode);
    final mode = LibraryDisplayMode.values.firstWhere(
      (m) => m.name == modeName,
      orElse: () => LibraryDisplayMode.comfortableGrid,
    );
    return LibraryDisplayPrefs(
      displayMode: mode,
      itemsPerRow: (prefs.getInt(_kColumns) ?? 2).clamp(2, 5),
      showDownloadedBadge: prefs.getBool(_kShowDownloaded) ?? true,
      showUnreadBadge: prefs.getBool(_kShowUnread) ?? true,
      showTrackerBadge: prefs.getBool(_kShowTracker) ?? true,
      showNewChaptersBadge: prefs.getBool(_kShowNewChapters) ?? true,
      showCategoryTabs: prefs.getBool(_kShowCategories) ?? true,
      showItemCount: prefs.getBool(_kShowItemCount) ?? true,
      showContinueButton: prefs.getBool(_kShowContinueButton) ?? true,
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await Future.wait([
      prefs.setString(_kMode, displayMode.name),
      prefs.setInt(_kColumns, itemsPerRow.clamp(2, 5)),
      prefs.setBool(_kShowDownloaded, showDownloadedBadge),
      prefs.setBool(_kShowUnread, showUnreadBadge),
      prefs.setBool(_kShowTracker, showTrackerBadge),
      prefs.setBool(_kShowNewChapters, showNewChaptersBadge),
      prefs.setBool(_kShowCategories, showCategoryTabs),
      prefs.setBool(_kShowItemCount, showItemCount),
      prefs.setBool(_kShowContinueButton, showContinueButton),
    ]);
  }
}
