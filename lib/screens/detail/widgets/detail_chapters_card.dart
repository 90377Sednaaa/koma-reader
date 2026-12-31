part of '../detail_screen.dart';

/// Collapsible chapter browser: newest-first pages of [chapterPageSize]
/// rows with a compact page selector, resume/pin markers and long-press
/// chapter actions.
/// Asks before wiping download(s): 1 = single sheet delete, n = bulk bar.
Future<bool> confirmDeleteDownloads(BuildContext context, int count) async {
  final confirmed = await showKomaGlassDialog<bool>(
    context: context,
    title: count == 1 ? 'Delete this download?' : 'Delete $count downloads?',
    content: Text(
      count == 1
          ? 'You will need to download it again to read offline.'
          : 'They will need to be downloaded again to read offline.',
      style: context.komaText.body.copyWith(height: 1.4),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context, false),
        child: Text('Cancel', style: TextStyle(color: context.komaColors.textMuted)),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, true),
        style: FilledButton.styleFrom(
          backgroundColor: AppColors.danger,
          foregroundColor: Colors.white,
        ),
        child: const Text('Delete'),
      ),
    ],
  );
  return confirmed == true;
}

class _ChaptersCard extends StatefulWidget {
  const _ChaptersCard({
    required this.chapters,
    required this.loading,
    required this.error,
    required this.onRetry,
    this.onSearchAllSources,
    this.errorHint,
    this.errorActionLabel,
    this.onErrorAction,
    this.nearMissPreview = const [],
    this.onPickNearMiss,
    this.missingSource = false,
    this.missingSourceLabel = '',
    this.onOpenExtensions,
    this.onMatchSource,
    required this.currentIndex,
    this.currentChapterId = '',
    required this.completedChapterIds,
    this.chapterRecords = const {},
    this.pinnedChapterId = '',
    required this.onOpenChapter,
    this.downloadKey = '',
    this.downloadSource,
    this.downloadEntry,
    this.onDownloadEnqueued,
    this.selectedChapterIds = const {},
    this.onToggleSelectChapter,
    this.onRangeSelectChapter,
    this.onClearChapterSelection,
    this.viewOptions = const ChapterViewOptions(),
    this.onViewOptionsChanged,
  });

  final List<Chapter>? chapters;
  final bool loading;
  final String? error;
  final VoidCallback onRetry;
  final VoidCallback? onSearchAllSources;

  /// Supporting line under [error] - says what the failure actually means
  /// when the headline alone would be misleading ("No exact match found."
  /// on a source that does carry something close).
  final String? errorHint;

  /// Primary action offered instead of a bare Retry when the screen has
  /// something better than another identical attempt - e.g. the search hits
  /// that no title match confirmed.
  final String? errorActionLabel;
  final VoidCallback? onErrorAction;

  /// Top refused search hits surfaced inline so the reader can pick the right
  /// comic in one tap without opening an extra sheet when it is right there.
  final List<NearMissCandidate> nearMissPreview;
  final ValueChanged<NearMissCandidate>? onPickNearMiss;

  /// The title's source extension is not installed on this device.
  ///
  /// Replaces the generic error block: there is nothing to retry and nothing
  /// to search, so the only honest action is to install the extension. The
  /// chapter list is empty because the source cannot be queried, not because
  /// the title has no chapters.
  final bool missingSource;

  /// Display name of the missing extension ('' when the backup did not carry
  /// one, in which case the copy falls back to "this title's extension").
  final String missingSourceLabel;
  final VoidCallback? onOpenExtensions;

  /// Secondary path: the extension may no longer exist in any repo, in which
  /// case matching the title to a source the device can run is the only way
  /// back to reading it.
  final VoidCallback? onMatchSource;

  /// Ascending index of the last-read chapter; -1 when none. Read markers
  /// come from [completedChapterIds] alone (no index heuristic).
  final int currentIndex;

  /// Canonical ID of the last-read chapter ('' when none). Preferred over
  /// [currentIndex] so highlighting never drifts under active filters.
  final String currentChapterId;

  /// Chapters the reader finished, as recorded by the reader.
  final List<String> completedChapterIds;

  /// Per-chapter progress & bookmark records loaded from `ChapterStore`.
  final Map<String, ChapterRecord> chapterRecords;

  /// Chapter pinned as the resume anchor ('' when none).
  final String pinnedChapterId;

  final ValueChanged<Chapter>? onOpenChapter;

  /// Download identity of this title: '' (or missing source/entry) hides
  /// every download affordance. Non-empty keys route through the provided
  /// [DownloadService] (looked up from the widget tree; absent service =
  /// no download UI).
  final String downloadKey;
  final ChapterSource? downloadSource;
  final SourceEntry? downloadEntry;
  final VoidCallback? onDownloadEnqueued;

  /// Chapter ids picked in multi-select, OWNED BY THE SCREEN so the bulk
  /// bar can float above the page instead of scrolling with the card.
  final Set<String> selectedChapterIds;
  final ValueChanged<Chapter>? onToggleSelectChapter;
  final ValueChanged<Chapter>? onRangeSelectChapter;

  /// Order/filter changes end the mode (they change what is shown).
  final VoidCallback? onClearChapterSelection;

  /// The chapter list's view options (Filter / Sort / Display). Owned by
  /// the screen so the top-bar sheet and the in-card toggles edit one
  /// state.
  final ChapterViewOptions viewOptions;

  /// Reports a change to [viewOptions] back to the screen.
  final ValueChanged<ChapterViewOptions>? onViewOptionsChanged;

  @override
  State<_ChaptersCard> createState() => _ChaptersCardState();
}

/// Height of one chapter row: vertical padding (12 + 12) plus the text
/// column at an explicit 1.2 line-height (13.5 + 11.5 -> 16.2 + 13.8 = 30)
/// and the 6px gap between the title and its date/origin line. The sum is
/// exactly 60, so the 15-row viewport arithmetic holds. Keep the
/// line-heights and the gap in sync or that arithmetic drifts.
const double _chapterRowExtent = 60.0;

class _ChaptersCardState extends State<_ChaptersCard>
    with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  /// Displayed page, 1-based (1 = newest rows).
  int _selectedPage = 1;

  /// Oldest-first view (default keeps the newest-first display).
  bool get _ascending => widget.viewOptions.ascending;

  /// Hide chapters already recorded in [completedChapterIds].
  bool get _unreadOnly => widget.viewOptions.unreadOnly;

  /// Row count of the filtered view, refreshed each build (the pager's
  /// page count derives from it).
  int _visibleCount = 0;

  bool get _selecting => widget.selectedChapterIds.isNotEmpty;

  /// The download service when this card can download at all (identity
  /// present + a service provided above). Null in tests/legacy routes.
  DownloadService? get _downloads {
    if (widget.downloadKey.isEmpty ||
        widget.downloadSource == null ||
        widget.downloadEntry == null) {
      return null;
    }
    return Provider.of<DownloadService?>(context, listen: false);
  }

  DownloadTaskStatus _statusOf(DownloadService downloads, Chapter chapter) =>
      downloads.statusFor(widget.downloadKey, chapter.id);

  /// Trailing-badge primary action per state: enqueue, cancel, retry;
  /// downloaded chapters expose an anchored Delete popup menu directly on the
  /// checkmark icon via [_deleteDownloadedChapter].
  void _onBadgeTap(DownloadService downloads, Chapter chapter) {
    switch (_statusOf(downloads, chapter)) {
      case DownloadTaskStatus.none:
      case DownloadTaskStatus.failed:
        downloads
            .enqueue(widget.downloadKey, widget.downloadSource!,
                widget.downloadEntry!, [chapter])
            .then((_) {
          if (mounted) widget.onDownloadEnqueued?.call();
        });
      case DownloadTaskStatus.queued:
      case DownloadTaskStatus.active:
        downloads.cancel(widget.downloadKey, chapter.id);
      case DownloadTaskStatus.downloaded:
        break;
    }
  }

  Future<void> _deleteDownloadedChapter(
    DownloadService downloads,
    Chapter chapter,
  ) async {
    unawaited(HapticFeedback.lightImpact());
    await downloads.deleteChapter(widget.downloadKey, chapter.id);
    if (!mounted) return;
    showKomaToast(
      context,
      message: 'Removed downloaded chapter',
      icon: Icons.delete_outline_rounded,
    );
  }

  Set<String> _completedIdSet = const {};
  Map<String, int> _ascendingIndexById = const {};

  void _rebuildChapterLookups() {
    final completed = widget.completedChapterIds;
    _completedIdSet = completed.isEmpty ? const {} : completed.toSet();
    final chapters = widget.chapters;
    if (chapters == null || chapters.isEmpty) {
      _ascendingIndexById = const {};
      return;
    }
    _ascendingIndexById = {
      for (var i = 0; i < chapters.length; i++) chapters[i].id: i,
    };
  }

  @override
  void initState() {
    super.initState();
    _rebuildChapterLookups();
    _selectedPage = _anchorPageOf(
      chapters: widget.chapters,
      currentIndex: widget.currentIndex,
      pinnedChapterId: widget.pinnedChapterId,
    );
  }

  @override
  void didUpdateWidget(_ChaptersCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.chapters, widget.chapters) ||
        !identical(oldWidget.completedChapterIds, widget.completedChapterIds)) {
      _rebuildChapterLookups();
    }
    // Follow the resume anchor when chapters first populate (empty -> non-empty)
    // or the pin/last-read target changes (e.g. after returning from the reader).
    // Do NOT yank the user's current page when a background refresh replaces the
    // chapter list with a new instance while they are browsing another page.
    final wasEmpty = oldWidget.chapters == null || oldWidget.chapters!.isEmpty;
    final hasChapters = widget.chapters?.isNotEmpty ?? false;
    final anchorMoved = _anchorIdOf(
          widget.chapters,
          widget.currentIndex,
          widget.pinnedChapterId,
        ) !=
        _anchorIdOf(
          oldWidget.chapters,
          oldWidget.currentIndex,
          oldWidget.pinnedChapterId,
        );
    if ((wasEmpty || anchorMoved) && hasChapters) {
      _selectedPage = _anchorPage;
    }
    // A filter / sort / display change alters which rows are visible, so
    // the pager returns to the first page of the new view.
    if (widget.viewOptions != oldWidget.viewOptions) {
      _selectedPage = 1;
    }
  }

  /// The id the card should open on: the pin outranks the last-read
  /// chapter, mirroring [resolveResumeIndex].
  static String? _anchorIdOf(
    List<Chapter>? chapters,
    int currentIndex,
    String pinnedChapterId,
  ) {
    if (chapters == null || chapters.isEmpty) return null;
    if (pinnedChapterId.isNotEmpty &&
        chapters.any((c) => c.id == pinnedChapterId)) {
      return pinnedChapterId;
    }
    if (currentIndex >= 0 && currentIndex < chapters.length) {
      return chapters[currentIndex].id;
    }
    return null;
  }

  int _anchorPageOf({
    required List<Chapter>? chapters,
    required int currentIndex,
    required String pinnedChapterId,
  }) {
    final anchorId = _anchorIdOf(chapters, currentIndex, pinnedChapterId);
    if (anchorId == null || chapters == null) return 1;
    return pageForChapterIndex(
      chapters.indexWhere((c) => c.id == anchorId),
      chapters.length,
      chapterPageSize,
    );
  }

  int get _anchorPage => _anchorPageOf(
        chapters: widget.chapters,
        currentIndex: widget.currentIndex,
        pinnedChapterId: widget.pinnedChapterId,
      );

  bool _isRead(Chapter chapter) => _completedIdSet.contains(chapter.id);

  /// Whether [chapter] survives the active filters.
  ///
  /// The filters compose: an unread chapter is hidden by the unread
  /// filter, a chapter that is not downloaded yet is hidden by the
  /// download filter, and a chapter from a scanlation origin the reader
  /// switched off is hidden by the origin filter.
  bool _passesFilters(Chapter chapter) {
    final view = widget.viewOptions;
    if (view.unreadOnly && _isRead(chapter)) return false;
    if (view.downloadedOnly && !_isDownloaded(chapter)) return false;
    if (view.bookmarkedOnly &&
        !(widget.chapterRecords[chapter.id]?.bookmarked ?? false)) {
      return false;
    }
    if (!chapterPassesVolumeFilter(chapter, view)) return false;
    if (!chapterPassesOriginFilter(chapter, view.hiddenOrigins)) return false;
    return true;
  }

  /// Whether [chapter] is already downloaded.
  bool _isDownloaded(Chapter chapter) {
    final downloads = _downloads;
    if (downloads == null) return false;
    return downloads.statusFor(widget.downloadKey, chapter.id) ==
        DownloadTaskStatus.downloaded;
  }

  /// Pushes a view-options change to the screen and resets the pager.
  ///
  /// The screen owns the options so the top-bar sheet and this row edit
  /// the same state; the card only reacts to the new value.
  void _setView(ChapterViewOptions options) {
    widget.onClearChapterSelection?.call();
    setState(() {
      _selectedPage = 1;
    });
    widget.onViewOptionsChanged?.call(options);
  }

  void _scrollCardHeaderIntoViewIfAboveViewport() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final renderObject = context.findRenderObject();
      if (renderObject == null || !renderObject.attached) return;
      final scrollable = Scrollable.maybeOf(context);
      if (scrollable == null) return;
      final viewport = RenderAbstractViewport.maybeOf(renderObject);
      if (viewport == null) return;
      final revealTop = viewport.getOffsetToReveal(renderObject, 0.0).offset;
      final pos = scrollable.position;
      if (!pos.hasPixels || !pos.hasContentDimensions) return;
      final target = (revealTop - 16.0).clamp(
        pos.minScrollExtent,
        pos.maxScrollExtent,
      );
      if (pos.pixels > target) {
        pos.jumpTo(target);
      }
    });
  }

  void _goToPage(int page) {
    final count = chapterPageCount(
      _visibleCount,
      pageSize: chapterPageSize,
    );
    if (count == 0) return;
    final clamped = page.clamp(1, count);
    if (clamped == _selectedPage) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() => _selectedPage = clamped);
    _scrollCardHeaderIntoViewIfAboveViewport();
  }

  void _openPagePicker(List<Chapter>? chapters, int currentPage, int totalPages) {
    if (chapters == null || chapters.isEmpty || totalPages <= 1) return;
    unawaited(HapticFeedback.selectionClick());
    showKomaSheetModal<void>(
      context: context,
      builder: (_) => ChapterPagePickerSheet(
        currentPage: currentPage,
        totalPages: totalPages,
        chapters: chapters,
        pageSize: chapterPageSize,
        ascending: _ascending,
        onPageSelected: (p) => _goToPage(p),
      ),
    );
  }

  void _openVolumePicker(List<Chapter> chapters) {
    if (chapters.isEmpty) return;
    unawaited(HapticFeedback.selectionClick());
    showKomaSheetModal<void>(
      context: context,
      builder: (_) => VolumePickerSheet(
        chapters: chapters,
        completedChapterIds: _completedIdSet,
        chapterRecords: widget.chapterRecords,
        selectedVolume: widget.viewOptions.selectedVolume,
        volumesOnly: widget.viewOptions.volumesOnly,
        onSelectAll: () => _setView(
          widget.viewOptions.copyWith(
            volumesOnly: false,
            clearSelectedVolume: true,
          ),
        ),
        onSelectVolumesOnly: () => _setView(
          widget.viewOptions.copyWith(
            volumesOnly: true,
            clearSelectedVolume: true,
          ),
        ),
        onSelectVolume: (vol) => _setView(
          widget.viewOptions.copyWith(
            volumesOnly: false,
            selectedVolume: vol,
          ),
        ),
        onOpenChapter: widget.onOpenChapter,
      ),
    );
  }

  /// Ascending index of [chapter] in the REAL (unfiltered, source) list.
  /// [widget.chapters] is the source's oldest-first contract, so the
  /// ascending index IS the list position - row-position math would drift
  /// once the unread filter hides rows or the order toggle flips the view.
  /// Identical results to the old position math on the unfiltered view.
  int _ascendingIndexOf(Chapter chapter) {
    final chapters = widget.chapters;
    if (chapters == null || chapters.isEmpty) return 0;
    return _ascendingIndexById[chapter.id] ?? 0;
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final colors = context.komaColors;
    final chapters = widget.chapters;
    final availableVolumes = chapters == null
        ? const <double>[]
        : chapterVolumeNumbers(chapters);
    final dateFormat = context.select<ThemeProvider?, AppDateFormat>(
      (t) => t?.dateFormat ?? AppDateFormat.short,
    );
    // Avoid rebuilding the whole chapter list on every downloaded page of any
    // manga: only subscribe to this title's downloaded-chapter count when the
    // "Downloaded" filter is active; individual rows use a per-chapter Selector.
    final hasDownloadService =
        widget.downloadKey.isNotEmpty && context.read<DownloadService?>() != null;
    if (hasDownloadService && widget.viewOptions.downloadedOnly) {
      context.select<DownloadService?, int>(
        (d) => d?.store.chapterCount(widget.downloadKey) ?? 0,
      );
    }
    // The order toggle flips the VIEW only (source rows stay untouched)
    // and the filters run on the ordered view so both compose.
    // Pagination slices AFTER the filter so page labels stay truthful.
    final view = widget.viewOptions;
    // DO NOT invert this condition: `sliceChapterPage` reverses an ascending
    // list internally to produce newest-first pages. Passing the ascending
    // list when `!view.ascending` yields newest-first; reversing it first
    // when `view.ascending` yields oldest-first.
    final ordered = (chapters == null || !view.ascending)
        ? chapters
        : chapters.reversed.toList();
    final visible = ordered == null
        ? null
        : [
            for (final c in ordered)
              if (_passesFilters(c)) c,
          ];
    _visibleCount = visible?.length ?? 0;
    final pageCount = chapterPageCount(
      _visibleCount,
      pageSize: chapterPageSize,
    );
    final safePage = _selectedPage.clamp(1, pageCount < 1 ? 1 : pageCount);
    final rows = visible == null || visible.isEmpty
        ? const <Chapter>[]
        : sliceChapterPage(
            chapters: visible,
            page: safePage,
            pageSize: chapterPageSize,
          );
    // Page label speaks the real chapter numbers of the DISPLAYED slice;
    // in ascending view `rows` is already low-to-high, which is the ascending
    // input `chapterRangeLabel` expects.
    final rangeLabel = rows.isEmpty
        ? ''
        : _ascending
            ? chapterRangeLabel(chapters: rows, page: 1)
            : chapterRangeLabel(chapters: visible!, page: safePage);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
      child: Container(
        key: const ValueKey('detail_chapters_card'),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          color: colors.surface.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: context.komaHairline(
              Colors.white.withValues(alpha: 0.05),
            ),
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 14, 10),
                child: Row(
                  children: [
                    Icon(Icons.format_list_numbered_rounded,
                        size: 17, color: colors.textMuted),
                    const SizedBox(width: 10),
                    const Text(
                      'Chapters',
                      style: KomaText.subtitle,
                    ),
                    const Spacer(),
                    if (chapters != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 9, vertical: 3),
                        decoration: BoxDecoration(
                          color: colors.primary.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          visible != null && visible.length != chapters.length
                              ? '${visible.length} of ${chapters.length}'
                              : '${chapters.length}',
                          style: context.komaText.meta.copyWith(
                            fontWeight: FontWeight.w800,
                            color: colors.primary,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (widget.loading)
                const _ChaptersCardSkeleton()
              else if (widget.missingSource)
                _MissingSourceBlock(
                  label: widget.missingSourceLabel,
                  onOpenExtensions: widget.onOpenExtensions,
                  onMatchSource: widget.onMatchSource,
                )
              else if (widget.error != null && chapters == null)
                _SmoothContentReveal(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 22),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: colors.surfaceHigh,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(
                            widget.onErrorAction != null
                                ? Icons.manage_search_rounded
                                : (widget.onSearchAllSources != null
                                    ? Icons.search_off_rounded
                                    : Icons.cloud_off_rounded),
                            size: 24,
                            color: colors.textMuted,
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          widget.error!,
                          textAlign: TextAlign.center,
                          style: context.komaText.bodyStrong.copyWith(
                            color: colors.textPrimary,
                          ),
                        ),
                        if (widget.errorHint != null) ...[
                          const SizedBox(height: 6),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 300),
                            child: Text(
                              widget.errorHint!,
                              textAlign: TextAlign.center,
                              style: context.komaText.bodySmall.copyWith(
                                color: colors.textMuted,
                                height: 1.45,
                              ),
                            ),
                          ),
                        ],
                        if (widget.nearMissPreview.isNotEmpty &&
                            widget.onPickNearMiss != null) ...[
                          const SizedBox(height: 14),
                          Container(
                            decoration: BoxDecoration(
                              color: colors.background.withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: context.komaHairline(
                                  Colors.white.withValues(alpha: 0.06),
                                ),
                              ),
                            ),
                            child: Column(
                              children: [
                                for (var i = 0;
                                    i < widget.nearMissPreview.length;
                                    i++) ...[
                                  if (i > 0)
                                    Divider(
                                      height: 1,
                                      indent: 58,
                                      color: context.komaHairline(
                                        Colors.white.withValues(alpha: 0.06),
                                      ),
                                    ),
                                  InkWell(
                                    borderRadius: BorderRadius.vertical(
                                      top: i == 0
                                          ? const Radius.circular(14)
                                          : Radius.zero,
                                      bottom:
                                          i == widget.nearMissPreview.length - 1
                                              ? const Radius.circular(14)
                                              : Radius.zero,
                                    ),
                                    onTap: () => widget.onPickNearMiss!(
                                      widget.nearMissPreview[i],
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 8,
                                      ),
                                      child: Row(
                                        children: [
                                          CoverImage(
                                            url: widget.nearMissPreview[i].entry
                                                .coverUrl,
                                            width: 34,
                                            height: 48,
                                            borderRadius: 6,
                                          ),
                                          const SizedBox(width: 10),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  widget
                                                      .nearMissPreview[i].title,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: context
                                                      .komaText.bodySmallStrong,
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  widget.nearMissPreview[i]
                                                      .source.name,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: context.komaText.meta,
                                                ),
                                              ],
                                            ),
                                          ),
                                          Icon(
                                            Icons.chevron_right_rounded,
                                            size: 18,
                                            color: colors.textMuted,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        if (widget.onErrorAction != null) ...[
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              key: const ValueKey('chapters_pick_match'),
                              onPressed: widget.onErrorAction,
                              icon: const Icon(
                                Icons.manage_search_rounded,
                                size: 17,
                              ),
                              label: Text(
                                widget.errorActionLabel ??
                                    'Choose the right title',
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            alignment: WrapAlignment.center,
                            children: [
                              if (widget.onSearchAllSources != null)
                                OutlinedButton.icon(
                                  onPressed: widget.onSearchAllSources,
                                  icon: const Icon(
                                    Icons.search_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('Search all sources'),
                                ),
                              TextButton.icon(
                                onPressed: widget.onRetry,
                                icon: const Icon(
                                  Icons.refresh_rounded,
                                  size: 16,
                                ),
                                label: const Text('Retry'),
                              ),
                            ],
                          ),
                        ] else if (widget.onSearchAllSources != null) ...[
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              onPressed: widget.onSearchAllSources,
                              icon: const Icon(Icons.search_rounded, size: 17),
                              label: const Text('Search all sources'),
                            ),
                          ),
                          const SizedBox(height: 6),
                          TextButton.icon(
                            onPressed: widget.onRetry,
                            icon: const Icon(Icons.refresh_rounded, size: 16),
                            label: const Text('Retry'),
                          ),
                        ] else
                          FilledButton.icon(
                            onPressed: widget.onRetry,
                            icon: const Icon(Icons.refresh_rounded, size: 17),
                            label: const Text('Retry'),
                          ),
                      ],
                    ),
                  ),
                )
              else
                _SmoothContentReveal(
                  child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (chapters != null && chapters.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
                        // Fixed-height row: the Reset button's
                        // appearance must never grow it and
                        // shift the rows below.
                        child: SizedBox(
                          height: 32,
                          child: Row(
                            children: [
                              _CardToggleButton(
                                tooltip: _ascending
                                    ? 'Newest first'
                                    : 'Oldest first',
                                icon: Icons.swap_vert_rounded,
                                active: _ascending,
                                onTap: () => _setView(
                                  widget.viewOptions.copyWith(
                                    ascending: !_ascending,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              _CardToggleButton(
                                tooltip: 'Show unread chapters only',
                                label: 'Unread',
                                active: _unreadOnly,
                                onTap: () => _setView(
                                  widget.viewOptions.copyWith(
                                    unreadOnly: !_unreadOnly,
                                  ),
                                ),
                              ),
                              if (availableVolumes.isNotEmpty) ...[
                                const SizedBox(width: 8),
                                _CardToggleButton(
                                  key: const ValueKey('chapters_volume_chip'),
                                  tooltip: 'Filter by volume',
                                  label: view.selectedVolume != null
                                      ? 'Vol. ${Chapter.formatNumber(view.selectedVolume!)}'
                                      : view.volumesOnly
                                          ? 'Volumes'
                                          : 'Vol.',
                                  trailingIcon:
                                      Icons.keyboard_arrow_down_rounded,
                                  active: view.selectedVolume != null ||
                                      view.volumesOnly,
                                  onTap: () => _openVolumePicker(chapters),
                                ),
                              ],
                              const Spacer(),
                              if (_ascending ||
                                  _unreadOnly ||
                                  view.downloadedOnly ||
                                  view.bookmarkedOnly ||
                                  view.volumesOnly ||
                                  view.selectedVolume != null ||
                                  view.hiddenOrigins.isNotEmpty)
                                TextButton(
                                  onPressed: () => _setView(
                                    widget.viewOptions.copyWith(
                                      ascending: false,
                                      unreadOnly: false,
                                      downloadedOnly: false,
                                      bookmarkedOnly: false,
                                      volumesOnly: false,
                                      clearSelectedVolume: true,
                                      hiddenOrigins: const <String>{},
                                    ),
                                  ),
                                  style: TextButton.styleFrom(
                                    visualDensity: VisualDensity.compact,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    minimumSize: const Size(0, 30),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8),
                                  ),
                                  child: Text(
                                    'Reset',
                                    style: context.komaText.label.copyWith(
                                      fontWeight: FontWeight.w700,
                                      color: colors.textMuted,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    if (pageCount > 1)
                      _PageSelector(
                        page: safePage,
                        pageCount: pageCount,
                        rangeLabel: rangeLabel,
                        onPage: _goToPage,
                        onOpenPicker: () =>
                            _openPagePicker(visible, safePage, pageCount),
                      ),
                    if (chapters != null &&
                        chapters.isNotEmpty &&
                        visible != null &&
                        visible.isEmpty)
                      Padding(
                        key: const ValueKey('detail_chapters_empty_filtered'),
                        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.filter_list_off_rounded,
                              size: 28,
                              color: colors.textMuted,
                            ),
                            const SizedBox(height: 10),
                            Text(
                              'No chapters match your active filters',
                              textAlign: TextAlign.center,
                              style: context.komaText.bodySmallStrong.copyWith(
                                color: colors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 8),
                            TextButton.icon(
                              onPressed: () => _setView(
                                widget.viewOptions.copyWith(
                                  unreadOnly: false,
                                  downloadedOnly: false,
                                  bookmarkedOnly: false,
                                  volumesOnly: false,
                                  clearSelectedVolume: true,
                                  hiddenOrigins: const <String>{},
                                ),
                              ),
                              icon: const Icon(
                                Icons.restart_alt_rounded,
                                size: 17,
                              ),
                              label: const Text('Reset filters'),
                            ),
                          ],
                        ),
                      )
                    else if (visible != null && visible.isNotEmpty)
                      ListView.builder(
                        shrinkWrap: true,
                        primary: false,
                        physics: const NeverScrollableScrollPhysics(),
                        itemExtent: _chapterRowExtent *
                            MediaQuery.textScalerOf(context)
                                .scale(1.0)
                                .clamp(1.0, 2.0),
                        padding: EdgeInsets.zero,
                        itemCount: rows.length,
                        itemBuilder: (context, i) {
                                    final chapter = rows[i];
                                    final ascendingIndex =
                                        _ascendingIndexOf(chapter);
                                    final isCurrent =
                                        widget.currentChapterId.isNotEmpty
                                            ? chapter.id ==
                                                widget.currentChapterId
                                            : ascendingIndex ==
                                                widget.currentIndex;
                                    final isPinned = widget
                                            .pinnedChapterId.isNotEmpty &&
                                        widget.pinnedChapterId == chapter.id;
                                    final isRead = _isRead(chapter);
                                    final record =
                                        widget.chapterRecords[chapter.id];
                                    final isBookmarked =
                                        record?.bookmarked ?? false;
                                    final resumePageLabel = (!isRead &&
                                            record != null &&
                                            record.lastPageRead > 0)
                                        ? 'Page ${record.lastPageRead + 1}'
                                        : null;
                                    final isSelected =
                                        widget.selectedChapterIds
                                            .contains(chapter.id);
                                    return Material(
                                      color: isSelected
                                          ? colors.primary
                                              .withValues(alpha: 0.24)
                                          : isCurrent
                                              ? colors.primary
                                                  .withValues(alpha: 0.14)
                                              : isPinned
                                                  ? colors.primary
                                                      .withValues(alpha: 0.06)
                                                  : Colors.transparent,
                                      child: InkWell(
                                        onTap: (_selecting ||
                                                widget.onOpenChapter != null)
                                            ? () {
                                                if (_selecting) {
                                                  widget.onToggleSelectChapter
                                                      ?.call(chapter);
                                                  return;
                                                }
                                                widget.onOpenChapter!(chapter);
                                              }
                                            : null,
                                        onLongPress: () {
                                          if (_selecting) {
                                            if (widget.onRangeSelectChapter !=
                                                null) {
                                              widget.onRangeSelectChapter!(
                                                  chapter);
                                            } else {
                                              widget.onToggleSelectChapter
                                                  ?.call(chapter);
                                            }
                                          } else {
                                            widget.onToggleSelectChapter
                                                ?.call(chapter);
                                          }
                                        },
                                        child: Padding(
                                          padding: const EdgeInsets.fromLTRB(
                                              16, 12, 12, 12),
                                          child: Row(
                                            children: [
                                              Expanded(
                                                child: Builder(
                                                  builder: (context) {
                                                    // The Display option picks
                                                    // between the source's own
                                                    // title and the bare
                                                    // chapter number.
                                                    final displayLabel =
                                                        chapterRowLabel(
                                                      chapter,
                                                      widget.viewOptions
                                                          .displayMode,
                                                    );
                                                    final publishedAt =
                                                        chapter.publishedAt;
                                                    final subtitleText =
                                                        publishedAt != null
                                                            ? AppDateFormatter
                                                                .format(
                                                                    publishedAt,
                                                                    dateFormat)
                                                            : null;
                                                    // Official / unofficial
                                                    // release - what tells two
                                                    // rows of the same chapter
                                                    // apart. The key (not
                                                    // `chapter.official`) drives
                                                    // the badge tint: extensions
                                                    // may spell the release type
                                                    // in `scanlator` instead.
                                                    final originKey =
                                                        chapterOriginKey(
                                                            chapter);
                                                    final originLabel =
                                                        chapterOriginLabel(
                                                            chapter);

                                                    return Column(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: [
                                                        Row(
                                                          children: [
                                                            Flexible(
                                                              child: Text(
                                                                displayLabel,
                                                                maxLines: 1,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis,
                                                                style:
                                                                    KomaText
                                                                        .bodySmallStrong
                                                                        .copyWith(
                                                                  height: 1.2,
                                                                  fontWeight:
                                                                      isCurrent
                                                                          ? FontWeight
                                                                              .w800
                                                                          : FontWeight
                                                                              .w600,
                                                                  color: isCurrent ||
                                                                          isPinned
                                                                      ? colors
                                                                          .primary
                                                                      : isRead
                                                                          ? colors
                                                                              .textMuted
                                                                              .withValues(
                                                                                  alpha:
                                                                                      0.72)
                                                                          : colors
                                                                              .textPrimary,
                                                                ),
                                                              ),
                                                            ),
                                                            if (isRead) ...[
                                                              const SizedBox(
                                                                  width: 5),
                                                              Icon(
                                                                Icons
                                                                    .check_rounded,
                                                                size: 13,
                                                                color: AppColors
                                                                    .success
                                                                    .withValues(
                                                                        alpha:
                                                                            0.85),
                                                              ),
                                                            ],
                                                            if (isPinned) ...[
                                                              const SizedBox(
                                                                  width: 5),
                                                              Icon(
                                                                Icons
                                                                    .push_pin_rounded,
                                                                size: 12,
                                                                color: colors
                                                                    .primary,
                                                              ),
                                                            ],
                                                            if (isBookmarked) ...[
                                                              const SizedBox(
                                                                  width: 5),
                                                              Icon(
                                                                Icons
                                                                    .bookmark_rounded,
                                                                size: 13,
                                                                color: colors
                                                                    .primary,
                                                              ),
                                                            ],
                                                          ],
                                                        ),
                                                        // Comfortable breathing room
                                                        // between the chapter title
                                                        // and its date/origin line.
                                                        const SizedBox(height: 6),
                                                        if (subtitleText != null ||
                                                            resumePageLabel != null ||
                                                            originLabel != null)
                                                          Row(
                                                            children: [
                                                              if (subtitleText !=
                                                                  null)
                                                                Flexible(
                                                                  child: Text(
                                                                    subtitleText,
                                                                    maxLines: 1,
                                                                    overflow:
                                                                        TextOverflow
                                                                            .ellipsis,
                                                                    style:
                                                                        KomaText.meta
                                                                            .copyWith(
                                                                      height: 1.2,
                                                                      color: colors
                                                                          .textMuted,
                                                                    ),
                                                                  ),
                                                                ),
                                                              if (subtitleText !=
                                                                      null &&
                                                                  resumePageLabel !=
                                                                      null)
                                                                Padding(
                                                                  padding:
                                                                      const EdgeInsets
                                                                          .symmetric(
                                                                          horizontal:
                                                                              5),
                                                                  child: Text(
                                                                    '·',
                                                                    style: KomaText
                                                                        .meta
                                                                        .copyWith(
                                                                      height: 1.2,
                                                                      color: colors
                                                                          .textMuted,
                                                                    ),
                                                                  ),
                                                                ),
                                                              if (resumePageLabel !=
                                                                  null)
                                                                Text(
                                                                  resumePageLabel,
                                                                  style: KomaText
                                                                      .meta
                                                                      .copyWith(
                                                                    height: 1.2,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w600,
                                                                    color: colors
                                                                        .primary,
                                                                  ),
                                                                ),
                                                              if ((subtitleText !=
                                                                          null ||
                                                                      resumePageLabel !=
                                                                          null) &&
                                                                  originLabel !=
                                                                      null)
                                                                const SizedBox(
                                                                    width: 6),
                                                              if (originLabel !=
                                                                  null)
                                                                Flexible(
                                                                  child: _OriginBadge(
                                                                    label:
                                                                        originLabel,
                                                                    official:
                                                                        chapterOriginIsOfficial(
                                                                            originKey),
                                                                  ),
                                                                ),
                                                            ],
                                                          ),
                                                      ],
                                                    );
                                                  },
                                                ),
                                              ),
                                              // Page counts aren't known until a
                                              // chapter is opened (external source) -
                                              // hide the chip rather than show "0 p.".
                                              if (chapter.pageCount > 0)
                                                Text(
                                                  '${chapter.pageCount} p.',
                                                  style: KomaText.meta,
                                                ),
                                              // Trailing affordance: download-state
                                              // badge (absent when the card cannot
                                              // download). Non-interactive while
                                              // multi-select is active so tapping
                                              // anywhere on the row toggles selection.
                                              if (hasDownloadService)
                                                IgnorePointer(
                                                  ignoring: _selecting,
                                                  child: Selector<
                                                      DownloadService?,
                                                      ({
                                                        DownloadTaskStatus
                                                            status,
                                                        DownloadProgress?
                                                            progress,
                                                      })>(
                                                    selector: (_, d) => d == null
                                                        ? (
                                                            status:
                                                                DownloadTaskStatus
                                                                    .none,
                                                            progress: null,
                                                          )
                                                        : (
                                                            status: _statusOf(
                                                                d, chapter),
                                                            progress: d
                                                                .progressFor(
                                                              widget
                                                                  .downloadKey,
                                                              chapter.id,
                                                            ),
                                                          ),
                                                    builder: (ctx, state, _) {
                                                      final service = ctx.read<
                                                          DownloadService?>();
                                                      if (service == null) {
                                                        return const SizedBox
                                                            .shrink();
                                                      }
                                                      return _ChapterDownloadBadge(
                                                        status: state.status,
                                                        progress:
                                                            state.progress,
                                                        onTap: () => _onBadgeTap(
                                                            service, chapter),
                                                        onDelete: () =>
                                                            _deleteDownloadedChapter(
                                                          service,
                                                          chapter,
                                                        ),
                                                      );
                                                    },
                                                  ),
                                                ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                      if (pageCount > 1 && rows.isNotEmpty)
                        _PageSelector(
                          page: safePage,
                          pageCount: pageCount,
                          rangeLabel: rangeLabel,
                          onPage: _goToPage,
                          onOpenPicker: () =>
                              _openPagePicker(visible, safePage, pageCount),
                        ),
                  ],
                ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One trailing expressive download indicator per chapter row:
/// none = outlined circle with downward arrow, queued/active = wiggly
/// expressive spinner morphing into a smooth determinate ring around the
/// downward arrow, failed = error outline, downloaded = filled circle with
/// checkmark opening an anchored Delete popup menu on tap.
class _ChapterDownloadBadge extends StatelessWidget {
  const _ChapterDownloadBadge({
    required this.status,
    required this.progress,
    required this.onTap,
    this.onDelete,
  });

  final DownloadTaskStatus status;
  final DownloadProgress? progress;
  final VoidCallback onTap;
  final VoidCallback? onDelete;

  Future<void> _showDeleteMenu(BuildContext context) async {
    final colors = context.komaColors;
    final button = context.findRenderObject() as RenderBox?;
    final overlay =
        Navigator.of(context).overlay?.context.findRenderObject() as RenderBox?;
    if (button == null || overlay == null) return;
    final topLeft = button.localToGlobal(Offset(0, button.size.height),
        ancestor: overlay);
    final bottomRight = button.localToGlobal(
      Offset(button.size.width, button.size.height),
      ancestor: overlay,
    );
    final position = RelativeRect.fromRect(
      Rect.fromPoints(topLeft, bottomRight),
      Offset.zero & overlay.size,
    );
    final selected = await showMenu<String>(
      context: context,
      position: position,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(
          color: context.komaHairline(
            Theme.of(context).brightness == Brightness.dark
                ? Colors.white.withValues(alpha: 0.12)
                : Colors.black.withValues(alpha: 0.08),
          ),
          width: 1,
        ),
      ),
      color: colors.surfaceHigh,
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: 0.35),
      items: [
        PopupMenuItem<String>(
          value: 'delete',
          height: 40,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.delete_outline_rounded,
                size: 18,
                color: AppColors.danger,
              ),
              const SizedBox(width: 8),
              Text(
                'Delete',
                style: TextStyle(
                  fontSize: KomaText.sizeBodySmall,
                  fontWeight: FontWeight.w600,
                  color: AppColors.danger,
                ),
              ),
            ],
          ),
        ),
      ],
    );
    if (selected == 'delete') {
      onDelete?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final canDelete =
        status == DownloadTaskStatus.downloaded && onDelete != null;
    final tooltip = switch (status) {
      DownloadTaskStatus.none => 'Download chapter',
      DownloadTaskStatus.queued => 'Cancel queued download',
      DownloadTaskStatus.active => 'Cancel download',
      DownloadTaskStatus.failed => 'Retry download',
      DownloadTaskStatus.downloaded =>
        canDelete ? 'Downloaded chapter options' : 'Downloaded',
    };
    // Keep one stable widget tree across every download status so
    // ChapterDownloadIndicator preserves its State and morphs seamlessly
    // from wiggly spinner -> smooth ring -> filled checkmark circle.
    return Tooltip(
      message: tooltip,
      child: PressableScale(
        semanticLabel: tooltip,
        onTap: canDelete ? () => _showDeleteMenu(context) : onTap,
        child: SizedBox(
          width: 44,
          height: 44,
          child: Center(
            child: ChapterDownloadIndicator(
              status: status,
              progress: progress,
            ),
          ),
        ),
      ),
    );
  }
}

class _CardToggleButton extends StatelessWidget {
  const _CardToggleButton({
    super.key,
    this.icon,
    this.label,
    this.trailingIcon,
    required this.tooltip,
    required this.active,
    required this.onTap,
  })  : assert(icon != null || label != null,
            'Provide an icon or a label.');

  final IconData? icon;
  final String? label;
  final IconData? trailingIcon;
  final String tooltip;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final fg = active ? colors.onPrimary : colors.textMuted;
    return Tooltip(
      message: tooltip,
      child: Material(
        color: active ? colors.primary : colors.surfaceHigh,
        borderRadius: BorderRadius.circular(999),
        child: InkWell(
          borderRadius: BorderRadius.circular(999),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null)
                  Icon(icon, size: 16, color: fg),
                if (label != null)
                  Text(
                    label!,
                    style: KomaText.label.copyWith(
                      fontWeight: FontWeight.w600,
                      color: fg,
                    ),
                  ),
                if (trailingIcon != null) ...[
                  const SizedBox(width: 2),
                  Icon(trailingIcon, size: 15, color: fg),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact badge naming a chapter's scanlation origin.
///
/// Sits beside the publish date so two releases of the same chapter - the
/// official one and a fan scanlation - can be told apart at a glance.
class _OriginBadge extends StatelessWidget {
  const _OriginBadge({required this.label, required this.official});

  final String label;

  /// True for an official release, false for a fan scanlation and null
  /// when the label is a scanlation group's name.
  final bool? official;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final color = colors.textMuted;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          '•',
          style: KomaText.meta.copyWith(
            height: 1.2,
            fontWeight: FontWeight.w400,
            color: color,
          ),
        ),
        const SizedBox(width: 4),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            // One size with the date beside it: the dot is what sets the badge
            // apart, not a half-pixel size drop that only looked like a
            // rendering glitch.
            style: KomaText.meta.copyWith(height: 1.2, color: color),
          ),
        ),
      ],
    );
  }
}

@visibleForTesting
class TitleBlockTestWidget extends StatelessWidget {
  const TitleBlockTestWidget({
    super.key,
    required this.manga,
    this.activeSourceName = '',
  });

  final Manga manga;
  final String activeSourceName;

  @override
  Widget build(BuildContext context) {
    return _TitleBlock(manga: manga, activeSourceName: activeSourceName);
  }
}

@visibleForTesting
class OriginBadgeTestWidget extends StatelessWidget {
  const OriginBadgeTestWidget({
    super.key,
    required this.label,
    required this.official,
  });

  final String label;
  final bool? official;

  @override
  Widget build(BuildContext context) {
    return _OriginBadge(label: label, official: official);
  }
}

/// Compact prev/next pager with the real-number range label, shown only
/// when the list spans more than one page.
class _PageSelector extends StatelessWidget {
  const _PageSelector({
    required this.page,
    required this.pageCount,
    required this.rangeLabel,
    required this.onPage,
    this.onOpenPicker,
  });

  final int page;
  final int pageCount;
  final String rangeLabel;
  final ValueChanged<int> onPage;
  final VoidCallback? onOpenPicker;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 2),
      child: Row(
        children: [
          _PagerButton(
            icon: Icons.chevron_left_rounded,
            tooltip: 'Previous page',
            enabled: page > 1,
            onTap: () => onPage(page - 1),
          ),
          Expanded(
            child: PressableScale(
              onTap: onOpenPicker,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 12),
                decoration: BoxDecoration(
                  color: colors.surfaceHigh.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Center(
                  child: Text(
                    rangeLabel,
                    textAlign: TextAlign.center,
                    style: KomaText.bodySmallStrong.copyWith(
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ),
          ),
          _PagerButton(
            icon: Icons.chevron_right_rounded,
            tooltip: 'Next page',
            enabled: page < pageCount,
            onTap: () => onPage(page + 1),
          ),
        ],
      ),
    );
  }
}

class _PagerButton extends StatelessWidget {
  const _PagerButton({
    required this.icon,
    required this.tooltip,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      tooltip: tooltip,
      visualDensity: VisualDensity.compact,
      onPressed: enabled ? onTap : null,
      icon: Icon(
        icon,
        size: 22,
        color: enabled
            ? context.komaColors.primary
            : context.komaColors.textMuted.withValues(alpha: 0.4),
      ),
    );
  }
}


/// Empty-chapter state for a title whose source extension is not installed.
///
/// Deliberately not an error state: nothing failed, the user simply does not
/// have the dependency yet. So there is no Retry and no "search all sources" -
/// one action, and a sentence that reassures before it instructs.
class _MissingSourceBlock extends StatelessWidget {
  const _MissingSourceBlock({
    required this.label,
    required this.onOpenExtensions,
    required this.onMatchSource,
  });

  final String label;
  final VoidCallback? onOpenExtensions;
  final VoidCallback? onMatchSource;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final headline = label.isEmpty
        ? "This title's extension isn't installed"
        : "$label isn't installed";
    return SizedBox(
      height: 340,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.extension_off_rounded,
                size: 34,
                color: colors.textMuted,
              ),
              const SizedBox(height: 12),
              Text(
                headline,
                textAlign: TextAlign.center,
                style: context.komaText.bodySmall.copyWith(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 300),
                child: Text(
                  'It came from your backup, so your progress and bookmarks '
                  'are intact. Install the extension to read it.',
                  textAlign: TextAlign.center,
                  style: context.komaText.bodySmall.copyWith(
                    color: colors.textMuted,
                    height: 1.45,
                  ),
                ),
              ),
              if (onOpenExtensions != null) ...[
                const SizedBox(height: 16),
                FilledButton.icon(
                  key: const ValueKey('detail_open_extensions'),
                  onPressed: onOpenExtensions,
                  icon: const Icon(Icons.add_circle_outline_rounded, size: 17),
                  label: const Text('Open extensions'),
                ),
                if (onMatchSource != null)
                  TextButton(
                    key: const ValueKey('detail_match_source'),
                    onPressed: onMatchSource,
                    child: const Text('Match to another source'),
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
