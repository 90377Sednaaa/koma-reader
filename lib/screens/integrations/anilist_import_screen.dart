/// AniList library import: mirrors tracked titles into the app's library,
/// one ExpansionTile per entry with per-source availability dots, a source
/// picker and an explicit Import action. Titles no source matches expose a
/// manual-search sheet backed by the same unified search as the Search
/// screen.
library;

import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../providers/catalog_provider.dart';
import '../../providers/bookmark_provider.dart';
import '../../tracker/matching/import_runner.dart';
import '../../widgets/glass/glass.dart';

import '../../providers/tracker_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/title_normalizer.dart';
import '../../widgets/source_logo.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../tracker/anilist/anilist_models.dart';
import '../../tracker/matching/match_engine.dart';
import '../../tracker/matching/title_matcher.dart';
import '../../tracker/tracker_service_id.dart';
import '../../tracker/tracker_status.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/form_notice.dart';
import '../../widgets/koma_expressive_progress.dart';
import '../../widgets/koma_morphing_loader.dart';
import '../../widgets/tracker_badge.dart' show TrackerLogo;

class AniListImportScreen extends StatefulWidget {
  const AniListImportScreen({
    super.key,
    this.service = TrackerServiceId.anilist,
  });

  final TrackerServiceId service;

  @override
  State<AniListImportScreen> createState() => _AniListImportScreenState();
}

class _AniListImportScreenState extends State<AniListImportScreen> {
  /// Filter buckets keyed by raw AniList status.
  static const List<String> _filterKeys = [
    'ALL',
    'CURRENT',
    'PLANNING',
    'REPEATING',
    'PAUSED',
    'COMPLETED',
    'DROPPED',
  ];

  /// Statuses shown in the bulk-import checklist in user-priority order.
  static const List<String> _checklistStatusOrder = [
    'CURRENT',
    'PLANNING',
    'REPEATING',
    'PAUSED',
    'COMPLETED',
    'DROPPED',
  ];

  /// Default checked statuses in the bulk-import checklist: active reading
  /// lists are opted in while On Hold, Completed, and Dropped stay unchecked
  /// unless the user explicitly selects them.
  static const Set<String> _defaultActiveStatuses = {
    'CURRENT',
    'PLANNING',
    'REPEATING',
  };

  late Future<List<AniListMediaListEntry>> _library = _loadLibrary();

  String _filter = 'ALL';
  bool _hideInLibrary = false;
  List<AniListMediaListEntry> _entries = const [];

  final Set<int> _expanded = {};
  final Map<int, Future<Map<String, SourceMatch?>>> _discoveries = {};
  final Map<int, Map<String, SourceMatch?>> _matches = {};
  final Map<int, String> _pickedSource = {};
  final Set<int> _imported = {};
  final Set<int> _alreadyInLibrary = {};
  final Set<int> _selectedIds = {};
  bool _isProgressModalOpen = false;
  TrackerProvider? _attachedTracker;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final tracker = context.read<TrackerProvider>();
      if (tracker.isBulkImportRunning) {
        _attachToActiveImport(tracker);
      }
    });
  }

  void _attachToActiveImport(TrackerProvider tracker) {
    if (_attachedTracker == tracker) return;
    _attachedTracker?.bulkImportProgress.removeListener(_onBackgroundProgressTick);
    _attachedTracker = tracker;
    tracker.bulkImportProgress.addListener(_onBackgroundProgressTick);
  }

  void _onBackgroundProgressTick() {
    if (!mounted) return;
    final tracker = _attachedTracker;
    if (tracker == null) return;
    final progress = tracker.bulkImportProgress.value;
    setState(() {});
    if (progress != null && progress.isDone) {
      tracker.bulkImportProgress.removeListener(_onBackgroundProgressTick);
      _attachedTracker = null;
      final result = tracker.lastBulkImportSummary;
      if (result != null) {
        _handleBulkImportFinished(result, tracker);
      }
    }
  }

  @override
  void dispose() {
    _attachedTracker?.bulkImportProgress
        .removeListener(_onBackgroundProgressTick);
    _attachedTracker = null;
    super.dispose();
  }

  String _normalizeTitle(String s) => normalizeTitleForMatch(s);

  BookmarkProvider? _tryReadBookmarks() {
    final tracker = context.read<TrackerProvider>();
    try {
      return context.read<BookmarkProvider?>() ?? tracker.bookmarks;
    } catch (_) {
      return tracker.bookmarks;
    }
  }

  bool _isImportedOrInLibrary(int mediaId) =>
      _imported.contains(mediaId) || _alreadyInLibrary.contains(mediaId);

  Future<List<AniListMediaListEntry>> _loadLibrary() async {
    final tracker = context.read<TrackerProvider>();
    final bookmarks = _tryReadBookmarks();
    final entries =
        await tracker.fetchLibraryEntries(service: widget.service);
    if (!mounted) return entries;

    final existingTitles = <String>{
      if (bookmarks != null)
        for (final b in bookmarks.items.values) _normalizeTitle(b.title),
    };
    final existingClusters = <TitleCluster>[
      if (bookmarks != null)
        for (final b in bookmarks.items.values)
          if (b.title.trim().isNotEmpty) TitleCluster([b.title]),
    ];
    final inLibrary = <int>{};
    for (final entry in entries) {
      if (tracker.mappingForMediaId(entry.media.id, service: widget.service) !=
          null) {
        inLibrary.add(entry.media.id);
        continue;
      }
      final norm = _normalizeTitle(entry.media.titleUserPreferred);
      if (norm.isNotEmpty && existingTitles.contains(norm)) {
        inLibrary.add(entry.media.id);
        continue;
      }
      final cluster = TitleCluster(entry.media.searchableTitles);
      if (!cluster.isEmpty &&
          existingClusters.any((c) => c.normalizedMatches(cluster))) {
        inLibrary.add(entry.media.id);
      }
    }

    setState(() {
      _entries = entries;
      _alreadyInLibrary
        ..clear()
        ..addAll(inLibrary);
      _selectedIds.removeWhere(_isImportedOrInLibrary);
    });
    return entries;
  }

  List<AniListMediaListEntry> get _filteredEntries => _entries.where((e) {
        if (_filter != 'ALL' && e.statusRaw != _filter) return false;
        if (_hideInLibrary && _isImportedOrInLibrary(e.media.id)) return false;
        return true;
      }).toList(growable: false);

  int _countForBucket(String key) {
    var count = 0;
    for (final e in _entries) {
      if (key != 'ALL' && e.statusRaw != key) continue;
      if (_hideInLibrary && _isImportedOrInLibrary(e.media.id)) continue;
      count++;
    }
    return count;
  }

  void _toggleSelected(int mediaId) {
    if (_isImportedOrInLibrary(mediaId)) return;
    setState(() {
      if (!_selectedIds.add(mediaId)) {
        _selectedIds.remove(mediaId);
      }
    });
  }

  void _selectAllVisible() {
    setState(() {
      for (final e in _filteredEntries) {
        if (!_isImportedOrInLibrary(e.media.id)) {
          _selectedIds.add(e.media.id);
        }
      }
    });
  }

  void _clearSelection() {
    if (_selectedIds.isEmpty) return;
    setState(() => _selectedIds.clear());
  }

  // ---- discovery -----------------------------------------------------------

  void _onExpansionChanged(AniListMediaListEntry entry, bool open) {
    setState(() {
      open ? _expanded.add(entry.media.id) : _expanded.remove(entry.media.id);
    });
    if (open) _ensureDiscovery(entry);
  }

  Future<Map<String, SourceMatch?>> _discoveryFor(AniListMedia media) {
    return _discoveries.putIfAbsent(
      media.id,
      () => context
          .read<TrackerProvider>()
          .discoverAvailability(media, service: widget.service),
    );
  }

  Future<void> _ensureDiscovery(AniListMediaListEntry entry) async {
    if (_matches.containsKey(entry.media.id)) return;
    try {
      final matches = await _discoveryFor(entry.media);
      if (!mounted) return;
      setState(() => _matches[entry.media.id] = matches);
    } catch (_) {
      // A failed discovery degrades to "nothing found"; the manual-search
      // path stays available for the entry.
      if (!mounted) return;
      setState(() => _matches[entry.media.id] = const {});
    }
  }

  // ---- import --------------------------------------------------------------

  List<String> _foundSourceIds(Map<String, SourceMatch?> matches) =>
      context
          .read<CatalogProvider>()
          .orderedSources
          .where((s) => matches[s.id]?.entry != null)
          .map((s) => s.id)
          .toList(growable: false);

  /// Mirrors the engine's preference order: tracker preferred source first,
  /// then the catalog primary source, then the first hit.
  String _seedPick(List<String> foundIds) {
    final tracker = context.read<TrackerProvider>();
    final preferred = tracker.settings.preferredSourceId;
    if (preferred.isNotEmpty && foundIds.contains(preferred)) return preferred;
    final primary = context.read<CatalogProvider>().primarySourceId;
    if (foundIds.contains(primary)) return primary;
    return foundIds.isEmpty ? '' : foundIds.first;
  }

  String _effectivePick(int mediaId, List<String> foundIds) {
    final picked = _pickedSource[mediaId];
    if (picked != null && (picked.isEmpty || foundIds.contains(picked))) {
      return picked;
    }
    return _seedPick(foundIds);
  }

  SourceEntry? _candidateFor(AniListMediaListEntry entry) {
    final matches = _matches[entry.media.id];
    if (matches == null) return null;
    final pick = _effectivePick(entry.media.id, _foundSourceIds(matches));
    return bestImportCandidate(matches, pick);
  }

  Future<void> _import(AniListMediaListEntry entry) async {
    final chosen = _candidateFor(entry);
    if (chosen == null) return;
    final tracker = context.read<TrackerProvider>();
    await tracker.importMedia(
      entry: entry,
      chosen: chosen,
      service: widget.service,
    );
    if (!mounted) return;
    setState(() {
      _imported.add(entry.media.id);
      _selectedIds.remove(entry.media.id);
    });
  }

  Future<void> _openChecklistSheet() async {
    if (context.read<TrackerProvider>().isBulkImportRunning) {
      _showProgressSheet();
      return;
    }

    final presentStatuses = _checklistStatusOrder
        .where((status) => _entries.any((e) => e.statusRaw == status))
        .toList(growable: false);
    if (presentStatuses.isEmpty) return;

    final initialChecked = presentStatuses
        .where(_defaultActiveStatuses.contains)
        .toSet();
    if (initialChecked.isEmpty) {
      initialChecked.addAll(presentStatuses);
    }

    final pickedTargets = await showKomaGlassSheet<List<AniListMediaListEntry>>(
      context: context,
      title: 'Choose lists to import',
      subtitle:
          'Pick which ${widget.service.displayName} statuses to bring into your library.',
      maxHeightFactor: 0.80,
      builder: (sheetContext) => _ImportChecklistSheet(
        entries: _entries,
        presentStatuses: presentStatuses,
        initialChecked: initialChecked,
        isAlreadyInLibrary: _isImportedOrInLibrary,
        statusLabel: _statusLabel,
      ),
    );

    if (pickedTargets != null && pickedTargets.isNotEmpty && mounted) {
      await _runBulkImport(pickedTargets);
    }
  }

  Future<void> _importSelected() async {
    if (context.read<TrackerProvider>().isBulkImportRunning) {
      _showProgressSheet();
      return;
    }
    final targets = _entries
        .where((e) =>
            _selectedIds.contains(e.media.id) &&
            !_isImportedOrInLibrary(e.media.id))
        .toList(growable: false);
    if (targets.isEmpty) return;
    await _runBulkImport(targets);
  }

  Future<void> _runBulkImport(List<AniListMediaListEntry> targets) async {
    if (targets.isEmpty) return;

    final tracker = context.read<TrackerProvider>();
    final bookmarks = _tryReadBookmarks();
    final catalog = context.read<CatalogProvider>();

    final future = tracker.startBulkImport(
      targets: targets,
      service: widget.service,
      bookmarks: bookmarks,
      catalog: catalog,
      cachedMatches: _matches,
      pickedSources: _pickedSource,
    );

    if (mounted) {
      setState(() {});
      _showProgressSheet();
    }

    final result = await future;
    if (!mounted) return;
    _handleBulkImportFinished(result, tracker);
  }

  void _handleBulkImportFinished(
    ImportSummaryResult result,
    TrackerProvider tracker,
  ) {
    if (!mounted) return;

    if (_isProgressModalOpen && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }

    setState(() {
      for (final e in result.imported) {
        _imported.add(e.media.id);
        _selectedIds.remove(e.media.id);
      }
      for (final e in result.alreadyInLibrary) {
        _alreadyInLibrary.add(e.media.id);
        _selectedIds.remove(e.media.id);
      }
    });

    tracker.clearLastBulkImportSummary();

    if (!result.isCancelled) {
      _showSummarySheet(result);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Import cancelled (${result.importedCount} imported)'),
        ),
      );
    }
  }

  void _showProgressSheet() {
    final tracker = context.read<TrackerProvider>();
    if (_isProgressModalOpen || !tracker.isBulkImportRunning) return;
    _isProgressModalOpen = true;

    showKomaGlassSheet<void>(
      context: context,
      title: 'Importing ${widget.service.displayName} Library',
      maxHeightFactor: 0.55,
      builder: (sheetContext) {
        return _ImportProgressSheetContent(
          progressNotifier: tracker.bulkImportProgress,
          onBackground: () {
            Navigator.of(sheetContext).pop();
          },
          onCancel: () {
            tracker.cancelBulkImport();
            Navigator.of(sheetContext).pop();
          },
        );
      },
    ).whenComplete(() {
      _isProgressModalOpen = false;
    });
  }

  void _showSummarySheet(ImportSummaryResult result) {
    showKomaGlassSheet<void>(
      context: context,
      title: 'Import Summary',
      maxHeightFactor: 0.85,
      builder: (sheetContext) {
        return _ImportSummarySheetContent(
          result: result,
          onMatchManual: (entry) {
            Navigator.of(sheetContext).pop();
            _openManualSearch(entry);
          },
        );
      },
    );
  }

  Future<void> _openManualSearch(AniListMediaListEntry entry, {String? initialSourceId}) {
    return showKomaGlassSheet<void>(
      context: context,
      title: 'Match "${entry.media.titleUserPreferred}"',
      isScrollControlled: true,
      avoidKeyboard: true,
      maxHeightFactor: 0.90,
      builder: (_) => _ManualSearchSheet(
        entry: entry,
        service: widget.service,
        initialSourceId: initialSourceId,
        onImported: () {
          if (!mounted) return;
          setState(() => _imported.add(entry.media.id));
        },
      ),
    );
  }

  // ---- build ---------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Scaffold(
      backgroundColor: colors.background,
      floatingActionButton: _bulkFAB(),
      body: KomaFrostedPageLayout(
        topBar: SizedBox(
          height: kKomaAppTopBarHeight,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 16, 0),
            child: Row(
              children: [
                IconButton(
                  icon: Icon(
                    Icons.arrow_back_rounded,
                    size: 24,
                    color: colors.textPrimary,
                  ),
                  tooltip: 'Back',
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
                const SizedBox(width: 4),
                TrackerLogo(service: widget.service, size: 22, borderRadius: 6),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Import from ${widget.service.displayName}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.komaText.title,
                  ),
                ),
              ],
            ),
          ),
        ),
        bodyBuilder: (context, topInset) =>
            FutureBuilder<List<AniListMediaListEntry>>(
          future: _library,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) {
              return Padding(
                padding: EdgeInsets.only(top: topInset),
                child: Center(
                  child: KomaMorphingLoader(
                    size: 40,
                    contained: true,
                    color: context.komaColors.primary,
                  ),
                ),
              );
            }
            if (snap.hasError) {
              return Padding(
                padding: EdgeInsets.only(top: topInset),
                child: _LibraryError(
                  message:
                      'Could not load your ${widget.service.displayName} library.',
                  onRetry: () => setState(() => _library = _loadLibrary()),
                ),
              );
            }
            if (_entries.isEmpty) {
              return Padding(
                padding: EdgeInsets.only(top: topInset),
                child: _LibraryError(
                  message:
                      'Nothing to show yet. Run Sync from Integrations '
                      'to fetch your ${widget.service.displayName} library.',
                ),
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _buildFilterChips(),
                _buildSelectionToolbar(),
                Expanded(child: _buildList()),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget? _bulkFAB() {
    final colors = context.komaColors;
    final tracker = context.watch<TrackerProvider>();
    if (tracker.isBulkImportRunning) {
      return ValueListenableBuilder<ImportProgress?>(
        valueListenable: tracker.bulkImportProgress,
        builder: (context, progress, _) {
          final label = progress != null && progress.total > 0
              ? 'Importing (${progress.checked}/${progress.total})'
              : 'Importing...';
          return FloatingActionButton.extended(
            backgroundColor: colors.primary,
            foregroundColor: colors.onPrimary,
            onPressed: _showProgressSheet,
            icon: progress != null && progress.total > 0
                ? KomaCircularProgressIndicator(
                    size: 18,
                    strokeWidth: 2,
                    value: progress.fraction,
                    color: colors.onPrimary,
                    trackColor: colors.onPrimary.withValues(alpha: 0.25),
                  )
                : KomaMorphingLoader(size: 18, color: colors.onPrimary),
            label: Text(label),
          );
        },
      );
    }

    if (_entries.isEmpty) return null;

    if (_selectedIds.isNotEmpty) {
      return FloatingActionButton.extended(
        key: const Key('import_selected_fab'),
        backgroundColor: colors.primary,
        foregroundColor: colors.onPrimary,
        onPressed: _importSelected,
        icon: const Icon(Icons.download_rounded),
        label: Text('Import selected (${_selectedIds.length})'),
      );
    }

    final hasUnimported =
        _entries.any((e) => !_isImportedOrInLibrary(e.media.id));
    if (!hasUnimported) return null;

    return FloatingActionButton.extended(
      key: const Key('bulk_import_fab'),
      backgroundColor: colors.primary,
      foregroundColor: colors.onPrimary,
      onPressed: _openChecklistSheet,
      icon: const Icon(Icons.checklist_rounded),
      label: const Text('Bulk import'),
    );
  }

  Widget _buildFilterChips() {
    final visibleKeys = _filterKeys.where((key) {
      if (key == 'ALL' || key == _filter) return true;
      return _entries.any((e) => e.statusRaw == key);
    }).toList(growable: false);

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
      child: Row(
        children: [
          for (final key in visibleKeys) ...[
            _FilterChip(
              label: key == 'ALL' ? 'All' : _statusLabel(key),
              count: _countForBucket(key),
              selected: _filter == key,
              onTap: () => setState(() => _filter = key),
            ),
            if (key != visibleKeys.last) const SizedBox(width: 8),
          ],
        ],
      ),
    );
  }

  Widget _buildSelectionToolbar() {
    final colors = context.komaColors;
    final hasInLibrary = _alreadyInLibrary.isNotEmpty || _imported.isNotEmpty;
    if (_selectedIds.isEmpty && !hasInLibrary) {
      return const SizedBox.shrink();
    }
    final selectableVisible = _filteredEntries
        .where((e) => !_isImportedOrInLibrary(e.media.id))
        .length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
      child: Row(
        children: [
          if (_selectedIds.isNotEmpty) ...[
            Text(
              '${_selectedIds.length} selected',
              style: TextStyle(
                color: colors.primary,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(width: 10),
            if (selectableVisible > 0)
              InkWell(
                borderRadius: BorderRadius.circular(8),
                onTap: _selectAllVisible,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Text(
                    'Select visible',
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: _clearSelection,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text(
                  'Clear',
                  style: TextStyle(
                    color: colors.textMuted,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ] else
            Text(
              '${_alreadyInLibrary.length + _imported.length} in library',
              style: TextStyle(color: colors.textMuted, fontSize: 12),
            ),
          const Spacer(),
          if (hasInLibrary)
            InkWell(
              key: const Key('hide_in_library_toggle'),
              borderRadius: BorderRadius.circular(999),
              onTap: () => setState(() => _hideInLibrary = !_hideInLibrary),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: _hideInLibrary
                      ? colors.primary.withValues(alpha: 0.16)
                      : colors.surfaceHigh,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  _hideInLibrary ? 'Showing new only' : 'Hide in library',
                  style: TextStyle(
                    color: _hideInLibrary ? colors.primary : colors.textMuted,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildList() {
    final colors = context.komaColors;
    final visible = _filteredEntries;
    if (visible.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Text(
            _hideInLibrary
                ? 'All titles in this status are already in your library.'
                : 'No titles in this status bucket.',
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.textMuted, fontSize: 13.5),
          ),
        ),
      );
    }
    return ListView.builder(
      clipBehavior: Clip.hardEdge,
      physics: const BouncingScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 120),
      itemCount: visible.length,
      itemBuilder: (context, i) => _entryTile(visible[i]),
    );
  }

  Widget _entryTile(AniListMediaListEntry entry) {
    final colors = context.komaColors;
    final id = entry.media.id;
    final inLibrary = _isImportedOrInLibrary(id);
    final selected = _selectedIds.contains(id);

    final subtitle = StringBuffer('Ch. ${entry.progress} · ')
      ..write(_statusLabel(entry.statusRaw));
    if (entry.score100 > 0) subtitle.write(' · ${entry.score100.round()}/100');

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: selected
              ? colors.primary.withValues(alpha: 0.55)
              : context.komaHairline(Colors.white.withValues(alpha: 0.06)),
        ),
      ),
      child: Theme(
        // Kill the default tile dividers so rows read as soft cards.
        data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
        child: Material(
          // ExpansionTile's header is a ListTile; it needs a Material
          // ancestor BETWEEN itself and the painted container above or
          // debug mode asserts about invisible ink splashes.
          type: MaterialType.transparency,
          child: ExpansionTile(
            tilePadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            childrenPadding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
            onExpansionChanged: (open) => _onExpansionChanged(entry, open),
            leading: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (inLibrary)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: Icon(
                      Icons.check_circle_rounded,
                      key: Key('in-library-$id'),
                      size: 20,
                      color: AppColors.success,
                    ),
                  )
                else
                  SizedBox(
                    width: 28,
                    height: 28,
                    child: Checkbox(
                      key: Key('select-entry-$id'),
                      value: selected,
                      activeColor: colors.primary,
                      checkColor: colors.onPrimary,
                      side: BorderSide(
                        color: colors.textMuted.withValues(alpha: 0.6),
                        width: 1.5,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(5),
                      ),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      visualDensity: VisualDensity.compact,
                      onChanged: (_) => _toggleSelected(id),
                    ),
                  ),
                const SizedBox(width: 6),
                CoverImage(
                  url: entry.media.coverUrl,
                  width: 38,
                  height: 54,
                  borderRadius: 7,
                  memCacheWidth: 76,
                ),
              ],
            ),
            title: Text(
              entry.media.titleUserPreferred,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            subtitle: Row(
              children: [
                Expanded(
                  child: Text(
                    subtitle.toString(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: colors.textMuted, fontSize: 12.5),
                  ),
                ),
                if (inLibrary) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.success.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: const Text(
                      'In library',
                      style: TextStyle(
                        color: AppColors.success,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            children: [
              _availabilityRow(entry),
              _controlsRow(entry),
            ],
          ),
        ),
      ),
    );
  }

  String _statusLabel(String rawStatus) {
    if (rawStatus == 'REPEATING') return 'Rereading';
    return trackerStatusLabel(trackerStatusFor(rawStatus));
  }

  Widget _availabilityRow(AniListMediaListEntry entry) {
    final colors = context.komaColors;
    final sources = context.watch<CatalogProvider>().orderedSources;
    final matches = _matches[entry.media.id];
    if (matches == null) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: KomaMorphingLoader(size: 18, color: colors.primary),
      );
    }
    final foundIds = _foundSourceIds(matches);
    final selectedSourceId = _effectivePick(entry.media.id, foundIds);

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: sources.map((source) {
          final isMatched = matches[source.id]?.entry != null;
          final isSelected = isMatched && selectedSourceId == source.id;
          return _SourceAvailabilityPill(
            source: source,
            isMatched: isMatched,
            isSelected: isSelected,
            onTap: () {
              if (isMatched) {
                setState(() => _pickedSource[entry.media.id] = source.id);
              } else {
                _openManualSearch(entry, initialSourceId: source.id);
              }
            },
          );
        }).toList(),
      ),
    );
  }

  Widget _controlsRow(AniListMediaListEntry entry) {
    final colors = context.komaColors;
    final id = entry.media.id;
    final imported = _isImportedOrInLibrary(id);
    final matches = _matches[id] ?? const {};
    final foundIds = _foundSourceIds(matches);
    final candidate = _candidateFor(entry);

    if (foundIds.isEmpty) {
      return Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 8),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Text(
                imported ? 'Already in your library.' : 'Not found on any source yet.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: colors.textMuted,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
              if (!imported) ...[
                const SizedBox(height: 10),
                Material(
                  color: colors.surfaceHigh,
                  borderRadius: BorderRadius.circular(20),
                  child: InkWell(
                    borderRadius: BorderRadius.circular(20),
                    onTap: () => _openManualSearch(entry),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: context.komaHairline(
                            Colors.white.withValues(alpha: 0.12),
                          ),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.search_rounded, size: 15, color: colors.textPrimary),
                          const SizedBox(width: 6),
                          Text(
                            'Search manually',
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    final selectedSourceId = _effectivePick(id, foundIds);
    final chosenSource = context.read<CatalogProvider>().sourceFor(selectedSourceId);
    final sourceName = chosenSource?.name ?? (selectedSourceId.isEmpty ? 'Primary Source' : selectedSourceId);

    return Padding(
      padding: const EdgeInsets.only(top: 2, bottom: 2),
      child: Row(
        children: [
          Expanded(
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: context.komaColors.primary,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
              ),
              onPressed: imported || candidate == null ? null : () => _import(entry),
              icon: Icon(
                imported ? Icons.check_rounded : Icons.download_rounded,
                size: 18,
              ),
              label: Text(
                imported ? 'Imported' : 'Import from $sourceName',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
              ),
            ),
          ),
          if (!imported) ...[
            const SizedBox(width: 8),
            Material(
              color: colors.surfaceHigh,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () => _openManualSearch(entry),
                child: Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: context.komaHairline(
                        Colors.white.withValues(alpha: 0.12),
                      ),
                    ),
                  ),
                  child: Icon(Icons.search_rounded, color: colors.textPrimary, size: 20),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _SourceAvailabilityPill extends StatelessWidget {
  const _SourceAvailabilityPill({
    required this.source,
    required this.isMatched,
    required this.isSelected,
    required this.onTap,
  });

  final ChapterSource source;
  final bool isMatched;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final Color bgColor;
    final Color borderColor;
    final Color textColor;
    final IconData iconData;
    final Color iconColor;

    if (isSelected) {
      bgColor = colors.primary;
      borderColor = isDark
          ? Colors.white.withValues(alpha: 0.25)
          : Colors.white.withValues(alpha: 0.40);
      textColor = Colors.white;
      iconData = Icons.check_circle;
      iconColor = Colors.white;
    } else if (isMatched) {
      bgColor = colors.surfaceHigh;
      borderColor = colors.primary.withValues(alpha: 0.35);
      textColor = colors.textPrimary;
      iconData = Icons.check_circle;
      iconColor = colors.primary;
    } else {
      bgColor = colors.surface;
      borderColor = context.komaHairline(
        isDark
            ? Colors.white.withValues(alpha: 0.06)
            : Colors.black.withValues(alpha: 0.05),
      );
      textColor = colors.textMuted;
      iconData = Icons.cancel;
      iconColor = colors.textMuted.withValues(alpha: 0.6);
    }

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(16),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderColor, width: 1),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: colors.primary.withValues(alpha: 0.3),
                      blurRadius: 8,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SourceLogo(sourceId: source.id, size: 14),
              const SizedBox(width: 5),
              Text(
                source.name,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                  color: textColor,
                ),
              ),
              const SizedBox(width: 5),
              Icon(
                iconData,
                color: iconColor,
                size: 14,
                key: Key('src-dot-${source.id}'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
class _FilterChip extends StatelessWidget {
  const _FilterChip({
    required this.label,
    required this.count,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final int count;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? colors.primary : colors.surfaceHigh,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: selected ? colors.onPrimary : colors.textMuted,
              ),
            ),
            const SizedBox(width: 6),
            Text(
              '$count',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: selected
                    ? colors.onPrimary.withValues(alpha: 0.80)
                    : colors.textMuted.withValues(alpha: 0.70),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImportChecklistSheet extends StatefulWidget {
  const _ImportChecklistSheet({
    required this.entries,
    required this.presentStatuses,
    required this.initialChecked,
    required this.isAlreadyInLibrary,
    required this.statusLabel,
  });

  final List<AniListMediaListEntry> entries;
  final List<String> presentStatuses;
  final Set<String> initialChecked;
  final bool Function(int mediaId) isAlreadyInLibrary;
  final String Function(String rawStatus) statusLabel;

  @override
  State<_ImportChecklistSheet> createState() => _ImportChecklistSheetState();
}

class _ImportChecklistSheetState extends State<_ImportChecklistSheet> {
  static const Set<String> _activePreset = {'CURRENT', 'PLANNING', 'REPEATING'};

  late final Set<String> _checked = {...widget.initialChecked};
  bool _skipInLibrary = true;

  List<AniListMediaListEntry> get _selectedTargets => widget.entries.where((e) {
        if (!_checked.contains(e.statusRaw)) return false;
        if (_skipInLibrary && widget.isAlreadyInLibrary(e.media.id)) {
          return false;
        }
        return true;
      }).toList(growable: false);

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final targets = _selectedTargets;
    final count = targets.length;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _presetPill(
                context,
                label: 'Active only',
                onTap: () => setState(() {
                  _checked
                    ..clear()
                    ..addAll(widget.presentStatuses
                        .where(_activePreset.contains));
                }),
              ),
              _presetPill(
                context,
                label: 'All lists',
                onTap: () => setState(() {
                  _checked
                    ..clear()
                    ..addAll(widget.presentStatuses);
                }),
              ),
              _presetPill(
                context,
                label: 'Clear',
                onTap: () => setState(_checked.clear),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Flexible(
            child: ListView(
              shrinkWrap: true,
              children: [
                for (final status in widget.presentStatuses)
                  _statusRow(context, status),
              ],
            ),
          ),
          Divider(
            color: context.komaHairline(Colors.white.withValues(alpha: 0.08)),
            height: 16,
          ),
          CheckboxListTile(
            key: const Key('checklist_skip_in_library'),
            contentPadding: EdgeInsets.zero,
            dense: true,
            controlAffinity: ListTileControlAffinity.leading,
            activeColor: colors.primary,
            checkColor: colors.onPrimary,
            title: Text(
              'Skip titles already in library',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
            value: _skipInLibrary,
            onChanged: (v) => setState(() => _skipInLibrary = v ?? true),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            key: const Key('confirm_checklist_import'),
            style: FilledButton.styleFrom(
              minimumSize: const Size(0, 48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            onPressed: count == 0
                ? null
                : () => Navigator.of(context).pop(targets),
            icon: const Icon(Icons.download_rounded, size: 18),
            label: Text(
              count == 0
                  ? 'Select at least one list'
                  : 'Import $count ${count == 1 ? 'title' : 'titles'}',
            ),
          ),
        ],
      ),
    );
  }

  Widget _presetPill(
    BuildContext context, {
    required String label,
    required VoidCallback onTap,
  }) {
    final colors = context.komaColors;
    return Material(
      color: colors.surfaceHigh,
      borderRadius: BorderRadius.circular(999),
      child: InkWell(
        borderRadius: BorderRadius.circular(999),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Text(
            label,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }

  Widget _statusRow(BuildContext context, String status) {
    final colors = context.komaColors;
    final inStatus =
        widget.entries.where((e) => e.statusRaw == status).toList();
    final alreadyCount =
        inStatus.where((e) => widget.isAlreadyInLibrary(e.media.id)).length;
    final newCount = inStatus.length - alreadyCount;
    final subtitleText = _skipInLibrary && alreadyCount > 0
        ? '$newCount new · $alreadyCount in library'
        : '${inStatus.length} ${inStatus.length == 1 ? 'title' : 'titles'}';

    return CheckboxListTile(
      key: Key('checklist-status-$status'),
      contentPadding: EdgeInsets.zero,
      dense: true,
      controlAffinity: ListTileControlAffinity.leading,
      activeColor: colors.primary,
      checkColor: colors.onPrimary,
      title: Text(
        widget.statusLabel(status),
        style: TextStyle(
          color: colors.textPrimary,
          fontSize: 14,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        subtitleText,
        style: TextStyle(color: colors.textMuted, fontSize: 12),
      ),
      value: _checked.contains(status),
      onChanged: (v) {
        setState(() {
          if (v == true) {
            _checked.add(status);
          } else {
            _checked.remove(status);
          }
        });
      },
    );
  }
}

class _LibraryError extends StatelessWidget {
  const _LibraryError({required this.message, this.onRetry});

  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FormNotice(message: message, kind: NoticeKind.info),
            if (onRetry != null) ...[
              const SizedBox(height: 14),
              OutlinedButton(onPressed: onRetry, child: const Text('Retry')),
            ],
          ],
        ),
      ),
    );
  }
}

/// Manual matcher for entries no source matched automatically. The search
/// invocation mirrors SearchScreen._runSearch exactly: plain query through
/// CatalogProvider.unifiedSearch with no filters and no scope restriction,
/// results unwrapped from unifiedResults right after the awaited call.
class _ManualSearchSheet extends StatefulWidget {
  const _ManualSearchSheet({
    required this.entry,
    required this.service,
    required this.onImported,
    this.initialSourceId,
  });

  final AniListMediaListEntry entry;
  final TrackerServiceId service;
  final VoidCallback onImported;
  final String? initialSourceId;

  @override
  State<_ManualSearchSheet> createState() => _ManualSearchSheetState();
}

class _ManualSearchSheetState extends State<_ManualSearchSheet> {
  final TextEditingController _controller = TextEditingController();

  @override
  void initState() {
    super.initState();
    _controller.text =
        foldTypographicPunctuation(widget.entry.media.titleUserPreferred)
            .trim();
  }

  List<String> _quickQueries() {
    final media = widget.entry.media;
    final out = <String>[];
    final seen = <String>{};
    void add(String? raw) {
      if (raw == null || out.length >= 4) return;
      final clean = cleanSearchQuery(raw);
      if (clean.length < 3) return;
      if (seen.add(clean.toLowerCase())) out.add(clean);
    }

    add(subtitlePrefixOf(media.titleRomaji));
    add(leadingSearchPrefix(media.titleRomaji));
    add(media.titleEnglish);
    add(media.titleRomaji);
    final latinRe = RegExp(r'[A-Za-z]{3,}');
    for (final syn in media.synonyms) {
      if (!latinRe.hasMatch(syn)) continue;
      add(subtitlePrefixOf(syn) ?? syn);
    }
    return out;
  }

  List<SourceEntry>? _results;
  bool _searching = false;
  String? _searchError;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _run(String value) async {
    final query = value.trim();
    if (query.isEmpty) return;
    final catalog = context.read<CatalogProvider>();
    setState(() => _searching = true);
    await catalog.unifiedSearch(query);
    final results = catalog.unifiedResults;
    if (!mounted) return;
    setState(() {
      _results = results;
      _searchError = catalog.unifiedError;
      _searching = false;
    });
  }

  Future<void> _pick(SourceEntry chosen) async {
    final tracker = context.read<TrackerProvider>();
    await tracker.importMedia(
      entry: widget.entry,
      chosen: chosen,
      service: widget.service,
    );
    widget.onImported();
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.75,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
            child: TextField(
              controller: _controller,
              autofocus: true,
              textInputAction: TextInputAction.search,
              onSubmitted: _run,
              style: context.komaText.field,
              decoration: InputDecoration(
                hintText: 'Search the catalog...',
                prefixIcon: Icon(
                  Icons.search_rounded,
                  color: colors.textMuted,
                ),
                suffixIcon: IconButton(
                  icon: Icon(
                    Icons.arrow_forward_rounded,
                    color: colors.textMuted,
                  ),
                  onPressed: () => _run(_controller.text),
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          () {
            final suggestions = _quickQueries();
            if (suggestions.length <= 1) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    for (var i = 0; i < suggestions.length; i++) ...[
                      if (i > 0) const SizedBox(width: 8),
                      ActionChip(
                        backgroundColor: colors.surfaceHigh,
                        side: BorderSide.none,
                        label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 220),
                          child: Text(
                            suggestions[i],
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: colors.textPrimary,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        onPressed: () {
                          _controller.text = suggestions[i];
                          _run(suggestions[i]);
                        },
                      ),
                    ],
                  ],
                ),
              ),
            );
          }(),
          Expanded(child: _resultsBody()),
        ],
      ),
    );
  }

  Widget _resultsBody() {
    final colors = context.komaColors;
    if (_searching) {
      return Center(
        child: KomaMorphingLoader(
          size: 32,
          contained: true,
          color: colors.primary,
        ),
      );
    }
    final results = _results;
    if (results == null) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          'Type a query to find this title by hand.',
          style: TextStyle(color: colors.textMuted, fontSize: 13.5),
        ),
      );
    }
    if (results.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Text(
          _searchError ?? 'Nothing matched that query.',
          style: TextStyle(color: colors.textMuted, fontSize: 13.5),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 20),
      itemCount: results.length,
      itemBuilder: (context, i) {
        final entry = results[i];
        final sourceName = context
                .read<CatalogProvider>()
                .sourceFor(entry.sourceId)
                ?.name ??
            entry.sourceId;
        return ListTile(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
          leading: CoverImage(
            url: entry.coverUrl,
            width: 40,
            height: 56,
            borderRadius: 8,
            memCacheWidth: 80,
          ),
          title: Text(
            entry.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: colors.textPrimary,
              fontSize: 14,
              fontWeight: FontWeight.w600,
            ),
          ),
          subtitle: Text(
            sourceName,
            style: TextStyle(color: colors.textMuted, fontSize: 12),
          ),
          trailing: Icon(
            Icons.chevron_right_rounded,
            color: colors.textMuted,
          ),
          onTap: () => _pick(entry),
        );
      },
    );
  }
}


class _ImportProgressSheetContent extends StatelessWidget {
  const _ImportProgressSheetContent({
    required this.progressNotifier,
    required this.onBackground,
    required this.onCancel,
  });

  final ValueNotifier<ImportProgress?> progressNotifier;
  final VoidCallback onBackground;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return ValueListenableBuilder<ImportProgress?>(
      valueListenable: progressNotifier,
      builder: (context, p, _) {
        final fraction = p?.fraction ?? 0.0;
        final currentTitle = p?.currentTitle.isNotEmpty == true
            ? p!.currentTitle
            : 'Starting import...';
        final total = p?.total ?? 0;
        final checked = p?.checked ?? 0;
        final imported = p?.imported ?? 0;
        final already = p?.alreadyInLibrary ?? 0;
        final notFound = p?.notFound ?? 0;

        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                currentTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              KomaLinearProgressIndicator(
                value: fraction,
                minHeight: 6,
                trackColor: isDark
                    ? Colors.white.withValues(alpha: 0.1)
                    : Colors.black.withValues(alpha: 0.08),
                color: colors.primary,
              ),
              const SizedBox(height: 8),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    '$checked of $total processed',
                    style: TextStyle(color: colors.textMuted, fontSize: 12),
                  ),
                  Text(
                    '${(fraction * 100).toInt()}%',
                    style: TextStyle(
                      color: colors.primary,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  _statBadge(context, 'Imported', '$imported', colors.primary),
                  const SizedBox(width: 8),
                  _statBadge(context, 'In Library', '$already', colors.textPrimary),
                  const SizedBox(width: 8),
                  _statBadge(context, 'Not Found', '$notFound', colors.textMuted),
                ],
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: colors.textPrimary,
                        side: BorderSide(
                          color: context.komaHairline(
                            isDark
                                ? Colors.white.withValues(alpha: 0.15)
                                : Colors.black.withValues(alpha: 0.15),
                          ),
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 12,
                        ),
                      ),
                      onPressed: onBackground,
                      child: const FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          'Run in background',
                          maxLines: 1,
                          softWrap: false,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: FilledButton(
                      style: FilledButton.styleFrom(
                        backgroundColor: AppColors.danger.withValues(alpha: 0.15),
                        foregroundColor: AppColors.danger,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 12,
                        ),
                      ),
                      onPressed: onCancel,
                      child: const Text(
                        'Cancel',
                        maxLines: 1,
                        softWrap: false,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _statBadge(BuildContext context, String label, String value, Color color) {
    final colors = context.komaColors;
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: context.komaHairline(
              Theme.of(context).brightness == Brightness.dark
                  ? Colors.white.withValues(alpha: 0.08)
                  : Colors.black.withValues(alpha: 0.08),
            ),
          ),
        ),
        child: Column(
          children: [
            Text(
              value,
              style: TextStyle(
                color: color,
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              style: TextStyle(color: colors.textMuted, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

class _ImportSummarySheetContent extends StatelessWidget {
  const _ImportSummarySheetContent({
    required this.result,
    required this.onMatchManual,
  });

  final ImportSummaryResult result;
  final void Function(AniListMediaListEntry entry) onMatchManual;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.65,
      child: DefaultTabController(
        length: 2,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
              child: Text(
                '${result.checked} checked • ${result.alreadyInLibraryCount} already in your library',
                style: TextStyle(color: colors.textMuted, fontSize: 13),
              ),
            ),
            const SizedBox(height: 8),
            TabBar.secondary(
              dividerColor: context.komaHairline(
                Colors.white.withValues(alpha: 0.08),
              ),
              indicatorColor: colors.primary,
              indicatorWeight: 2.5,
              labelColor: colors.textPrimary,
              unselectedLabelColor: colors.textMuted,
              labelStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
              unselectedLabelStyle: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
              tabs: [
                Tab(text: 'Imported (${result.importedCount})'),
                Tab(text: 'Not Found (${result.notFoundCount})'),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: TabBarView(
                children: [
                  _buildList(context, result.imported, isImported: true),
                  _buildList(context, result.notFound, isImported: false),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context, List<AniListMediaListEntry> items, {required bool isImported}) {
    final colors = context.komaColors;
    if (items.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Text(
            isImported
                ? 'No new titles were imported.'
                : 'All titles were successfully matched!',
            textAlign: TextAlign.center,
            style: TextStyle(color: colors.textMuted, fontSize: 14),
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      itemCount: items.length,
      itemBuilder: (context, i) {
        final entry = items[i];
        return Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Row(
            children: [
              CoverImage(
                url: entry.media.coverUrl,
                width: 36,
                height: 50,
                borderRadius: 6,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.media.titleUserPreferred,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Ch. ${entry.progress}',
                      style: TextStyle(color: colors.textMuted, fontSize: 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (isImported)
                Icon(Icons.check_circle_rounded, color: colors.primary, size: 22)
              else
                FilledButton.tonal(
                  style: FilledButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: () => onMatchManual(entry),
                  child: const Text('Match', style: TextStyle(fontSize: 12)),
                ),
            ],
          ),
        );
      },
    );
  }
}
