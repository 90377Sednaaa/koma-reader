import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models/bookmark.dart';
import '../../models/detail_args.dart';
import '../../models/manga.dart';
import '../../providers/bookmark_provider.dart';
import '../../providers/catalog_provider.dart';
import '../../providers/tracker_provider.dart';
import '../../providers/updates_provider.dart';
import '../../services/bookmark_source_entry.dart';
import '../../services/chapter_source.dart';
import '../../services/download_service.dart';
import '../../services/koma_expressions.dart';
import '../../services/metadata/manga_metadata_service.dart';
import '../../services/mihon/mihon_extension_model.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/cover_hero.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/downloaded_badge.dart';
import '../../widgets/glow_button.dart';
import '../../widgets/koma_expressive_progress.dart';
import '../../widgets/koma_snackbar.dart';
import '../../widgets/pressable.dart';
import '../../widgets/shell_metrics.dart';
import '../../tracker/tracker_service_id.dart';
import '../../widgets/tracker_badge.dart';
import '../../widgets/glass/glass.dart';
import '../migration/migration_sheet.dart';
import 'library_pipeline.dart';

part 'library_controls.dart';
part 'library_grid.dart';

/// Saved titles and reading progress, straight from [BookmarkProvider].
///
/// Both tabs render a two-column cover grid driven by one shared
/// search/sort/status-filter query ([LibraryQuery]); the Continue tab lists
/// entries with reading progress, the Saved tab every bookmark.
///
/// Removal is selection-based: long-press any card to enter selection
/// mode, tap more cards to bulk-select, then use the bottom bar's action
/// (Remove on Saved, Clear on Continue).
class LibraryScreen extends StatefulWidget {
  const LibraryScreen({
    super.key,
    this.onExplore,
    this.onSelectionModeChanged,
    this.onSelectionBarChanged,
  });

  /// Jumps the shell to another tab (used by empty states).
  final ValueChanged<int>? onExplore;

  /// Notifies parent shell when selection mode activates/deactivates.
  final ValueChanged<bool>? onSelectionModeChanged;

  /// Notifies parent shell with the floating selection bar widget when selection
  /// mode is active, or null when inactive. This allows the shell to host the
  /// selection bar directly in [Scaffold.bottomNavigationBar], replacing the pill nav bar.
  final ValueChanged<Widget?>? onSelectionBarChanged;

  @override
  State<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends State<LibraryScreen>
    with TickerProviderStateMixin {
  final TextEditingController _search = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  late TabController _tabController;

  LibraryQuery _query = const LibraryQuery();
  LibraryDisplayPrefs _displayPrefs = const LibraryDisplayPrefs();

  /// Tracks the category names backing the current [_tabController] so we can
  /// preserve the active category if categories are added, renamed, or reordered.
  List<String> _syncedCategories = const [];
  bool _searchOpen = false;
  bool _isSelecting = false;
  bool _showUpdateBanner = true;
  bool _wasCheckingUpdates = false;
  final Map<int, bool> _tabScrolled = {};

  bool get _activeTabScrolled => _tabScrolled[_tabController.index] ?? false;

  void _setTabScrolled(int tabIndex, bool scrolled) {
    if ((_tabScrolled[tabIndex] ?? false) == scrolled) return;
    if (!mounted) return;
    setState(() => _tabScrolled[tabIndex] = scrolled);
  }

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this)
      ..addListener(_onTabChanged);
    unawaited(_loadDisplayPrefs());
    unawaited(_loadQuery());
  }

  void _syncTabController(List<String> categories) {
    final targetLength = 2 + categories.length;
    if (_tabController.length == targetLength &&
        _listsEqual(_syncedCategories, categories)) {
      return;
    }

    final prevIndex = _tabController.index;
    final prevCategory = prevIndex >= 2 && prevIndex - 2 < _syncedCategories.length
        ? _syncedCategories[prevIndex - 2]
        : null;

    var nextIndex = prevIndex;
    if (prevCategory != null) {
      final newCatIdx = categories.indexOf(prevCategory);
      nextIndex = newCatIdx != -1 ? 2 + newCatIdx : 1;
    }
    if (nextIndex >= targetLength) {
      nextIndex = targetLength - 1;
    }

    final old = _tabController;
    old.removeListener(_onTabChanged);
    _tabController = TabController(
      length: targetLength,
      initialIndex: nextIndex,
      vsync: this,
    )..addListener(_onTabChanged);
    _syncedCategories = List<String>.unmodifiable(categories);
    // Defer disposal until after the current build frame so TabBar/TabBarView
    // elements referencing the outgoing controller cleanly detach first.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      old.dispose();
    });
  }

  static bool _listsEqual(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  String? get _activeCategory {
    final idx = _tabController.index;
    if (idx >= 2 && idx - 2 < _syncedCategories.length) {
      return _syncedCategories[idx - 2];
    }
    return null;
  }

  Future<void> _loadDisplayPrefs() async {
    final loaded = await LibraryDisplayPrefs.load();
    if (!mounted) return;
    setState(() => _displayPrefs = loaded);
  }

  Future<void> _loadQuery() async {
    final loaded = await LibraryQuery.load();
    if (!mounted) return;
    if (_query.differsInPersistedFieldsFrom(const LibraryQuery())) return;
    setState(() => _query = loaded.copyWith(search: _query.search));
  }

  void _onTabChanged() {
    if (!mounted) return;
    setState(() {});
  }

  void _onSelectionChanged(bool selecting) {
    if (_isSelecting != selecting) {
      _isSelecting = selecting;
      widget.onSelectionModeChanged?.call(selecting);
    }
  }

  void _onSelectionBarChanged(Widget? bar) {
    widget.onSelectionBarChanged?.call(bar);
  }

  @override
  void dispose() {
    _tabController.removeListener(_onTabChanged);
    _tabController.dispose();
    _searchFocus.dispose();
    _search.dispose();
    super.dispose();
  }

  void _applyQuery(LibraryQuery query) {
    final shouldPersist = query.differsInPersistedFieldsFrom(_query);
    setState(() => _query = query);
    if (shouldPersist) {
      unawaited(query.save());
    }
  }

  void _applyDisplayPrefs(LibraryDisplayPrefs prefs) {
    setState(() => _displayPrefs = prefs);
    unawaited(prefs.save());
  }

  void _openSearch() {
    setState(() => _searchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _closeSearch() {
    _searchFocus.unfocus();
    if (_search.text.isNotEmpty) {
      _search.clear();
      _applyQuery(_query.copyWith(search: ''));
    }
    setState(() => _searchOpen = false);
  }

  void _onSearchChanged() =>
      _applyQuery(_query.copyWith(search: _search.text));

  void _clearFilters() {
    _search.clear();
    setState(() {
      _searchOpen = false;
      _query = const LibraryQuery();
    });
    unawaited(const LibraryQuery().save());
    if (_tabController.index >= 2) {
      _tabController.animateTo(1);
    }
  }

  /// Unified Mihon-style 3-tab glass sheet: Filter | Sort | Display.
  /// Every change commits live behind the sheet; one shared state keeps
  /// Filter, Sort, Display, and the header Clear action in sync.
  void _showSortFilterSheet(int downloadedCount) {
    showKomaSheetModal<void>(
      context: context,
      builder: (_) => _LibrarySortFilterSheet(
        initialQuery: _query,
        initialPrefs: _displayPrefs,
        downloadedCount: downloadedCount,
        onQueryChanged: _applyQuery,
        onPrefsChanged: _applyDisplayPrefs,
      ),
    );
  }

  Future<void> _refreshLibraryUpdates({String? categoryOverride}) async {
    UpdatesProvider? updates;
    CatalogProvider? catalog;
    try {
      updates = context.read<UpdatesProvider?>();
      catalog = context.read<CatalogProvider?>();
    } catch (_) {}
    if (updates == null || catalog == null) return;
    final bookmarks = context.read<BookmarkProvider>().all;
    final sources = catalog.orderedSources;
    final category = categoryOverride ?? _activeCategory;
    if (category != null) {
      await updates.refreshCategory(category, bookmarks, sources: sources);
    } else {
      await updates.refresh(
        bookmarks,
        sources: sources,
        force: true,
        respectCategories: true,
      );
    }
  }

  void _showQuickJumpSheet({
    required List<String> tabLabels,
    required List<int> tabCounts,
  }) {
    final activeIdx = _tabController.index;
    showKomaGlassSheet<void>(
      context: context,
      title: 'Jump to',
      builder: (sheetCtx) => LayoutBuilder(
        builder: (ctx, constraints) {
          final maxH = constraints.maxHeight.isFinite
              ? constraints.maxHeight
              : 380.0;
          final height = math.min(tabLabels.length * 56.0 + 12.0, maxH);
          return SizedBox(
            height: height,
            child: ListView.builder(
              key: const Key('library_quick_jump_list'),
              primary: false,
              padding: const EdgeInsets.only(bottom: 12),
              itemCount: tabLabels.length,
              itemBuilder: (ctx, index) {
                final selected = index == activeIdx;
                final colors = ctx.komaColors;
                return ListTile(
                  title: Text(
                    tabLabels[index],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ctx.komaText.bodyStrong.copyWith(
                      color: selected ? colors.primary : colors.textPrimary,
                    ),
                  ),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        '${tabCounts[index]}',
                        style: ctx.komaText.meta.copyWith(
                          fontWeight: FontWeight.w700,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      if (selected) ...[
                        const SizedBox(width: 8),
                        Icon(
                          Icons.check_rounded,
                          size: 18,
                          color: colors.primary,
                        ),
                      ],
                    ],
                  ),
                  onTap: () {
                    Navigator.of(sheetCtx).pop();
                    if (index < _tabController.length) {
                      _tabController.animateTo(index);
                    }
                  },
                );
              },
            ),
          );
        },
      ),
    );
  }

  Widget _buildSavedTabPage({
    required BuildContext context,
    required List<Bookmark> entries,
    required String? categoryName,
    required UpdatesProvider? updates,
    required bool canCheckUpdates,
    required bool isCheckingUpdates,
    required int newTitlesCount,
    required LibraryQuery savedQuery,
    required double topInset,
    required int tabIndex,
  }) {
    final colors = context.komaColors;
    final hasTopBanner = isCheckingUpdates || newTitlesCount > 0;
    final grid = _LibraryGrid(
      items: entries,
      displayPrefs: _displayPrefs,
      onExplore: widget.onExplore,
      onSelectionModeChanged: _onSelectionChanged,
      onSelectionBarChanged:
          widget.onSelectionBarChanged != null ? _onSelectionBarChanged : null,
      topInset: hasTopBanner ? 0 : topInset,
      isFiltering: _query.isFiltering || categoryName != null,
      onClearFilters: _clearFilters,
      dismissRemovesEntry: true,
      showCategories: true,
      emptyIcon: Icons.bookmark_add_rounded,
      emptyTitle: categoryName != null
          ? 'No titles in $categoryName'
          : 'Nothing saved yet',
      emptyBody: categoryName != null
          ? 'Long-press any saved title to assign it to this category.'
          : 'Tap the bookmark on any title to keep it - and your reading spot - here.',
    );

    return Column(
      children: [
        if (isCheckingUpdates)
          Padding(
            padding: EdgeInsets.only(top: topInset),
            child: ClipRect(
            child: AnimatedAlign(
              key: const ValueKey('library_update_banner_align'),
              alignment: Alignment.topCenter,
              heightFactor: _showUpdateBanner ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              child: AnimatedOpacity(
                key: const ValueKey('library_update_banner_opacity'),
                opacity: _showUpdateBanner ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                child: Padding(
                  key: const ValueKey('library_update_banner_padding'),
                  padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
                  child: Row(
                    children: [
                      KomaCircularProgressIndicator(
                        size: 16,
                        strokeWidth: 2,
                        color: colors.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Builder(
                          builder: (bannerCtx) {
                            final (scope, checked, total) = bannerCtx.select<
                                UpdatesProvider?, (String?, int, int)>(
                              (u) => (
                                u?.activeRefreshScope,
                                u?.checkedCount ?? 0,
                                u?.totalBatchCount ?? 0,
                              ),
                            );
                            return Text(
                              scope != null
                                  ? 'Checking "$scope" ($checked/$total)'
                                  : 'Checking updates ($checked/$total)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: context.komaText.meta.copyWith(
                                color: colors.textMuted,
                                fontWeight: FontWeight.w600,
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            ),
          ),
        if (newTitlesCount > 0)
          Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              isCheckingUpdates ? 8 : topInset + 8,
              20,
              10,
            ),
            child: Row(
              children: [
                Material(
                  color: savedQuery.newChaptersOnly
                      ? colors.primary.withValues(alpha: 0.2)
                      : colors.surface,
                  shape: StadiumBorder(
                    side: BorderSide(
                      color: savedQuery.newChaptersOnly
                          ? colors.primary
                          : context.komaHairline(
                              Colors.white.withValues(alpha: 0.1),
                            ),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: const ValueKey('library_new_chapters_pill'),
                    onTap: () => setState(() {
                      _query = _query.copyWith(
                        newChaptersOnly: !savedQuery.newChaptersOnly,
                      );
                    }),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 6,
                            height: 6,
                            decoration: const BoxDecoration(
                              color: Color(0xFF10B981),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'New chapters ($newTitlesCount)',
                            style: context.komaText.meta.copyWith(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: savedQuery.newChaptersOnly
                                  ? colors.primary
                                  : colors.textPrimary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (notification.metrics.axis != Axis.vertical) {
                return false;
              }
              _setTabScrolled(tabIndex, notification.metrics.pixels > 4.0);
              if (!isCheckingUpdates) {
                return false;
              }
              if (notification is UserScrollNotification) {
                if (notification.direction == ScrollDirection.reverse &&
                    notification.metrics.pixels > 8 &&
                    _showUpdateBanner) {
                  setState(() => _showUpdateBanner = false);
                } else if (notification.direction == ScrollDirection.forward &&
                    !_showUpdateBanner) {
                  setState(() => _showUpdateBanner = true);
                }
              } else if (notification is ScrollUpdateNotification) {
                final delta = notification.scrollDelta ?? 0;
                if (notification.metrics.pixels <= 0) {
                  if (!_showUpdateBanner) {
                    setState(() => _showUpdateBanner = true);
                  }
                } else if (delta > 4 &&
                    notification.metrics.pixels > 8 &&
                    _showUpdateBanner) {
                  setState(() => _showUpdateBanner = false);
                } else if (delta < -4 && !_showUpdateBanner) {
                  setState(() => _showUpdateBanner = true);
                }
              }
              return false;
            },
            child: canCheckUpdates
                ? RefreshIndicator(
                    edgeOffset: hasTopBanner ? 0 : topInset,
                    color: colors.primary,
                    backgroundColor: colors.surface,
                    notificationPredicate: (n) =>
                        n.depth == 0 && !isCheckingUpdates,
                    onRefresh: () async {
                      unawaited(
                        _refreshLibraryUpdates(categoryOverride: categoryName),
                      );
                    },
                    child: grid,
                  )
                : grid,
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final bookmarks = context.watch<BookmarkProvider>();
    final categories = bookmarks.categoryNames;

    // Narrow provider watches so unrelated tracker ticks or per-title update
    // sweep progress notifications do not rebuild and re-sort every tab.
    context.select<TrackerProvider?, int>(
      (t) => t?.allMappings.length ?? 0,
    );
    final tracker = context.read<TrackerProvider?>();
    final (newTitlesCount, isCheckingUpdates) =
        context.select<UpdatesProvider?, (int, bool)>(
      (u) => (u?.totalNewTitlesCount ?? 0, u?.checking ?? false),
    );
    final updates = context.read<UpdatesProvider?>();
    CatalogProvider? catalog;
    try {
      catalog = context.read<CatalogProvider?>();
    } catch (_) {}
    context.select<DownloadService?, int>(
      (s) => s?.store.totalChapterCount ?? 0,
    );
    final downloadStore = context.read<DownloadService?>()?.store;
    final allBookmarks = bookmarks.all;
    bool isDownloaded(Bookmark b) => (downloadStore?.chapterCount(b.key) ?? 0) > 0;
    bool isTracked(Bookmark b) => tracker?.mappingFor(b.key) != null;
    int newChaptersCount(Bookmark b) => updates?.newCountFor(b.key) ?? 0;
    DateTime? lastChapterUpdateAt(Bookmark b) =>
        updates?.lastCheckedAtFor(b.key);
    double? trackerScore(Bookmark b) {
      final m = tracker?.mappingFor(b.key);
      if (m != null && m.score100 > 0) return m.score100;
      return b.score100 > 0 ? b.score100.toDouble() : null;
    }
    String searchableMeta(Bookmark b) {
      final srcName = catalog?.sourceFor(b.sourceId)?.name ?? '';
      final meta = MangaMetadataService.instance.getCached(
        b.sourceId,
        b.sourceKey,
      );
      final tags = meta?.genres.join(' ') ?? '';
      final authors = meta?.authors.join(' ') ?? '';
      return '$srcName $tags $authors';
    }

    final downloadedBookmarkCount = allBookmarks.where(isDownloaded).length;
    final savedQuery = _query;

    // Never let the Saved tab's "New chapters" filter hide Continue entries.
    final continueEntries = applyLibraryPipeline(
      bookmarks.continueEntries,
      _query.copyWith(newChaptersOnly: false),
      isDownloaded: isDownloaded,
      isTracked: isTracked,
      newChaptersCount: newChaptersCount,
      lastChapterUpdateAt: lastChapterUpdateAt,
      trackerScore: trackerScore,
      searchableMeta: searchableMeta,
    );
    final allSavedEntries = applyLibraryPipeline(
      allBookmarks,
      savedQuery,
      isDownloaded: isDownloaded,
      isTracked: isTracked,
      newChaptersCount: newChaptersCount,
      lastChapterUpdateAt: lastChapterUpdateAt,
      trackerScore: trackerScore,
      searchableMeta: searchableMeta,
    );
    final List<String> groupNames;
    final Map<String, List<Bookmark>> categoryEntries;
    switch (savedQuery.groupBy) {
      case LibraryGroupBy.defaultCategories:
        final built = <String, List<Bookmark>>{
          for (final name in categories)
            name: [
              for (final b in allSavedEntries)
                if (b.categories.contains(name)) b,
            ],
        };
        groupNames = savedQuery.isFiltering
            ? [
                for (final name in categories)
                  if (built[name]!.isNotEmpty) name,
              ]
            : categories;
        categoryEntries = built;
      case LibraryGroupBy.status:
        final built = <String, List<Bookmark>>{};
        for (final b in allSavedEntries) {
          final label = b.status.isEmpty ? 'Unset' : b.status;
          built.putIfAbsent(label, () => []).add(b);
        }
        groupNames = built.keys.toList()..sort();
        categoryEntries = built;
      case LibraryGroupBy.source:
        final built = <String, List<Bookmark>>{};
        for (final b in allSavedEntries) {
          final label = catalog?.sourceFor(b.sourceId)?.name ??
              (b.sourceId.isEmpty ? 'Local' : b.sourceId);
          built.putIfAbsent(label, () => []).add(b);
        }
        groupNames = built.keys.toList()..sort();
        categoryEntries = built;
      case LibraryGroupBy.tracker:
        final built = <String, List<Bookmark>>{};
        for (final b in allSavedEntries) {
          final label =
              tracker?.mappingFor(b.key) != null ? 'Tracked' : 'Untracked';
          built.putIfAbsent(label, () => []).add(b);
        }
        groupNames = built.keys.toList()..sort();
        categoryEntries = built;
      case LibraryGroupBy.ungrouped:
        groupNames = const [];
        categoryEntries = const {};
    }
    _syncTabController(groupNames);

    final tabLabels = ['Continue', 'Saved', ...groupNames];
    final tabCounts = <int>[
      continueEntries.length,
      allSavedEntries.length,
      for (final name in groupNames) categoryEntries[name]!.length,
    ];

    final colors = context.komaColors;
    final canCheckUpdates = updates != null && catalog != null;
    if (isCheckingUpdates && !_wasCheckingUpdates) {
      _showUpdateBanner = true;
    }
    _wasCheckingUpdates = isCheckingUpdates;

    String titleForIndex(int idx) {
      if (_displayPrefs.showCategoryTabs) return 'Library';
      if (idx == 0) return 'Continue';
      if (idx == 1) return 'Library';
      return tabLabels[idx];
    }

    final activeTabHasBanner = _tabController.index > 0 &&
        (isCheckingUpdates || newTitlesCount > 0);
    final topBarHeight = MediaQuery.paddingOf(context).top +
        54.0 +
        (_displayPrefs.showCategoryTabs ? 40.0 : 0.0);

    return PopScope(
      canPop: !_searchOpen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _searchOpen) _closeSearch();
      },
      child: Container(
        color: colors.background,
        child: Stack(
          children: [
            Positioned.fill(
              child: TabBarView(
                controller: _tabController,
                children: [
                  NotificationListener<ScrollNotification>(
                    onNotification: (notification) {
                      if (notification.metrics.axis == Axis.vertical) {
                        _setTabScrolled(0, notification.metrics.pixels > 4.0);
                      }
                      return false;
                    },
                    child: _LibraryGrid(
                      items: continueEntries,
                      displayPrefs: _displayPrefs,
                      onExplore: widget.onExplore,
                      onSelectionModeChanged: _onSelectionChanged,
                      onSelectionBarChanged: widget.onSelectionBarChanged != null
                          ? _onSelectionBarChanged
                          : null,
                      topInset: topBarHeight,
                      isFiltering: _query.isFiltering,
                      onClearFilters: _clearFilters,
                      dismissRemovesEntry: false,
                      emptyIcon: Icons.play_circle_outline_rounded,
                      emptyTitle: 'Nothing in progress',
                      emptyBody:
                          'Open any title and your spot will wait for you here.',
                    ),
                  ),
                  _buildSavedTabPage(
                    context: context,
                    entries: allSavedEntries,
                    categoryName: null,
                    updates: updates,
                    canCheckUpdates: canCheckUpdates,
                    isCheckingUpdates: isCheckingUpdates,
                    newTitlesCount: newTitlesCount,
                    savedQuery: savedQuery,
                    topInset: topBarHeight,
                    tabIndex: 1,
                  ),
                  for (var i = 0; i < groupNames.length; i++)
                    _buildSavedTabPage(
                      context: context,
                      entries: categoryEntries[groupNames[i]]!,
                      categoryName: groupNames[i],
                      updates: updates,
                      canCheckUpdates: canCheckUpdates,
                      isCheckingUpdates: isCheckingUpdates,
                      newTitlesCount: newTitlesCount,
                      savedQuery: savedQuery,
                      topInset: topBarHeight,
                      tabIndex: 2 + i,
                    ),
                ],
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: KomaFrostedTopBar(
                scrolled: _activeTabScrolled && !activeTabHasBanner,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnimatedBuilder(
                      animation: _tabController.animation ?? _tabController,
                      builder: (context, _) {
                        final rawIdx = _tabController.animation != null
                            ? _tabController.animation!.value.round()
                            : _tabController.index;
                        final liveIdx = rawIdx.clamp(0, tabLabels.length - 1);
                        return _LibraryTopBar(
                          title: titleForIndex(liveIdx),
                          onTitleTap: _displayPrefs.showCategoryTabs
                              ? null
                              : () => _showQuickJumpSheet(
                                    tabLabels: tabLabels,
                                    tabCounts: tabCounts,
                                  ),
                          searchOpen: _searchOpen,
                          searchController: _search,
                          searchFocus: _searchFocus,
                          onOpenSearch: _openSearch,
                          onCloseSearch: _closeSearch,
                          onSearchChanged: _onSearchChanged,
                          onOpenFilterSheet: () =>
                              _showSortFilterSheet(downloadedBookmarkCount),
                          filterActive: savedQuery.hasActiveFilters ||
                              savedQuery.hasNonDefaultSort,
                          itemCount: tabCounts[liveIdx],
                          showItemCount: _displayPrefs.showItemCount,
                        );
                      },
                    ),
                    if (_displayPrefs.showCategoryTabs)
                      TabBar.secondary(
                        controller: _tabController,
                        isScrollable: groupNames.isNotEmpty,
                        tabAlignment: groupNames.isNotEmpty
                            ? TabAlignment.start
                            : TabAlignment.fill,
                        dividerColor: _activeTabScrolled
                            ? Colors.transparent
                            : context.komaHairline(
                                Colors.white.withValues(alpha: 0.06),
                              ),
                        indicatorColor: colors.primary,
                        indicatorWeight: 2.5,
                        labelColor: colors.textPrimary,
                        unselectedLabelColor: colors.textMuted,
                        labelStyle: context.komaText.bodySmallStrong.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                        tabs: [
                          for (final label in tabLabels)
                            Tab(
                              height: 40,
                              child: ConstrainedBox(
                                constraints:
                                    const BoxConstraints(maxWidth: 160),
                                child: Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                        ],
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

