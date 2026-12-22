part of 'library_screen.dart';

class _LibraryGrid extends StatefulWidget {
  const _LibraryGrid({
    required this.items,
    required this.displayPrefs,
    required this.onExplore,
    required this.isFiltering,
    required this.onClearFilters,
    required this.dismissRemovesEntry,
    this.showCategories = false,
    this.onSelectionModeChanged,
    this.onSelectionBarChanged,
    this.topInset = 0,
    required this.emptyIcon,
    required this.emptyTitle,
    required this.emptyBody,
  });

  final List<Bookmark> items;
  final LibraryDisplayPrefs displayPrefs;
  final ValueChanged<int>? onExplore;

  /// Whether the shared query is actively searching/filtering. An empty
  /// grid then means "no matches", not an empty library, and gets its own
  /// state with a reset action.
  final bool isFiltering;
  final VoidCallback? onClearFilters;

  /// Whether the selection bar's action removes selected titles entirely
  /// (Saved tab) or just clears their reading positions (Continue tab).
  final bool dismissRemovesEntry;

  /// Whether the selection bar offers the Categories assignment action
  /// (Saved tab only - unsaved titles carry no categories).
  final bool showCategories;

  /// Notifies when selection begins or ends.
  final ValueChanged<bool>? onSelectionModeChanged;

  /// Notifies parent when the selection bar widget should be displayed or cleared.
  final ValueChanged<Widget?>? onSelectionBarChanged;

  /// Top inset reserved for an overlaid frosted top bar.
  final double topInset;

  final IconData emptyIcon;
  final String emptyTitle;
  final String emptyBody;

  @override
  State<_LibraryGrid> createState() => _LibraryGridState();
}

class _LibraryGridState extends State<_LibraryGrid> {
  /// Bookmark keys selected in the current selection session.
  final Set<String> _selected = {};

  bool get _selecting => _selected.isNotEmpty;

  Widget _buildSelectionBar() {
    return _SelectionBar(
      count: _selected.length,
      allSelected: _allSelected,
      onToggleSelectAll: _toggleSelectAll,
      actionLabel: widget.dismissRemovesEntry ? 'Remove' : 'Clear',
      onCancel: () {
        setState(_selected.clear);
        _notifySelectionChanged();
      },
      onAction: _runBulkAction,
      onCategories: widget.showCategories ? _showCategorySheet : null,
      onMigrate: widget.dismissRemovesEntry ? _onMigrateSelected : null,
    );
  }

  void _notifySelectionChanged() {
    widget.onSelectionModeChanged?.call(_selecting);
    widget.onSelectionBarChanged?.call(_selecting ? _buildSelectionBar() : null);
  }

  @override
  void dispose() {
    if (_selecting) {
      widget.onSelectionModeChanged?.call(false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        widget.onSelectionBarChanged?.call(null);
      });
    }
    super.dispose();
  }

  /// Long-press outside selection mode starts one with the pressed card;
  /// while selecting, long-press behaves like tap (toggle).
  void _onLongPress(String key) {
    if (_selecting) {
      _toggle(key);
    } else {
      HapticFeedback.mediumImpact();
      setState(() => _selected
        ..clear()
        ..add(key));
      _notifySelectionChanged();
    }
  }

  void _toggle(String key) {
    HapticFeedback.selectionClick();
    setState(() {
      _selected.contains(key) ? _selected.remove(key) : _selected.add(key);
    });
    _notifySelectionChanged();
  }

  bool get _allSelected =>
      widget.items.isNotEmpty && _selected.length == widget.items.length;

  void _toggleSelectAll() {
    HapticFeedback.selectionClick();
    setState(() {
      if (_allSelected) {
        _selected.clear();
      } else {
        _selected.addAll(widget.items.map((b) => b.key));
      }
    });
    _notifySelectionChanged();
  }

  Future<void> _runBulkAction() async {
    final provider = context.read<BookmarkProvider>();
    final keys = _selected.toList();
    if (keys.isEmpty) return;
    final removes = widget.dismissRemovesEntry;

    // "Select all" + Remove can wipe the whole library in one tap. Single
    // deletes are already confirmed; bulk removal must be too.
    if (removes) {
      final colors = context.komaColors;
      final confirmed = await showKomaGlassDialog<bool>(
        context: context,
        title: 'Remove ${keys.length} title${keys.length == 1 ? '' : 's'}?',
        content: Text(
          'They will leave your Saved library. Reading progress and '
          'downloaded chapters stay on this device, and you can undo this.',
          style: context.komaText.body,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('Cancel',
                style: TextStyle(color: colors.textMuted)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.danger,
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      );
      if (confirmed != true || !mounted) return;
    }

    final removed = <Bookmark>[];
    if (removes) {
      for (final key in keys) {
        final row = provider.forKey(key);
        if (row != null) removed.add(row);
      }
    }
    for (final key in keys) {
      if (removes) {
        unawaited(provider.remove(key));
      } else {
        unawaited(provider.clearContinuePosition(key));
      }
    }
    setState(() => _selected.clear());
    _notifySelectionChanged();

    if (removed.isNotEmpty && mounted) {
      showKomaSnackbar(
        context,
        message: 'Removed ${removed.length} '
            'title${removed.length == 1 ? '' : 's'}',
        actionLabel: 'Undo',
        duration: const Duration(seconds: 6),
        onAction: () => unawaited(provider.restoreBookmarks(removed)),
      );
    }
  }

  /// Category assignment for the current selection. The checkbox set
  /// starts at the INTERSECTION (categories every selected title already
  /// shares); Apply makes each selected title a member of exactly the
  /// checked set - matching Mihon's set-categories dialog. The sheet
  /// widget owns its text controller: a bare .then(dispose) would kill
  /// the controller mid-exit-animation while the TextField still mounts.
  void _showCategorySheet() {
    final provider = context.read<BookmarkProvider>();
    final selectedKeys = _selected.toList();
    final canonicalByLower = <String, String>{};
    for (final name in provider.categoryNames) {
      canonicalByLower.putIfAbsent(name.toLowerCase(), () => name);
    }
    for (final key in selectedKeys) {
      final cats = provider.forKey(key)?.categories ?? const <String>[];
      for (final name in cats) {
        canonicalByLower.putIfAbsent(name.toLowerCase(), () => name);
      }
    }
    final initialAll = <String>{};
    final initialPartial = <String>{};
    canonicalByLower.forEach((lower, canonical) {
      var hits = 0;
      for (final key in selectedKeys) {
        final cats = provider.forKey(key)?.categories ?? const <String>[];
        if (cats.any((c) => c.toLowerCase() == lower)) {
          hits++;
        }
      }
      if (hits == selectedKeys.length && selectedKeys.isNotEmpty) {
        initialAll.add(canonical);
      } else if (hits > 0) {
        initialPartial.add(canonical);
      }
    });
    showKomaSheetModal<void>(
      context: context,
      builder: (sheetContext) => _CategorySheet(
        selectedCount: selectedKeys.length,
        initialAll: initialAll,
        initialPartial: initialPartial,
        onApply: (toAdd, toRemove) {
          Navigator.of(sheetContext).pop();
          _applyCategories(selectedKeys, toAdd, toRemove);
        },
      ),
    );
  }

  void _onMigrateSelected() {
    if (_selected.isEmpty) return;
    final bookmarks = context.read<BookmarkProvider>();
    final items = <MigrationTargetItem>[];
    for (final key in _selected) {
      final bookmark = bookmarks.forKey(key);
      if (bookmark == null) continue;
      final entry = sourceEntryFromBookmark(bookmark) ??
          SourceEntry(
            sourceId: bookmark.sourceId,
            key: bookmark.sourceKey,
            title: bookmark.title,
            coverUrl: bookmark.coverUrl,
          );
      items.add(MigrationTargetItem(
        originEntry: entry,
        originBookmark: bookmark,
      ));
    }
    if (items.isEmpty) return;
    showMigrationSheet(
      context: context,
      items: items,
      onMigrated: (_, _) {
        if (mounted) {
          setState(() => _selected.clear());
          _notifySelectionChanged();
        }
      },
    );
  }

  void _applyCategories(
    List<String> keys,
    Set<String> toAdd,
    Set<String> toRemove,
  ) {
    final provider = context.read<BookmarkProvider>();
    unawaited(provider.applyBulkCategoryDelta(
      keys: keys,
      toAdd: toAdd,
      toRemove: toRemove,
    ));
    setState(() => _selected.clear());
    _notifySelectionChanged();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) {
      if (widget.isFiltering) {
        // A query emptied the grid - say so honestly instead of claiming
        // the library itself is empty.
        return Padding(
          padding: EdgeInsets.only(top: widget.topInset),
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(40),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (KomaExpressions.enabled(context)) ...[
                    Image.asset(
                      'assets/stickers/library_no_match.webp',
                      width: 130,
                      height: 130,
                      fit: BoxFit.contain,
                    ),
                    const SizedBox(height: 18),
                  ],
                  Text(
                    'No titles match',
                    style: context.komaText.subtitle,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Try a different search or clear the filters.',
                    textAlign: TextAlign.center,
                    style: context.komaText.bodySmall,
                  ),
                  const SizedBox(height: 22),
                  TextButton(
                    onPressed: widget.onClearFilters,
                    child: const Text('Clear filters'),
                  ),
                ],
              ),
            ),
          ),
        );
      }
      return Padding(
        padding: EdgeInsets.only(top: widget.topInset),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(40),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 76,
                  height: 76,
                  decoration: BoxDecoration(
                    color: context.komaColors.surface,
                    borderRadius: BorderRadius.circular(24),
                  ),
                  child: Icon(widget.emptyIcon,
                      size: 34, color: context.komaColors.primary.withValues(alpha: .85)),
                ),
                const SizedBox(height: 18),
                Text(
                  widget.emptyTitle,
                  style: context.komaText.subtitle,
                ),
                const SizedBox(height: 6),
                Text(
                  widget.emptyBody,
                  textAlign: TextAlign.center,
                  style: context.komaText.bodySmall,
                ),
                const SizedBox(height: 22),
                GlowButton(
                  label: 'Find titles',
                  icon: Icons.explore_rounded,
                  // Compact pill: hugging the icon + label keeps this CTA
                  // from rendering as a full-width box under the copy.
                  expanded: false,
                  onPressed: () => widget.onExplore?.call(1),
                ),
              ],
            ),
          ),
        ),
      );
    }

    return PopScope(
      // Android back must cancel selection, not leave the tab (or worse,
      // pop the whole shell) while cards are highlighted.
      canPop: !_selecting,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop || !_selecting) return;
        setState(_selected.clear);
        _notifySelectionChanged();
      },
      child: Stack(
      children: [
        Positioned.fill(
          child: widget.displayPrefs.displayMode == LibraryDisplayMode.list
              ? ListView.separated(
                  physics: const BouncingScrollPhysics(),
                  padding: EdgeInsets.fromLTRB(
                    16,
                    widget.topInset + 10,
                    16,
                    MediaQuery.paddingOf(context).bottom +
                        kShellBottomClearance +
                        24,
                  ),
                  itemCount: widget.items.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final bookmark = widget.items[i];
                    return _SavedListTile(
                      bookmark: bookmark,
                      displayPrefs: widget.displayPrefs,
                      selectionMode: _selecting,
                      selected: _selected.contains(bookmark.key),
                      onToggle: () => _toggle(bookmark.key),
                      onLongPress: () => _onLongPress(bookmark.key),
                    );
                  },
                )
              : GridView.builder(
                  physics: const BouncingScrollPhysics(),
                  scrollCacheExtent: const ScrollCacheExtent.pixels(600),
                  padding: EdgeInsets.fromLTRB(
                    16,
                    widget.topInset + 10,
                    16,
                    MediaQuery.paddingOf(context).bottom +
                        kShellBottomClearance +
                        24,
                  ),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: widget.displayPrefs.itemsPerRow,
                    mainAxisSpacing:
                        widget.displayPrefs.itemsPerRow >= 4 ? 8 : 12,
                    crossAxisSpacing:
                        widget.displayPrefs.itemsPerRow >= 4 ? 8 : 12,
                    childAspectRatio: _gridAspectRatio(widget.displayPrefs),
                  ),
                  itemCount: widget.items.length,
                  itemBuilder: (context, i) {
                    final bookmark = widget.items[i];
                    return _SavedGridCard(
                      bookmark: bookmark,
                      displayPrefs: widget.displayPrefs,
                      selectionMode: _selecting,
                      selected: _selected.contains(bookmark.key),
                      onToggle: () => _toggle(bookmark.key),
                      onLongPress: () => _onLongPress(bookmark.key),
                    );
                  },
                ),
        ),
        // Bulk-action bar floats above the grid while selecting in standalone mode.
        // When hosted in a shell that replaces its bottomNavigationBar, widget.onSelectionBarChanged
        // is provided and the shell hosts the bar directly in Scaffold.bottomNavigationBar.
        if (_selecting && widget.onSelectionBarChanged == null)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: TweenAnimationBuilder<double>(
              key: const ValueKey('library_floating_selection_bar'),
              tween: Tween<double>(begin: 0.0, end: 1.0),
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeInOut,
              builder: (context, value, child) {
                return Opacity(
                  opacity: value,
                  child: child,
                );
              },
              child: _buildSelectionBar(),
            ),
          ),
      ],
      ),
    );
  }
}

/// Bottom action bar while cards are selected: count, dismiss, the
/// optional Categories assignment action, and the bulk action
/// (Remove on Saved, Clear on Continue).
class _SelectionBar extends StatelessWidget {
  const _SelectionBar({
    required this.count,
    required this.actionLabel,
    required this.onCancel,
    required this.onAction,
    this.allSelected = false,
    this.onToggleSelectAll,
    this.onCategories,
    this.onMigrate,
  });

  final int count;
  final String actionLabel;
  final VoidCallback onCancel;
  final VoidCallback onAction;
  final bool allSelected;
  final VoidCallback? onToggleSelectAll;

  /// Present on the Saved tab only - opens the category assignment sheet.
  final VoidCallback? onCategories;

  /// Present on the Saved tab only - opens the source migration sheet.
  final VoidCallback? onMigrate;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 460;
        final buttonSpacing = isCompact ? 2.0 : 6.0;
        return SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(28),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.26),
                    blurRadius: 12,
                    offset: const Offset(0, 5),
                  ),
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.14),
                    blurRadius: 28,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(28),
                child: Container(
                  height: 70,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(28),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [colors.surface, colors.surfaceHigh],
                    ),
                    border: Border.all(
                      color: context.komaHairline(
                        Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                  ),
                  padding: EdgeInsets.symmetric(
                    horizontal: isCompact ? 10 : 14,
                    vertical: 8,
                  ),
                  child: Row(
                    children: [
                  PressableScale(
                    onTap: onCancel,
                    child: SizedBox(
                      width: 36,
                      height: 38,
                      child: Center(
                        child: Icon(Icons.close_rounded,
                            size: 20, color: colors.textMuted),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '$count',
                    key: const ValueKey('library_selection_count'),
                    style: context.komaText.subtitle.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const Spacer(),
                  if (onToggleSelectAll != null) ...[
                    Tooltip(
                      message: allSelected ? 'Deselect all' : 'Select all',
                      child: PressableScale(
                        onTap: onToggleSelectAll,
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: isCompact ? 6 : 8,
                            vertical: 8,
                          ),
                          child: Icon(
                            allSelected
                                ? Icons.deselect_rounded
                                : Icons.select_all_rounded,
                            size: 20,
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: buttonSpacing),
                  ],
                  if (onMigrate != null) ...[
                    Tooltip(
                      message: 'Migrate',
                      child: PressableScale(
                        onTap: onMigrate,
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: isCompact ? 6 : 8,
                            vertical: 8,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.swap_horiz_rounded,
                                  size: 19, color: colors.textPrimary),
                              if (!isCompact) ...[
                                const SizedBox(width: 4),
                                const Text(
                                  'Migrate',
                                  style: TextStyle(
                                    fontSize: KomaText.sizeLabel,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: buttonSpacing),
                  ],
                  if (onCategories != null) ...[
                    Tooltip(
                      message: 'Categories',
                      child: PressableScale(
                        onTap: onCategories,
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: isCompact ? 6 : 8,
                            vertical: 8,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.label_outline_rounded,
                                  size: 19, color: colors.textPrimary),
                              if (!isCompact) ...[
                                const SizedBox(width: 4),
                                const Text(
                                  'Categories',
                                  style: TextStyle(
                                    fontSize: KomaText.sizeLabel,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: buttonSpacing),
                  ],
                  Tooltip(
                    message: actionLabel,
                    child: PressableScale(
                      onTap: onAction,
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: isCompact ? 10 : 14,
                          vertical: 8,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.danger.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.delete_outline_rounded,
                                size: 18, color: AppColors.danger),
                            const SizedBox(width: 4),
                            Text(
                              actionLabel,
                              style: const TextStyle(
                                fontSize: KomaText.sizeLabel,
                                fontWeight: FontWeight.w800,
                                color: AppColors.danger,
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
          ),
        ),
      ),
    );
      },
    );
  }
}


/// Whether [sourceId] names a source this device cannot run.
///
/// Only a community extension can go missing: `local` always exists, and a
/// legacy payload row with no source id has nothing to miss. Derived from the
/// live source list, never from stored state - installing the extension makes
/// the same bookmark resolvable again with no migration.
bool isMissingSource(String sourceId, Iterable<String> installedSourceIds) {
  if (!sourceId.startsWith('mihon_')) return false;
  return !installedSourceIds.contains(sourceId);
}

String? resolveSourceLabel(
  String sourceId, {
  CatalogProvider? catalog,
  MihonExtensionService? mihonService,
  List<MihonExtension>? installedList,
}) {
  if (sourceId.isEmpty) return null;

  // 1. Read-only scan of CatalogProvider.sources (never call catalog.sourceFor
  //    during build, as it registers adapters and triggers microtask notifies).
  if (catalog != null) {
    for (final s in catalog.sources) {
      if (s.id == sourceId && s.name.isNotEmpty) return s.name;
    }
  }

  // 2. Check community extensions (installed, repo cache, and historical names).
  if (sourceId.startsWith('mihon_')) {
    final cleanId = sourceId.substring(6);
    final service = mihonService ?? MihonExtensionService.instance;
    if (installedList != null) {
      for (final ext in installedList) {
        for (final src in ext.sources) {
          if (src.id == cleanId && src.name.isNotEmpty) return src.name;
        }
      }
    }
    final resolved = service.sourceNameForId(sourceId);
    if (resolved != null && resolved.isNotEmpty) return resolved;
  }

  if (sourceId.toLowerCase() == 'local') return 'Local source';
  return sourceId.isNotEmpty ? sourceId : null;
}

String? _sourceLabel(BuildContext context, String sourceId) {
  try {
    final catalog = Provider.of<CatalogProvider>(context, listen: false);
    return resolveSourceLabel(sourceId, catalog: catalog);
  } catch (_) {
    return resolveSourceLabel(sourceId);
  }
}

double _gridAspectRatio(LibraryDisplayPrefs prefs) {
  switch (prefs.displayMode) {
    case LibraryDisplayMode.compactGrid:
    case LibraryDisplayMode.coverOnlyGrid:
      return 0.67;
    case LibraryDisplayMode.comfortableGrid:
      return switch (prefs.itemsPerRow) {
        2 => 0.54,
        3 => 0.50,
        4 => 0.46,
        _ => 0.43,
      };
    case LibraryDisplayMode.list:
      return 0.54;
  }
}

void _openBookmarkDetail(BuildContext context, Bookmark bookmark) {
  try {
    final updates = context.read<UpdatesProvider?>();
    if (updates != null) {
      unawaited(updates.markReadByKey(bookmark.key));
    }
  } catch (_) {}
  final entry = sourceEntryFromBookmark(bookmark);
  final tag = coverHeroTag(
    sourceId: bookmark.sourceId,
    key: bookmark.sourceKey,
    malId: bookmark.malId,
    section: 'library',
  );
  Navigator.of(context).pushNamed(
    '/detail',
    arguments: DetailArgs(
      entry: entry,
      manga: entry == null
          ? Manga(
              id: bookmark.malId,
              title: bookmark.title,
              coverUrl: bookmark.coverUrl,
            )
          : null,
      heroTag: tag,
    ),
  );
}

/// Cover grid card supporting Comfortable, Compact (overlay title), and
/// Cover-only display modes with configurable overlay badges.
class _SavedGridCard extends StatelessWidget {
  const _SavedGridCard({
    required this.bookmark,
    required this.displayPrefs,
    required this.selectionMode,
    required this.selected,
    required this.onToggle,
    required this.onLongPress,
  });

  final Bookmark bookmark;
  final LibraryDisplayPrefs displayPrefs;

  /// Whether the grid is in selection mode; the card then shows its
  /// selection chrome (ring, check, dim) instead of opening details.
  final bool selectionMode;
  final bool selected;
  final VoidCallback onToggle;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final trackedSig = context.select<TrackerProvider, String>(
      (t) => [for (final m in t.mappingsForBookmark(bookmark.key)) m.tracker]
          .join(','),
    );
    final trackedServices = trackedSig.isEmpty
        ? const <TrackerServiceId>[]
        : [
            for (final raw in trackedSig.split(','))
              ?TrackerServiceId.tryParse(raw),
          ];
    final newChapters = context.select<UpdatesProvider?, int>(
      (u) => u?.newCountFor(bookmark.key) ?? 0,
    );
    // A stub is a title whose source this device cannot run. Derived from the
    // registered source list rather than a stored flag, so installing the
    // extension clears the marker with no migration.
    final sourceMissing = context.select<CatalogProvider?, bool>(
      (c) =>
          c != null &&
          isMissingSource(bookmark.sourceId, c.sources.map((s) => s.id)),
    );
    final colors = context.komaColors;
    final mode = displayPrefs.displayMode;
    final isDense = displayPrefs.itemsPerRow >= 4;
    final radius = isDense ? 10.0 : 12.0;

    final coverStack = Stack(
      children: [
        Positioned.fill(
          child: CoverHero(
            tag: coverHeroTag(
              sourceId: bookmark.sourceId,
              key: bookmark.sourceKey,
              malId: bookmark.malId,
              section: 'library',
            ),
            borderRadius: radius,
            child: CoverImage(url: bookmark.coverUrl, borderRadius: radius),
          ),
        ),
        // Subtle inner hairline keeps dark manga covers distinct from the dark canvas.
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(radius),
                border: Border.all(
                  color: context.komaHairline(
                    Colors.white.withValues(alpha: 0.08),
                  ),
                ),
              ),
            ),
          ),
        ),
        if (mode == LibraryDisplayMode.compactGrid)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: IgnorePointer(
              child: Container(
                padding: EdgeInsets.fromLTRB(
                  isDense ? 6 : 9,
                  22,
                  isDense ? 6 : 9,
                  isDense ? 6 : 8,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.vertical(
                    bottom: Radius.circular(radius),
                  ),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.86),
                    ],
                  ),
                ),
                child: Text(
                  bookmark.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: context.komaText.bodySmallStrong.copyWith(
                    color: Colors.white,
                    fontSize: isDense ? 11.0 : 12.5,
                    height: 1.2,
                    shadows: const [
                      Shadow(
                        color: Color(0xB3000000),
                        blurRadius: 4,
                        offset: Offset(0, 1),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (displayPrefs.showTrackerBadge && trackedServices.isNotEmpty)
          Positioned(
            top: 6,
            right: 6,
            child: TrackerBadge(services: trackedServices),
          ),
        // Bottom-left: the count badges own the top-left corner and the
        // tracker badge owns the top-right, so a third status marker needs its
        // own edge to stay legible.
        if (sourceMissing)
          const Positioned(bottom: 6, left: 6, child: _SourceMissingChip()),
        if (displayPrefs.showContinueButton &&
            !selectionMode &&
            (bookmark.unreadCount > 0 || bookmark.hasProgress))
          Positioned(
            bottom: 6,
            right: 6,
            child: GestureDetector(
              key: ValueKey('lib_continue_play_${bookmark.key}'),
              onTap: () => _openBookmarkDetail(context, bookmark),
              child: Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.68),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.play_arrow_rounded,
                  size: 17,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        if (!selectionMode)
          Positioned(
            top: 6,
            left: 6,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                LibraryCountBadges(
                  bookmarkKey: bookmark.key,
                  unreadCount: bookmark.unreadCount,
                  showDownloaded: displayPrefs.showDownloadedBadge,
                  showUnread: displayPrefs.showUnreadBadge,
                  selectionMode: selectionMode,
                  onCover: true,
                ),
                if (displayPrefs.showNewChaptersBadge && newChapters > 0) ...[
                  const SizedBox(width: 4),
                  _NewChaptersPill(count: newChapters),
                ],
              ],
            ),
          ),
        if (selectionMode && !selected)
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.32),
                borderRadius: BorderRadius.circular(radius),
              ),
            ),
          ),
      ],
    );

    return PressableScale(
      key: ValueKey('lib-card-${bookmark.key}'),
      onTap: selectionMode
          ? onToggle
          : () => _openBookmarkDetail(context, bookmark),
      onLongPress: onLongPress,
      child: Stack(
        children: [
          if (mode == LibraryDisplayMode.comfortableGrid)
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: coverStack),
                const SizedBox(height: 7),
                SizedBox(
                  height: isDense ? 28 : 34,
                  child: Text(
                    bookmark.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: context.komaText.bodySmallStrong.copyWith(
                      fontSize: isDense ? 11.0 : null,
                      height: isDense ? 1.2 : null,
                    ),
                  ),
                ),
                const SizedBox(height: 2),
                Builder(builder: (context) {
                  final source = _sourceLabel(context, bookmark.sourceId);
                  final subtitle = source != null && source.isNotEmpty
                      ? '${bookmark.progressLabel} • $source'
                      : bookmark.progressLabel;
                  return Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.komaText.meta.copyWith(
                      fontSize: isDense ? 10.0 : null,
                    ),
                  );
                }),
              ],
            )
          else
            Positioned.fill(child: coverStack),
          if (selectionMode) ...[
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(radius),
                    border: Border.all(
                      color: selected
                          ? colors.primary
                          : colors.textMuted.withValues(alpha: 0.35),
                      width: 2,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 8,
              left: 8,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                width: 26,
                height: 26,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: selected
                      ? colors.primary
                      : colors.surfaceHigh.withValues(alpha: 0.92),
                  border: Border.all(
                    color: selected
                        ? colors.primary
                        : colors.textMuted.withValues(alpha: 0.7),
                    width: 2,
                  ),
                ),
                child: selected
                    ? const Icon(Icons.check_rounded,
                        size: 17, color: Colors.white)
                    : null,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// Sleek horizontal row for `LibraryDisplayMode.list`.
class _SavedListTile extends StatelessWidget {
  const _SavedListTile({
    required this.bookmark,
    required this.displayPrefs,
    required this.selectionMode,
    required this.selected,
    required this.onToggle,
    required this.onLongPress,
  });

  final Bookmark bookmark;
  final LibraryDisplayPrefs displayPrefs;
  final bool selectionMode;
  final bool selected;
  final VoidCallback onToggle;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final trackedSig = context.select<TrackerProvider, String>(
      (t) => [for (final m in t.mappingsForBookmark(bookmark.key)) m.tracker]
          .join(','),
    );
    final trackedServices = trackedSig.isEmpty
        ? const <TrackerServiceId>[]
        : [
            for (final raw in trackedSig.split(','))
              ?TrackerServiceId.tryParse(raw),
          ];
    final newChapters = context.select<UpdatesProvider?, int>(
      (u) => u?.newCountFor(bookmark.key) ?? 0,
    );
    final colors = context.komaColors;
    final source = _sourceLabel(context, bookmark.sourceId);
    final subtitle = source != null && source.isNotEmpty
        ? '${bookmark.progressLabel} • $source'
        : bookmark.progressLabel;

    return PressableScale(
      key: ValueKey('lib-card-${bookmark.key}'),
      onTap: selectionMode
          ? onToggle
          : () => _openBookmarkDetail(context, bookmark),
      onLongPress: onLongPress,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? colors.primary.withValues(alpha: 0.14)
              : colors.surface.withValues(alpha: 0.72),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: selected
                ? colors.primary
                : context.komaHairline(Colors.white.withValues(alpha: 0.06)),
            width: selected ? 1.5 : 1,
          ),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 44,
              height: 64,
              child: CoverHero(
                tag: coverHeroTag(
                  sourceId: bookmark.sourceId,
                  key: bookmark.sourceKey,
                  malId: bookmark.malId,
                  section: 'library',
                ),
                borderRadius: 8,
                child: CoverImage(url: bookmark.coverUrl, borderRadius: 8),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    bookmark.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.komaText.bodySmallStrong,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.komaText.meta,
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (displayPrefs.showTrackerBadge && trackedServices.isNotEmpty) ...[
              TrackerBadge(services: trackedServices),
              const SizedBox(width: 6),
            ],
            if (displayPrefs.showNewChaptersBadge &&
                !selectionMode &&
                newChapters > 0) ...[
              _NewChaptersPill(count: newChapters),
              const SizedBox(width: 6),
            ],
            LibraryCountBadges(
              bookmarkKey: bookmark.key,
              unreadCount: bookmark.unreadCount,
              showDownloaded: displayPrefs.showDownloadedBadge,
              showUnread: displayPrefs.showUnreadBadge,
              selectionMode: selectionMode,
            ),
            if (selectionMode) ...[
              const SizedBox(width: 8),
              Icon(
                selected
                    ? Icons.check_circle_rounded
                    : Icons.radio_button_unchecked_rounded,
                size: 22,
                color: selected ? colors.primary : colors.textMuted,
              ),
            ],
          ],
        ),
      ),
    );
  }
}


class _NewChaptersPill extends StatelessWidget {
  const _NewChaptersPill({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 3),
      decoration: BoxDecoration(
        color: const Color(0xFF10B981),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: Colors.black.withValues(alpha: 0.25),
          width: 1,
        ),
      ),
      child: Text(
        count > 99 ? '+99' : '+$count',
        textAlign: TextAlign.center,
        style: context.komaText.badge.copyWith(
          color: Colors.white,
          height: 1,
        ),
      ),
    );
  }
}

/// Marks a title whose source extension is not installed.
///
/// Icon-only by design: the grid is scanned visually, and the sentence lives
/// on the detail screen where there is room to explain and offer the fix. A
/// pill wide enough to read "source missing" at 4-per-row density would cover
/// the cover it is annotating.
class _SourceMissingChip extends StatelessWidget {
  const _SourceMissingChip();

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Semantics(
      label: 'Source extension not installed',
      child: Container(
        width: 24,
        height: 24,
        decoration: BoxDecoration(
          // Dark scrim, not a semantic tint: this must stay legible over any
          // cover art, and the icon shape carries the meaning.
          color: Colors.black.withValues(alpha: 0.58),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.14),
            width: 1,
          ),
        ),
        child: Icon(
          Icons.extension_off_rounded,
          size: 14,
          color: colors.textPrimary.withValues(alpha: 0.86),
        ),
      ),
    );
  }
}
