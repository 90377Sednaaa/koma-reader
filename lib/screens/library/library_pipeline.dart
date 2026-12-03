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
  random,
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
      LibrarySort.random =>
        false,
    };

class LibraryQuery {
  const LibraryQuery({
    this.search = '',
    this.sort = LibrarySort.recentlyUpdated,
    this.ascending,
    this.statusFilters = const {},
    this.downloadedOnly = false,
    this.unreadOnly = false,
    this.startedOnly = false,
    this.trackedOnly = false,
    this.newChaptersOnly = false,
    this.randomSeed = 1,
  });

  final String search;
  final LibrarySort sort;
  final bool? ascending;
  final Set<String> statusFilters;
  final bool downloadedOnly;
  final bool unreadOnly;
  final bool startedOnly;
  final bool trackedOnly;
  final bool newChaptersOnly;
  final int randomSeed;

  bool get isAscending => ascending ?? defaultAscendingForSort(sort);

  bool get hasActiveFilters =>
      statusFilters.isNotEmpty ||
      downloadedOnly ||
      unreadOnly ||
      startedOnly ||
      trackedOnly ||
      newChaptersOnly;

  bool get isFiltering => search.trim().isNotEmpty || hasActiveFilters;

  bool get hasNonDefaultSort =>
      sort != LibrarySort.recentlyUpdated ||
      isAscending != defaultAscendingForSort(LibrarySort.recentlyUpdated);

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
    int? randomSeed,
  }) =>
      LibraryQuery(
        search: search ?? this.search,
        sort: sort ?? this.sort,
        ascending: clearAscending ? null : (ascending ?? this.ascending),
        statusFilters: statusFilters ?? this.statusFilters,
        downloadedOnly: downloadedOnly ?? this.downloadedOnly,
        unreadOnly: unreadOnly ?? this.unreadOnly,
        startedOnly: startedOnly ?? this.startedOnly,
        trackedOnly: trackedOnly ?? this.trackedOnly,
        newChaptersOnly: newChaptersOnly ?? this.newChaptersOnly,
        randomSeed: randomSeed ?? this.randomSeed,
      );
}

List<Bookmark> applyLibraryPipeline(
  List<Bookmark> items,
  LibraryQuery query, {
  bool Function(Bookmark)? isDownloaded,
  bool Function(Bookmark)? isTracked,
  int Function(Bookmark)? newChaptersCount,
  DateTime? Function(Bookmark)? lastChapterUpdateAt,
}) {
  final q = query.search.trim().toLowerCase();
  final out = <Bookmark>[
    for (final b in items)
      if ((q.isEmpty || b.title.toLowerCase().contains(q)) &&
          (query.statusFilters.isEmpty ||
              query.statusFilters.contains(b.status)) &&
          (!query.downloadedOnly || (isDownloaded?.call(b) ?? false)) &&
          (!query.unreadOnly || b.unreadCount > 0) &&
          (!query.startedOnly || b.hasProgress) &&
          (!query.trackedOnly || (isTracked?.call(b) ?? false)) &&
          (!query.newChaptersOnly || (newChaptersCount?.call(b) ?? 0) > 0))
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
        final cmp = a.unreadCount.compareTo(b.unreadCount) * dir;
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
  });

  final LibraryDisplayMode displayMode;
  final int itemsPerRow;
  final bool showDownloadedBadge;
  final bool showUnreadBadge;
  final bool showTrackerBadge;
  final bool showNewChaptersBadge;
  final bool showCategoryTabs;
  final bool showItemCount;

  static const _kMode = 'koma_lib_display_mode';
  static const _kColumns = 'koma_lib_items_per_row';
  static const _kShowDownloaded = 'koma_lib_show_downloaded_badge';
  static const _kShowUnread = 'koma_lib_show_unread_badge';
  static const _kShowTracker = 'koma_lib_show_tracker_badge';
  static const _kShowNewChapters = 'koma_lib_show_new_chapters_badge';
  static const _kShowCategories = 'koma_lib_show_category_tabs';
  static const _kShowItemCount = 'koma_lib_show_item_count';

  LibraryDisplayPrefs copyWith({
    LibraryDisplayMode? displayMode,
    int? itemsPerRow,
    bool? showDownloadedBadge,
    bool? showUnreadBadge,
    bool? showTrackerBadge,
    bool? showNewChaptersBadge,
    bool? showCategoryTabs,
    bool? showItemCount,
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
    ]);
  }
}
