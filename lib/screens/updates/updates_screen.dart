import 'dart:async';

import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/appearance_settings.dart';
import '../../models/detail_args.dart';
import '../../models/manga.dart';
import '../../providers/bookmark_provider.dart';
import '../../providers/catalog_provider.dart';
import '../../providers/theme_provider.dart';
import '../../providers/updates_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/download_service.dart';
import '../../services/koma_expressions.dart';
import '../../services/local_source.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../services/update_notification_service.dart';
import '../../services/update_settings_store.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_motion.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/chapter_download_indicator.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/koma_expressive_progress.dart';
import '../../widgets/koma_snackbar.dart';
import '../../widgets/koma_toast.dart';
import '../../widgets/shell_metrics.dart';
import '../profile/download_queue_screen.dart';
import '../profile/update_settings_screen.dart';
import '../reader/reader_screen.dart';
import 'upcoming_calendar_screen.dart';
import 'update_errors_screen.dart';

/// Mihon-inspired per-chapter updates feed grouped by release/detection date.
///
/// Chapters stay saved here until the user explicitly swipes them away, marks
/// all as read, or finishes reading a chapter from start to finish. Tapping a
/// row opens that chapter directly without dismissing the update.
class UpdatesScreen extends StatefulWidget {
  const UpdatesScreen({super.key, this.embedded = false});

  /// When true, the screen lives inside the bottom-nav shell and hides the
  /// back button while reserving bottom clearance for the floating nav bar.
  final bool embedded;

  @override
  State<UpdatesScreen> createState() => _UpdatesScreenState();
}

class _UpdatesScreenState extends State<UpdatesScreen> {
  bool _checkedOnOpen = false;
  bool _checkInFlight = false;
  final ValueNotifier<bool> _scrolledNotifier = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _scrolledNotifier.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    unawaited(UpdateNotificationService.instance.cancel());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      unawaited(context.read<UpdatesProvider?>()?.markTabVisited());
      unawaited(_maybeTriggerDueCheck());
    });
  }

  Future<void> _ensureMihonSourcesReady(
    BookmarkProvider bookmarks,
    CatalogProvider catalog,
  ) async {
    final hasUnloadedMihon = bookmarks.all.any(
      (b) =>
          b.sourceId.startsWith('mihon_') &&
          catalog.sourceFor(b.sourceId) == null,
    );
    if (!hasUnloadedMihon) return;
    final extService = MihonExtensionService.instance;
    if (!extService.isInitialized) {
      try {
        await extService.initialize();
      } catch (_) {}
    }
    await catalog.waitForExtensionSync();
  }

  /// If an automatic update check is due when opening the Updates screen
  /// (e.g. user tapped the bell right after launching Koma before Home's
  /// deferred timer fired), start it immediately so the loading UI is visible.
  Future<void> _maybeTriggerDueCheck() async {
    if (_checkedOnOpen || _checkInFlight || !mounted) return;
    final updates = context.read<UpdatesProvider>();
    if (updates.checking) {
      _checkedOnOpen = true;
      return;
    }

    BookmarkProvider? bookmarks;
    CatalogProvider? catalog;
    UpdateSettingsStore settings;
    try {
      bookmarks = context.read<BookmarkProvider?>();
    } catch (_) {}
    try {
      catalog = context.read<CatalogProvider?>();
    } catch (_) {}
    try {
      settings = context.read<UpdateSettingsStore?>() ??
          UpdateSettingsStore.instance;
    } catch (_) {
      settings = UpdateSettingsStore.instance;
    }
    if (bookmarks == null || catalog == null || bookmarks.all.isEmpty) return;

    _checkInFlight = true;
    try {
      await Future.wait([
        if (!settings.loaded) settings.load(),
        updates.loadPersisted(),
      ]);
      if (!mounted || updates.checking) return;
      _checkedOnOpen = true;
      if (!settings.shouldRunAutomaticUpdate(lastCheck: updates.lastCheck)) {
        return;
      }
      if (settings.interval == AutoUpdateInterval.onLaunch &&
          updates.hasRunLaunchCheck) {
        return;
      }

      await _ensureMihonSourcesReady(bookmarks, catalog);
      if (!mounted || updates.checking) return;

      await updates.refresh(
        bookmarks.all,
        sources: catalog.orderedSources,
        respectCategories: true,
        cooldown: settings.interval == AutoUpdateInterval.onLaunch
            ? null
            : const Duration(minutes: 15),
      );
    } finally {
      _checkInFlight = false;
    }
  }

  Future<void> _triggerManualRefresh(List<ChapterUpdateItem> currentItems) async {
    final bookmarks = context.read<BookmarkProvider>();
    final updatesProv = context.read<UpdatesProvider>();
    final catalog = context.read<CatalogProvider>();
    final nav = Navigator.of(context);
    if (updatesProv.checking) return;
    await _ensureMihonSourcesReady(bookmarks, catalog);
    if (!mounted) return;
    final fut = updatesProv.refresh(
      bookmarks.all,
      sources: catalog.orderedSources,
      force: true,
    );
    if (currentItems.isNotEmpty) {
      // _CheckingBanner owns progress once rows are visible so
      // the floating spinner does not linger alongside it.
      unawaited(fut);
      return;
    }
    await fut.timeout(
      const Duration(milliseconds: 1200),
      onTimeout: () {},
    );
    if (!mounted) return;
    if (!updatesProv.checking &&
        bookmarks.all.isNotEmpty &&
        updatesProv.totalBatchCount == 0 &&
        updatesProv.lastSkippedCount > 0) {
      showKomaSnackbar(
        context,
        message:
            'All ${updatesProv.lastSkippedCount} titles skipped by Smart Update rules',
        actionLabel: 'Settings',
        onAction: () => nav.push(
          MaterialPageRoute<void>(
            builder: (_) => const UpdateSettingsScreen(),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    BookmarkProvider? bookmarks;
    try {
      bookmarks = context.watch<BookmarkProvider?>();
    } catch (_) {}

    if (!_checkedOnOpen && !_checkInFlight) {
      if (bookmarks != null && bookmarks.all.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_maybeTriggerDueCheck());
        });
      }
    }

    final updates = context.watch<UpdatesProvider>();
    final rawItems = updates.chapterItems;
    // Belt-and-suspenders filter: hide any chapter already marked completed in
    // BookmarkProvider (e.g. finished offline or restored from backup).
    final items = bookmarks == null
        ? rawItems
        : [
            for (final item in rawItems)
              if (item.isLegacyAggregate ||
                  item.chapterId.isEmpty ||
                  !(bookmarks
                          .progressFor(item.bookmarkKey)
                          ?.isChapterCompleted(item.chapterId) ??
                      false))
                item,
          ];

    final hasUnread = updates.all
        .any((u) => !updates.isMuted(u.key) && !updates.isRead(u));

    AppDateFormat dateFormat = AppDateFormat.relative;
    try {
      dateFormat = context.select<ThemeProvider?, AppDateFormat>(
            (t) => t?.dateFormat ?? AppDateFormat.relative,
          );
    } catch (_) {}

    CatalogProvider? catalog;
    try {
      context.select<CatalogProvider?, int>(
        (c) => c?.visibleOrderedSources.length ?? 0,
      );
      catalog = context.read<CatalogProvider?>();
    } catch (_) {}

    // Universal top bar height shared across Home, Library, Updates, and pushed pages.
    const headerInnerHeight = kKomaAppBarHeight;
    final topBarHeight = MediaQuery.paddingOf(context).top + headerInnerHeight;
    final hasBanners = (updates.checking && items.isNotEmpty) ||
        updates.persistentErrors.isNotEmpty;

    final feedEntries = _buildGroupedEntries(
      items: items,
      lastCheck: updates.lastCheck,
      dateFormat: dateFormat,
    );

    Widget buildRefreshArea({
      required double contentTopPadding,
      required double edgeOffset,
      required bool padEmptyStates,
    }) {
      return RefreshIndicator(
        edgeOffset: edgeOffset,
        color: context.komaColors.primary,
        backgroundColor: context.komaColors.surfaceHigh,
        notificationPredicate: (n) => n.depth == 0 && !updates.checking,
        onRefresh: () => _triggerManualRefresh(items),
        child: updates.checking && items.isEmpty
            ? Padding(
                padding: EdgeInsets.only(top: padEmptyStates ? topBarHeight : 0),
                child: _CheckingView(
                  checked: updates.checkedCount,
                  total: updates.totalBatchCount,
                ),
              )
            : items.isEmpty
                ? Padding(
                    padding: EdgeInsets.only(
                      top: padEmptyStates ? topBarHeight : 0,
                    ),
                    child: _EmptyUpdates(
                      title: updates.updates.isEmpty
                          ? 'No tracked titles yet'
                          : 'All caught up',
                      subtitle: updates.updates.isEmpty
                          ? 'Save a manga and its chapter updates will show up here.'
                          : 'New releases appear here once they are published.',
                      skippedCount: updates.totalBatchCount == 0
                          ? updates.lastSkippedCount
                          : 0,
                      onOpenSettings: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const UpdateSettingsScreen(),
                        ),
                      ),
                    ),
                  )
                : ListView.builder(
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    padding: EdgeInsets.fromLTRB(
                      0,
                      contentTopPadding,
                      0,
                      widget.embedded
                          ? MediaQuery.paddingOf(context).bottom +
                              kShellBottomClearance
                          : 32,
                    ),
                    itemCount: feedEntries.length,
                    itemBuilder: (context, i) {
                      final entry = feedEntries[i];
                      return switch (entry) {
                        _LastUpdatedHeader(:final label) => Padding(
                            padding: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                            child: Text(
                              label,
                              key: const ValueKey('updates_last_updated_label'),
                              style: TextStyle(
                                fontSize: 12.5,
                                fontStyle: FontStyle.italic,
                                color: context.komaColors.textMuted,
                              ),
                            ),
                          ),
                        _DateSectionHeader(:final label) => Padding(
                            padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                            child: Text(
                              label,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: context.komaColors.textPrimary
                                    .withValues(alpha: 0.88),
                              ),
                            ),
                          ),
                        _ChapterRowEntry(:final item) => Dismissible(
                            key: ValueKey(item.dismissKey),
                            direction: DismissDirection.endToStart,
                            resizeDuration: KomaDurations.short3,
                            background: const _MarkReadReveal(),
                            secondaryBackground: const _MarkReadReveal(),
                            onDismissed: (_) {
                              final prov = context.read<UpdatesProvider>();
                              unawaited(prov.dismissChapterUpdate(item));
                              showKomaSnackbar(
                                context,
                                message: 'Marked as read',
                                subtitle: item.titleUpdate.title,
                                actionLabel: 'Undo',
                                onAction: () {
                                  unawaited(prov.restoreChapterUpdate(item));
                                },
                              );
                            },
                            child: _ChapterUpdateRow(
                              item: item,
                              source: catalog?.sourceFor(
                                item.titleUpdate.sourceId,
                              ),
                              muted: updates.isMuted(item.bookmarkKey),
                              error: updates.errorFor(item.bookmarkKey),
                              onLongPress: () =>
                                  _showMuteSheet(context, item.titleUpdate),
                            ),
                          ),
                      };
                    },
                  ),
      );
    }

    return RepaintBoundary(
      child: Scaffold(
        backgroundColor: context.komaColors.background,
        body: Stack(
          children: [
            Positioned.fill(
              child: NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  if (notification.metrics.axis == Axis.vertical) {
                    final next = notification.metrics.pixels > 4.0;
                    if (next != _scrolledNotifier.value) {
                      _scrolledNotifier.value = next;
                    }
                  }
                  return false;
                },
                child: hasBanners
                    ? Column(
                        children: [
                          SizedBox(height: topBarHeight),
                          if (updates.checking && items.isNotEmpty)
                            _CheckingBanner(
                              checked: updates.checkedCount,
                              total: updates.totalBatchCount,
                            ),
                          if (updates.persistentErrors.isNotEmpty)
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
                              child: Material(
                                color: context.komaColors.surface,
                                borderRadius: BorderRadius.circular(12),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  key: const ValueKey('updates_errors_banner'),
                                  onTap: () => Navigator.of(context).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) =>
                                          const UpdateErrorsScreen(),
                                    ),
                                  ),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 10,
                                    ),
                                    child: Row(
                                      children: [
                                        const Icon(
                                          Icons.error_outline_rounded,
                                          size: 18,
                                          color: AppColors.danger,
                                        ),
                                        const SizedBox(width: 10),
                                        Expanded(
                                          child: Text(
                                            '${updates.persistentErrors.length} update ${updates.persistentErrors.length == 1 ? 'error' : 'errors'}',
                                            style: TextStyle(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                              color: context
                                                  .komaColors.textPrimary,
                                            ),
                                          ),
                                        ),
                                        Text(
                                          'View',
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                            color: context.komaColors.primary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          Expanded(
                            child: buildRefreshArea(
                              contentTopPadding: 8,
                              edgeOffset: 0,
                              padEmptyStates: false,
                            ),
                          ),
                        ],
                      )
                    : buildRefreshArea(
                        contentTopPadding: topBarHeight + 4,
                        edgeOffset: topBarHeight,
                        padEmptyStates: true,
                      ),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: ValueListenableBuilder<bool>(
                valueListenable: _scrolledNotifier,
                builder: (_, scrolled, child) => KomaFrostedTopBar(
                  scrolled: scrolled && !hasBanners,
                  child: child!,
                ),
                child: widget.embedded
                    ? _UpdatesEmbeddedTopBar(
                        hasUnread: hasUnread,
                        onUpcoming: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const UpcomingCalendarScreen(),
                          ),
                        ),
                        onSettings: () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const UpdateSettingsScreen(),
                          ),
                        ),
                        onMarkAllRead: () {
                          final prov = context.read<UpdatesProvider>();
                          final unreadItems = updates.all
                              .where((u) =>
                                  !updates.isMuted(u.key) &&
                                  !updates.isRead(u))
                              .toList();
                          prov.markAllRead();
                          showKomaSnackbar(
                            context,
                            message: 'Marked all as read',
                            actionLabel: 'Undo',
                            onAction: () async {
                              for (final item in unreadItems) {
                                await prov.unmarkRead(item);
                              }
                            },
                          );
                        },
                      )
                    : ConstrainedBox(
                        constraints: BoxConstraints(minHeight: headerInnerHeight),
                        child: Align(
                          alignment: Alignment.center,
                          child: AppTopBar(
                            title: 'Updates',
                            showBack: true,
                            plainBack: true,
                            actions: [
                              IconButton(
                                key: const ValueKey('updates_upcoming_button'),
                                icon: Icon(
                                  Icons.calendar_month_rounded,
                                  size: 21,
                                  color: context.komaColors.textPrimary,
                                ),
                                tooltip: 'Upcoming releases',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints.tightFor(
                                  width: 42,
                                  height: 42,
                                ),
                                onPressed: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        const UpcomingCalendarScreen(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 2),
                              IconButton(
                                key: const ValueKey('updates_settings_button'),
                                icon: Icon(
                                  Icons.tune_rounded,
                                  size: 21,
                                  color: context.komaColors.textPrimary,
                                ),
                                tooltip: 'Update settings',
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints.tightFor(
                                  width: 42,
                                  height: 42,
                                ),
                                onPressed: () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        const UpdateSettingsScreen(),
                                  ),
                                ),
                              ),
                              if (hasUnread) ...[
                                const SizedBox(width: 2),
                                IconButton(
                                  icon: Icon(
                                    Icons.done_all_rounded,
                                    size: 21,
                                    color: context.komaColors.textPrimary,
                                  ),
                                  tooltip: 'Mark all as read',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 42,
                                    height: 42,
                                  ),
                                  onPressed: () {
                                    final prov =
                                        context.read<UpdatesProvider>();
                                    final unreadItems = updates.all
                                        .where((u) =>
                                            !updates.isMuted(u.key) &&
                                            !updates.isRead(u))
                                        .toList();
                                    prov.markAllRead();
                                    showKomaSnackbar(
                                      context,
                                      message: 'Marked all as read',
                                      actionLabel: 'Undo',
                                      onAction: () async {
                                        for (final item in unreadItems) {
                                          await prov.unmarkRead(item);
                                        }
                                      },
                                    );
                                  },
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

sealed class _FeedListEntry {
  const _FeedListEntry();
}

final class _LastUpdatedHeader extends _FeedListEntry {
  const _LastUpdatedHeader(this.label);
  final String label;
}

final class _DateSectionHeader extends _FeedListEntry {
  const _DateSectionHeader(this.label);
  final String label;
}

final class _ChapterRowEntry extends _FeedListEntry {
  const _ChapterRowEntry(this.item);
  final ChapterUpdateItem item;
}

List<_FeedListEntry> _buildGroupedEntries({
  required List<ChapterUpdateItem> items,
  required DateTime? lastCheck,
  required AppDateFormat dateFormat,
}) {
  final out = <_FeedListEntry>[];
  if (lastCheck != null) {
    final formatted = dateFormat == AppDateFormat.relative
        ? DateFormat('MMM d, y').format(lastCheck.toLocal())
        : AppDateFormatter.format(lastCheck, dateFormat);
    out.add(_LastUpdatedHeader('Library last updated: $formatted'));
  }

  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  DateTime? currentDay;

  for (final item in items) {
    final local = item.chapter.detectedAt.toLocal();
    final day = DateTime(local.year, local.month, local.day);
    if (currentDay == null || day != currentDay) {
      currentDay = day;
      out.add(_DateSectionHeader(_formatDayHeading(day, today, dateFormat)));
    }
    out.add(_ChapterRowEntry(item));
  }
  return out;
}

String _formatDayHeading(
  DateTime day,
  DateTime today,
  AppDateFormat dateFormat,
) {
  final diff = today.difference(day).inDays;
  if (diff == 0) return 'Today';
  if (diff == 1) return 'Yesterday';
  if (dateFormat != AppDateFormat.relative) {
    return AppDateFormatter.format(day, dateFormat);
  }
  return DateFormat('M/d/yy').format(day);
}

void _showMuteSheet(BuildContext context, TitleUpdate update) {
  final provider = context.read<UpdatesProvider>();
  final muted = provider.isMuted(update.key);
  showKomaGlassSheet<void>(
    context: context,
    isScrollControlled: false,
    builder: (sheetContext) => Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        ListTile(
          leading: Icon(
            muted
                ? Icons.notifications_active_rounded
                : Icons.notifications_off_rounded,
            size: 21,
            color: sheetContext.komaColors.textMuted,
          ),
          title: Text(
            muted ? 'Unmute "${update.title}"' : 'Mute "${update.title}"',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
          ),
          onTap: () {
            Navigator.of(sheetContext).pop();
            provider.setMuted(update.key, !muted);
          },
        ),
        const SizedBox(height: 8),
      ],
    ),
  );
}

/// Full-bleed Mihon-style single-chapter update row.
///
/// Uses an opaque [KomaColors.background] surface with square outer edges so
/// swiping left reveals [_MarkReadReveal] seamlessly with zero black corner
/// cutouts or background bleed-through.
class _ChapterUpdateRow extends StatelessWidget {
  const _ChapterUpdateRow({
    required this.item,
    required this.source,
    this.muted = false,
    this.error,
    this.onLongPress,
  });

  final ChapterUpdateItem item;
  final ChapterSource? source;
  final bool muted;
  final String? error;
  final VoidCallback? onLongPress;

  TitleUpdate get _update => item.titleUpdate;

  SourceEntry? get _entry =>
      _update.sourceId.isEmpty || _update.sourceKey.isEmpty
          ? null
          : SourceEntry(
              sourceId: _update.sourceId,
              key: _update.sourceKey,
              title: _update.title,
              coverUrl: _update.coverUrl,
            );

  void _openDetail(BuildContext context) {
    final entry = _entry;
    Navigator.of(context).pushNamed(
      '/detail',
      arguments: DetailArgs(
        entry: entry,
        manga: entry == null
            ? Manga(
                id: _update.malId,
                title: _update.title,
                coverUrl: _update.coverUrl,
              )
            : null,
      ),
    );
  }

  void _openChapter(BuildContext context) {
    final entry = _entry;
    final src = source;
    if (src == null ||
        entry == null ||
        item.isLegacyAggregate ||
        item.chapterId.isEmpty) {
      _openDetail(context);
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ReaderScreen(
          source: src,
          entry: entry,
          initialChapterId: item.chapterId,
          initialChapterIndex: item.chapter.chapterIndex,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final entry = _entry;
    final src = source;
    final canDownload = src != null &&
        src is! LocalSource &&
        entry != null &&
        !item.isLegacyAggregate &&
        item.chapterId.isNotEmpty;

    DownloadService? downloads;
    if (canDownload) {
      try {
        downloads = context.read<DownloadService?>();
      } catch (_) {}
    }

    final chapterSubtitle = error != null
        ? '$error • will retry'
        : (item.isLegacyAggregate && _update.newCount > 1)
            ? '${item.chapter.label} (+${_update.newCount - 1} more)'
            : item.chapter.label;

    return Material(
      color: colors.background,
      child: InkWell(
        onTap: () => _openChapter(context),
        onLongPress: onLongPress,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Row(
            children: [
              GestureDetector(
                key: ValueKey('update_cover_${item.dismissKey}'),
                onTap: () => _openDetail(context),
                child: Semantics(
                  button: true,
                  label: 'Open ${_update.title} details',
                  child: CoverImage(
                    url: _update.coverUrl,
                    nativeSourceId: mihonNativeSourceIdFrom(_update.sourceId),
                    width: 44,
                    height: 44,
                    borderRadius: 6,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _update.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                        color: muted ? colors.textMuted : colors.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        if (muted) ...[
                          Icon(
                            Icons.notifications_off_rounded,
                            size: 13,
                            color: colors.textMuted,
                          ),
                          const SizedBox(width: 5),
                        ] else if (error == null) ...[
                          Container(
                            width: 6,
                            height: 6,
                            margin: const EdgeInsets.only(right: 6),
                            decoration: BoxDecoration(
                              color: colors.primary,
                              shape: BoxShape.circle,
                            ),
                          ),
                        ],
                        Expanded(
                          child: Text(
                            chapterSubtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12.5,
                              color: error != null
                                  ? AppColors.danger
                                  : colors.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (downloads != null && canDownload) ...[
                const SizedBox(width: 4),
                _ChapterUpdateDownloadButton(
                  bookmarkKey: item.bookmarkKey,
                  source: src,
                  entry: entry,
                  chapter: item.chapter,
                ),
              ] else if (muted) ...[
                const SizedBox(width: 8),
                Icon(
                  Icons.notifications_off_rounded,
                  size: 20,
                  color: colors.textMuted,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _ChapterUpdateDownloadButton extends StatelessWidget {
  const _ChapterUpdateDownloadButton({
    required this.bookmarkKey,
    required this.source,
    required this.entry,
    required this.chapter,
  });

  final String bookmarkKey;
  final ChapterSource source;
  final SourceEntry entry;
  final ChapterUpdateEntry chapter;

  Future<void> _handleTap(
    BuildContext context,
    DownloadService service,
    DownloadTaskStatus status,
  ) async {
    switch (status) {
      case DownloadTaskStatus.none:
      case DownloadTaskStatus.failed:
        unawaited(HapticFeedback.selectionClick());
        await service.enqueue(
          bookmarkKey,
          source,
          entry,
          [chapter.toChapter()],
        );
      case DownloadTaskStatus.queued:
      case DownloadTaskStatus.active:
        await service.cancel(bookmarkKey, chapter.chapterId);
      case DownloadTaskStatus.downloaded:
        final box = context.findRenderObject() as RenderBox?;
        final overlay =
            Overlay.of(context).context.findRenderObject() as RenderBox?;
        if (box == null || overlay == null) return;
        final pos = RelativeRect.fromRect(
          Rect.fromPoints(
            box.localToGlobal(Offset.zero, ancestor: overlay),
            box.localToGlobal(
              box.size.bottomRight(Offset.zero),
              ancestor: overlay,
            ),
          ),
          Offset.zero & overlay.size,
        );
        final picked = await showMenu<String>(
          context: context,
          position: pos,
          items: const [
            PopupMenuItem<String>(
              value: 'delete',
              child: Text('Delete download'),
            ),
          ],
        );
        if (picked == 'delete') {
          await service.deleteChapter(bookmarkKey, chapter.chapterId);
          if (context.mounted) {
            showKomaToast(
              context,
              message: 'Removed downloaded chapter',
              icon: Icons.delete_outline_rounded,
            );
          }
        }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Selector<DownloadService?,
        ({DownloadTaskStatus status, DownloadProgress? progress})>(
      selector: (_, d) => d == null
          ? (status: DownloadTaskStatus.none, progress: null)
          : (
              status: d.statusFor(bookmarkKey, chapter.chapterId),
              progress: d.progressFor(bookmarkKey, chapter.chapterId),
            ),
      builder: (ctx, state, _) {
        final service = ctx.read<DownloadService?>();
        if (service == null) return const SizedBox.shrink();
        final tooltip = switch (state.status) {
          DownloadTaskStatus.none => 'Download chapter',
          DownloadTaskStatus.queued => 'Cancel queued download',
          DownloadTaskStatus.active => 'Cancel download',
          DownloadTaskStatus.failed => 'Retry download',
          DownloadTaskStatus.downloaded => 'Downloaded chapter options',
        };
        return IconButton(
          key: ValueKey('update_download_${bookmarkKey}_${chapter.chapterId}'),
          tooltip: tooltip,
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 44, height: 44),
          onPressed: () => unawaited(_handleTap(ctx, service, state.status)),
          icon: ChapterDownloadIndicator(
            status: state.status,
            progress: state.progress,
            size: 22,
          ),
        );
      },
    );
  }
}

/// Full-bleed opaque swipe-to-clear reveal.
///
/// Painted edge-to-edge with a pre-blended opaque surface so swiping a row
/// never shows a black gap or rounded-corner cutout behind it.
class _MarkReadReveal extends StatelessWidget {
  const _MarkReadReveal();

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final background = Color.alphaBlend(
      AppColors.success.withValues(alpha: isDark ? 0.28 : 0.16),
      isDark ? koma.surfaceHigh : Colors.white,
    );
    final foreground = isDark ? koma.textPrimary : const Color(0xFF14532D);

    return ColoredBox(
      key: const Key('updates_mark_read_reveal'),
      color: background,
      child: Align(
        alignment: Alignment.centerRight,
        child: Padding(
          padding: const EdgeInsets.only(right: 20),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Mark read',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: foreground,
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                Icons.check_circle_rounded,
                size: 20,
                color: foreground,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The Updates placeholder. One look for "nothing tracked yet" and a
/// calmer one for "tracked, but every notification was swiped read".
class _EmptyUpdates extends StatelessWidget {
  const _EmptyUpdates({
    required this.title,
    required this.subtitle,
    this.skippedCount = 0,
    this.onOpenSettings,
  });

  final String title;
  final String subtitle;
  final int skippedCount;
  final VoidCallback? onOpenSettings;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Align(
              alignment: const Alignment(0, -0.22),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  40,
                  16,
                  40,
                  MediaQuery.paddingOf(context).bottom + kShellBottomClearance + 24,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (KomaExpressions.enabled(context)) ...[
                      Image.asset(
                        'assets/stickers/updates_caught_up.webp',
                        width: 130,
                        height: 130,
                        fit: BoxFit.contain,
                      ),
                      const SizedBox(height: 18),
                    ],
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      subtitle,
                      textAlign: TextAlign.center,
                      style: TextStyle(color: colors.textMuted, fontSize: 13),
                    ),
                    if (skippedCount > 0) ...[
                      const SizedBox(height: 14),
                      GestureDetector(
                        onTap: onOpenSettings,
                        child: Text(
                          '$skippedCount ${skippedCount == 1 ? 'title' : 'titles'} skipped by Smart Update rules · Settings',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: colors.primary,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// First-load state: the thinking mascot, a live count, and a rounded
/// determinate bar (indeterminate until the sweep knows its batch size).
class _CheckingView extends StatefulWidget {
  const _CheckingView({required this.checked, required this.total});

  final int checked;
  final int total;

  @override
  State<_CheckingView> createState() => _CheckingViewState();
}

class _CheckingViewState extends State<_CheckingView> {
  late final String _expressionAsset = KomaExpressions.randomLoadingAsset();

  @override
  Widget build(BuildContext context) {
    final progress = widget.total > 0 ? widget.checked / widget.total : null;
    final showExpressions = KomaExpressions.enabled(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: Align(
              alignment: const Alignment(0, -0.22),
              child: Padding(
                padding: EdgeInsets.fromLTRB(
                  40,
                  16,
                  40,
                  MediaQuery.paddingOf(context).bottom + kShellBottomClearance + 24,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (showExpressions) ...[
                      Image.asset(
                        _expressionAsset,
                        key: const Key('updates_checking_mascot'),
                        width: 148,
                        height: 148,
                        fit: BoxFit.contain,
                        gaplessPlayback: true,
                      ),
                      const SizedBox(height: 8),
                    ],
                    const Text(
                      'Checking for updates',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      widget.total > 0
                          ? '${widget.checked} of ${widget.total} titles'
                          : 'Scanning your library...',
                      key: const Key('updates_progress_label'),
                      style: TextStyle(
                        fontSize: 13,
                        color: context.komaColors.textMuted,
                      ),
                    ),
                    const SizedBox(height: 16),
                    SizedBox(
                      width: 220,
                      child: KomaLinearProgressIndicator(
                        key: const Key('updates_progress_bar'),
                        value: progress,
                        minHeight: 5,
                        trackColor: context.komaColors.surfaceHigh,
                        color: context.komaColors.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Slim top banner for a sweep that runs while rows are already on screen.
class _CheckingBanner extends StatelessWidget {
  const _CheckingBanner({required this.checked, required this.total});

  final int checked;
  final int total;

  @override
  Widget build(BuildContext context) {
    final progress = total > 0 ? checked / total : null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          KomaLinearProgressIndicator(
            key: const Key('updates_progress_banner'),
            value: progress,
            minHeight: 3.5,
            trackColor: context.komaColors.surfaceHigh,
            color: context.komaColors.primary,
          ),
          const SizedBox(height: 6),
          Text(
            total > 0
                ? 'Checking $checked of $total titles'
                : 'Checking for updates',
            style: TextStyle(
              fontSize: 11,
              color: context.komaColors.textMuted,
            ),
          ),
        ],
      ),
    );
  }
}

/// Embedded top bar matching Library's `_LibraryTopBar` geometry verbatim:
/// universal [kKomaAppBarHeight] (56dp), 20dp left / 12dp right padding, bold
/// `headlineSmall` title, and 42dp borderless icon actions.
class _UpdatesEmbeddedTopBar extends StatelessWidget {
  const _UpdatesEmbeddedTopBar({
    required this.hasUnread,
    required this.onUpcoming,
    required this.onSettings,
    required this.onMarkAllRead,
  });

  final bool hasUnread;
  final VoidCallback onUpcoming;
  final VoidCallback onSettings;
  final VoidCallback onMarkAllRead;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    var downloadCount = 0;
    try {
      downloadCount = context.select<DownloadService?, int>(
        (d) => (d?.activeTasks.length ?? 0) + (d?.queue.length ?? 0),
      );
    } catch (_) {}

    return Material(
      type: MaterialType.transparency,
      child: SizedBox(
        key: const ValueKey('updates_embedded_top_bar'),
        height: kKomaAppBarHeight,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 12, 0),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  'Updates',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.4,
                      ),
                ),
              ),
              const SizedBox(width: 4),
              if (downloadCount > 0) ...[
                Stack(
                  clipBehavior: Clip.none,
                  children: [
                    IconButton(
                      icon: Icon(
                        Icons.downloading_rounded,
                        size: 21,
                        color: colors.textPrimary,
                      ),
                      tooltip: 'Download queue',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints.tightFor(
                        width: 42,
                        height: 42,
                      ),
                      onPressed: () {
                        HapticFeedback.selectionClick();
                        Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const DownloadQueueScreen(),
                          ),
                        );
                      },
                    ),
                    Positioned(
                      top: 0,
                      right: 0,
                      child: IgnorePointer(
                        child: Container(
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: colors.primary,
                            shape: BoxShape.circle,
                          ),
                          constraints: const BoxConstraints(
                            minWidth: 16,
                            minHeight: 16,
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            '$downloadCount',
                            style: context.komaText.badge.copyWith(
                              color: colors.onPrimary,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 2),
              ],
              IconButton(
                key: const ValueKey('updates_upcoming_button'),
                icon: Icon(
                  Icons.calendar_month_rounded,
                  size: 21,
                  color: colors.textPrimary,
                ),
                tooltip: 'Upcoming releases',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 42,
                  height: 42,
                ),
                onPressed: onUpcoming,
              ),
              const SizedBox(width: 2),
              IconButton(
                key: const ValueKey('updates_settings_button'),
                icon: Icon(
                  Icons.tune_rounded,
                  size: 21,
                  color: colors.textPrimary,
                ),
                tooltip: 'Update settings',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints.tightFor(
                  width: 42,
                  height: 42,
                ),
                onPressed: onSettings,
              ),
              if (hasUnread) ...[
                const SizedBox(width: 2),
                IconButton(
                  icon: Icon(
                    Icons.done_all_rounded,
                    size: 21,
                    color: colors.textPrimary,
                  ),
                  tooltip: 'Mark all as read',
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints.tightFor(
                    width: 42,
                    height: 42,
                  ),
                  onPressed: onMarkAllRead,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
