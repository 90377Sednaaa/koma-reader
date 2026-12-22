part of 'library_screen.dart';

String _sortLabel(LibrarySort sort) => switch (sort) {
      LibrarySort.recentlyUpdated => 'Recently updated',
      LibrarySort.latestChapterUpdate => 'Last chapter update',
      LibrarySort.title => 'Alphabetically',
      LibrarySort.totalChapters => 'Total chapters',
      LibrarySort.unreadCount => 'Unread count',
      LibrarySort.progress => 'Progress',
      LibrarySort.dateAdded => 'Date added',
      LibrarySort.trackerMean => 'Tracker score',
      LibrarySort.random => 'Random',
    };

String _groupByLabel(LibraryGroupBy group) => switch (group) {
      LibraryGroupBy.defaultCategories => 'Categories',
      LibraryGroupBy.status => 'Status',
      LibraryGroupBy.source => 'Source',
      LibraryGroupBy.tracker => 'Tracker',
      LibraryGroupBy.ungrouped => 'Ungrouped',
    };

String _displayModeLabel(LibraryDisplayMode mode) => switch (mode) {
      LibraryDisplayMode.compactGrid => 'Compact grid',
      LibraryDisplayMode.comfortableGrid => 'Comfortable grid',
      LibraryDisplayMode.coverOnlyGrid => 'Cover-only grid',
      LibraryDisplayMode.list => 'List',
    };

/// Tracker status names shown as filter pills: (label, Bookmark.status).
const List<(String, String)> _statusOptions = [
  ('Reading', 'reading'),
  ('Completed', 'completed'),
  ('On hold', 'onHold'),
  ('Dropped', 'dropped'),
  ('Plan to read', 'planToRead'),
];

/// Clean, single-row Mihon-inspired top bar for Library.
///
/// In default mode it shows `Library` (plus an optional muted item-count pill)
/// on the left and two borderless icon actions (Search, Sort & Filter) on the
/// right. Tapping Search smoothly morphs the row in-place into an inline
/// borderless search field without dedicating a permanent chrome row to it.
class _LibraryTopBar extends StatelessWidget {
  const _LibraryTopBar({
    required this.title,
    this.onTitleTap,
    required this.searchOpen,
    required this.searchController,
    required this.searchFocus,
    required this.onOpenSearch,
    required this.onCloseSearch,
    required this.onSearchChanged,
    required this.onOpenFilterSheet,
    required this.filterActive,
    required this.itemCount,
    required this.showItemCount,
  });

  final String title;
  final VoidCallback? onTitleTap;
  final bool searchOpen;
  final TextEditingController searchController;
  final FocusNode searchFocus;
  final VoidCallback onOpenSearch;
  final VoidCallback onCloseSearch;
  final VoidCallback onSearchChanged;
  final VoidCallback onOpenFilterSheet;
  final bool filterActive;
  final int itemCount;
  final bool showItemCount;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Material(
      type: MaterialType.transparency,
      child: SizedBox(
        height: 54,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 12, 0),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 190),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            child: searchOpen
                ? Row(
                    key: const ValueKey('library_top_search'),
                    children: [
                      _TopBarIconButton(
                        icon: Icons.arrow_back_rounded,
                        tooltip: 'Close search',
                        onTap: onCloseSearch,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: TextField(
                          controller: searchController,
                          focusNode: searchFocus,
                          onChanged: (_) => onSearchChanged(),
                          cursorColor: colors.primary,
                          style: context.komaText.body.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                          decoration: InputDecoration(
                            hintText: 'Search library',
                            hintStyle: context.komaText.bodySmall,
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            isDense: true,
                            contentPadding: EdgeInsets.zero,
                          ),
                        ),
                      ),
                      if (searchController.text.isNotEmpty)
                        _TopBarIconButton(
                          icon: Icons.close_rounded,
                          tooltip: 'Clear search',
                          onTap: () {
                            searchController.clear();
                            onSearchChanged();
                          },
                        ),
                      _TopBarIconButton(
                        icon: Icons.tune_rounded,
                        tooltip: 'Filter, sort & display',
                        onTap: onOpenFilterSheet,
                        active: filterActive,
                      ),
                    ],
                  )
                : Row(
                    key: const ValueKey('library_top_title'),
                    children: [
                      Expanded(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: onTitleTap == null
                                  ? Text(
                                      title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .headlineSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: -0.4,
                                          ),
                                    )
                                  : PressableScale(
                                      key: const ValueKey(
                                        'library_hidden_tabs_title_trigger',
                                      ),
                                      onTap: onTitleTap,
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Flexible(
                                            child: Text(
                                              title,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(context)
                                                  .textTheme
                                                  .headlineSmall
                                                  ?.copyWith(
                                                    fontWeight: FontWeight.w800,
                                                    letterSpacing: -0.4,
                                                  ),
                                            ),
                                          ),
                                          const SizedBox(width: 2),
                                          Icon(
                                            Icons.keyboard_arrow_down_rounded,
                                            size: 22,
                                            color: colors.textMuted,
                                          ),
                                        ],
                                      ),
                                    ),
                            ),
                            if (showItemCount) ...[
                              const SizedBox(width: 8),
                              Container(
                                key: const ValueKey('library_item_count_badge'),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2.5,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.surfaceHigh,
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: context.komaHairline(
                                      Colors.white.withValues(alpha: 0.08),
                                    ),
                                  ),
                                ),
                                child: Text(
                                  '$itemCount',
                                  style: context.komaText.meta.copyWith(
                                    fontWeight: FontWeight.w700,
                                    color: colors.textMuted,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(width: 4),
                      _TopBarIconButton(
                        icon: Icons.search_rounded,
                        tooltip: 'Search library',
                        onTap: onOpenSearch,
                      ),
                      const SizedBox(width: 2),
                      _TopBarIconButton(
                        icon: Icons.tune_rounded,
                        tooltip: 'Filter, sort & display',
                        onTap: onOpenFilterSheet,
                        active: filterActive,
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

class _TopBarIconButton extends StatelessWidget {
  const _TopBarIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Tooltip(
      message: tooltip,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          PressableScale(
            onTap: onTap,
            child: SizedBox(
              width: 40,
              height: 40,
              child: Center(
                child: Icon(
                  icon,
                  size: 22,
                  color: active ? colors.primary : colors.textPrimary,
                ),
              ),
            ),
          ),
          if (active)
            Positioned(
              top: 7,
              right: 7,
              child: Container(
                width: 5,
                height: 5,
                decoration: BoxDecoration(
                  color: colors.primary,
                  shape: BoxShape.circle,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return KomaGlassPill(
      label: label,
      selected: selected,
      compact: true,
      onTap: onTap,
    );
  }
}

/// Unified Mihon-style 3-tab glass sheet (`Filter | Sort | Display`) owning one
/// shared [LibraryQuery] and [LibraryDisplayPrefs] state so switching tabs
/// never overwrites changes made on another tab. `Clear` sits in the top header
/// and every change commits live (no bottom Done button).
class _LibrarySortFilterSheet extends StatefulWidget {
  const _LibrarySortFilterSheet({
    required this.initialQuery,
    required this.initialPrefs,
    required this.downloadedCount,
    required this.onQueryChanged,
    required this.onPrefsChanged,
  });

  final LibraryQuery initialQuery;
  final LibraryDisplayPrefs initialPrefs;
  final int downloadedCount;
  final ValueChanged<LibraryQuery> onQueryChanged;
  final ValueChanged<LibraryDisplayPrefs> onPrefsChanged;

  @override
  State<_LibrarySortFilterSheet> createState() =>
      _LibrarySortFilterSheetState();
}

class _LibrarySortFilterSheetState extends State<_LibrarySortFilterSheet> {
  late LibraryQuery _query = widget.initialQuery;
  late LibraryDisplayPrefs _prefs = widget.initialPrefs;

  void _updateQuery(LibraryQuery next) {
    setState(() => _query = next);
    widget.onQueryChanged(next);
  }

  void _updatePrefs(LibraryDisplayPrefs next) {
    setState(() => _prefs = next);
    widget.onPrefsChanged(next);
  }

  void _clearFilters() {
    _updateQuery(
      _query.copyWith(
        statusFilters: const {},
        downloadedOnly: false,
        unreadOnly: false,
        startedOnly: false,
        trackedOnly: false,
        newChaptersOnly: false,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return KomaGlassSheet(
      title: 'Filter & display',
      maxHeight: MediaQuery.sizeOf(context).height * 0.85,
      trailingAction: _query.hasActiveFilters
          ? TextButton(
              key: const ValueKey('library_filter_clear_button'),
              style: TextButton.styleFrom(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: const EdgeInsets.symmetric(horizontal: 10),
                foregroundColor: colors.primary,
              ),
              onPressed: _clearFilters,
              child: const Text(
                'Clear',
                style: TextStyle(fontWeight: FontWeight.w700),
              ),
            )
          : null,
      child: DefaultTabController(
        length: 3,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TabBar.secondary(
              dividerColor: context.komaHairline(
                Colors.white.withValues(alpha: 0.08),
              ),
              indicatorColor: colors.primary,
              indicatorWeight: 2.5,
              labelColor: colors.textPrimary,
              unselectedLabelColor: colors.textMuted,
              labelStyle: context.komaText.label.copyWith(
                fontWeight: FontWeight.w700,
                fontSize: KomaText.sizeBodySmall,
              ),
              tabs: const [
                Tab(text: 'Filter'),
                Tab(text: 'Sort'),
                Tab(text: 'Display'),
              ],
            ),
            SizedBox(
              height: 368,
              child: TabBarView(
                children: [
                  _FilterTab(
                    query: _query,
                    downloadedCount: widget.downloadedCount,
                    onChanged: _updateQuery,
                  ),
                  _SortTab(
                    query: _query,
                    onPick: _updateQuery,
                  ),
                  _DisplayTab(
                    prefs: _prefs,
                    onChanged: _updatePrefs,
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Filter tab of the unified Mihon-style sheet: quick boolean filters
/// (Downloaded, Unread, Started, Tracked, New chapters) + reading status pills.
class _FilterTab extends StatelessWidget {
  const _FilterTab({
    required this.query,
    required this.downloadedCount,
    required this.onChanged,
  });

  final LibraryQuery query;
  final int downloadedCount;
  final ValueChanged<LibraryQuery> onChanged;

  void _toggleStatus(String status) {
    final next = Set<String>.from(query.statusFilters);
    next.contains(status) ? next.remove(status) : next.add(status);
    onChanged(query.copyWith(statusFilters: next));
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final downloadedLabel = downloadedCount > 0
        ? 'Downloaded ($downloadedCount)'
        : 'Downloaded';
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _TriStateFilterRow(
            label: downloadedLabel,
            state: query.downloadedFilter,
            onChanged: (s) => onChanged(query.copyWith(downloadedFilter: s)),
          ),
          _TriStateFilterRow(
            label: 'Unread',
            state: query.unreadFilter,
            onChanged: (s) => onChanged(query.copyWith(unreadFilter: s)),
          ),
          _TriStateFilterRow(
            label: 'Started',
            state: query.startedFilter,
            onChanged: (s) => onChanged(query.copyWith(startedFilter: s)),
          ),
          _TriStateFilterRow(
            label: 'Tracked',
            state: query.trackedFilter,
            onChanged: (s) => onChanged(query.copyWith(trackedFilter: s)),
          ),
          _TriStateFilterRow(
            label: 'New chapters',
            state: query.newChaptersFilter,
            onChanged: (s) => onChanged(query.copyWith(newChaptersFilter: s)),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Divider(
              height: 1,
              color: context.komaHairline(Colors.white.withValues(alpha: 0.08)),
            ),
          ),
          Text(
            'Status',
            style: context.komaText.label.copyWith(
              fontWeight: FontWeight.w700,
              color: colors.textMuted,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final option in _statusOptions)
                _StatusPill(
                  label: option.$1,
                  selected: query.statusFilters.contains(option.$2),
                  onTap: () => _toggleStatus(option.$2),
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Divider(
              height: 1,
              color: context.komaHairline(Colors.white.withValues(alpha: 0.08)),
            ),
          ),
          Text(
            'Group by',
            style: context.komaText.label.copyWith(
              fontWeight: FontWeight.w700,
              color: colors.textMuted,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final group in LibraryGroupBy.values)
                _StatusPill(
                  label: _groupByLabel(group),
                  selected: query.groupBy == group,
                  onTap: () => onChanged(query.copyWith(groupBy: group)),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Sort tab of the unified Mihon-style sheet: direction-toggleable rows.
/// Tapping the active sort flips ascending/descending (or reshuffles Random).
class _SortTab extends StatelessWidget {
  const _SortTab({
    required this.query,
    required this.onPick,
  });

  final LibraryQuery query;
  final ValueChanged<LibraryQuery> onPick;

  void _selectSort(LibrarySort sort) {
    final LibraryQuery next;
    if (sort == LibrarySort.random) {
      next = query.copyWith(
        sort: sort,
        ascending: false,
        randomSeed: query.randomSeed + 1,
      );
    } else if (query.sort == sort) {
      next = query.copyWith(ascending: !query.isAscending);
    } else {
      next = query.copyWith(
        sort: sort,
        ascending: defaultAscendingForSort(sort),
      );
    }
    onPick(next);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Column(
        children: [
          for (final sort in LibrarySort.values)
            PressableScale(
              onTap: () => _selectSort(sort),
              child: Container(
                height: 46,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    SizedBox(
                      width: 28,
                      child: query.sort == sort
                          ? Icon(
                              sort == LibrarySort.random
                                  ? Icons.shuffle_rounded
                                  : (query.isAscending
                                      ? Icons.arrow_upward_rounded
                                      : Icons.arrow_downward_rounded),
                              size: 19,
                              color: colors.primary,
                            )
                          : null,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        _sortLabel(sort),
                        style: context.komaText.bodyStrong.copyWith(
                          fontWeight: query.sort == sort
                              ? FontWeight.w800
                              : FontWeight.w600,
                          color: query.sort == sort
                              ? colors.primary
                              : colors.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Display tab of the unified Mihon-style sheet: display mode chips, items per
/// row slider, overlay badge checkboxes, and tab chrome checkboxes.
class _DisplayTab extends StatelessWidget {
  const _DisplayTab({
    required this.prefs,
    required this.onChanged,
  });

  final LibraryDisplayPrefs prefs;
  final ValueChanged<LibraryDisplayPrefs> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isList = prefs.displayMode == LibraryDisplayMode.list;
    return SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Display mode',
            style: context.komaText.label.copyWith(
              fontWeight: FontWeight.w700,
              color: colors.textMuted,
            ),
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final mode in LibraryDisplayMode.values)
                _StatusPill(
                  label: _displayModeLabel(mode),
                  selected: prefs.displayMode == mode,
                  onTap: () => onChanged(prefs.copyWith(displayMode: mode)),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            key: const ValueKey('library_items_per_row_container'),
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: context.komaHairline(
                  Colors.white.withValues(alpha: 0.08),
                ),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'Items per row',
                      style: context.komaText.label.copyWith(
                        fontWeight: FontWeight.w700,
                        color: isList
                            ? colors.textMuted.withValues(alpha: 0.45)
                            : colors.textPrimary,
                      ),
                    ),
                    const Spacer(),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: isList
                            ? colors.surfaceHigh
                            : colors.primary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        isList ? '—' : '${prefs.itemsPerRow}',
                        style: context.komaText.meta.copyWith(
                          fontWeight: FontWeight.w800,
                          color: isList ? colors.textMuted : colors.primary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Slider(
                  value: prefs.itemsPerRow.toDouble(),
                  min: 2,
                  max: 5,
                  divisions: 3,
                  onChanged: isList
                      ? null
                      : (v) =>
                          onChanged(prefs.copyWith(itemsPerRow: v.round())),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (var n = 2; n <= 5; n++)
                        Text(
                          '$n',
                          style: context.komaText.meta.copyWith(
                            fontSize: 11,
                            fontWeight: !isList && prefs.itemsPerRow == n
                                ? FontWeight.w800
                                : FontWeight.w500,
                            color: isList
                                ? colors.textMuted.withValues(alpha: 0.35)
                                : prefs.itemsPerRow == n
                                    ? colors.primary
                                    : colors.textMuted,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Text(
            'Overlay',
            style: context.komaText.label.copyWith(
              fontWeight: FontWeight.w700,
              color: colors.textMuted,
            ),
          ),
          const SizedBox(height: 4),
          _SheetCheckboxRow(
            label: 'Downloaded chapters',
            value: prefs.showDownloadedBadge,
            onChanged: (v) => onChanged(prefs.copyWith(showDownloadedBadge: v)),
          ),
          _SheetCheckboxRow(
            label: 'Unread chapters',
            value: prefs.showUnreadBadge,
            onChanged: (v) => onChanged(prefs.copyWith(showUnreadBadge: v)),
          ),
          _SheetCheckboxRow(
            label: 'Tracker badge',
            value: prefs.showTrackerBadge,
            onChanged: (v) => onChanged(prefs.copyWith(showTrackerBadge: v)),
          ),
          _SheetCheckboxRow(
            label: 'New chapters badge',
            value: prefs.showNewChaptersBadge,
            onChanged: (v) =>
                onChanged(prefs.copyWith(showNewChaptersBadge: v)),
          ),
          _SheetCheckboxRow(
            label: 'Continue play button',
            value: prefs.showContinueButton,
            onChanged: (v) =>
                onChanged(prefs.copyWith(showContinueButton: v)),
          ),
          const SizedBox(height: 10),
          Text(
            'Tabs',
            style: context.komaText.label.copyWith(
              fontWeight: FontWeight.w700,
              color: colors.textMuted,
            ),
          ),
          const SizedBox(height: 4),
          _SheetCheckboxRow(
            label: 'Show category tabs',
            value: prefs.showCategoryTabs,
            onChanged: (v) => onChanged(prefs.copyWith(showCategoryTabs: v)),
          ),
          _SheetCheckboxRow(
            label: 'Show number of items',
            value: prefs.showItemCount,
            onChanged: (v) => onChanged(prefs.copyWith(showItemCount: v)),
          ),
        ],
      ),
    );
  }
}

class _TriStateFilterRow extends StatelessWidget {
  const _TriStateFilterRow({
    required this.label,
    required this.state,
    required this.onChanged,
  });

  final String label;
  final LibraryFilterState state;
  final ValueChanged<LibraryFilterState> onChanged;

  LibraryFilterState get _next => switch (state) {
        LibraryFilterState.off => LibraryFilterState.include,
        LibraryFilterState.include => LibraryFilterState.exclude,
        LibraryFilterState.exclude => LibraryFilterState.off,
      };

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final bool? checkboxValue = switch (state) {
      LibraryFilterState.off => false,
      LibraryFilterState.include => true,
      LibraryFilterState.exclude => null,
    };
    return InkWell(
      onTap: () => onChanged(_next),
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        height: 42,
        child: Row(
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                tristate: true,
                value: checkboxValue,
                onChanged: (_) => onChanged(_next),
                activeColor: state == LibraryFilterState.exclude
                    ? AppColors.danger
                    : colors.primary,
                side: BorderSide(
                  color: colors.textMuted.withValues(alpha: 0.65),
                  width: 1.6,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                style: context.komaText.body.copyWith(
                  fontWeight: FontWeight.w500,
                  color: colors.textPrimary,
                ),
              ),
            ),
            if (state == LibraryFilterState.exclude)
              Text(
                'Excluded',
                style: context.komaText.meta.copyWith(
                  color: AppColors.danger,
                  fontWeight: FontWeight.w700,
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SheetCheckboxRow extends StatelessWidget {
  const _SheetCheckboxRow({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return InkWell(
      onTap: () => onChanged(!value),
      borderRadius: BorderRadius.circular(10),
      child: SizedBox(
        height: 42,
        child: Row(
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                value: value,
                onChanged: (v) => onChanged(v ?? false),
                activeColor: colors.primary,
                side: BorderSide(
                  color: colors.textMuted.withValues(alpha: 0.65),
                  width: 1.6,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(4),
                ),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                style: context.komaText.body.copyWith(
                  fontWeight: FontWeight.w500,
                  color: colors.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}


/// Category assignment sheet content: tri-state checkboxes for bulk edits
/// (`true` = all selected, `null` = mixed/preserve, `false` = none/remove)
/// plus a free-text Add row. Owns its TextEditingController - the sheet stays
/// mounted through its exit animation, so the controller must too.
class _CategorySheet extends StatefulWidget {
  const _CategorySheet({
    required this.selectedCount,
    required this.initialAll,
    required this.initialPartial,
    required this.onApply,
  });

  final int selectedCount;
  final Set<String> initialAll;
  final Set<String> initialPartial;
  final void Function(Set<String> toAdd, Set<String> toRemove) onApply;

  @override
  State<_CategorySheet> createState() => _CategorySheetState();
}

class _CategorySheetState extends State<_CategorySheet> {
  late final Map<String, bool?> _state = {
    for (final name in widget.initialAll) name: true,
    for (final name in widget.initialPartial) name: null,
  };
  late final Set<String> _initiallyPartial = {
    for (final name in widget.initialPartial) name.toLowerCase(),
  };
  final TextEditingController _newController = TextEditingController();

  @override
  void dispose() {
    _newController.dispose();
    super.dispose();
  }

  /// Known rows = provider-ordered names plus anything tracked here.
  List<String> get _known {
    final provider = context.read<BookmarkProvider>();
    final ordered = List<String>.from(provider.categoryNames);
    final seenLower = ordered.map((c) => c.toLowerCase()).toSet();
    final extras = <String>[
      for (final name in _state.keys)
        if (seenLower.add(name.toLowerCase())) name,
    ]..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return [...ordered, ...extras];
  }

  void _addNew() {
    final input = _newController.text.trim();
    if (input.isEmpty) return;
    // Case-insensitive dedupe: reuse the existing spelling.
    final match = _known.firstWhere(
      (n) => n.toLowerCase() == input.toLowerCase(),
      orElse: () => input,
    );
    setState(() {
      _state[match] = true;
      _newController.clear();
    });
  }

  void _toggleCategory(String name) {
    final current = _state[name];
    final wasPartial = _initiallyPartial.contains(name.toLowerCase());
    setState(() {
      if (wasPartial) {
        // Mixed -> add to all -> remove from all -> preserve mixed.
        if (current == null) {
          _state[name] = true;
        } else if (current == true) {
          _state[name] = false;
        } else {
          _state[name] = null;
        }
      } else {
        _state[name] = current == true ? false : true;
      }
    });
  }

  void _apply() {
    final toAdd = <String>{};
    final toRemove = <String>{};
    _state.forEach((name, val) {
      if (val == true) {
        toAdd.add(name);
      } else if (val == false) {
        toRemove.add(name);
      }
    });
    widget.onApply(toAdd, toRemove);
  }

  Future<void> _showRenameDialog(String oldName) async {
    final provider = context.read<BookmarkProvider>();
    final colors = context.komaColors;
    final controller = TextEditingController(text: oldName);
    final confirmed = await showKomaGlassDialog<bool>(
      context: context,
      title: 'Rename category',
      content: TextField(
        controller: controller,
        autofocus: true,
        cursorColor: colors.primary,
        style: TextStyle(color: colors.textPrimary),
        decoration: InputDecoration(
          hintText: 'Category name',
          hintStyle: TextStyle(color: colors.textMuted),
          isDense: true,
          filled: true,
          fillColor: colors.surface,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text('Cancel', style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: colors.primary),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Rename'),
        ),
      ],
    );

    if (confirmed == true && mounted) {
      final newName = controller.text.trim();
      if (newName.isNotEmpty && newName != oldName) {
        await provider.renameCategory(oldName, newName);
        if (mounted) {
          setState(() {
            if (_state.containsKey(oldName)) {
              final existing = _state.remove(oldName);
              _state[newName] = existing;
            }
            if (_initiallyPartial.remove(oldName.toLowerCase())) {
              _initiallyPartial.add(newName.toLowerCase());
            }
          });
        }
      }
    }
    controller.dispose();
  }

  Future<void> _showDeleteConfirmDialog(String name) async {
    final provider = context.read<BookmarkProvider>();
    final colors = context.komaColors;
    final confirmed = await showKomaGlassDialog<bool>(
      context: context,
      title: 'Delete category',
      content: Text(
        'Delete "$name"? It will be removed from all manga.',
        style: context.komaText.body,
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text('Cancel', style: TextStyle(color: colors.textMuted)),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.danger,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Delete'),
        ),
      ],
    );

    if (confirmed == true && mounted) {
      await provider.deleteCategory(name);
      if (mounted) {
        setState(() {
          _state.removeWhere((k, _) => k.toLowerCase() == name.toLowerCase());
          _initiallyPartial.remove(name.toLowerCase());
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final known = _known;
    final maxListHeight = MediaQuery.sizeOf(context).height * 0.32;
    return KomaGlassSheet(
      title: 'Categories',
      subtitle: 'Applies to ${widget.selectedCount} selected '
          '${widget.selectedCount == 1 ? 'title' : 'titles'}.',
      avoidKeyboard: true,
      handleKey: const ValueKey('category_sheet_handle'),
      maxHeight: MediaQuery.sizeOf(context).height * 0.90,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (known.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                child: Text(
                  'No categories yet - add one below.',
                  style: context.komaText.bodySmall,
                ),
              )
            else
              // A long list scrolls within a cap instead of stretching the
              // sheet past the screen.
              SizedBox(
                height: math.min(known.length * 48.0, maxListHeight),
                child: ListView.builder(
                  itemExtent: 48.0,
                  padding: EdgeInsets.zero,
                  itemCount: known.length,
                  itemBuilder: (context, index) {
                    final name = known[index];
                    return CheckboxListTile(
                      contentPadding:
                          const EdgeInsets.only(left: 20, right: 8),
                      controlAffinity: ListTileControlAffinity.leading,
                      activeColor: colors.primary,
                      dense: true,
                      tristate: true,
                      value: _state.containsKey(name) ? _state[name] : false,
                      title: Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: context.komaText.bodyStrong,
                      ),
                      secondary: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: Icon(Icons.edit_outlined,
                                size: 18, color: colors.textMuted),
                            tooltip: 'Rename category',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => _showRenameDialog(name),
                          ),
                          IconButton(
                            icon: Icon(Icons.delete_outline_rounded,
                                size: 18,
                                color: AppColors.danger
                                    .withValues(alpha: 0.85)),
                            tooltip: 'Delete category',
                            visualDensity: VisualDensity.compact,
                            onPressed: () =>
                                _showDeleteConfirmDialog(name),
                          ),
                        ],
                      ),
                      onChanged: (_) => _toggleCategory(name),
                    );
                  },
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _newController,
                      onSubmitted: (_) => _addNew(),
                      cursorColor: colors.primary,
                      style: context.komaText.body,
                      decoration: InputDecoration(
                        hintText: 'New category',
                        hintStyle: context.komaText.bodySmall,
                        isDense: true,
                        filled: true,
                        fillColor: colors.surface,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  PressableScale(
                    onTap: _addNew,
                    child: Container(
                      height: 44,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      decoration: BoxDecoration(
                        color: colors.textMuted.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(14),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        'Add',
                        style: context.komaText.label.copyWith(
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
              child: SizedBox(
                width: double.infinity,
                height: 48,
                child: FilledButton(
                  style:
                      FilledButton.styleFrom(backgroundColor: colors.primary),
                  onPressed: _apply,
                  child: const Text('Apply'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

