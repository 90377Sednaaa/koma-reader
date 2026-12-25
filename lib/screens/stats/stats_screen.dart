import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/bookmark.dart';
import '../../providers/bookmark_provider.dart';
import '../../providers/catalog_provider.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../services/read_event_store.dart';
import '../../services/reading_history_store.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/koma_expressive_progress.dart';
import 'stats_pipeline.dart';

/// Reading stats: totals from the bookmark tiers, time-based views from
/// the device-local completed-chapter event log (which begins
/// accumulating the moment stats shipped - older reading has no
/// timestamps and is honestly absent from time views).
class StatsScreen extends StatefulWidget {
  const StatsScreen({
    super.key,
    this.readEvents,
    this.initialYear,
    this.startInOverall = false,
    this.now,
  });

  /// The same store instance the provider records through; loads the
  /// log on open.
  final ReadEventStore? readEvents;

  /// Optional initial year override (tests). Defaults to the current calendar
  /// year unless [startInOverall] is true.
  final int? initialYear;

  /// When true, opens on the all-time Overall view instead of the current year.
  final bool startInOverall;

  /// Optional clock seam for deterministic widget tests.
  final DateTime? now;

  @override
  State<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends State<StatsScreen> {
  static const int _overallMenuValue = -1;

  bool _loaded = false;
  int? _selectedYear;

  List<Bookmark>? _cachedSaved;
  List<Bookmark>? _cachedLocal;
  int _cachedEventCount = -1;
  int? _cachedYear;
  ReadingStats? _cachedStats;
  List<int>? _cachedYears;

  DateTime get _now => widget.now ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    _selectedYear = widget.startInOverall ? null : (widget.initialYear ?? _now.year);
    _load();
  }

  Future<void> _load() async {
    try {
      await (widget.readEvents ?? ReadEventStore()).load();
    } catch (_) {
      // A failed log load degrades to time-empty stats.
    }
    if (mounted) setState(() => _loaded = true);
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) {
      return const Scaffold(
        backgroundColor: Colors.black,
        body: SizedBox.expand(),
      );
    }
    final now = _now;
    final bookmarks = context.watch<BookmarkProvider>();
    final saved = bookmarks.all;
    final local = bookmarks.localEntriesForStats;
    final events = widget.readEvents?.entries ?? const <ReadEventEntry>[];
    final selectedYear = _selectedYear;
    final isPastYear = selectedYear != null && selectedYear != now.year;

    final years = (_cachedYears != null && _cachedEventCount == events.length)
        ? _cachedYears!
        : (_cachedYears = availableStatsYears(events, now: now));

    final stats = (_cachedStats != null &&
            identical(_cachedSaved, saved) &&
            identical(_cachedLocal, local) &&
            _cachedEventCount == events.length &&
            _cachedYear == selectedYear)
        ? _cachedStats!
        : (() {
            _cachedSaved = saved;
            _cachedLocal = local;
            _cachedEventCount = events.length;
            _cachedYear = selectedYear;
            return _cachedStats = buildReadingStats(
              saved: saved,
              local: local,
              events: events,
              year: selectedYear,
              now: now,
            );
          })();
    // Resolve `mihon_<id>` keys to the extension's real source name.
    // Registered adapters cover this session; the service cache also knows
    // sources whose extension is installed but not (yet) registered.
    final sourceNames = <String, String>{};
    try {
      final catalog = Provider.of<CatalogProvider>(context, listen: false);
      for (final s in catalog.sources) {
        if (s.name.trim().isNotEmpty) sourceNames[s.id] = s.name.trim();
      }
    } catch (_) {
      // Stats still render without a catalog provider (e.g. in tests).
    }
    for (final key in stats.bySource.keys) {
      if (!key.startsWith('mihon_')) continue;
      final name = MihonExtensionService.instance.sourceNameForId(key);
      if (name != null) sourceNames[key] = name;
    }
    final historyStore = ReadingHistoryStore.instance;
    final recordedMs = selectedYear == null
        ? historyStore.totalDurationMs
        : historyStore.durationMsForRange(
            DateTime(selectedYear, 1, 1),
            DateTime(selectedYear + 1, 1, 1),
          );
    final readingDuration = resolveReadingDuration(
      chaptersRead: stats.chaptersRead,
      recordedDurationMs: recordedMs,
    );
    final durationHours = readingDuration.inHours;
    final durationMinutes = readingDuration.inMinutes.remainder(60);
    final durationLabel = durationHours > 0
        ? '${durationHours}h ${durationMinutes}m'
        : '${readingDuration.inMinutes}m';
    final displayYear = selectedYear ?? now.year;
    final weeks = activityWeeksForYear(events, year: displayYear, now: now);
    final colors = context.komaColors;

    return Scaffold(
      backgroundColor: colors.background,
      // Same plain themed AppBar as Manga Preferences / Integrations, with the
      // period selector pill right-aligned so yearly/overall switching stays
      // one tap away without scrolling.
      appBar: AppBar(
        title: const Text('Reading stats'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: _StatsPeriodDropdown(
              selectedYear: selectedYear,
              currentYear: now.year,
              years: years,
              overallValue: _overallMenuValue,
              onChanged: (int? nextYear) {
                if (nextYear == _selectedYear) return;
                setState(() => _selectedYear = nextYear);
              },
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        physics: const BouncingScrollPhysics(),
        padding: EdgeInsets.fromLTRB(
          20,
          20,
          20,
          MediaQuery.paddingOf(context).bottom + 32,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _BentoGrid(stats: stats, currentYear: now.year),
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: colors.surface,
                borderRadius: BorderRadius.circular(16),
              ),
              child: Row(
                children: [
                  Icon(Icons.schedule_rounded, size: 18, color: colors.textMuted),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      recordedMs > 0
                          ? 'Recorded reading time'
                          : 'Estimated reading time',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                  Text(
                    durationLabel,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: colors.textPrimary,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            _StreakCard(
              current: stats.currentStreak,
              longest: stats.longestStreak,
              bestDay: stats.bestDayChapters,
              activeDays: stats.activeDays,
              isPastYear: isPastYear,
            ),
            const SizedBox(height: 16),
            _ActivityCard(
              weeks: weeks,
              displayYear: displayYear,
              isCurrentYear: displayYear == now.year,
            ),
            if (stats.topTitles.isNotEmpty) ...[
              const SizedBox(height: 16),
              _TopTitlesCard(top: stats.topTitles, max: stats.topTitles.first.$2),
            ],
            if (stats.bySource.isNotEmpty || stats.byStatus.isNotEmpty) ...[
              const SizedBox(height: 16),
              _BreakdownCard(
                bySource: stats.bySource,
                byStatus: stats.byStatus,
                sourceNames: sourceNames,
              ),
            ],
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}

class _StatsPeriodDropdown extends StatelessWidget {
  const _StatsPeriodDropdown({
    required this.selectedYear,
    required this.currentYear,
    required this.years,
    required this.overallValue,
    required this.onChanged,
  });

  final int? selectedYear;
  final int currentYear;
  final List<int> years;
  final int overallValue;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final label = selectedYear == null ? 'Overall' : '$selectedYear';

    return KomaGlassDropdownPill<int>(
      key: const Key('stats_period_dropdown'),
      label: label,
      tooltip: 'Stats period',
      menuConstraints: const BoxConstraints(minWidth: 196, maxWidth: 260),
      onSelected: (int value) =>
          onChanged(value == overallValue ? null : value),
      itemBuilder: (BuildContext context) => <PopupMenuEntry<int>>[
        for (final y in years)
          PopupMenuItem<int>(
            value: y,
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: _PeriodMenuRow(
              label: '$y',
              badge: y == currentYear ? 'This year' : null,
              selected: selectedYear == y,
              isDark: isDark,
            ),
          ),
        const PopupMenuDivider(height: 8),
        PopupMenuItem<int>(
          value: overallValue,
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          child: _PeriodMenuRow(
            label: 'Overall',
            badge: 'All time',
            selected: selectedYear == null,
            isDark: isDark,
          ),
        ),
      ],
    );
  }
}

class _PeriodMenuRow extends StatelessWidget {
  const _PeriodMenuRow({
    required this.label,
    this.badge,
    required this.selected,
    required this.isDark,
  });

  final String label;
  final String? badge;
  final bool selected;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        color: selected
            ? colors.primary.withValues(alpha: isDark ? 0.16 : 0.10)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Expanded(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    fontFamily: 'Poppins',
                    fontSize: 14.5,
                    fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                    color: selected ? colors.primary : colors.textPrimary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                if (badge != null) ...[
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      badge!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: colors.textMuted,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (selected) ...[
            const SizedBox(width: 8),
            Icon(Icons.check_rounded, size: 17, color: colors.primary),
          ],
        ],
      ),
    );
  }
}

/// Responsive bento grid: 2-up on phones, 4-up on wider layouts.
/// Cards are vertical (icon top, value, label) so their text can use
/// the full card width even on 320dp devices - the old horizontal row
/// cramped the label into ~50dp and overflowed on small screens.
class _BentoGrid extends StatelessWidget {
  const _BentoGrid({required this.stats, required this.currentYear});
  final ReadingStats stats;
  final int currentYear;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 560;
        final cols = isWide ? 4 : 2;
        const gap = 12.0;
        final cardWidth = (constraints.maxWidth - gap * (cols - 1)) / cols;

        final isYearly = stats.isYearly;
        final isPastYear = isYearly && stats.year != currentYear;

        final cards = [
          _StatCard(
            label: 'Chapters read',
            value: '${stats.chaptersRead}',
            icon: Icons.menu_book_rounded,
          ),
          _StatCard(
            label: isYearly ? 'Titles read' : 'Titles saved',
            value: '${isYearly ? stats.titlesRead : stats.titlesSaved}',
            icon: isYearly ? Icons.auto_stories_rounded : Icons.bookmark_rounded,
          ),
          _StatCard(
            label: isYearly ? 'Active days' : 'In progress',
            value: '${isYearly ? stats.activeDays : stats.titlesInProgress}',
            icon: isYearly
                ? Icons.event_available_rounded
                : Icons.local_fire_department_rounded,
          ),
          _StatCard(
            label: isPastYear ? 'Best day' : 'Last 30 days',
            value: '${isPastYear ? stats.bestDayChapters : stats.last30Days}',
            icon: isPastYear
                ? Icons.bolt_rounded
                : Icons.calendar_month_rounded,
          ),
        ];

        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final c in cards) SizedBox(width: cardWidth, child: c),
          ],
        );
      },
    );
  }
}

class _StatCard extends StatelessWidget {
  const _StatCard({
    required this.label,
    required this.value,
    required this.icon,
  });

  final String label;
  final String value;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isLight = Theme.of(context).brightness == Brightness.light;
    final wellColor = isLight ? const Color(0xFFF0F2F7) : colors.surfaceHigh;

    return KomaGlassCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(color: wellColor, shape: BoxShape.circle),
            child: Icon(icon, size: 18, color: colors.textMuted),
          ),
          const SizedBox(height: 12),
          // FittedBox keeps huge numbers (e.g. 10k) inside a 134dp
          // card on a 320dp phone without RenderFlex overflow.
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: KomaText.headline.copyWith(height: 1),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.komaText.meta.copyWith(
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _StreakCard extends StatelessWidget {
  const _StreakCard({
    required this.current,
    required this.longest,
    required this.bestDay,
    required this.activeDays,
    required this.isPastYear,
  });

  final int current;
  final int longest;
  final int bestDay;
  final int activeDays;
  final bool isPastYear;

  @override
  Widget build(BuildContext context) {
    return KomaGlassCard(
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Expanded(
            child: isPastYear
                ? _StreakMetric(
                    value: '$activeDays',
                    label: 'Active',
                    sublabel: activeDays == 1 ? 'day read' : 'days read',
                    icon: Icons.event_available_rounded,
                  )
                : _StreakMetric(
                    value: '$current',
                    label: 'Current',
                    sublabel: 'day streak',
                    icon: Icons.local_fire_department_rounded,
                  ),
          ),
          Container(
            width: 1,
            height: 56,
            color: context.komaHairline(const Color(0x1AFFFFFF)),
            margin: const EdgeInsets.symmetric(horizontal: 8),
          ),
          Expanded(
            child: _StreakMetric(
              value: '$longest',
              label: 'Longest',
              sublabel: longest == 1 ? 'day' : 'days',
              icon: Icons.emoji_events_rounded,
            ),
          ),
          Container(
            width: 1,
            height: 56,
            color: context.komaHairline(const Color(0x1AFFFFFF)),
            margin: const EdgeInsets.symmetric(horizontal: 8),
          ),
          Expanded(
            child: _StreakMetric(
              value: '$bestDay',
              label: 'Best day',
              sublabel: 'chapters',
              icon: Icons.bolt_rounded,
            ),
          ),
        ],
      ),
    );
  }
}

class _StreakMetric extends StatelessWidget {
  const _StreakMetric({
    required this.value,
    required this.label,
    required this.sublabel,
    required this.icon,
  });

  final String value;
  final String label;
  final String sublabel;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isLight = Theme.of(context).brightness == Brightness.light;
    final wellColor = isLight ? const Color(0xFFF0F2F7) : colors.surfaceHigh;

    return Column(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: BoxDecoration(
            color: wellColor,
            shape: BoxShape.circle,
          ),
          child: Icon(icon, size: 17, color: colors.textMuted),
        ),
        const SizedBox(height: 8),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            style: KomaText.title.copyWith(
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
              height: 1,
            ),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          label,
          style: KomaText.meta.copyWith(
            fontSize: KomaText.sizeLabel,
            fontWeight: FontWeight.w700,
          ),
        ),
        Text(
          sublabel,
          style: context.komaText.meta.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ],
    );
  }
}

/// GitHub-style year heatmap: Jan → Dec left → right, days top → bottom.
/// Left weekday gutter (S M T W T F S) stays fixed; months + grid scroll
/// horizontally together and the view snaps to the current month on open.
class _ActivityCard extends StatefulWidget {
  const _ActivityCard({
    required this.weeks,
    required this.displayYear,
    required this.isCurrentYear,
  });

  final List<ActivityWeek> weeks;
  final int displayYear;
  final bool isCurrentYear;

  @override
  State<_ActivityCard> createState() => _ActivityCardState();
}

class _ActivityCardState extends State<_ActivityCard> {
  static const _dayLetters = ['S', 'M', 'T', 'W', 'T', 'F', 'S'];
  static const _dayNames = [
    'Sunday',
    'Monday',
    'Tuesday',
    'Wednesday',
    'Thursday',
    'Friday',
    'Saturday',
  ];

  late final ScrollController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = ScrollController();
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrentMonth());
  }

  @override
  void didUpdateWidget(covariant _ActivityCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.weeks != widget.weeks) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToCurrentMonth());
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _scrollToCurrentMonth() {
    if (!_ctrl.hasClients) return;
    const gap = 4.0;
    const cell = 14.0;
    final weeks = widget.weeks;
    // Prefer the column that carries the current month label; fallback to
    // the week containing today (last non-placeholder week).
    var target = weeks.indexWhere((w) => w.isCurrentMonth);
    if (target == -1) {
      target = weeks.length - 1;
      for (var i = weeks.length - 1; i >= 0; i--) {
        if (weeks[i].days.any((d) => !d.isPlaceholder)) {
          target = i;
          break;
        }
      }
    }
    final targetOffset = target * (cell + gap);
    final viewport = _ctrl.position.viewportDimension;
    // Center the target month roughly, clamp to bounds.
    final offset = (targetOffset - viewport * 0.45).clamp(0.0, _ctrl.position.maxScrollExtent);
    if ((_ctrl.offset - offset).abs() > 1) {
      _ctrl.jumpTo(offset);
    }
  }

  Color _cellColor(BuildContext context, int chapters, bool isPlaceholder) {
    final primary = context.komaColors.primary;
    final isLight = Theme.of(context).brightness == Brightness.light;
    if (isPlaceholder) {
      return isLight ? const Color(0xFFE9EDF3) : const Color(0x14FFFFFF);
    }
    if (chapters == 0) {
      return isLight ? const Color(0xFFE9EDF3) : const Color(0x14FFFFFF);
    }
    if (chapters == 1) return primary.withValues(alpha: 0.35);
    if (chapters <= 3) return primary.withValues(alpha: 0.60);
    if (chapters <= 6) return primary.withValues(alpha: 0.80);
    return primary;
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    const gap = 4.0;
    const gutter = 18.0;
    const cell = 14.0;
    const rows = 7;
    final columns = widget.weeks.length;
    return KomaGlassCard(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.grid_view_rounded, size: 18, color: colors.textMuted),
              const SizedBox(width: 8),
              const Text('Activity', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Chapters completed per day • Jan–Dec ${widget.displayYear}. Scroll for older months.',
            style: TextStyle(fontSize: 12, color: colors.textMuted),
          ),
          if (widget.weeks.expand((w) => w.days).every((d) => d.count == 0)) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: colors.primary.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: colors.primary.withValues(alpha: 0.15)),
              ),
              child: Row(
                children: [
                  Icon(Icons.info_outline_rounded, size: 14, color: colors.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.isCurrentYear
                          ? 'No activity in ${widget.displayYear} yet — complete a chapter and it will light up here. Switch to Overall for all-time history.'
                          : 'No dated reading activity recorded in ${widget.displayYear}.',
                      style: TextStyle(fontSize: 11, height: 1.35, color: colors.textMuted, fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          // Fixed gutter + scrollable months/grid. Only the grid scrolls.
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Fixed weekday gutter — never scrolls.
              SizedBox(
                width: gutter,
                height: cell * rows + gap * (rows - 1) + 18, // 18 = month label height + gap
                child: Column(
                  children: [
                    const SizedBox(height: 14 + 4), // align with month row
                    for (var row = 0; row < rows; row++)
                      Padding(
                        padding: EdgeInsets.only(top: row == 0 ? 0 : gap),
                        child: SizedBox(
                          width: gutter,
                          height: cell,
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: Semantics(
                              label: _dayNames[row],
                              child: Text(
                                _dayLetters[row],
                                style: TextStyle(
                                  fontSize: 10,
                                  fontWeight: FontWeight.w600,
                                  color: colors.textMuted,
                                  height: 1,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 4),
              // Scrollable months + grid.
              Expanded(
                child: SingleChildScrollView(
                  controller: _ctrl,
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Month labels scroll with grid.
                      SizedBox(
                        height: 14,
                        child: Row(
                          children: [
                            for (var col = 0; col < columns; col++)
                              Padding(
                                padding: EdgeInsets.only(left: col == 0 ? 0 : gap),
                                child: SizedBox(
                                  width: cell,
                                  child: widget.weeks[col].monthLabel == null
                                      ? const SizedBox.shrink()
                                      : FittedBox(
                                          fit: BoxFit.scaleDown,
                                          alignment: Alignment.centerLeft,
                                          child: Text(
                                            widget.weeks[col].monthLabel!,
                                            maxLines: 1,
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: widget.weeks[col].isCurrentMonth
                                                  ? FontWeight.w800
                                                  : FontWeight.w600,
                                              color: widget.weeks[col].isCurrentMonth
                                                  ? colors.textPrimary
                                                  : colors.textMuted,
                                              letterSpacing: 0.1,
                                            ),
                                          ),
                                        ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 4),
                      // Grid columns.
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var col = 0; col < columns; col++)
                            Padding(
                              padding: EdgeInsets.only(left: col == 0 ? 0 : gap),
                              child: Column(
                                children: [
                                  for (var row = 0; row < rows; row++)
                                    Padding(
                                      padding: EdgeInsets.only(top: row == 0 ? 0 : gap),
                                      child: Container(
                                        width: cell,
                                        height: cell,
                                        decoration: BoxDecoration(
                                          color: _cellColor(
                                            context,
                                            widget.weeks[col].days[row].count,
                                            widget.weeks[col].days[row].isPlaceholder,
                                          ),
                                          borderRadius: BorderRadius.circular(cell * 0.28),
                                        ),
                                      ),
                                    ),
                                ],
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
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Text('Less', style: TextStyle(fontSize: 10.5, color: colors.textMuted, fontWeight: FontWeight.w600)),
              const SizedBox(width: 6),
              for (final lvl in [0, 1, 3, 6, 9]) ...[
                const SizedBox(width: 3),
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: _cellColor(context, lvl, false),
                    borderRadius: BorderRadius.circular(2.5),
                    border: lvl == 0
                        ? Border.all(color: context.komaHairline(const Color(0x1AFFFFFF)), width: 0.7)
                        : null,
                  ),
                ),
              ],
              const SizedBox(width: 6),
              Text('More', style: TextStyle(fontSize: 10.5, color: colors.textMuted, fontWeight: FontWeight.w600)),
            ],
          ),
        ],
      ),
    );
  }
}

class _TopTitlesCard extends StatelessWidget {
  const _TopTitlesCard({required this.top, required this.max});

  final List<(String, int)> top;
  final int max;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: context.komaHairline(const Color(0x1AFFFFFF))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.star_rounded, size: 18, color: colors.textMuted),
              const SizedBox(width: 8),
              const Text('Most read',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
            ],
          ),
          const SizedBox(height: 14),
          for (final (title, count) in top)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: colors.surfaceHigh,
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: context.komaHairline(const Color(0x1AFFFFFF))),
                        ),
                        child: Text(
                          '$count',
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w800,
                            color: colors.textMuted,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  KomaLinearProgressIndicator(
                    value: count / max,
                    wavy: false,
                    minHeight: 5,
                    showStopIndicator: false,
                    trackColor: colors.surfaceHigh,
                    color: context.komaColors.primary,
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _BreakdownCard extends StatelessWidget {
  const _BreakdownCard({
    required this.bySource,
    required this.byStatus,
    this.sourceNames = const {},
  });

  final Map<String, int> bySource;
  final Map<String, int> byStatus;

  /// `sourceId -> display name` resolved from the catalog + installed
  /// community extensions.
  final Map<String, String> sourceNames;

  static const _statusNames = {
    '': 'Unset',
    'reading': 'Reading',
    'completed': 'Completed',
    'onHold': 'On hold',
    'dropped': 'Dropped',
    'planToRead': 'Plan to read',
  };

  String _sourceLabel(String key) =>
      sourceDisplayName(key, resolved: sourceNames);

  String _statusLabel(String key) => _statusNames[key] ?? key;

  Widget _row(BuildContext context, String label, int count, int total) {
    final colors = context.komaColors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(label, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
              ),
              Text('$count',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: colors.textMuted)),
            ],
          ),
          const SizedBox(height: 5),
          KomaLinearProgressIndicator(
            value: total == 0 ? 0 : count / total,
            wavy: false,
            minHeight: 5,
            showStopIndicator: false,
            trackColor: colors.surfaceHigh,
            color: context.komaColors.primary,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final sourceTotal = bySource.values.fold(0, (a, b) => a + b);
    final statusTotal = byStatus.values.fold(0, (a, b) => a + b);
    final sourceEntries = bySource.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final statusEntries = byStatus.entries.toList()..sort((a, b) => b.value.compareTo(a.value));

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: context.komaHairline(const Color(0x1AFFFFFF))),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (sourceEntries.isNotEmpty) ...[
            Row(
              children: [
                Icon(Icons.source_rounded, size: 18, color: colors.textMuted),
                const SizedBox(width: 8),
                const Text('By source', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
              ],
            ),
            const SizedBox(height: 12),
            for (final e in sourceEntries)
              _row(context, _sourceLabel(e.key), e.value, sourceTotal),
          ],
          if (statusEntries.isNotEmpty) ...[
            if (sourceEntries.isNotEmpty) const SizedBox(height: 6),
            Row(
              children: [
                Icon(Icons.flag_rounded, size: 18, color: colors.textMuted),
                const SizedBox(width: 8),
                const Text('By status', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
              ],
            ),
            const SizedBox(height: 12),
            for (final e in statusEntries)
              _row(context, _statusLabel(e.key), e.value, statusTotal),
          ],
        ],
      ),
    );
  }
}
