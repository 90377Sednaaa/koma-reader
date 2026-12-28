import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../models/detail_args.dart';
import '../../providers/bookmark_provider.dart';
import '../../providers/catalog_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/download_service.dart';
import '../../theme/app_theme.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/downloaded_manga_sheet.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/koma_expressive_progress.dart';
import 'settings_screen.dart';

/// Screen allowing users to inspect, pause, resume, cancel, and reorder
/// background chapter downloads, as well as manage downloaded storage and
/// reclaim space by deleting read chapters.
class DownloadQueueScreen extends StatelessWidget {
  const DownloadQueueScreen({super.key, this.initialTab = 0});

  /// `0` = Queue tab, `1` = Storage tab.
  final int initialTab;

  @override
  Widget build(BuildContext context) {
    final downloads = context.watch<DownloadService?>();
    final pendingCount = downloads?.totalPendingCount ?? 0;
    final isPaused = downloads?.isPaused ?? false;

    return DefaultTabController(
      length: 2,
      initialIndex: initialTab.clamp(0, 1),
      child: Scaffold(
        backgroundColor: context.komaColors.background,
        body: KomaFrostedPageLayout(
          topBarHeight: kKomaAppTopBarHeight + 48.0,
          extendBodyBehindTopBar: true,
          topBar: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                height: kKomaAppTopBarHeight,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 0, 12, 0),
                  child: Row(
                  children: [
                    IconButton(
                      icon: Icon(
                        Icons.arrow_back_rounded,
                        color: context.komaColors.textPrimary,
                      ),
                      tooltip: 'Back',
                      onPressed: () => Navigator.of(context).maybePop(),
                    ),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              'Download queue',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: context.komaColors.textPrimary,
                              ),
                            ),
                          ),
                          if (pendingCount > 0) ...[
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: isPaused
                                    ? const Color(0xFFFFB74D)
                                        .withValues(alpha: 0.15)
                                    : context.komaColors.primary
                                        .withValues(alpha: 0.15),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                '$pendingCount',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: isPaused
                                      ? const Color(0xFFFFB74D)
                                      : context.komaColors.primary,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                    if (pendingCount > 0 && downloads != null) ...[
                      IconButton(
                        icon: Icon(
                          isPaused
                              ? Icons.play_arrow_rounded
                              : Icons.pause_rounded,
                          color: isPaused
                              ? const Color(0xFFFFB74D)
                              : context.komaColors.primary,
                          size: 24,
                        ),
                        tooltip:
                            isPaused ? 'Resume downloads' : 'Pause downloads',
                        onPressed: () {
                          HapticFeedback.lightImpact();
                          if (isPaused) {
                            downloads.resume();
                          } else {
                            downloads.pause();
                          }
                        },
                      ),
                      IconButton(
                        icon: Icon(
                          Icons.delete_sweep_outlined,
                          color: context.komaColors.textMuted,
                          size: 22,
                        ),
                        tooltip: 'Clear queue',
                        onPressed: () =>
                            _confirmClearQueue(context, downloads),
                      ),
                    ],
                    IconButton(
                      key: const ValueKey('download_queue_settings_button'),
                      icon: Icon(
                        Icons.tune_rounded,
                        color: context.komaColors.textPrimary,
                        size: 21,
                      ),
                      tooltip: 'Download settings',
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const SettingsScreen(),
                        ),
                      ),
                    ),
                  ],
                ),
                ),
              ),
              TabBar.secondary(
                labelColor: context.komaColors.primary,
                unselectedLabelColor: context.komaColors.textMuted,
                indicatorColor: context.komaColors.primary,
                indicatorWeight: 2.5,
                dividerColor:
                    context.komaColors.textMuted.withValues(alpha: 0.12),
                labelStyle: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
                tabs: const [
                  Tab(text: 'Queue'),
                  Tab(text: 'Storage'),
                ],
              ),
            ],
          ),
          bodyBuilder: (context, topInset) => TabBarView(
            children: [
              downloads == null
                  ? _buildEmptyState(context, null, topInset: topInset)
                  : pendingCount == 0
                      ? _buildEmptyState(context, downloads, topInset: topInset)
                      : _buildQueueContent(
                          context,
                          downloads,
                          topInset: topInset,
                        ),
              _DownloadStorageTab(downloads: downloads, topInset: topInset),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _confirmClearQueue(
      BuildContext context, DownloadService downloads) async {
    final confirmed = await showKomaGlassDialog<bool>(
      context: context,
      title: 'Clear download queue?',
      content: Text(
        'All queued and active chapter downloads will be cancelled.',
        style: TextStyle(color: context.komaColors.textMuted, fontSize: 14),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text('Keep', style: TextStyle(color: context.komaColors.textMuted)),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: AppColors.danger,
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(context, true),
          child: const Text('Clear all'),
        ),
      ],
    );

    if (confirmed == true) {
      await downloads.clearQueue();
    }
  }

  Widget _buildPausedBanner(BuildContext context, String reason) {
    final colors = context.komaColors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 6, 20, 4),
      child: Container(
        key: const ValueKey('download_paused_reason_banner'),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: colors.surfaceHigh,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Row(
          children: [
            Icon(
              reason == 'Offline'
                  ? Icons.cloud_off_rounded
                  : Icons.wifi_off_rounded,
              size: 18,
              color: colors.textMuted,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                reason,
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                  color: colors.textPrimary,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyState(
    BuildContext context,
    DownloadService? downloads, {
    double topInset = 0,
  }) {
    return Align(
      alignment: const Alignment(0, -0.18),
      child: Padding(
        padding: EdgeInsets.fromLTRB(32, topInset * 0.5, 32, 32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: context.komaColors.surface,
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.download_done_rounded,
                size: 48,
                color: context.komaColors.textMuted.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(height: 20),
            Text(
              'No downloads in queue',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: context.komaColors.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Chapters queued for offline reading will appear here.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: context.komaColors.textMuted,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildQueueContent(
    BuildContext context,
    DownloadService downloads, {
    double topInset = 0,
  }) {
    final activeItems = downloads.activeItems;
    final queue = downloads.queueItems;
    final isPaused = downloads.isPaused;
    final pausedReason = downloads.pausedReason;
    BookmarkProvider? bookmarks;
    try {
      bookmarks = context.read<BookmarkProvider?>();
    } catch (_) {}
    CatalogProvider? catalog;
    try {
      catalog = context.read<CatalogProvider?>();
    } catch (_) {}

    return CustomScrollView(
      physics: const BouncingScrollPhysics(),
      slivers: [
        if (topInset > 0)
          SliverToBoxAdapter(child: SizedBox(height: topInset)),
        if (pausedReason != null)
          SliverToBoxAdapter(child: _buildPausedBanner(context, pausedReason)),
        const SliverPadding(padding: EdgeInsets.only(top: 4)),
        if (activeItems.isNotEmpty)
          SliverToBoxAdapter(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                  child: Text(
                    activeItems.length > 1
                        ? 'Now Downloading (${activeItems.length})'
                        : 'Now Downloading',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.5,
                      color: context.komaColors.primary,
                    ),
                  ),
                ),
                for (final active in activeItems) ...[
                  _ActiveDownloadCard(
                    key: ValueKey('active_${active.key}_${active.chapterId}'),
                    item: active,
                    cover: _resolveDownloadCover(
                      bookmarkKey: active.key,
                      primaryUrl: active.coverUrl,
                      primarySourceId: active.sourceId,
                      downloads: downloads,
                      bookmarks: bookmarks,
                      catalog: catalog,
                    ),
                    isPaused: isPaused,
                    onCancel: () =>
                        downloads.cancel(active.key, active.chapterId),
                  ),
                  const SizedBox(height: 8),
                ],
              ],
            ),
          ),
        if (queue.isNotEmpty) ...[
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
              child: Row(
                children: [
                  Text(
                    'Upcoming (${queue.length})',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: context.komaColors.textPrimary,
                    ),
                  ),
                  const Spacer(),
                  Text(
                    'Drag to prioritize',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: context.komaColors.textMuted,
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverReorderableList(
            itemCount: queue.length,
            // ignore: deprecated_member_use
            onReorder: (oldIndex, newIndex) {
              HapticFeedback.selectionClick();
              downloads.reorderQueue(oldIndex, newIndex);
            },
            itemBuilder: (context, index) {
              final item = queue[index];
              return _QueuedChapterTile(
                key: ValueKey('${item.key}_${item.chapterId}'),
                item: item,
                cover: _resolveDownloadCover(
                  bookmarkKey: item.key,
                  primaryUrl: item.coverUrl,
                  primarySourceId: item.sourceId,
                  downloads: downloads,
                  bookmarks: bookmarks,
                  catalog: catalog,
                ),
                index: index,
                onCancel: () => downloads.cancel(item.key, item.chapterId),
                onMoveToTop: () =>
                    downloads.moveToTop(item.key, item.chapterId),
                onMoveToBottom: () =>
                    downloads.moveToBottom(item.key, item.chapterId),
                onCancelSeries: () => downloads.cancelSeries(item.key),
              );
            },
          ),
        ],
        const SliverPadding(padding: EdgeInsets.only(bottom: 32)),
      ],
    );
  }
}

typedef _ResolvedDownloadCover = ({
  String url,
  String? nativeSourceId,
  Map<String, String>? httpHeaders,
});

_ResolvedDownloadCover _resolveDownloadCover({
  required String bookmarkKey,
  required String primaryUrl,
  required String primarySourceId,
  required DownloadService downloads,
  BookmarkProvider? bookmarks,
  CatalogProvider? catalog,
}) {
  final store = downloads.store;
  final titleRecord = store.titleOf(bookmarkKey);
  final bookmark = bookmarks?.items[bookmarkKey] ??
      bookmarks?.progressFor(bookmarkKey);

  final candidates = <String?>[
    primaryUrl,
    titleRecord?['coverUrl'] as String?,
    bookmark?.coverUrl,
    store.metadataFor(bookmarkKey)?.coverUrl,
  ];
  var resolvedUrl = '';
  for (final candidate in candidates) {
    final trimmed = candidate?.trim() ?? '';
    if (trimmed.isNotEmpty) {
      resolvedUrl = trimmed;
      break;
    }
  }

  final sourceCandidates = <String?>[
    primarySourceId,
    titleRecord?['sourceId'] as String?,
    bookmark?.sourceId,
  ];
  var resolvedSourceId = '';
  for (final candidate in sourceCandidates) {
    final trimmed = candidate?.trim() ?? '';
    if (trimmed.isNotEmpty) {
      resolvedSourceId = trimmed;
      break;
    }
  }

  ChapterSource? source;
  if (resolvedSourceId.isNotEmpty) {
    source = downloads.sourceFor(resolvedSourceId) ??
        catalog?.sourceFor(resolvedSourceId);
  }
  final headers = source?.imageHeaders;

  return (
    url: resolvedUrl,
    nativeSourceId: mihonNativeSourceIdFrom(resolvedSourceId),
    httpHeaders: headers != null && headers.isNotEmpty ? headers : null,
  );
}

class _ActiveDownloadCard extends StatelessWidget {
  const _ActiveDownloadCard({
    super.key,
    required this.item,
    required this.cover,
    required this.isPaused,
    required this.onCancel,
  });

  final DownloadQueueItem item;
  final _ResolvedDownloadCover cover;
  final bool isPaused;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final progress = item.progressTotal > 0
        ? (item.progressDone / item.progressTotal).clamp(0.0, 1.0)
        : null;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.komaColors.surfaceHigh,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: context.komaHairline(Colors.white12),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          CoverImage(
            url: cover.url,
            nativeSourceId: cover.nativeSourceId,
            httpHeaders: cover.httpHeaders,
            width: 44,
            height: 62,
            borderRadius: 8,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  item.mangaTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: context.komaColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  item.chapterLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: context.komaColors.textMuted,
                  ),
                ),
                const SizedBox(height: 8),
                KomaLinearProgressIndicator(
                  value: progress,
                  wavy: !isPaused,
                  minHeight: 4,
                  trackColor:
                      context.komaColors.textMuted.withValues(alpha: 0.14),
                  color: isPaused
                      ? const Color(0xFFFFB74D)
                      : context.komaColors.primary,
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    if (isPaused) ...[
                      const Icon(
                        Icons.pause_circle_filled_rounded,
                        size: 13,
                        color: Color(0xFFFFB74D),
                      ),
                      const SizedBox(width: 4),
                      const Text(
                        'Paused',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Color(0xFFFFB74D),
                        ),
                      ),
                    ] else if (item.progressTotal > 0) ...[
                      Text(
                        'Page ${item.progressDone} of ${item.progressTotal} (${(progress! * 100).toInt()}%)',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: context.komaColors.textMuted,
                        ),
                      ),
                    ] else ...[
                      Text(
                        'Starting download...',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w500,
                          color: context.komaColors.textMuted,
                        ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          IconButton(
            icon: Icon(
              Icons.close_rounded,
              size: 20,
              color: context.komaColors.textMuted,
            ),
            tooltip: 'Cancel',
            onPressed: onCancel,
          ),
        ],
      ),
    );
  }
}

class _QueuedChapterTile extends StatelessWidget {
  const _QueuedChapterTile({
    super.key,
    required this.item,
    required this.cover,
    required this.index,
    required this.onCancel,
    required this.onMoveToTop,
    required this.onMoveToBottom,
    required this.onCancelSeries,
  });

  final DownloadQueueItem item;
  final _ResolvedDownloadCover cover;
  final int index;
  final VoidCallback onCancel;
  final VoidCallback onMoveToTop;
  final VoidCallback onMoveToBottom;
  final VoidCallback onCancelSeries;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      decoration: BoxDecoration(
        color: context.komaColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: context.komaHairline(Colors.white.withValues(alpha: 0.05)),
        ),
      ),
      child: Row(
        children: [
          ReorderableDragStartListener(
            index: index,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 16, 8, 16),
              color: Colors.transparent,
              child: Icon(
                Icons.drag_handle_rounded,
                size: 20,
                color: context.komaColors.textMuted.withValues(alpha: 0.6),
              ),
            ),
          ),
          CoverImage(
            url: cover.url,
            nativeSourceId: cover.nativeSourceId,
            httpHeaders: cover.httpHeaders,
            width: 36,
            height: 50,
            borderRadius: 6,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  item.mangaTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: context.komaColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  item.chapterLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: context.komaColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Cancel download',
            icon: Icon(
              Icons.close_rounded,
              size: 19,
              color: context.komaColors.textMuted,
            ),
            onPressed: onCancel,
          ),
          PopupMenuButton<String>(
            tooltip: 'Queue actions',
            icon: Icon(
              Icons.more_vert_rounded,
              size: 19,
              color: context.komaColors.textMuted,
            ),
            onSelected: (value) {
              switch (value) {
                case 'top':
                  onMoveToTop();
                case 'bottom':
                  onMoveToBottom();
                case 'series':
                  onCancelSeries();
                case 'cancel':
                  onCancel();
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'top', child: Text('Move to top')),
              PopupMenuItem(value: 'bottom', child: Text('Move to bottom')),
              PopupMenuItem(value: 'series', child: Text('Cancel all for series')),
              PopupMenuItem(
                value: 'cancel',
                child: Text(
                  'Cancel chapter',
                  style: TextStyle(color: AppColors.danger),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}


class _DownloadStorageTab extends StatelessWidget {
  const _DownloadStorageTab({
    required this.downloads,
    this.topInset = 0,
  });

  final DownloadService? downloads;
  final double topInset;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final service = downloads;
    if (service == null) {
      return const SizedBox.shrink();
    }

    BookmarkProvider? bookmarks;
    try {
      bookmarks = context.watch<BookmarkProvider?>();
    } catch (_) {}

    final store = service.store;
    final entries = store.titles.entries
        .where((e) => store.chapterCount(e.key) > 0)
        .toList()
      ..sort((a, b) => store.bytesFor(b.key).compareTo(store.bytesFor(a.key)));

    final totalBytes = store.totalBytes;
    final totalChapters = store.totalChapterCount;
    final readSummary = bookmarks != null
        ? service.summarizeReadChapters(bookmarks)
        : ReadDownloadsSummary.empty;

    if (entries.isEmpty) {
      return LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Align(
              alignment: const Alignment(0, -0.18),
              child: Padding(
                padding: EdgeInsets.fromLTRB(32, topInset * 0.5, 32, 32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: colors.surface,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.storage_rounded,
                        size: 44,
                        color: colors.textMuted.withValues(alpha: 0.7),
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      'No downloaded chapters',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Downloaded series and per-title storage sizes will appear here.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 13,
                        color: colors.textMuted,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: EdgeInsets.fromLTRB(
        16,
        topInset + 16,
        16,
        MediaQuery.paddingOf(context).bottom + 32,
      ),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colors.surface,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: colors.textMuted.withValues(alpha: 0.12),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: colors.surfaceHigh,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.sd_storage_outlined,
                      color: colors.textPrimary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          formatDownloadBytes(totalBytes),
                          style: TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w800,
                            color: colors.textPrimary,
                          ),
                        ),
                        Text(
                          '${entries.length} series \u2022 $totalChapters chapter${totalChapters == 1 ? '' : 's'}',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (bookmarks != null) ...[
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonal(
                    key: const ValueKey('delete_read_chapters_button'),
                    style: FilledButton.styleFrom(
                      backgroundColor: readSummary.isEmpty
                          ? colors.textMuted.withValues(alpha: 0.08)
                          : AppColors.danger.withValues(alpha: 0.16),
                      foregroundColor: readSummary.isEmpty
                          ? colors.textMuted
                          : AppColors.danger,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                    ),
                    onPressed: readSummary.isEmpty
                        ? null
                        : () => _confirmDeleteRead(
                              context,
                              service,
                              bookmarks!,
                              readSummary,
                            ),
                    child: Text(
                      readSummary.isEmpty
                          ? 'No read chapters to delete'
                          : 'Delete read chapters (${readSummary.chapterCount} \u2022 ${formatDownloadBytes(readSummary.totalBytes)})',
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 13,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        for (final entry in entries) ...[
          _StorageSeriesTile(
            bookmarkKey: entry.key,
            record: entry.value,
            downloads: service,
            bookmarks: bookmarks,
            totalBytes: totalBytes,
          ),
          const SizedBox(height: 10),
        ],
      ],
    );
  }

  Future<void> _confirmDeleteRead(
    BuildContext context,
    DownloadService downloads,
    BookmarkProvider bookmarks,
    ReadDownloadsSummary summary, {
    String? keyFilter,
    String? seriesTitle,
  }) async {
    final label = seriesTitle != null ? ' for "$seriesTitle"' : '';
    final confirmed = await showKomaGlassDialog<bool>(
      context: context,
      title: 'Delete read chapters?',
      content: Text(
        'Remove ${summary.chapterCount} read chapter${summary.chapterCount == 1 ? '' : 's'}$label and free ${formatDownloadBytes(summary.totalBytes)}?',
        style: TextStyle(color: context.komaColors.textMuted, fontSize: 14),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(
            'Cancel',
            style: TextStyle(color: context.komaColors.textMuted),
          ),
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
    if (confirmed == true) {
      await downloads.deleteReadChapters(bookmarks, keyFilter: keyFilter);
    }
  }
}

class _StorageSeriesTile extends StatelessWidget {
  const _StorageSeriesTile({
    required this.bookmarkKey,
    required this.record,
    required this.downloads,
    required this.bookmarks,
    required this.totalBytes,
  });

  final String bookmarkKey;
  final Map<String, dynamic> record;
  final DownloadService downloads;
  final BookmarkProvider? bookmarks;
  final int totalBytes;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final store = downloads.store;
    final title = (record['title'] as String?) ?? 'Untitled';
    final rawCoverUrl = (record['coverUrl'] as String?) ?? '';
    final sourceId = (record['sourceId'] as String?) ?? '';
    CatalogProvider? catalog;
    try {
      catalog = context.read<CatalogProvider?>();
    } catch (_) {}
    final cover = _resolveDownloadCover(
      bookmarkKey: bookmarkKey,
      primaryUrl: rawCoverUrl,
      primarySourceId: sourceId,
      downloads: downloads,
      bookmarks: bookmarks,
      catalog: catalog,
    );
    final count = store.chapterCount(bookmarkKey);
    final bytes = store.bytesFor(bookmarkKey);
    final fraction = totalBytes > 0 ? (bytes / totalBytes).clamp(0.0, 1.0) : 0.0;
    final readSummary = bookmarks != null
        ? downloads.summarizeReadChapters(bookmarks!, keyFilter: bookmarkKey)
        : ReadDownloadsSummary.empty;

    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colors.textMuted.withValues(alpha: 0.1)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          final entry = store.sourceEntryFor(bookmarkKey);
          if (entry == null) return;
          Navigator.of(context).pushNamed(
            '/detail',
            arguments: DetailArgs(entry: entry),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              CoverImage(
                url: cover.url,
                nativeSourceId: cover.nativeSourceId,
                httpHeaders: cover.httpHeaders,
                width: 44,
                height: 62,
                borderRadius: 10,
                fit: BoxFit.cover,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '$count chapter${count == 1 ? '' : 's'} \u2022 ${formatDownloadBytes(bytes)}${readSummary.isEmpty ? '' : ' \u2022 ${readSummary.chapterCount} read'}',
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 8),
                    KomaLinearProgressIndicator(
                      value: fraction,
                      wavy: false,
                      minHeight: 4,
                      showStopIndicator: false,
                      trackColor: colors.textMuted.withValues(alpha: 0.12),
                      color: colors.primary,
                    ),
                  ],
                ),
              ),
              PopupMenuButton<String>(
                icon: Icon(
                  Icons.more_vert_rounded,
                  size: 20,
                  color: colors.textMuted,
                ),
                onSelected: (action) async {
                  if (action == 'delete_read' && bookmarks != null) {
                    await downloads.deleteReadChapters(
                      bookmarks!,
                      keyFilter: bookmarkKey,
                    );
                  } else if (action == 'delete_all') {
                    await downloads.deleteTitle(bookmarkKey);
                  }
                },
                itemBuilder: (_) => [
                  if (!readSummary.isEmpty)
                    PopupMenuItem(
                      value: 'delete_read',
                      child: Text(
                        'Delete ${readSummary.chapterCount} read (${formatDownloadBytes(readSummary.totalBytes)})',
                      ),
                    ),
                  const PopupMenuItem(
                    value: 'delete_all',
                    child: Text(
                      'Delete all downloads',
                      style: TextStyle(color: AppColors.danger),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
