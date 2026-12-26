import 'dart:async';
import '../../widgets/glass/glass.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models/bookmark.dart';
import '../../models/chapter.dart';
import '../../providers/bookmark_provider.dart';
import '../../providers/catalog_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/mihon/mihon_source_adapter.dart';
import '../detail/cloudflare_solve_flow.dart';
import '../../widgets/source_logo.dart';
import '../../services/migration_service.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../tracker/matching/match_engine.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/koma_morphing_loader.dart';
import 'migration_config_screen.dart';

/// One item in a sequential migration queue.
class MigrationTargetItem {
  const MigrationTargetItem({
    required this.originEntry,
    this.originBookmark,
    this.sourceChapters,
  });

  final SourceEntry originEntry;
  final Bookmark? originBookmark;
  final List<Chapter>? sourceChapters;
}

/// Opens the migration sheet for [originEntry] or multiple [items].
Future<void> showMigrationSheet({
  required BuildContext context,
  SourceEntry? originEntry,
  Bookmark? originBookmark,
  List<Chapter>? sourceChapters,
  List<MigrationTargetItem>? items,
  void Function(Bookmark newBookmark, SourceEntry newEntry)? onMigrated,
}) {
  final queue = items ??
      [
        if (originEntry != null)
          MigrationTargetItem(
            originEntry: originEntry,
            originBookmark: originBookmark,
            sourceChapters: sourceChapters,
          ),
      ];
  if (queue.isEmpty) return Future.value();

  return showKomaSheetModal<void>(
    context: context,
    builder: (sheetContext) => MigrationSheet(
      items: queue,
      onMigrated: onMigrated,
    ),
  );
}

class MigrationSheet extends StatefulWidget {
  MigrationSheet({
    super.key,
    SourceEntry? originEntry,
    Bookmark? originBookmark,
    List<Chapter>? sourceChapters,
    List<MigrationTargetItem>? items,
    this.onMigrated,
  }) : items = items ??
            [
              if (originEntry != null)
                MigrationTargetItem(
                  originEntry: originEntry,
                  originBookmark: originBookmark,
                  sourceChapters: sourceChapters,
                ),
            ];

  final List<MigrationTargetItem> items;
  final void Function(Bookmark newBookmark, SourceEntry newEntry)? onMigrated;

  SourceEntry get originEntry => items.isNotEmpty
      ? items.first.originEntry
      : const SourceEntry(sourceId: '', key: '', title: '', coverUrl: '');
  Bookmark? get originBookmark =>
      items.isNotEmpty ? items.first.originBookmark : null;
  List<Chapter>? get sourceChapters =>
      items.isNotEmpty ? items.first.sourceChapters : null;

  @override
  State<MigrationSheet> createState() => _MigrationSheetState();
}

class _MigrationSheetState extends State<MigrationSheet> {
  int _currentIndex = 0;
  ChapterSource? _selectedTarget;
  bool _pickingSource = true;
  final TextEditingController _searchController = TextEditingController();

  MigrationTargetItem get _currentItem => widget.items[_currentIndex];
  SourceEntry get _currentOriginEntry => _currentItem.originEntry;
  Bookmark? get _currentOriginBookmark => _currentItem.originBookmark;
  List<Chapter>? get _currentSourceChapters => _currentItem.sourceChapters;

  bool _searching = false;
  String? _searchError;
  List<MigrationCandidate> _candidates = [];

  MigrationCandidate? _selectedCandidate;
  bool _loadingTargetChapters = false;
  String? _candidateChapterWarning;
  List<Chapter>? _targetChapters;
  ChapterMigrationResult? _migrationResult;

  bool _removeOriginal = true;
  bool _committing = false;

  @override
  void initState() {
    super.initState();
    if (widget.items.isNotEmpty) {
      _searchController.text = _currentOriginEntry.title;
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  int _searchToken = 0;
  int _candidateToken = 0;
  final Map<String, MigrationSearchResult> _searchCache = {};

  void _advanceQueue() {
    _searchToken++;
    _candidateToken++;
    if (_currentIndex + 1 < widget.items.length) {
      setState(() {
        _currentIndex++;
        _searchController.text = _currentOriginEntry.title;
        _candidates = [];
        _selectedCandidate = null;
        _targetChapters = null;
        _migrationResult = null;
        _candidateChapterWarning = null;
        _searchError = null;
        _committing = false;
      });
      if (_selectedTarget != null) {
        _startSearch(_selectedTarget!);
      }
    } else {
      Navigator.of(context).pop();
    }
  }

  void _skipCurrent() {
    unawaited(HapticFeedback.lightImpact());
    _advanceQueue();
  }

  Future<void> _startSearch(
    ChapterSource target, {
    bool forceRefresh = false,
  }) async {
    final token = ++_searchToken;
    _candidateToken++;
    final queryText = _searchController.text.trim();
    final manualQuery = queryText.isNotEmpty &&
            queryText.toLowerCase() !=
                _currentOriginEntry.title.trim().toLowerCase()
        ? queryText
        : null;
    final cacheKey =
        '${_currentOriginEntry.sourceId}:${_currentOriginEntry.key}|${target.id}|${(manualQuery ?? '').toLowerCase()}';

    if (!forceRefresh) {
      final cached = _searchCache[cacheKey];
      if (cached != null) {
        setState(() {
          _selectedTarget = target;
          _pickingSource = false;
          _searching = false;
          _candidates = cached.candidates;
          _searchError = cached.candidates.isEmpty ? cached.error : null;
          _selectedCandidate = null;
          _targetChapters = null;
          _migrationResult = null;
          _candidateChapterWarning = null;
        });
        return;
      }
    }

    setState(() {
      _selectedTarget = target;
      _pickingSource = false;
      _searching = true;
      _searchError = null;
      _candidates = [];
      _selectedCandidate = null;
      _targetChapters = null;
      _migrationResult = null;
      _candidateChapterWarning = null;
    });

    try {
      final result = await findCandidatesWithStatus(
        origin: _currentOriginEntry,
        targetSource: target,
        manualQuery: manualQuery,
        onPartialResults: (partial) {
          if (!mounted || token != _searchToken) return;
          setState(() {
            _candidates = partial;
            if (partial.isNotEmpty) _searchError = null;
          });
        },
      );
      if (!mounted || token != _searchToken) return;
      if (result.candidates.isNotEmpty) {
        _searchCache[cacheKey] = result;
      }
      setState(() {
        _candidates = result.candidates;
        _searchError = result.candidates.isEmpty ? result.error : null;
        _searching = false;
      });
    } catch (e) {
      if (!mounted || token != _searchToken) return;
      setState(() {
        _searchError = e.toString().replaceFirst('Exception: ', '');
        _searching = false;
      });
    }
  }

  Future<void> _selectCandidate(MigrationCandidate candidate) async {
    final token = ++_candidateToken;
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _selectedCandidate = candidate;
      _loadingTargetChapters = true;
      _candidateChapterWarning = null;
      _targetChapters = null;
      _migrationResult = null;
    });

    final catalog = context.read<CatalogProvider>();
    final bookmarks = context.read<BookmarkProvider>();
    final originSource = catalog.sourceFor(_currentOriginEntry.sourceId);
    final targetSource = _selectedTarget!;

    final originBookmark = _currentOriginBookmark ??
        bookmarks.progressFor(
          Bookmark.keyFor(
            prefix: originSource?.keyPrefix,
            key: _currentOriginEntry.key,
          ),
        ) ??
        Bookmark(
          key: Bookmark.keyFor(
            prefix: originSource?.keyPrefix,
            key: _currentOriginEntry.key,
          ),
          title: _currentOriginEntry.title,
          sourceId: _currentOriginEntry.sourceId,
          sourceKey: _currentOriginEntry.key,
        );

    // Fetch origin and target chapters independently: a dead/broken origin
    // source (the most common reason to migrate!) must NEVER block target
    // chapter loading or hide the Confirm Migration button.
    final needsOriginChapters =
        (_currentSourceChapters ?? const []).isEmpty && originSource != null;
    final Future<List<Chapter>> srcFuture = needsOriginChapters
        ? originSource
            .chapters(_currentOriginEntry)
            .catchError((Object _) => const <Chapter>[])
        : Future.value(_currentSourceChapters ?? const <Chapter>[]);

    String? targetWarning;
    final Future<List<Chapter>> tgtFuture = targetSource
        .chapters(candidate.entry)
        .catchError((Object e) {
      targetWarning =
          'Could not preview target chapters. You can still migrate now.';
      return const <Chapter>[];
    });

    final pair = await Future.wait<List<Chapter>>([srcFuture, tgtFuture]);
    if (!mounted || token != _candidateToken) return;

    final srcChapters = pair[0];
    final tgtChapters = pair[1];
    final result = remapProgress(
      sourceChapters: srcChapters,
      targetChapters: tgtChapters,
      originBookmark: originBookmark,
    );

    setState(() {
      _targetChapters = tgtChapters;
      _migrationResult = result;
      _candidateChapterWarning = targetWarning;
      _loadingTargetChapters = false;
    });
  }

  Future<void> _commitMigration() async {
    if (_selectedCandidate == null ||
        _selectedTarget == null ||
        _targetChapters == null ||
        _migrationResult == null ||
        _committing) {
      return;
    }

    setState(() => _committing = true);
    unawaited(HapticFeedback.mediumImpact());

    try {
      final catalog = context.read<CatalogProvider>();
      final bookmarks = context.read<BookmarkProvider>();
      final originSource = catalog.sourceFor(_currentOriginEntry.sourceId);

      final originBookmark = _currentOriginBookmark ??
          bookmarks.progressFor(
            Bookmark.keyFor(
              prefix: originSource?.keyPrefix,
              key: _currentOriginEntry.key,
            ),
          ) ??
          Bookmark(
            key: Bookmark.keyFor(
              prefix: originSource?.keyPrefix,
              key: _currentOriginEntry.key,
            ),
            title: _currentOriginEntry.title,
            sourceId: _currentOriginEntry.sourceId,
            sourceKey: _currentOriginEntry.key,
          );

      final newBookmark = buildMigratedBookmark(
        originBookmark: originBookmark,
        targetEntry: _selectedCandidate!.entry,
        targetSource: _selectedTarget!,
        targetChapters: _targetChapters!,
        chapterResult: _migrationResult!,
      );

      await bookmarks.migrateBookmark(
        oldBookmark: originBookmark,
        newBookmark: newBookmark,
        removeOriginal: _removeOriginal,
      );

      if (!mounted) return;

      widget.onMigrated?.call(newBookmark, _selectedCandidate!.entry);

      if (_currentIndex + 1 < widget.items.length) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Migrated "${_currentOriginEntry.title}" to ${_selectedTarget!.name}'),
            backgroundColor: context.komaColors.primary,
            duration: const Duration(seconds: 2),
          ),
        );
        _advanceQueue();
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Migrated to ${_selectedTarget!.name}'),
            backgroundColor: context.komaColors.primary,
          ),
        );
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _committing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Migration failed: $e'),
          backgroundColor: AppColors.danger,
        ),
      );
    }
  }

  Widget _buildMatchBadge(MatchTier tier, double score, KomaColors colors) {
    Color bg;
    Color fg;
    String label;

    switch (tier) {
      case MatchTier.idLink:
        bg = const Color(0xFF10B981).withValues(alpha: 0.2);
        fg = const Color(0xFF34D399);
        label = 'ID Match';
        break;
      case MatchTier.exactTitle:
        bg = const Color(0xFF10B981).withValues(alpha: 0.2);
        fg = const Color(0xFF34D399);
        label = 'Exact Match';
        break;
      case MatchTier.fuzzy:
        bg = const Color(0xFF8B5CF6).withValues(alpha: 0.2);
        fg = const Color(0xFFA78BFA);
        label = 'Alt/Fuzzy Match';
        break;
      case MatchTier.none:
        bg = colors.surface;
        fg = colors.textMuted;
        label = '${(score * 100).toInt()}% Match';
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        label,
        style: context.komaText.meta.copyWith(
          fontWeight: FontWeight.w600,
          color: fg,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final catalog = context.watch<CatalogProvider>();
    final komaTargets = catalog.komaSources
        .where((s) => s.id != _currentOriginEntry.sourceId)
        .toList();
    final extTargets = catalog.visibleExtensionSources
        .where((s) => s.id != _currentOriginEntry.sourceId)
        .toList();

    final originSource = catalog.sourceFor(_currentOriginEntry.sourceId);
    final originSourceName = originSource?.name ?? _currentOriginEntry.sourceId;

    return KomaGlassSheet(
      title: 'Migrate source',
      trailingAction: widget.items.length > 1
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (widget.items.where((i) => i.originBookmark != null).length >= 2)
                  TextButton(
                    onPressed: () {
                      final bookmarks = <Bookmark>[
                        for (final item in widget.items)
                          if (item.originBookmark != null) item.originBookmark!,
                      ];
                      final nav = Navigator.of(context);
                      nav.pop();
                      nav.push(
                        MaterialPageRoute<void>(
                          builder: (_) => MigrationConfigScreen(
                            selectedBookmarks: bookmarks,
                          ),
                        ),
                      );
                    },
                    child: const Text('Mass migrate'),
                  ),
                TextButton(
                  onPressed: _skipCurrent,
                  child: const Text('Skip'),
                ),
              ],
            )
          : null,
      maxHeight: MediaQuery.sizeOf(context).height * 0.90,
      avoidKeyboard: true,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Origin series summary card
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: context.komaHairline(
                    Colors.white.withValues(alpha: 0.06),
                  ),
                ),
              ),
              child: Row(
                children: [
                  if (_currentOriginEntry.coverUrl.isNotEmpty)
                    CoverImage(
                      url: _currentOriginEntry.coverUrl,
                      width: 40,
                      height: 56,
                      borderRadius: 7,
                    )
                  else
                    Container(
                      width: 40,
                      height: 56,
                      decoration: BoxDecoration(
                        color: colors.surfaceHigh,
                        borderRadius: BorderRadius.circular(7),
                      ),
                      child: Icon(
                        Icons.book_rounded,
                        size: 20,
                        color: colors.textMuted,
                      ),
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                'Migrate from $originSourceName',
                                style: context.komaText.label.copyWith(
                                  color: colors.primary,
                                  fontWeight: FontWeight.w600,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (widget.items.length > 1) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.primary.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '${_currentIndex + 1} of ${widget.items.length}',
                                  style: context.komaText.meta.copyWith(
                                    fontWeight: FontWeight.w600,
                                    color: colors.primary,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _currentOriginEntry.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.komaText.bodyStrong.copyWith(
                            fontSize: 14.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Two-step collapsible destination picker:
            // Step 1: pick a target source from a clean scrollable grid.
            // Step 2: once chosen, collapse to a single compact bar so search,
            // results, and the sticky Migrate bar have full room to breathe.
            if (_selectedTarget == null || _pickingSource) ...[
              Expanded(
                child: _buildSourcePicker(
                  colors,
                  komaTargets: komaTargets,
                  extTargets: extTargets,
                ),
              ),
            ] else ...[
              Container(
                padding: const EdgeInsets.fromLTRB(12, 6, 6, 6),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: context.komaHairline(
                      Colors.white.withValues(alpha: 0.07),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    SourceLogo(sourceId: _selectedTarget!.id, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Destination',
                            style: context.komaText.meta.copyWith(
                              color: colors.textMuted,
                            ),
                          ),
                          Text(
                            _selectedTarget!.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: context.komaText.bodySmallStrong,
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      onPressed: () => setState(() => _pickingSource = true),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 36),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                      ),
                      child: const Text('Change'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),

              // Search Bar
              TextField(
                controller: _searchController,
                style: context.komaText.body,
                decoration: InputDecoration(
                  hintText: 'Search ${_selectedTarget!.name}...',
                  hintStyle: context.komaText.body.copyWith(
                    color: colors.textMuted,
                  ),
                  prefixIcon: Icon(
                    Icons.search_rounded,
                    color: colors.textMuted,
                    size: 20,
                  ),
                  suffixIcon: IconButton(
                    icon: Icon(
                      Icons.arrow_forward_rounded,
                      color: colors.primary,
                      size: 20,
                    ),
                    onPressed: () =>
                        _startSearch(_selectedTarget!, forceRefresh: true),
                  ),
                  filled: true,
                  fillColor: colors.surface,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                    vertical: 11,
                    horizontal: 12,
                  ),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                      color: context.komaHairline(
                        Colors.white.withValues(alpha: 0.07),
                      ),
                    ),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(
                      color: context.komaHairline(
                        Colors.white.withValues(alpha: 0.07),
                      ),
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: colors.primary, width: 1.5),
                  ),
                ),
                onSubmitted: (_) =>
                    _startSearch(_selectedTarget!, forceRefresh: true),
              ),
              const SizedBox(height: 12),

              // Body: Candidate List
              Expanded(
                child: _buildBody(colors),
              ),

              // Sticky Confirmation Bar (appears as soon as a comic is tapped)
              if (_selectedCandidate != null)
                _buildConfirmationCard(colors),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSourcePicker(
    KomaColors colors, {
    required List<ChapterSource> komaTargets,
    required List<ChapterSource> extTargets,
  }) {
    return ListView(
      padding: const EdgeInsets.only(bottom: 12),
      children: [
        Row(
          children: [
            Text(
              'Select destination source',
              style: context.komaText.bodySmallStrong.copyWith(
                color: colors.textMuted,
              ),
            ),
            const Spacer(),
            if (_selectedTarget != null)
              TextButton(
                onPressed: () => setState(() => _pickingSource = false),
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 32),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                ),
                child: const Text('Back to results'),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (komaTargets.isNotEmpty)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final target in komaTargets)
                _SourceOptionChip(
                  target: target,
                  selected: _selectedTarget?.id == target.id,
                  onTap: () => _startSearch(target),
                ),
            ],
          ),
        if (extTargets.isNotEmpty) ...[
          if (komaTargets.isNotEmpty) const SizedBox(height: 18),
          Text(
            'COMMUNITY EXTENSIONS',
            style: context.komaText.eyebrow,
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final target in extTargets)
                _SourceOptionChip(
                  target: target,
                  selected: _selectedTarget?.id == target.id,
                  onTap: () => _startSearch(target),
                ),
            ],
          ),
        ],
        const SizedBox(height: 24),
        Text(
          'Choose a target source above to find matches.',
          textAlign: TextAlign.center,
          style: context.komaText.bodySmall,
        ),
      ],
    );
  }

  Widget _buildBody(KomaColors colors) {
    if (_selectedTarget == null) {
      return Center(
        child: Text(
          'Choose a target source above to find matches.',
          style: context.komaText.bodySmall,
        ),
      );
    }

    if (_searching && _candidates.isEmpty) {
      return Center(
        child: KomaMorphingLoader(
          size: 36,
          contained: true,
          color: colors.primary,
        ),
      );
    }

    if (_searchError != null && _candidates.isEmpty) {
      final canSolveCloudflare = _selectedTarget is MihonSourceAdapter &&
          _searchError!.toLowerCase().contains('cloudflare');
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Search failed: $_searchError',
              style: context.komaText.bodySmall,
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                if (canSolveCloudflare)
                  TextButton.icon(
                    onPressed: () async {
                      final target = _selectedTarget as MihonSourceAdapter;
                      final solved =
                          await solveCloudflareForSource(context, target);
                      if (!mounted) return;
                      if (solved) {
                        await _startSearch(target, forceRefresh: true);
                      } else {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'The challenge is still blocking this source.',
                            ),
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.shield_outlined, size: 16),
                    label: const Text('Solve challenge'),
                  ),
                TextButton(
                  onPressed: () =>
                      _startSearch(_selectedTarget!, forceRefresh: true),
                  child: const Text('Retry'),
                ),
              ],
            ),
          ],
        ),
      );
    }

    if (_candidates.isEmpty) {
      return Center(
        child: Text(
          'No matching series found on ${_selectedTarget!.name}.\nTry adjusting the search query above.',
          style: context.komaText.bodySmall,
          textAlign: TextAlign.center,
        ),
      );
    }

    return Column(
      children: [
        if (_searching)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                minHeight: 2.5,
                backgroundColor: colors.surfaceHigh,
                valueColor: AlwaysStoppedAnimation(colors.primary),
              ),
            ),
          ),
        Expanded(
          child: ListView.separated(
      itemCount: _candidates.length,
      separatorBuilder: (_, _) => const Divider(height: 1, indent: 64),
      itemBuilder: (context, index) {
        final candidate = _candidates[index];
        final isSelected = _selectedCandidate?.entry.key == candidate.entry.key;

        return Material(
          color: isSelected
              ? colors.primary.withValues(alpha: 0.12)
              : Colors.transparent,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: isSelected
                ? BorderSide(
                    color: colors.primary.withValues(alpha: 0.38),
                  )
                : BorderSide.none,
          ),
          clipBehavior: Clip.antiAlias,
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            leading: CoverImage(
              url: candidate.entry.coverUrl,
              width: 44,
              height: 60,
              borderRadius: 6,
            ),
            title: Text(
              candidate.entry.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: context.komaText.bodyStrong.copyWith(
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
              ),
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Row(
                children: [
                  _buildMatchBadge(candidate.tier, candidate.score, colors),
                  if (candidate.entry.format != null) ...[
                    const SizedBox(width: 6),
                    Text(
                      candidate.entry.format!.toUpperCase(),
                      style: context.komaText.meta,
                    ),
                  ],
                ],
              ),
            ),
            trailing: isSelected
                ? (_loadingTargetChapters
                    ? KomaMorphingLoader(
                        size: 20,
                        color: colors.primary,
                      )
                    : Icon(Icons.check_circle_rounded, color: colors.primary))
                : null,
            onTap: () => _selectCandidate(candidate),
          ),
        );
      },
    ),
        ),
      ],
    );
  }

  Widget _buildConfirmationCard(KomaColors colors) {
    final result = _migrationResult;
    final lastCh = result?.newLastChapter;
    final ready = !_loadingTargetChapters && result != null;

    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Material(
        color: colors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.primary.withValues(alpha: 0.3)),
        ),
        clipBehavior: Clip.antiAlias,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_loadingTargetChapters)
                Row(
                  children: [
                    KomaMorphingLoader(size: 16, color: colors.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Checking chapters on ${_selectedTarget?.name ?? 'destination'}…',
                        style: context.komaText.bodySmall,
                      ),
                    ),
                  ],
                )
              else if (_candidateChapterWarning != null)
                Row(
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      color: colors.textMuted,
                      size: 17,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _candidateChapterWarning!,
                        style: context.komaText.bodySmall,
                      ),
                    ),
                  ],
                )
              else if (result != null) ...[
                Row(
                  children: [
                    const Icon(
                      Icons.check_circle_outline_rounded,
                      color: AppColors.success,
                      size: 17,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        result.totalSourceCompletedCount > 0
                            ? '${result.matchedCompletedCount} of ${result.totalSourceCompletedCount} read chapters mapped'
                            : '${_targetChapters?.length ?? 0} chapters found on ${_selectedTarget?.name ?? 'destination'}',
                        style: context.komaText.bodySmallStrong,
                      ),
                    ),
                  ],
                ),
                if (lastCh != null) ...[
                  const SizedBox(height: 3),
                  Text(
                    'Resume point: ${lastCh.title}${result.page > 0 ? " - p.${result.page + 1}" : ""}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.komaText.meta,
                  ),
                ],
              ],
              const SizedBox(height: 4),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  'Remove original from library',
                  style: context.komaText.bodySmall.copyWith(
                    color: colors.textPrimary,
                  ),
                ),
                value: _removeOriginal,
                onChanged: (val) => setState(() => _removeOriginal = val),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  key: const ValueKey('migration_confirm_button'),
                  onPressed: (ready && !_committing) ? _commitMigration : null,
                  style: FilledButton.styleFrom(
                    backgroundColor: colors.primary,
                    foregroundColor: colors.onPrimary,
                    minimumSize: const Size(double.infinity, 46),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14),
                    ),
                  ),
                  child: _committing
                      ? SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colors.onPrimary,
                          ),
                        )
                      : const Text('Confirm Migration'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SourceOptionChip extends StatelessWidget {
  const _SourceOptionChip({
    required this.target,
    required this.selected,
    required this.onTap,
  });

  final ChapterSource target;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Material(
      color: selected
          ? colors.primary.withValues(alpha: 0.16)
          : colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: selected
              ? colors.primary.withValues(alpha: 0.45)
              : context.komaHairline(Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 40),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SourceLogo(sourceId: target.id, size: 18),
              const SizedBox(width: 8),
              Text(
                target.name,
                style: context.komaText.bodySmall.copyWith(
                  color: selected ? colors.primary : colors.textPrimary,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
