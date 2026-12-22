import 'dart:async';

import '../../widgets/glass/glass.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/appearance_settings.dart';
import '../../models/detail_args.dart';
import '../../providers/theme_provider.dart';
import '../../models/manga.dart';
import '../../providers/bookmark_provider.dart';
import '../../providers/catalog_provider.dart';
import '../../providers/updates_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/koma_expressions.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../services/update_notification_service.dart';
import '../../services/update_settings_store.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/koma_expressive_progress.dart';
import '../../widgets/koma_snackbar.dart';
import '../../widgets/shell_metrics.dart';
import '../profile/update_settings_screen.dart';
import 'upcoming_calendar_screen.dart';
import 'update_errors_screen.dart';

/// Chapter updates for every followed title - opened from the app-bar bell.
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
  bool _scrolled = false;

  @override
  void initState() {
    super.initState();
    unawaited(UpdateNotificationService.instance.cancel());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_maybeTriggerDueCheck());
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

  @override
  Widget build(BuildContext context) {
    // Re-check once bookmarks stream in if UpdatesScreen opened before Firestore
    // delivered the initial snapshot.
    if (!_checkedOnOpen && !_checkInFlight) {
      BookmarkProvider? bookmarks;
      try {
        bookmarks = context.watch<BookmarkProvider?>();
      } catch (_) {}
      if (bookmarks != null && bookmarks.all.isNotEmpty) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) unawaited(_maybeTriggerDueCheck());
        });
      }
    }
    final updates = context.watch<UpdatesProvider>();
    final items = updates.all;
    final hasUnread =
        items.any((u) => !updates.isMuted(u.key) && !updates.isRead(u));

    AppDateFormat dateFormat = AppDateFormat.relative;
    try {
      dateFormat = context.watch<ThemeProvider?>()?.dateFormat ??
          AppDateFormat.relative;
    } catch (_) {}

    final headerInnerHeight = widget.embedded ? 56.0 : 62.0;
    final topBarHeight = MediaQuery.paddingOf(context).top + headerInnerHeight;
    final hasBanners = (updates.checking && items.isNotEmpty) ||
        updates.persistentErrors.isNotEmpty;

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
        onRefresh: () async {
          final bookmarks = context.read<BookmarkProvider>();
          final updatesProv = context.read<UpdatesProvider>();
          final catalog = context.read<CatalogProvider>();
          final nav = Navigator.of(context);
          await _ensureMihonSourcesReady(bookmarks, catalog);
          if (!context.mounted) return;
          final fut = updatesProv.refresh(
            bookmarks.all,
            sources: catalog.orderedSources,
            force: true,
          );
          if (items.isNotEmpty) {
            // _CheckingBanner owns progress once rows are visible so
            // the floating spinner does not linger alongside it.
            unawaited(fut);
            return;
          }
          await fut.timeout(
            const Duration(milliseconds: 1200),
            onTimeout: () {},
          );
          if (!context.mounted) return;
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
        },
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
                      icon: updates.updates.isEmpty
                          ? Icons.notifications_off_rounded
                          : Icons.done_all_rounded,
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
                : ListView.separated(
                    physics: const BouncingScrollPhysics(
                      parent: AlwaysScrollableScrollPhysics(),
                    ),
                    padding: EdgeInsets.fromLTRB(
                      20,
                      contentTopPadding,
                      20,
                      widget.embedded
                          ? MediaQuery.paddingOf(context).bottom +
                              kShellBottomClearance
                          : 32,
                    ),
                    itemCount: items.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (context, i) {
                      final update = items[i];
                      // ClipRRect keeps the sliding card and green
                      // reveal strictly inside the 18dp rounded card
                      // silhouette so no dark corner box peeks out.
                      return ClipRRect(
                        borderRadius: BorderRadius.circular(18),
                        child: Dismissible(
                          key: ValueKey(updates.readKeyOf(update)),
                          direction: DismissDirection.endToStart,
                          background: const _MarkReadReveal(),
                          onDismissed: (_) {
                            final prov = context.read<UpdatesProvider>();
                            prov.markRead(update);
                            showKomaSnackbar(
                              context,
                              message: 'Marked as read',
                              subtitle: update.title,
                              actionLabel: 'Undo',
                              onAction: () {
                                prov.unmarkRead(update);
                              },
                            );
                          },
                          child: _UpdateCard(
                            update: update,
                            dateFormat: dateFormat,
                            muted: updates.isMuted(update.key),
                            error: updates.errorFor(update.key),
                            onLongPress: () => _showMuteSheet(context, update),
                          ),
                        ),
                      );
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
                    if (next != _scrolled && mounted) {
                      setState(() => _scrolled = next);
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
                                        Icon(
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
                              contentTopPadding: 16,
                              edgeOffset: 0,
                              padEmptyStates: false,
                            ),
                          ),
                        ],
                      )
                    : buildRefreshArea(
                        contentTopPadding: topBarHeight + 12,
                        edgeOffset: topBarHeight,
                        padEmptyStates: true,
                      ),
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: KomaFrostedTopBar(
                scrolled: _scrolled && !hasBanners,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minHeight: headerInnerHeight),
                  child: Align(
                    alignment: Alignment.center,
                    child: AppTopBar(
                      title: 'Updates',
                      showBack: !widget.embedded,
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
                            width: 38,
                            height: 38,
                          ),
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const UpcomingCalendarScreen(),
                            ),
                          ),
                        ),
                        IconButton(
                          icon: Icon(
                            Icons.tune_rounded,
                            size: 21,
                            color: context.komaColors.textPrimary,
                          ),
                          tooltip: 'Update settings',
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints.tightFor(
                            width: 38,
                            height: 38,
                          ),
                          onPressed: () => Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => const UpdateSettingsScreen(),
                            ),
                          ),
                        ),
                        if (hasUnread)
                          IconButton(
                            icon: Icon(
                              Icons.done_all_rounded,
                              size: 21,
                              color: context.komaColors.textPrimary,
                            ),
                            tooltip: 'Mark all as read',
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints.tightFor(
                              width: 38,
                              height: 38,
                            ),
                            onPressed: () {
                              final unreadItems = items
                                  .where((u) =>
                                      !updates.isMuted(u.key) &&
                                      !updates.isRead(u))
                                  .toList();
                              context.read<UpdatesProvider>().markAllRead();
                              showKomaSnackbar(
                                context,
                                message: 'Marked all as read',
                                actionLabel: 'Undo',
                                onAction: () async {
                                  final prov = context.read<UpdatesProvider>();
                                  for (final item in unreadItems) {
                                    await prov.unmarkRead(item);
                                  }
                                },
                              );
                            },
                          ),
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
            muted
                ? 'Unmute "${update.title}"'
                : 'Mute "${update.title}"',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 14, fontWeight: FontWeight.w500),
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

String _formatRelativeTime(DateTime? date, [AppDateFormat format = AppDateFormat.relative]) {
  if (date == null) return '';
  return AppDateFormatter.format(date, format);
}

class _UpdateCard extends StatelessWidget {
  const _UpdateCard({
    required this.update,
    required this.dateFormat,
    this.muted = false,
    this.error,
    this.onLongPress,
  });

  final TitleUpdate update;
  final AppDateFormat dateFormat;

  /// Set when the last chapter check for this title failed, so the row
  /// does not quietly present a stale count as if it were fresh.
  final String? error;

  /// Muted rows stay listed so the mute is undoable (long-press), but
  /// they render neutral: no highlight, no count pill, bell-off icon.
  final bool muted;

  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final hasNew = !muted && update.newCount > 0;

    // Source-backed updates open the title details on the stored source;
    // legacy Jikan-era updates keep the external source auto-resolution route.
    final entry = update.sourceId.isEmpty || update.sourceKey.isEmpty
        ? null
        : SourceEntry(
            sourceId: update.sourceId,
            key: update.sourceKey,
            title: update.title,
            coverUrl: update.coverUrl,
          );

    final timeStr = _formatRelativeTime(update.checkedAt, dateFormat);
    final baseStatus = update.started
        ? 'Latest ${update.latestLabel}'
        : '${update.latestLabel} • Not started';
    final statusLine = error != null
        ? '$error • will retry'
        : timeStr.isNotEmpty
            ? '$baseStatus • $timeStr'
            : baseStatus;

    // Opaque pre-blended surface colors prevent the Dismissible swipe
    // background from bleeding through the card during a drag.
    final colors = context.komaColors;
    final cardColor = hasNew
        ? Color.alphaBlend(
            colors.primary.withValues(alpha: 0.10),
            colors.surface,
          )
        : colors.surface;

    return Material(
      color: cardColor,
      borderRadius: BorderRadius.circular(18),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onLongPress: onLongPress,
        onTap: () {
          // Opening the title means this notification did its job: consume
          // it so the row and bell badge never stay stale behind the route.
          context.read<UpdatesProvider>().markRead(update);
          Navigator.of(context).pushNamed(
            '/detail',
            arguments: DetailArgs(
              entry: entry,
              manga: entry == null
                  ? Manga(
                      id: update.malId,
                      title: update.title,
                      coverUrl: update.coverUrl,
                    )
                  : null,
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              CoverImage(
                  url: update.coverUrl,
                  width: 56,
                  height: 78,
                  borderRadius: 12),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      update.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        if (muted) ...[
                          Icon(
                            Icons.notifications_off_rounded,
                            size: 14,
                            color: context.komaColors.textMuted,
                          ),
                          const SizedBox(width: 6),
                        ],
                        if (hasNew) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: context.komaColors.secondary.withValues(alpha: .16),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              '+${update.newCount}',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                                color: context.komaColors.secondary,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                        ],
                        Expanded(
                          child: Text(
                            statusLine,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 12,
                              color: context.komaColors.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (muted)
                Icon(
                  Icons.notifications_off_rounded,
                  size: 20,
                  color: context.komaColors.textMuted,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Swipe-to-read reveal. The fill is an opaque, success-tinted surface (not a
/// faint tint over the page background) so the action never reads as an empty
/// black gap while the card is dragged, and the label keeps full contrast.
class _MarkReadReveal extends StatelessWidget {
  const _MarkReadReveal();

  @override
  Widget build(BuildContext context) {
    final koma = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final background = Color.alphaBlend(
      AppColors.success.withValues(alpha: isDark ? 0.26 : 0.16),
      isDark ? koma.surfaceHigh : Colors.white,
    );
    final foreground = isDark ? koma.textPrimary : const Color(0xFF14532D);

    return Container(
      key: const Key('updates_mark_read_reveal'),
      alignment: Alignment.centerRight,
      padding: const EdgeInsets.only(right: 20),
      color: background,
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
    );
  }
}

/// The Updates placeholder. One look for "nothing tracked yet" and a
/// calmer one for "tracked, but every notification was swiped read".
class _EmptyUpdates extends StatelessWidget {
  const _EmptyUpdates({
    required this.title,
    required this.subtitle,
    required this.icon,
    this.skippedCount = 0,
    this.onOpenSettings,
  });

  final String title;
  final String subtitle;
  final IconData icon;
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
            child: Center(
              child: Padding(
                padding: const EdgeInsets.all(40),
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
                          fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      subtitle,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                          color: colors.textMuted, fontSize: 13),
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
            child: Center(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(40, 24, 40, 64),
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
