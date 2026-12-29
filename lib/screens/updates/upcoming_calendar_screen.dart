import 'dart:async';

import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/bookmark.dart';
import '../../models/chapter.dart';
import '../../models/detail_args.dart';
import '../../providers/bookmark_provider.dart';
import '../../providers/tracker_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/upcoming_release_service.dart';
import '../../services/update_settings_store.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../tracker/tracker_service_id.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/koma_expressive_progress.dart';

/// Groups eligible saved bookmarks with valid due dates by normalized local day.
///
/// Excludes completed, dropped, local-archive, finished/cancelled/hiatus titles,
/// and titles in hiatus-backoff (`consecutiveMisses > 0` when [settingsStore]
/// is supplied).
Map<DateTime, List<Bookmark>> groupUpcomingByDay(
  List<Bookmark> bookmarks,
  Map<String, DateTime> nextDueByKey, {
  UpdateSettingsStore? settingsStore,
  DateTime? now,
}) {
  final ref = (now ?? DateTime.now()).toLocal();
  final minAllowed = DateTime(ref.year, ref.month, ref.day)
      .subtract(const Duration(days: 14));
  final out = <DateTime, List<Bookmark>>{};
  for (final bm in bookmarks) {
    if (!isBookmarkEligibleForUpcoming(bm)) continue;
    if (settingsStore != null && settingsStore.consecutiveMissesFor(bm.key) > 0) {
      continue;
    }
    final due = nextDueByKey[bm.key];
    if (due == null) continue;
    final local = due.toLocal();
    final day = DateTime(local.year, local.month, local.day);
    if (day.isBefore(minAllowed)) continue;
    out.putIfAbsent(day, () => <Bookmark>[]).add(bm);
  }
  for (final list in out.values) {
    list.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
  }
  return out;
}

/// Monthly release schedule calendar powered by MangaUpdates API v1 release
/// logs, local SQLite chapter upload history, and non-backoff update cadence.
class UpcomingCalendarScreen extends StatefulWidget {
  const UpcomingCalendarScreen({
    super.key,
    this.settingsStore,
    this.releaseService,
    this.initialMonth,
    this.nowOverride,
  });

  final UpdateSettingsStore? settingsStore;
  final UpcomingReleaseService? releaseService;
  final DateTime? initialMonth;
  final DateTime? nowOverride;

  @override
  State<UpcomingCalendarScreen> createState() => _UpcomingCalendarScreenState();
}

class _UpcomingCalendarScreenState extends State<UpcomingCalendarScreen> {
  late DateTime _month;
  DateTime? _selectedDay;
  bool _hydrated = false;

  UpdateSettingsStore get _settings =>
      widget.settingsStore ?? UpdateSettingsStore.instance;

  UpcomingReleaseService get _releaseService =>
      widget.releaseService ?? UpcomingReleaseService.instance;

  DateTime get _now => widget.nowOverride ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    final base = widget.initialMonth ?? _now;
    _month = DateTime(base.year, base.month);
    _selectedDay = DateTime(base.year, base.month, base.day);
    if (!_settings.loaded) {
      unawaited(_settings.load());
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_hydrateAndSync(forceApi: false));
    });
  }

  Map<String, int> _linkedMangaUpdatesIds() {
    TrackerProvider? tracker;
    try {
      tracker = context.read<TrackerProvider?>();
    } catch (_) {}
    if (tracker == null) return const {};
    final out = <String, int>{};
    for (final m in tracker.allMappings) {
      if (m.tracker == TrackerServiceId.mangaupdates.id &&
          m.trackerMangaId > 0) {
        out[m.bookmarkKey] = m.trackerMangaId;
      }
    }
    return out;
  }

  Future<void> _hydrateAndSync({required bool forceApi}) async {
    if (!mounted) return;
    final bookmarks = context.read<BookmarkProvider>().all;
    await _releaseService.hydrateLocalHistory(bookmarks, now: _now);
    if (!mounted) return;
    setState(() => _hydrated = true);
    await _releaseService.syncFromMangaUpdates(
      bookmarks,
      linkedSeriesIdsByKey: _linkedMangaUpdatesIds(),
      force: forceApi,
      now: _now,
    );
  }

  void _shiftMonth(int delta) {
    setState(() {
      _month = DateTime(_month.year, _month.month + delta);
      _selectedDay = null;
    });
  }

  void _jumpToToday() {
    final now = _now;
    setState(() {
      _month = DateTime(now.year, now.month);
      _selectedDay = DateTime(now.year, now.month, now.day);
    });
  }

  void _openBookmark(Bookmark bm) {
    Navigator.of(context).pushNamed(
      '/detail',
      arguments: DetailArgs(
        entry: SourceEntry(
          sourceId: bm.sourceId,
          key: bm.sourceKey,
          title: bm.title,
          coverUrl: bm.coverUrl,
        ),
      ),
    );
  }

  String _formatOccurrenceSubtitle(ScheduledReleaseOccurrence item) {
    final parts = <String>[];
    final ch = item.estimatedChapter;
    if (ch != null && ch > 0) {
      parts.add('Est. Ch. ${Chapter.formatNumber(ch)}');
    }
    if (item.prediction.cadenceDays > 0) {
      parts.add(item.prediction.cadenceLabel);
    }
    parts.add(DateFormat('EEE, MMM d').format(item.day));
    return parts.join(' \u00B7 ');
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final bookmarks = context.watch<BookmarkProvider>().all;
    final now = _now;
    final today = DateTime(now.year, now.month, now.day);
    final isCurrentMonth =
        _month.year == today.year && _month.month == today.month;

    return ListenableBuilder(
      listenable: Listenable.merge([_settings, _releaseService]),
      builder: (context, _) {
        final predictions = _releaseService.resolvePredictions(
          bookmarks,
          settingsStore: _settings,
          now: now,
        );
        final grouped = projectUpcomingForMonth(
          bookmarks: bookmarks,
          predictionsByKey: predictions,
          year: _month.year,
          month: _month.month,
        );

        final firstOfMonth = DateTime(_month.year, _month.month, 1);
        final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
        final leadingBlanks = firstOfMonth.weekday % 7; // Sunday = 0

        final visibleEntries = <ScheduledReleaseOccurrence>[];
        if (_selectedDay != null) {
          visibleEntries.addAll(
            grouped[_selectedDay!] ?? const <ScheduledReleaseOccurrence>[],
          );
        } else {
          final monthDays = grouped.keys.toList()..sort();
          for (final day in monthDays) {
            visibleEntries.addAll(grouped[day]!);
          }
        }

        final syncing = _releaseService.syncing;
        final syncProgress = _releaseService.syncTotal > 0
            ? (_releaseService.syncedCount / _releaseService.syncTotal)
                .clamp(0.0, 1.0)
            : null;
        final eligibleCount = bookmarks
            .where((b) => isBookmarkEligibleForUpcoming(b))
            .length;

        return Scaffold(
          backgroundColor: colors.background,
          body: KomaFrostedPageLayout(
            topBar: AppTopBar(
              title: 'Upcoming releases',
              plainBack: true,
              showDownloads: false,
              actions: [
                if (!isCurrentMonth)
                  TextButton(
                    key: const ValueKey('upcoming_today_button'),
                    onPressed: _jumpToToday,
                    style: TextButton.styleFrom(
                      foregroundColor: colors.primary,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(48, 40),
                    ),
                    child: const Text(
                      'Today',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                IconButton(
                  key: const ValueKey('upcoming_sync_button'),
                  tooltip: 'Refresh schedules from MangaUpdates',
                  icon: Icon(
                    Icons.sync_rounded,
                    size: 21,
                    color: syncing ? colors.textMuted : colors.textPrimary,
                  ),
                  onPressed: syncing
                      ? null
                      : () => unawaited(_hydrateAndSync(forceApi: true)),
                ),
              ],
            ),
            bodyBuilder: (context, topInset) => Column(
              children: [
                SizedBox(height: topInset),
                if (syncing)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        KomaLinearProgressIndicator(
                          key: const ValueKey('upcoming_sync_progress'),
                          value: syncProgress,
                          minHeight: 3,
                          trackColor: colors.surfaceHigh,
                          color: colors.primary,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _releaseService.syncTotal > 0
                              ? 'Syncing release schedules (${_releaseService.syncedCount}/${_releaseService.syncTotal})'
                              : 'Syncing release schedules...',
                          style: context.komaText.meta.copyWith(
                            color: colors.textMuted,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ],
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Previous month',
                        icon: const Icon(Icons.chevron_left_rounded),
                        onPressed: () => _shiftMonth(-1),
                      ),
                      Expanded(
                        child: Text(
                          DateFormat('MMMM yyyy').format(_month),
                          textAlign: TextAlign.center,
                          style: context.komaText.title.copyWith(
                            color: colors.textPrimary,
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Next month',
                        icon: const Icon(Icons.chevron_right_rounded),
                        onPressed: () => _shiftMonth(1),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Row(
                    children: [
                      for (final label in const [
                        'S',
                        'M',
                        'T',
                        'W',
                        'T',
                        'F',
                        'S',
                      ])
                        Expanded(
                          child: Center(
                            child: Text(
                              label,
                              style: context.komaText.meta.copyWith(
                                color: colors.textMuted,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: EdgeInsets.zero,
                    gridDelegate:
                        const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 7,
                      mainAxisExtent: 48,
                    ),
                    itemCount: leadingBlanks + daysInMonth,
                    itemBuilder: (context, index) {
                      if (index < leadingBlanks) return const SizedBox.shrink();
                      final dayNum = index - leadingBlanks + 1;
                      final day = DateTime(_month.year, _month.month, dayNum);
                      final count = grouped[day]?.length ?? 0;
                      final isSelected = _selectedDay == day;
                      final isToday = today == day;
                      return InkWell(
                        key: ValueKey(
                          'upcoming_day_${_month.year}_${_month.month}_$dayNum',
                        ),
                        borderRadius: BorderRadius.circular(10),
                        onTap: () => setState(() {
                          _selectedDay = isSelected ? null : day;
                        }),
                        child: Container(
                          margin: const EdgeInsets.all(2),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? colors.primary.withValues(alpha: 0.20)
                                : (isToday
                                    ? colors.surfaceHigh
                                    : Colors.transparent),
                            borderRadius: BorderRadius.circular(10),
                            border: isToday && !isSelected
                                ? Border.all(
                                    color:
                                        colors.primary.withValues(alpha: 0.45),
                                    width: 1,
                                  )
                                : null,
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                '$dayNum',
                                style: context.komaText.bodySmall.copyWith(
                                  color: isSelected
                                      ? colors.primary
                                      : colors.textPrimary,
                                  fontWeight: (isSelected || isToday)
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              if (count > 0)
                                Container(
                                  margin: const EdgeInsets.only(top: 2),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 5,
                                    vertical: 0.5,
                                  ),
                                  decoration: BoxDecoration(
                                    color: colors.primary,
                                    borderRadius: BorderRadius.circular(999),
                                  ),
                                  child: Text(
                                    '$count',
                                    style: TextStyle(
                                      fontSize: 9,
                                      fontWeight: FontWeight.w700,
                                      color: colors.onPrimary,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
                Divider(
                  height: 16,
                  color: context.komaHairline(
                    Colors.white.withValues(alpha: 0.08),
                  ),
                ),
                Expanded(
                  child: visibleEntries.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 32),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  _selectedDay != null
                                      ? 'No releases expected on ${DateFormat('MMM d').format(_selectedDay!)}.'
                                      : 'No upcoming releases scheduled this month.',
                                  textAlign: TextAlign.center,
                                  style: context.komaText.bodyStrong.copyWith(
                                    color: colors.textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  _releaseService.lastError ??
                                      (_selectedDay != null &&
                                              grouped.isNotEmpty
                                          ? 'Tap the selected day again to view all ${DateFormat('MMMM').format(_month)} releases.'
                                          : 'Schedules are derived from MangaUpdates release logs and your cached chapter history for ongoing series.'),
                                  textAlign: TextAlign.center,
                                  style: context.komaText.bodySmall.copyWith(
                                    color: colors.textMuted,
                                    height: 1.4,
                                  ),
                                ),
                                if (_hydrated &&
                                    !syncing &&
                                    eligibleCount > 0 &&
                                    predictions.isEmpty) ...[
                                  const SizedBox(height: 14),
                                  OutlinedButton.icon(
                                    onPressed: () => unawaited(
                                      _hydrateAndSync(forceApi: true),
                                    ),
                                    icon: const Icon(
                                      Icons.sync_rounded,
                                      size: 18,
                                    ),
                                    label: const Text('Sync schedules'),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        )
                      : ListView.builder(
                          physics: const BouncingScrollPhysics(),
                          padding: EdgeInsets.fromLTRB(
                            16,
                            4,
                            16,
                            MediaQuery.paddingOf(context).bottom + 24,
                          ),
                          itemCount: visibleEntries.length,
                          itemBuilder: (context, index) {
                            final item = visibleEntries[index];
                            final bm = item.bookmark;
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Material(
                                color: colors.surface,
                                borderRadius: BorderRadius.circular(14),
                                clipBehavior: Clip.antiAlias,
                                child: InkWell(
                                  onTap: () => _openBookmark(bm),
                                  child: Padding(
                                    padding: const EdgeInsets.all(10),
                                    child: Row(
                                      children: [
                                        CoverImage(
                                          url: bm.coverUrl,
                                          nativeSourceId:
                                              mihonNativeSourceIdFrom(
                                            bm.sourceId,
                                          ),
                                          width: 40,
                                          height: 56,
                                          borderRadius: 8,
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Text(
                                                bm.title,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style:
                                                    context.komaText.bodyStrong,
                                              ),
                                              const SizedBox(height: 3),
                                              Text(
                                                _formatOccurrenceSubtitle(item),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: context.komaText.meta
                                                    .copyWith(
                                                  color: colors.textMuted,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: colors.surfaceHigh,
                                            borderRadius:
                                                BorderRadius.circular(8),
                                          ),
                                          child: Text(
                                            item.prediction.source.label,
                                            style:
                                                context.komaText.meta.copyWith(
                                              fontSize: 10.5,
                                              fontWeight: FontWeight.w600,
                                              color: colors.textMuted,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
