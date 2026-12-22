import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/detail_args.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/unfold/unfold_ambient_glow.dart';
import 'package:koma/screens/unfold/unfold_milestone_dial.dart';
import 'package:koma/screens/unfold/unfold_milestones_screen.dart';
import 'package:koma/screens/unfold/unfold_models.dart';
import 'package:koma/screens/unfold/unfold_panel_layout.dart';
import 'package:koma/screens/unfold/unfold_pipeline.dart';
import 'package:koma/screens/unfold/unfold_poster_spec.dart';
import 'package:koma/screens/unfold/unfold_replay_poster.dart';
import 'package:koma/screens/unfold/unfold_series_list_screen.dart';
import 'package:koma/screens/unfold/unfold_share_card.dart';
import 'package:koma/screens/unfold/unfold_story_screen.dart';
import 'package:koma/screens/unfold/unfold_text_animations.dart';
import 'package:koma/services/bookmark_source_entry.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:koma/services/read_event_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/cover_image.dart';
import 'package:koma/widgets/glass/glass.dart';
import 'package:koma/widgets/pressable.dart';
import 'package:provider/provider.dart';

const List<String> _fullMonths = <String>[
  'January',
  'February',
  'March',
  'April',
  'May',
  'June',
  'July',
  'August',
  'September',
  'October',
  'November',
  'December',
];

const List<String> _shortMonths = <String>[
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// Navigates to Title Details for a series displayed inside Unfold surfaces.
void openUnfoldSeriesDetail(
  BuildContext context, {
  required String seriesKey,
  required String title,
  required String coverUrl,
  required String sourceId,
  required Map<String, Bookmark> bookmarks,
}) {
  final bookmark = bookmarks[seriesKey];
  SourceEntry? entry =
      bookmark != null ? sourceEntryFromBookmark(bookmark) : null;
  if (entry == null && sourceId.isNotEmpty && seriesKey.isNotEmpty) {
    entry = SourceEntry(
      sourceId: sourceId,
      key: seriesKey,
      title: title,
      coverUrl: coverUrl,
    );
  }
  final args = DetailArgs(
    entry: entry,
    manga: entry == null
        ? Manga(
            id: bookmark?.malId ?? 0,
            title: title,
            coverUrl: coverUrl.isNotEmpty ? coverUrl : (bookmark?.coverUrl ?? ''),
          )
        : null,
  );
  Navigator.of(context).pushNamed('/detail', arguments: args);
}

/// Apple Music Replay–inspired monthly reading recap hub, paired with
/// yearly Story Slides via [KomaUnfoldStoryScreen].
class KomaUnfoldArchiveScreen extends StatefulWidget {
  const KomaUnfoldArchiveScreen({
    super.key,
    this.initialYear,
    this.initialMonth,
    this.now,
  });

  final int? initialYear;
  final int? initialMonth;

  /// Optional clock override for deterministic tests.
  final DateTime? now;

  @override
  State<KomaUnfoldArchiveScreen> createState() =>
      _KomaUnfoldArchiveScreenState();
}

class _KomaUnfoldArchiveScreenState extends State<KomaUnfoldArchiveScreen> {
  final ScrollController _scrollController = ScrollController();
  final ScrollController _monthStripController = ScrollController();

  late int _selectedYear;
  late int _selectedMonth;
  final ValueNotifier<bool> _headerGlowPaused = ValueNotifier<bool>(false);
  bool _modalOpen = false;

  // Memoized aggregation cache so modal toggles and unrelated provider
  // notifications do not rerun full yearly/monthly unfold aggregations.
  int? _cachedActiveYear;
  int? _cachedActiveMonth;
  int _cachedEventCount = -1;
  DateTime? _cachedLastEventAt;
  int _cachedBookmarkCount = -1;
  int _cachedBookmarkSignature = 0;
  int _cachedNowYear = -1;
  int _cachedNowMonth = -1;
  List<int> _cachedYears = const [];
  List<int> _cachedMonths = const [];
  KomaUnfoldData? _cachedMonthData;
  KomaUnfoldData? _cachedYearData;
  List<UnfoldMilestone> _cachedMilestones = const [];
  List<UnfoldMilestone> _cachedMilestoneCatalog = const [];

  DateTime get _now => widget.now ?? DateTime.now();

  @override
  void initState() {
    super.initState();
    final current = _now;
    _selectedYear = widget.initialYear ?? current.year;
    _selectedMonth = (widget.initialMonth ?? current.month).clamp(1, 12);
    _scrollController.addListener(_onScroll);
    UnfoldAmbientGlowStore.preload();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollMonthStripToSelected(animate: false);
    });
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _monthStripController.dispose();
    _headerGlowPaused.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final paused = _scrollController.offset > 260;
    if (paused != _headerGlowPaused.value) {
      _headerGlowPaused.value = paused;
    }
  }

  void _scrollMonthStripToSelected({bool animate = true}) {
    if (!_monthStripController.hasClients) return;
    const double itemWidth = 60.0;
    final viewport = _monthStripController.position.viewportDimension;
    final maxExtent = _monthStripController.position.maxScrollExtent;
    final target = ((_selectedMonth - 1) * itemWidth - (viewport - itemWidth) / 2)
        .clamp(0.0, maxExtent);
    if (animate) {
      unawaited(
        _monthStripController.animateTo(
          target,
          duration: const Duration(milliseconds: 280),
          curve: Curves.easeOutCubic,
        ),
      );
    } else {
      _monthStripController.jumpTo(target);
    }
  }

  void _selectMonth(int month) {
    if (month == _selectedMonth) return;
    setState(() => _selectedMonth = month);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollMonthStripToSelected();
    });
  }

  void _selectYear(int year, List<int> availableMonths) {
    final nextMonth = availableMonths.contains(_selectedMonth)
        ? _selectedMonth
        : (availableMonths.isNotEmpty ? availableMonths.last : 1);
    setState(() {
      _selectedYear = year;
      _selectedMonth = nextMonth;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollMonthStripToSelected();
    });
  }

  Future<void> _openShareSheet(
    BuildContext context,
    KomaUnfoldData data,
  ) async {
    if (data.totalChapters == 0) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(
              'Finish at least 1 chapter in ${_fullMonths[_selectedMonth - 1]} to share a poster.',
            ),
          ),
        );
      return;
    }

    setState(() => _modalOpen = true);
    try {
      await showKomaSheetModal<void>(
        context: context,
        builder: (ctx) => _UnfoldShareSheet(data: data),
      );
    } finally {
      if (mounted) setState(() => _modalOpen = false);
    }
  }

  String _shortPeriodLabel(UnfoldPeriod period) {
    final m = (period.month ?? 1).clamp(1, 12);
    final yy = (period.year % 100).toString().padLeft(2, '0');
    return "${_fullMonths[m - 1]} '$yy";
  }

  void _openAllTopManga(
    BuildContext context,
    KomaUnfoldData data,
    Map<String, Bookmark> bookmarks,
  ) {
    final series = data.topSeries.isNotEmpty ? data.topSeries : data.top5;
    if (series.isEmpty) return;

    final items = [
      for (final entry in series)
        UnfoldSeriesListItem(
          key: entry.key,
          sourceId: entry.sourceId,
          title: entry.title,
          coverUrl: entry.coverUrl,
          subtitle:
              '${entry.chaptersRead} ${entry.chaptersRead == 1 ? 'chapter' : 'chapters'}',
        ),
    ];

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => UnfoldSeriesListScreen(
          title: 'Top Manga',
          periodSubtitle: _shortPeriodLabel(data.period),
          items: items,
          bookmarks: bookmarks,
          onShare: () => _openShareSheet(context, data),
        ),
      ),
    );
  }

  void _openAllNewlyStarted(
    BuildContext context,
    KomaUnfoldData data,
    Map<String, Bookmark> bookmarks,
  ) {
    if (data.newlyStarted.isEmpty) return;

    final items = [
      for (final entry in data.newlyStarted)
        UnfoldSeriesListItem(
          key: entry.key,
          sourceId: entry.sourceId,
          title: entry.title,
          coverUrl: entry.coverUrl,
          subtitle: () {
            final local = entry.startedAt.toLocal();
            return 'Started ${_shortMonths[local.month - 1]} ${local.day}';
          }(),
        ),
    ];

    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => UnfoldSeriesListScreen(
          title: 'Newly Started',
          periodSubtitle: _shortPeriodLabel(data.period),
          items: items,
          bookmarks: bookmarks,
          onShare: () => _openShareSheet(context, data),
        ),
      ),
    );
  }

  void _openAllMilestones(
    BuildContext context,
    int year,
    List<UnfoldMilestone> catalog,
  ) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => UnfoldMilestonesScreen(
          year: year,
          milestones: catalog,
        ),
      ),
    );
  }

  void _openMilestoneDetail(
    BuildContext context,
    int year,
    UnfoldMilestone milestone,
  ) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => UnfoldMilestoneDetailScreen(
          year: year,
          milestone: milestone,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bookmarkProvider = context.watch<BookmarkProvider>();
    final events = bookmarkProvider.readEvents?.entries ?? const <ReadEventEntry>[];
    final bookmarks = {
      for (final b in bookmarkProvider.localEntriesForStats) b.key: b,
      ...bookmarkProvider.items,
    };

    final now = _now;
    final eventCount = events.length;
    final lastEventAt = eventCount == 0 ? null : events.last.timestamp;
    final bookmarkCount = bookmarks.length;
    var bookmarkSignature = 0;
    for (final b in bookmarks.values) {
      bookmarkSignature = (bookmarkSignature +
              Object.hash(b.key, b.title, b.coverUrl, b.sourceId)) &
          0x3fffffff;
    }
    final baseChanged = _cachedEventCount != eventCount ||
        _cachedLastEventAt != lastEventAt ||
        _cachedBookmarkCount != bookmarkCount ||
        _cachedBookmarkSignature != bookmarkSignature ||
        _cachedNowYear != now.year ||
        _cachedNowMonth != now.month;

    final years = (!baseChanged && _cachedYears.isNotEmpty)
        ? _cachedYears
        : availableUnfoldYears(events: events, now: now);
    final activeYear = years.contains(_selectedYear) ? _selectedYear : years.first;
    final yearChanged = baseChanged || _cachedActiveYear != activeYear;
    final months = (!yearChanged && _cachedMonths.isNotEmpty)
        ? _cachedMonths
        : availableMonthsForYear(
            year: activeYear,
            events: events,
            now: now,
          );
    final activeMonth = months.contains(_selectedMonth)
        ? _selectedMonth
        : (months.isNotEmpty ? months.last : 1);
    final monthChanged = yearChanged || _cachedActiveMonth != activeMonth;

    if (yearChanged || monthChanged) {
      final genresByKey = resolveGenresForBookmarks(
        bookmarks,
        MangaMetadataService.instance,
      );
      if (monthChanged || _cachedMonthData == null) {
        final monthPeriod =
            UnfoldPeriod.monthly(year: activeYear, month: activeMonth);
        _cachedMonthData = buildKomaUnfold(
          period: monthPeriod,
          events: events,
          bookmarks: bookmarks,
          genresByBookmarkKey: genresByKey,
        );
      }
      if (yearChanged || _cachedYearData == null) {
        final yearPeriod = UnfoldPeriod.yearly(year: activeYear);
        _cachedYearData = buildKomaUnfold(
          period: yearPeriod,
          events: events,
          bookmarks: bookmarks,
          genresByBookmarkKey: genresByKey,
        );
        _cachedMilestones =
            computeYearlyMilestones(year: activeYear, events: events);
        _cachedMilestoneCatalog =
            computeYearlyMilestoneCatalog(year: activeYear, events: events);
      }
      _cachedYears = years;
      _cachedMonths = months;
      _cachedActiveYear = activeYear;
      _cachedActiveMonth = activeMonth;
      _cachedEventCount = eventCount;
      _cachedLastEventAt = lastEventAt;
      _cachedBookmarkCount = bookmarkCount;
      _cachedBookmarkSignature = bookmarkSignature;
      _cachedNowYear = now.year;
      _cachedNowMonth = now.month;
    }

    final monthData = _cachedMonthData!;
    final yearData = _cachedYearData!;
    final milestones = _cachedMilestones;
    final milestoneCatalog = _cachedMilestoneCatalog;
    final showYearlyCard = yearData.totalChapters > 0 &&
        isYearlyUnfoldAvailable(year: activeYear, now: now);

    final palette = UnfoldPosterSpec.fromSeed(monthData.proceduralSeed).palette;
    final tickerActive = TickerMode.valuesOf(context).enabled;
    final baseGlowPaused = _modalOpen || !tickerActive;
    final topSeries = monthData.topSeries.isNotEmpty
        ? monthData.topSeries
        : monthData.top5;

    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return Scaffold(
      backgroundColor: colors.background,
      body: Stack(
        children: [
          // Bounded top-right atmospheric glow shader matching Apple Music
          // Replay's restrained corner wash (auto-pauses on scroll).
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 300 + topInset,
            child: IgnorePointer(
              child: ValueListenableBuilder<bool>(
                valueListenable: _headerGlowPaused,
                builder: (context, scrolledPaused, _) => UnfoldAmbientGlow(
                  palette: palette,
                  intensity: isDark ? 0.62 : 0.26,
                  isPaused: scrolledPaused || baseGlowPaused,
                ),
              ),
            ),
          ),

          // Main scrollable Replay surface.
          CustomScrollView(
            controller: _scrollController,
            physics: const BouncingScrollPhysics(
              parent: AlwaysScrollableScrollPhysics(),
            ),
            slivers: [
              SliverToBoxAdapter(
                child: SizedBox(height: topInset + 60),
              ),

              // Title ("Unfold") + Inline Year Dropdown ("2026 v")
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Text(
                          'Unfold',
                          style: TextStyle(
                            fontFamily: 'Poppins',
                            color: colors.textPrimary,
                            fontSize: 34,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.9,
                            height: 1.1,
                          ),
                        ),
                      ),
                      _YearSelectorDropdown(
                        selectedYear: activeYear,
                        years: years,
                        events: events,
                        colors: colors,
                        isDark: isDark,
                        onOpened: () => setState(() => _modalOpen = true),
                        onCanceled: () => setState(() => _modalOpen = false),
                        onSelected: (year) {
                          setState(() => _modalOpen = false);
                          final nextMonths = availableMonthsForYear(
                            year: year,
                            events: events,
                            now: now,
                          );
                          _selectYear(year, nextMonths);
                        },
                      ),
                    ],
                  ),
                ),
              ),

              // Horizontal Month Strip (Jan Feb Mar ...)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 14),
                  child: SizedBox(
                    height: 44,
                    child: ListView.builder(
                      controller: _monthStripController,
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      itemCount: months.length,
                      itemBuilder: (context, index) {
                        final monthNum = months[index];
                        final isSelected = monthNum == activeMonth;
                        final hasActivity = events.any((e) {
                          final local = e.timestamp.toLocal();
                          return local.year == activeYear &&
                              local.month == monthNum;
                        });
                        return _MonthStripTab(
                          label: _shortMonths[monthNum - 1],
                          selected: isSelected,
                          hasActivity: hasActivity,
                          colors: colors,
                          onTap: () => _selectMonth(monthNum),
                        );
                      },
                    ),
                  ),
                ),
              ),

              // Hero Statement ("You read 84 chapters in October.")
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 22, 20, 0),
                  child: _HeroHeadline(
                    data: monthData,
                    monthName: _fullMonths[activeMonth - 1],
                    colors: colors,
                  ),
                ),
              ),

              // Section 1: Your Top Manga > (Library-style Compact Grid, clickable, no minutes)
              if (topSeries.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 28),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _SectionHeader(
                          title: 'Your Top Manga',
                          colors: colors,
                          onTap: () => _openAllTopManga(
                            context,
                            monthData,
                            bookmarks,
                          ),
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 222,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            itemCount: math.min(topSeries.length, 8),
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 12),
                            itemBuilder: (context, index) {
                              final entry = topSeries[index];
                              return _TopMangaCompactCard(
                                rank: index + 1,
                                entry: entry,
                                isDark: isDark,
                                onTap: () => openUnfoldSeriesDetail(
                                  context,
                                  seriesKey: entry.key,
                                  title: entry.title,
                                  coverUrl: entry.coverUrl,
                                  sourceId: entry.sourceId,
                                  bookmarks: bookmarks,
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              // Section 2: Reading Highlights (aligned 20px, quiet monochrome icons)
              if (monthData.totalChapters > 0)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 28),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _SectionHeader(
                          title: 'Reading Highlights',
                          colors: colors,
                        ),
                        const SizedBox(height: 12),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: _ReadingHighlightsPanel(
                            data: monthData,
                            monthShort: _shortMonths[activeMonth - 1],
                            colors: colors,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              // Section 3: Newly Started (clickable cover cards)
              if (monthData.newlyStarted.isNotEmpty)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 28),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _SectionHeader(
                          title: 'Newly Started',
                          colors: colors,
                          onTap: () => _openAllNewlyStarted(
                            context,
                            monthData,
                            bookmarks,
                          ),
                        ),
                        const SizedBox(height: 12),
                        SizedBox(
                          height: 242,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            itemCount: math.min(monthData.newlyStarted.length, 10),
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 14),
                            itemBuilder: (context, index) {
                              final entry = monthData.newlyStarted[index];
                              return _NewlyStartedCard(
                                rank: index + 1,
                                entry: entry,
                                colors: colors,
                                onTap: () => openUnfoldSeriesDetail(
                                  context,
                                  seriesKey: entry.key,
                                  title: entry.title,
                                  coverUrl: entry.coverUrl,
                                  sourceId: entry.sourceId,
                                  bookmarks: bookmarks,
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              // Section 4: Your Milestones > (clickable dedicated page + clickable medals)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _SectionHeader(
                        title: 'Your Milestones',
                        colors: colors,
                        onTap: () => _openAllMilestones(
                          context,
                          activeYear,
                          milestoneCatalog,
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (milestones.isNotEmpty)
                        SizedBox(
                          height: 218,
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(horizontal: 20),
                            itemCount: milestones.length,
                            separatorBuilder: (_, _) =>
                                const SizedBox(width: 12),
                            itemBuilder: (context, index) {
                              final item = milestones[index];
                              return SizedBox(
                                width: 162,
                                child: _MilestoneCard(
                                  milestone: item,
                                  colors: colors,
                                  onTap: () => _openMilestoneDetail(
                                    context,
                                    activeYear,
                                    item,
                                  ),
                                ),
                              );
                            },
                          ),
                        )
                      else
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: _NextMilestoneCard(
                            year: activeYear,
                            yearChapters: yearData.totalChapters,
                            colors: colors,
                            onTap: () => _openAllMilestones(
                              context,
                              activeYear,
                              milestoneCatalog,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),

              // Section 5: Yearly Koma Unfold poster card (hidden until Dec 1
              // for the current year; always visible for past completed years).
              if (showYearlyCard)
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 28),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _SectionHeader(
                          title: 'Unfold Your Year in $activeYear',
                          colors: colors,
                        ),
                        const SizedBox(height: 12),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: _YearlyUnfoldCard(
                            yearData: yearData,
                            isPaused: !tickerActive || _modalOpen,
                            onOpen: () {
                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) =>
                                      KomaUnfoldStoryScreen(data: yearData),
                                ),
                              );
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              SliverToBoxAdapter(
                child: SizedBox(height: bottomInset + 36),
              ),
            ],
          ),

          // Floating Frosted Glass Back + Share header buttons.
          Positioned(
            top: topInset + 8,
            left: 16,
            right: 16,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                UnfoldFloatingCircleAction(
                  tooltip: 'Back',
                  icon: Icons.arrow_back_rounded,
                  colors: colors,
                  isDark: isDark,
                  onTap: () => Navigator.of(context).maybePop(),
                ),
                UnfoldFloatingCircleAction(
                  tooltip: 'Share recap',
                  icon: Icons.share_rounded,
                  colors: colors,
                  isDark: isDark,
                  onTap: () => _openShareSheet(context, monthData),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class UnfoldFloatingCircleAction extends StatelessWidget {
  const UnfoldFloatingCircleAction({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.colors,
    required this.isDark,
    required this.onTap,
  });

  final String tooltip;
  final IconData icon;
  final KomaColors colors;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final fillTop = isDark
        ? Colors.white.withValues(alpha: 0.16)
        : Colors.white.withValues(alpha: 0.80);
    final fillBottom = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.white.withValues(alpha: 0.62);
    final rimColor = isDark
        ? Colors.white.withValues(alpha: 0.22)
        : Colors.black.withValues(alpha: 0.08);

    return Tooltip(
      message: tooltip,
      child: RepaintBoundary(
        child: DecoratedBox(
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: isDark ? 0.22 : 0.08),
                blurRadius: 14,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ClipOval(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
              child: Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: onTap,
                  customBorder: const CircleBorder(),
                  child: Ink(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [fillTop, fillBottom],
                      ),
                      border: Border.all(color: rimColor, width: 0.8),
                    ),
                    child: Icon(
                      icon,
                      size: 20,
                      color: colors.textPrimary,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _YearSelectorDropdown extends StatelessWidget {
  const _YearSelectorDropdown({
    required this.selectedYear,
    required this.years,
    required this.events,
    required this.colors,
    required this.isDark,
    required this.onOpened,
    required this.onCanceled,
    required this.onSelected,
  });

  final int selectedYear;
  final List<int> years;
  final List<ReadEventEntry> events;
  final KomaColors colors;
  final bool isDark;
  final VoidCallback onOpened;
  final VoidCallback onCanceled;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    return KomaGlassDropdownPill<int>(
      key: const Key('unfold_year_dropdown'),
      label: '$selectedYear',
      tooltip: 'Select year',
      menuConstraints: const BoxConstraints(minWidth: 176, maxWidth: 230),
      onOpened: onOpened,
      onCanceled: onCanceled,
      onSelected: onSelected,
      itemBuilder: (ctx) => [
        for (final year in years)
          PopupMenuItem<int>(
            value: year,
            height: 44,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            child: Builder(
              builder: (_) {
                final count = events
                    .where((e) => e.timestamp.toLocal().year == year)
                    .length;
                final isSelected = year == selectedYear;
                return Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: isSelected
                        ? colors.primary.withValues(alpha: isDark ? 0.16 : 0.10)
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Text(
                        '$year',
                        style: TextStyle(
                          fontFamily: 'Poppins',
                          fontSize: 14.5,
                          fontWeight:
                              isSelected ? FontWeight.w800 : FontWeight.w600,
                          color:
                              isSelected ? colors.primary : colors.textPrimary,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '$count ch',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: colors.textMuted,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const Spacer(),
                      if (isSelected)
                        Icon(
                          Icons.check_rounded,
                          size: 17,
                          color: colors.primary,
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}

class _MonthStripTab extends StatelessWidget {
  const _MonthStripTab({
    required this.label,
    required this.selected,
    required this.hasActivity,
    required this.colors,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool hasActivity;
  final KomaColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = selected
        ? colors.textPrimary
        : (hasActivity
            ? colors.textMuted
            : colors.textMuted.withValues(alpha: 0.45));

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        constraints: const BoxConstraints(minWidth: 56, minHeight: 44),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        alignment: Alignment.center,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedDefaultTextStyle(
              duration: const Duration(milliseconds: 180),
              style: TextStyle(
                fontFamily: 'Poppins',
                color: color,
                fontSize: 15,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
              ),
              child: Text(label),
            ),
            const SizedBox(height: 4),
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: Curves.easeOutCubic,
              width: selected ? 18 : 0,
              height: 2.5,
              decoration: BoxDecoration(
                color: colors.primary,
                borderRadius: BorderRadius.circular(99),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeroHeadline extends StatelessWidget {
  const _HeroHeadline({
    required this.data,
    required this.monthName,
    required this.colors,
  });

  final KomaUnfoldData data;
  final String monthName;
  final KomaColors colors;

  @override
  Widget build(BuildContext context) {
    if (data.totalChapters == 0) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text.rich(
            TextSpan(
              style: TextStyle(
                fontFamily: 'Poppins',
                fontSize: 27,
                height: 1.18,
                letterSpacing: -0.6,
                fontWeight: FontWeight.w700,
                color: colors.textMuted,
              ),
              children: [
                const TextSpan(text: 'No chapters read in '),
                TextSpan(
                  text: '$monthName.',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Chapters you finish during $monthName will unlock here automatically.',
            style: TextStyle(
              color: colors.textMuted,
              fontSize: 13.5,
              height: 1.35,
            ),
          ),
        ],
      );
    }

    final chaptersUnit = data.totalChapters == 1 ? 'chapter' : 'chapters';
    final daysUnit = data.activeDays == 1 ? 'day' : 'days';
    final periodKey = '${data.period.year}-${data.period.month ?? 0}';

    final heroBaseStyle = TextStyle(
      fontFamily: 'Poppins',
      fontSize: 28,
      height: 1.16,
      letterSpacing: -0.65,
      fontWeight: FontWeight.w700,
      color: colors.textMuted,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    final heroValueStyle = heroBaseStyle.copyWith(
      color: colors.textPrimary,
      fontWeight: FontWeight.w800,
    );
    final subStyle = TextStyle(
      color: colors.textMuted,
      fontSize: 13.5,
      fontWeight: FontWeight.w500,
      fontFeatures: const [FontFeature.tabularFigures()],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text.rich(
          TextSpan(
            style: heroBaseStyle,
            children: [
              const TextSpan(text: 'You read '),
              WidgetSpan(
                alignment: PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: KomaBlurRollingNumber(
                  key: ValueKey('unfold_hero_ch_$periodKey'),
                  target: data.totalChapters,
                  suffix: ' $chaptersUnit',
                  style: heroValueStyle,
                  formatWithCommas: true,
                ),
              ),
              TextSpan(text: ' in $monthName.'),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text.rich(
          TextSpan(
            style: subStyle,
            children: [
              WidgetSpan(
                alignment: PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: KomaBlurRollingNumber(
                  key: ValueKey('unfold_hero_min_$periodKey'),
                  target: data.estimatedMinutes,
                  prefix: '~',
                  suffix: ' minutes',
                  style: subStyle,
                  duration: const Duration(milliseconds: 700),
                  maxBlurSigma: 5.0,
                  formatWithCommas: true,
                ),
              ),
              const TextSpan(text: ' · '),
              WidgetSpan(
                alignment: PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: KomaBlurRollingNumber(
                  key: ValueKey('unfold_hero_days_$periodKey'),
                  target: data.activeDays,
                  suffix: ' active $daysUnit',
                  style: subStyle,
                  duration: const Duration(milliseconds: 620),
                  maxBlurSigma: 4.5,
                ),
              ),
              const TextSpan(text: ' · '),
              WidgetSpan(
                alignment: PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: KomaBlurRollingNumber(
                  key: ValueKey('unfold_hero_series_$periodKey'),
                  target: data.uniqueSeriesRead,
                  suffix: ' series',
                  style: subStyle,
                  duration: const Duration(milliseconds: 560),
                  maxBlurSigma: 4.0,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.colors,
    this.onTap,
  });

  final String title;
  final KomaColors colors;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            title,
            style: TextStyle(
              fontFamily: 'Poppins',
              color: colors.textPrimary,
              fontSize: 20,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.4,
            ),
          ),
          if (onTap != null) ...[
            const SizedBox(width: 4),
            Icon(
              Icons.chevron_right_rounded,
              color: colors.textMuted,
              size: 22,
            ),
          ],
        ],
      ),
    );

    if (onTap == null) return content;

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: content,
    );
  }
}

/// Library-style Compact Grid card for Your Top Manga:
/// full-bleed 2:3 cover, top-left rank badge (1, 2, 3...), centered title
/// + chapter count over a dark bottom gradient (no minutes), and tappable.
class _TopMangaCompactCard extends StatelessWidget {
  const _TopMangaCompactCard({
    required this.rank,
    required this.entry,
    required this.isDark,
    required this.onTap,
  });

  final int rank;
  final TopMangaEntry entry;
  final bool isDark;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final chaptersUnit = entry.chaptersRead == 1 ? 'chapter' : 'chapters';
    const double radius = 14.0;

    return PressableScale(
      onTap: onTap,
      child: SizedBox(
        width: 148,
        height: 222,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius),
          child: Stack(
            fit: StackFit.expand,
            children: [
              UnfoldCoverArt(url: entry.coverUrl, borderRadius: radius),

              // Subtle inner hairline keeping dark covers distinct from dark canvas.
              DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(radius),
                  border: Border.all(
                    color: context.komaHairline(
                      isDark
                          ? Colors.white.withValues(alpha: 0.12)
                          : Colors.black.withValues(alpha: 0.08),
                    ),
                  ),
                ),
              ),

              // Soft top-left dark gradient scrim for crisp bare numeral legibility
              // over bright manga covers (no pill/chip box).
              Positioned(
                top: 0,
                left: 0,
                width: 92,
                height: 84,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: Alignment.topLeft,
                        radius: 1.05,
                        colors: [
                          Colors.black.withValues(alpha: 0.62),
                          Colors.black.withValues(alpha: 0.24),
                          Colors.transparent,
                        ],
                        stops: const [0.0, 0.52, 1.0],
                      ),
                    ),
                  ),
                ),
              ),

              // Apple Music Replay–style bare typographic rank numeral (1, 2, 3...)
              Positioned(
                top: 10,
                left: 12,
                child: Text(
                  '$rank',
                  style: const TextStyle(
                    fontFamily: 'Poppins',
                    color: Colors.white,
                    fontSize: 30,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.8,
                    height: 1.0,
                    fontFeatures: [FontFeature.tabularFigures()],
                    shadows: [
                      Shadow(
                        color: Color(0xA6000000),
                        blurRadius: 8,
                        offset: Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),

              // Bottom dark scrim + centered title and chapter count (no minutes)
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(10, 28, 10, 10),
                  decoration: BoxDecoration(
                    borderRadius: const BorderRadius.vertical(
                      bottom: Radius.circular(radius),
                    ),
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.transparent,
                        Colors.black.withValues(alpha: 0.88),
                      ],
                    ),
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        entry.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontFamily: 'Poppins',
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          height: 1.2,
                          shadows: [
                            Shadow(
                              color: Color(0xB3000000),
                              blurRadius: 4,
                              offset: Offset(0, 1),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${entry.chaptersRead} $chaptersUnit',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.78),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w500,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReadingHighlightsPanel extends StatelessWidget {
  const _ReadingHighlightsPanel({
    required this.data,
    required this.monthShort,
    required this.colors,
  });

  final KomaUnfoldData data;
  final String monthShort;
  final KomaColors colors;

  IconData _personaIcon(PersonaType type) {
    switch (type) {
      case PersonaType.midnightBinger:
        return Icons.nights_stay_rounded;
      case PersonaType.theDevotee:
        return Icons.bolt_rounded;
      case PersonaType.theExplorer:
        return Icons.explore_rounded;
      case PersonaType.theSpeedrunner:
        return Icons.speed_rounded;
      case PersonaType.theConsistentReader:
        return Icons.local_cafe_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final peakDayLabel = data.peakDay != null
        ? '${_shortMonths[data.peakDay!.month - 1]} ${data.peakDay!.day}'
        : monthShort;

    final rows = <_HighlightRowData>[
      _HighlightRowData(
        icon: _personaIcon(data.persona.type),
        title: data.persona.title,
        subtitle: data.persona.tagline,
      ),
      _HighlightRowData(
        icon: Icons.local_fire_department_rounded,
        title:
            '${data.longestStreak} ${data.longestStreak == 1 ? 'day' : 'days'} longest streak',
        subtitle: '${data.activeDays} active days in $monthShort',
      ),
      _HighlightRowData(
        icon: Icons.calendar_today_rounded,
        title: 'Peak day · $peakDayLabel',
        subtitle:
            '${data.peakDayChapters} ${data.peakDayChapters == 1 ? 'chapter' : 'chapters'} read',
      ),
      _HighlightRowData(
        icon: Icons.schedule_rounded,
        title: data.peakReadingWindow ?? 'Balanced pace',
        subtitle: data.favoriteWeekday != null
            ? 'Favorite day: ${data.favoriteWeekday}'
            : 'Across the week',
      ),
      if (data.topGenres.isNotEmpty)
        _HighlightRowData(
          icon: Icons.style_rounded,
          title: 'Top genre · ${data.topGenres.first.name}',
          subtitle: data.topGenres.length > 1
              ? '${data.topGenres.first.chaptersRead} ch · Also '
                  '${data.topGenres.skip(1).take(2).map((g) => g.name).join(', ')}'
              : '${data.topGenres.first.chaptersRead} '
                  '${data.topGenres.first.chaptersRead == 1 ? 'chapter' : 'chapters'} '
                  'across ${data.topGenres.first.seriesCount} series',
        ),
    ];

    return Container(
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: context.komaHairline(colors.surfaceHigh),
        ),
      ),
      child: Column(
        children: [
          for (int i = 0; i < rows.length; i++) ...[
            if (i > 0)
              Divider(
                height: 1,
                indent: 68,
                endIndent: 16,
                color: context.komaHairline(colors.surfaceHigh),
              ),
            _HighlightRowTile(
              rank: i + 1,
              row: rows[i],
              colors: colors,
            ),
          ],
        ],
      ),
    );
  }
}

class _HighlightRowData {
  const _HighlightRowData({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;
}

class _HighlightRowTile extends StatelessWidget {
  const _HighlightRowTile({
    required this.rank,
    required this.row,
    required this.colors,
  });

  final int rank;
  final _HighlightRowData row;
  final KomaColors colors;

  @override
  Widget build(BuildContext context) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    final wellColor =
        isLight ? const Color(0xFFF0F2F7) : colors.surfaceHigh;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              color: wellColor,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(row.icon, color: colors.textPrimary, size: 19),
          ),
          const SizedBox(width: 12),
          SizedBox(
            width: 18,
            child: Text(
              '$rank',
              style: TextStyle(
                color: colors.textMuted,
                fontSize: 13,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  row.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  row.subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.textMuted,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _NewlyStartedCard extends StatelessWidget {
  const _NewlyStartedCard({
    required this.rank,
    required this.entry,
    required this.colors,
    required this.onTap,
  });

  final int rank;
  final NewMangaEntry entry;
  final KomaColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final local = entry.startedAt.toLocal();
    final startedLabel =
        'Started ${_shortMonths[local.month - 1]} ${local.day}';

    return PressableScale(
      onTap: onTap,
      child: SizedBox(
        width: 126,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: UnfoldTankobonFrame(
                width: 118,
                height: 174,
                borderRadius: 11,
                borderWidth: 1.2,
                borderColor: context.komaHairline(colors.surfaceHigh),
                child: UnfoldCoverArt(url: entry.coverUrl, borderRadius: 11),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              '$rank',
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 12.5,
                fontWeight: FontWeight.w800,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Text(
              entry.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              startedLabel,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colors.textMuted,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MilestoneCard extends StatelessWidget {
  const _MilestoneCard({
    required this.milestone,
    required this.colors,
    required this.onTap,
  });

  final UnfoldMilestone milestone;
  final KomaColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final local = milestone.reachedAt.toLocal();
    final reachedText =
        'Reached ${_fullMonths[local.month - 1]} ${local.day}';

    return PressableScale(
      onTap: onTap,
      semanticLabel: '${milestone.displayValue} ${milestone.label}. $reachedText.',
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 16, 12, 14),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: context.komaHairline(colors.surfaceHigh),
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            UnfoldMilestoneDial(
              valueText: milestone.displayValue,
              accentColor: Color(milestone.accentHex),
              secondaryColor: Color(milestone.secondaryHex),
              kind: milestone.kind,
              tier: milestone.tier,
              locked: !milestone.unlocked,
              size: 114,
            ),
            const Spacer(),
            Text(
              milestone.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colors.textPrimary,
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              reachedText,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: colors.textMuted,
                fontSize: 12,
                fontWeight: FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NextMilestoneCard extends StatelessWidget {
  const _NextMilestoneCard({
    required this.year,
    required this.yearChapters,
    required this.colors,
    required this.onTap,
  });

  final int year;
  final int yearChapters;
  final KomaColors colors;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final remaining = (25 - yearChapters).clamp(0, 25);
    return PressableScale(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: context.komaHairline(colors.surfaceHigh),
          ),
        ),
        child: Row(
          children: [
            const UnfoldMilestoneDial(
              valueText: '25',
              accentColor: Color(0xFFC084FC),
              secondaryColor: Color(0xFF7C3AED),
              kind: UnfoldMilestoneKind.chapters,
              size: 74,
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'First $year Milestone',
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    'Read $remaining more ${remaining == 1 ? 'chapter' : 'chapters'} in $year to unlock the 25 Chapters badge.',
                    style: TextStyle(
                      color: colors.textMuted,
                      fontSize: 12.5,
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: colors.textMuted,
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

/// Revamped Apple Music Replay–inspired yearly Unfold poster card:
/// full-bleed fluid-gradient canvas with bold editorial `Unfold '26`
/// typography and top-series subtitle — no separate Watch Story button.
class _YearlyUnfoldCard extends StatelessWidget {
  const _YearlyUnfoldCard({
    required this.yearData,
    required this.isPaused,
    required this.onOpen,
  });

  final KomaUnfoldData yearData;
  final bool isPaused;
  final VoidCallback onOpen;

  @override
  Widget build(BuildContext context) {
    final palette = UnfoldPosterSpec.fromSeed(yearData.proceduralSeed).palette;
    final shortYear = (yearData.period.year % 100).toString().padLeft(2, '0');
    final topList = yearData.topSeries.isNotEmpty
        ? yearData.topSeries
        : yearData.top5;
    final featuredNames = topList
        .map((e) => e.title.trim())
        .where((t) => t.isNotEmpty)
        .take(5)
        .toList();
    final featuredLine = featuredNames.isNotEmpty
        ? '${featuredNames.join(', ')}, and more'
        : '${yearData.totalChapters} ${yearData.totalChapters == 1 ? 'chapter' : 'chapters'} read in ${yearData.period.year}';

    return PressableScale(
      onTap: onOpen,
      pressedScale: 0.985,
      semanticLabel: '${yearData.period.label}. Tap to open yearly Unfold.',
      child: Container(
        key: const Key('unfold_yearly_poster_card'),
        height: 272,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.32),
              blurRadius: 20,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        foregroundDecoration: BoxDecoration(
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.18),
            width: 1.0,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(24),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ColoredBox(color: palette.background),
              IgnorePointer(
                child: UnfoldAmbientGlow(
                  palette: palette,
                  intensity: 0.94,
                  motionScale: 2.6,
                  style: UnfoldGlowStyle.iridescence,
                  isPaused: isPaused,
                ),
              ),
              // Subtle editorial top/bottom vignette for crisp white lettering
              IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.black.withValues(alpha: 0.08),
                        Colors.black.withValues(alpha: 0.18),
                        Colors.black.withValues(alpha: 0.48),
                      ],
                      stops: const [0.0, 0.55, 1.0],
                    ),
                  ),
                ),
              ),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: onOpen,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(22, 24, 22, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Unfold',
                          style: TextStyle(
                            fontFamily: 'Poppins',
                            color: Colors.white,
                            fontSize: 28,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.6,
                            height: 1.05,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          "'$shortYear",
                          style: const TextStyle(
                            fontFamily: 'Poppins',
                            color: Colors.white,
                            fontSize: 88,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -3.5,
                            height: 0.98,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                        const Spacer(),
                        Center(
                          child: Text(
                            featuredLine,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontFamily: 'Poppins',
                              color: Colors.white.withValues(alpha: 0.90),
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              height: 1.32,
                            ),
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
    );
  }
}

class UnfoldCoverArt extends StatelessWidget {
  const UnfoldCoverArt({
    super.key,
    required this.url,
    required this.borderRadius,
    this.iconSize = 28,
  });

  final String url;
  final double borderRadius;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    if (url.trim().isEmpty) {
      final colors = context.komaColors;
      return Container(
        color: colors.surfaceHigh,
        alignment: Alignment.center,
        child: Icon(
          Icons.menu_book_rounded,
          color: colors.textMuted.withValues(alpha: 0.6),
          size: iconSize,
        ),
      );
    }
    return CoverImage(url: url, borderRadius: borderRadius);
  }
}

class _UnfoldShareSheet extends StatefulWidget {
  const _UnfoldShareSheet({required this.data});

  final KomaUnfoldData data;

  @override
  State<_UnfoldShareSheet> createState() => _UnfoldShareSheetState();
}

class _UnfoldShareSheetState extends State<_UnfoldShareSheet> {
  final GlobalKey _posterKey = GlobalKey();
  late int _themeIndex =
      widget.data.proceduralSeed.abs() % kUnfoldReplayThemes.length;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final selectedTheme = kUnfoldReplayThemes[_themeIndex];

    return KomaGlassSheet(
      title: 'Share Unfold',
      subtitle: '${widget.data.period.label} · ${selectedTheme.name}',
      maxHeight: MediaQuery.sizeOf(context).height * 0.90,
      footer: Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
        child: Row(
          children: [
            Expanded(
              child: FilledButton(
                onPressed: () => exportUnfoldToGallery(
                  context,
                  _posterKey,
                  label: widget.data.period.label,
                ),
                style: FilledButton.styleFrom(
                  backgroundColor: colors.primary,
                  foregroundColor: colors.onPrimary,
                  elevation: 0,
                  shadowColor: Colors.transparent,
                  minimumSize: const Size(0, 44),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.download_rounded, size: 18),
                      SizedBox(width: 6),
                      Text('Save'),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: OutlinedButton(
                onPressed: () => shareUnfoldCard(
                  context,
                  _posterKey,
                  label: widget.data.period.label,
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor: colors.textPrimary,
                  side: BorderSide(
                    color: context.komaHairline(colors.surfaceHigh),
                  ),
                  elevation: 0,
                  shadowColor: Colors.transparent,
                  minimumSize: const Size(0, 44),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.share_rounded, size: 18),
                      SizedBox(width: 6),
                      Text('Share'),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 14),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 410),
              child: UnfoldReplayPoster(
                data: widget.data,
                themeIndex: _themeIndex,
                repaintKey: _posterKey,
              ),
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (int i = 0; i < kUnfoldReplayThemes.length; i++) ...[
                if (i > 0) const SizedBox(width: 12),
                Tooltip(
                  message: kUnfoldReplayThemes[i].name,
                  child: GestureDetector(
                    onTap: () => setState(() => _themeIndex = i),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      width: 28,
                      height: 28,
                      padding: const EdgeInsets.all(2.5),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: _themeIndex == i
                              ? colors.textPrimary
                              : Colors.transparent,
                          width: 2,
                        ),
                      ),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              kUnfoldReplayThemes[i].accent,
                              kUnfoldReplayThemes[i].primary,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
        ],
      ),
    );
  }
}
