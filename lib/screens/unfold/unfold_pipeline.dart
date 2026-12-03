import '../../models/bookmark.dart';
import '../../services/chapter_source.dart';
import '../../services/metadata/manga_metadata_service.dart';
import '../../services/read_event_store.dart' show ReadEventEntry;
import 'unfold_models.dart';

/// Synchronously resolves cached AniList genres for each bookmark (0ms L1/L2
/// lookup via direct source key or cross-source normalized title).
Map<String, List<String>> resolveGenresForBookmarks(
  Map<String, Bookmark> bookmarks,
  MangaMetadataService metadata,
) {
  final out = <String, List<String>>{};
  for (final entry in bookmarks.entries) {
    final b = entry.value;
    final cached = (b.sourceId.isNotEmpty && b.sourceKey.isNotEmpty
            ? metadata.getCached(b.sourceId, b.sourceKey)
            : null) ??
        metadata.getCachedForEntry(
          SourceEntry(
            sourceId: b.sourceId,
            key: b.sourceKey,
            title: b.title,
            coverUrl: b.coverUrl,
          ),
        );
    if (cached != null && cached.genres.isNotEmpty) {
      out[entry.key] = cached.genres;
    }
  }
  return out;
}

DateTime _dayOf(DateTime dt) => DateTime(dt.year, dt.month, dt.day);

const List<String> _weekdayNames = <String>[
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

const List<String> _monthNames = <String>[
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

String _readingWindowForHour(int hour) {
  if (hour >= 5 && hour <= 11) return 'Morning';
  if (hour >= 12 && hour <= 16) return 'Afternoon';
  if (hour >= 17 && hour <= 21) return 'Evening';
  return 'Late Night';
}

int _computeLongestStreak(Iterable<DateTime> activeDays) {
  final days = activeDays.toList()..sort();
  if (days.isEmpty) return 0;

  int longest = 1;
  int current = 1;
  for (int i = 1; i < days.length; i++) {
    final prev = days[i - 1];
    final nextExpected = DateTime(prev.year, prev.month, prev.day + 1);
    if (days[i] == nextExpected) {
      current++;
      if (current > longest) longest = current;
    } else if (days[i] != prev) {
      current = 1;
    }
  }
  return longest;
}

/// Pure calculation pipeline for Koma Unfold recaps.
KomaUnfoldData buildKomaUnfold({
  required UnfoldPeriod period,
  required List<ReadEventEntry> events,
  required Map<String, Bookmark> bookmarks,
  Map<String, List<String>> genresByBookmarkKey = const {},
}) {
  // 1. Filter events within target period [start, end)
  final periodEvents = events.where((e) {
    return !e.timestamp.isBefore(period.start) &&
        e.timestamp.isBefore(period.end);
  }).toList();

  final totalChapters = periodEvents.length;

  // 2. Count active days, peak day, weekday, time-of-day window, and month totals
  final dayCounts = <DateTime, int>{};
  final weekdayCounts = <int, int>{};
  final windowCounts = <String, int>{};
  final monthCounts = <int, int>{};
  int lateNightCount = 0;

  for (final e in periodEvents) {
    final local = e.timestamp.toLocal();
    final day = _dayOf(local);
    dayCounts[day] = (dayCounts[day] ?? 0) + 1;

    weekdayCounts[local.weekday] = (weekdayCounts[local.weekday] ?? 0) + 1;
    final window = _readingWindowForHour(local.hour);
    windowCounts[window] = (windowCounts[window] ?? 0) + 1;
    if (period.isYearly) {
      monthCounts[local.month] = (monthCounts[local.month] ?? 0) + 1;
    }

    final hour = local.hour;
    if (hour >= 22 || hour < 4) {
      lateNightCount++;
    }
  }

  final activeDays = dayCounts.length;
  final longestStreak = _computeLongestStreak(dayCounts.keys);

  DateTime? peakDay;
  int peakDayChapters = 0;
  dayCounts.forEach((d, count) {
    if (count > peakDayChapters) {
      peakDayChapters = count;
      peakDay = d;
    }
  });

  String? favoriteWeekday;
  int bestWeekdayCount = 0;
  for (int wd = 1; wd <= 7; wd++) {
    final count = weekdayCounts[wd] ?? 0;
    if (count > bestWeekdayCount) {
      bestWeekdayCount = count;
      favoriteWeekday = _weekdayNames[wd - 1];
    }
  }

  String? peakReadingWindow;
  int bestWindowCount = 0;
  for (final window in const <String>[
    'Morning',
    'Afternoon',
    'Evening',
    'Late Night',
  ]) {
    final count = windowCounts[window] ?? 0;
    if (count > bestWindowCount) {
      bestWindowCount = count;
      peakReadingWindow = window;
    }
  }

  String? peakMonth;
  int peakMonthChapters = 0;
  if (period.isYearly) {
    for (int month = 1; month <= 12; month++) {
      final count = monthCounts[month] ?? 0;
      if (count > peakMonthChapters) {
        peakMonthChapters = count;
        peakMonth = _monthNames[month - 1];
      }
    }
  }

  // 3. Count chapters per title
  final titleCounts = <String, int>{};
  for (final e in periodEvents) {
    titleCounts[e.bookmarkKey] = (titleCounts[e.bookmarkKey] ?? 0) + 1;
  }

  final sortedKeys = titleCounts.keys.toList()
    ..sort((a, b) => titleCounts[b]!.compareTo(titleCounts[a]!));

  final topSeries = <TopMangaEntry>[];
  for (final key in sortedKeys.take(10)) {
    final count = titleCounts[key]!;
    final bookmark = bookmarks[key];
    final title = (bookmark != null && bookmark.title.isNotEmpty)
        ? bookmark.title
        : _sanitizeTitle(key);
    final coverUrl = bookmark?.coverUrl ?? '';
    final sourceId = bookmark?.sourceId ?? '';

    topSeries.add(TopMangaEntry(
      key: key,
      title: title,
      coverUrl: coverUrl,
      sourceId: sourceId,
      chaptersRead: count,
    ));
  }
  final top5 = topSeries.take(5).toList(growable: false);

  final topTitle = top5.isNotEmpty
      ? top5.first
      : const TopMangaEntry(
          key: '',
          title: 'No Manga Read',
          coverUrl: '',
          sourceId: '',
          chaptersRead: 0,
        );

  // 4. Calculate newly started manga in this period
  final earliestReadMap = <String, DateTime>{};
  for (final e in events) {
    final existing = earliestReadMap[e.bookmarkKey];
    if (existing == null || e.timestamp.isBefore(existing)) {
      earliestReadMap[e.bookmarkKey] = e.timestamp;
    }
  }

  final newlyStarted = <NewMangaEntry>[];
  for (final entry in earliestReadMap.entries) {
    final key = entry.key;
    final firstRead = entry.value;
    if (!firstRead.isBefore(period.start) && firstRead.isBefore(period.end)) {
      final bookmark = bookmarks[key];
      final title = (bookmark != null && bookmark.title.isNotEmpty)
          ? bookmark.title
          : _sanitizeTitle(key);
      final coverUrl = bookmark?.coverUrl ?? '';
      final sourceId = bookmark?.sourceId ?? '';

      newlyStarted.add(NewMangaEntry(
        key: key,
        title: title,
        coverUrl: coverUrl,
        sourceId: sourceId,
        startedAt: firstRead,
      ));
    }
  }
  newlyStarted.sort((a, b) => a.startedAt.compareTo(b.startedAt));

  // 5. Calculate Reading Persona
  PersonaType personaType = PersonaType.theConsistentReader;
  if (totalChapters > 0) {
    if (lateNightCount >= (totalChapters * 0.45).round() &&
        lateNightCount >= 2) {
      personaType = PersonaType.midnightBinger;
    } else if (topTitle.chaptersRead >= (totalChapters * 0.6).round() &&
        topTitle.chaptersRead >= 3) {
      personaType = PersonaType.theDevotee;
    } else if (titleCounts.length >= 4) {
      personaType = PersonaType.theExplorer;
    } else if (totalChapters >= 25 && activeDays <= 5) {
      personaType = PersonaType.theSpeedrunner;
    }
  }

  final ReadingPersona persona = _resolvePersona(personaType);

  // 6. Estimated reading time (~2.5 mins per chapter)
  final estimatedMinutes = (totalChapters * 2.5).round();

  // 6b. Tally top genres weighted by chapters read in this period.
  final genreChapters = <String, int>{};
  final genreDisplay = <String, String>{};
  final genreSeries = <String, Set<String>>{};
  if (genresByBookmarkKey.isNotEmpty) {
    for (final entry in titleCounts.entries) {
      final rawGenres = genresByBookmarkKey[entry.key];
      if (rawGenres == null || rawGenres.isEmpty) continue;
      final seenForTitle = <String>{};
      for (final raw in rawGenres) {
        final trimmed = raw.trim();
        if (trimmed.isEmpty) continue;
        final key = trimmed.toLowerCase();
        if (!seenForTitle.add(key)) continue;
        genreDisplay.putIfAbsent(key, () => trimmed);
        genreChapters[key] = (genreChapters[key] ?? 0) + entry.value;
        genreSeries.putIfAbsent(key, () => <String>{}).add(entry.key);
      }
    }
  }
  final sortedGenreKeys = genreChapters.keys.toList()
    ..sort((a, b) {
      final byCh = genreChapters[b]!.compareTo(genreChapters[a]!);
      if (byCh != 0) return byCh;
      final bySeries =
          genreSeries[b]!.length.compareTo(genreSeries[a]!.length);
      if (bySeries != 0) return bySeries;
      return genreDisplay[a]!.compareTo(genreDisplay[b]!);
    });
  final topGenres = <TopGenreEntry>[
    for (final key in sortedGenreKeys.take(5))
      TopGenreEntry(
        name: genreDisplay[key]!,
        chaptersRead: genreChapters[key]!,
        seriesCount: genreSeries[key]!.length,
      ),
  ];

  // 7. Procedural Seed
  final seed = period.hashCode ^ (topTitle.key.hashCode * 31);

  return KomaUnfoldData(
    period: period,
    totalChapters: totalChapters,
    activeDays: activeDays,
    estimatedMinutes: estimatedMinutes,
    topTitle: topTitle,
    top5: top5,
    topSeries: topSeries,
    persona: persona,
    peakDay: peakDay,
    peakDayChapters: peakDayChapters,
    proceduralSeed: seed,
    newlyStarted: newlyStarted,
    longestStreak: longestStreak,
    uniqueSeriesRead: titleCounts.length,
    favoriteWeekday: favoriteWeekday,
    peakReadingWindow: peakReadingWindow,
    peakMonth: peakMonth,
    peakMonthChapters: peakMonthChapters,
    topGenres: topGenres,
    milestones: period.isYearly
        ? computeYearlyMilestones(year: period.year, events: events)
        : const <UnfoldMilestone>[],
  );
}

String _sanitizeTitle(String key) {
  var s = key;
  if (s.startsWith('mkak')) {
    s = s.substring('mkak'.length);
  } else if (s.startsWith('mk') || s.startsWith('wc') || s.startsWith('md')) {
    s = s.substring(2);
  }
  if (s.contains('-') || s.contains('_')) {
    final words = s
        .split(RegExp(r'[-_]'))
        .where((w) => w.isNotEmpty)
        .map((w) => w[0].toUpperCase() + w.substring(1).toLowerCase())
        .join(' ');
    if (words.isNotEmpty) return words;
  }
  return key;
}

ReadingPersona _resolvePersona(PersonaType type) {
  switch (type) {
    case PersonaType.midnightBinger:
      return const ReadingPersona(
        type: PersonaType.midnightBinger,
        title: 'The Midnight Binger',
        badgeGlyph: '🌙',
        tagline: 'Reading under the stars',
        description:
            'Sleep is optional; one more chapter is not. Most of your reading happened in the quiet late hours.',
      );
    case PersonaType.theDevotee:
      return const ReadingPersona(
        type: PersonaType.theDevotee,
        title: 'The Devotee',
        badgeGlyph: '⚡',
        tagline: 'Loyal to the plot',
        description:
            'When you find a series you love, you stay locked in. Most of your reading was dedicated to your top title.',
      );
    case PersonaType.theExplorer:
      return const ReadingPersona(
        type: PersonaType.theExplorer,
        title: 'The Explorer',
        badgeGlyph: '🧭',
        tagline: 'Never staying in one world',
        description:
            'A true connoisseur of variety. You bounced across multiple worlds and genres this period.',
      );
    case PersonaType.theSpeedrunner:
      return const ReadingPersona(
        type: PersonaType.theSpeedrunner,
        title: 'The Speedrunner',
        badgeGlyph: '🚀',
        tagline: 'Maximum velocity',
        description:
            'Fast hands and rapid scrolls. You devoured massive chapter batches in record time.',
      );
    case PersonaType.theConsistentReader:
      return const ReadingPersona(
        type: PersonaType.theConsistentReader,
        title: 'The Consistent Reader',
        badgeGlyph: '☕',
        tagline: 'A chapter a day',
        description:
            'Steady, balanced, and intentional. You kept your reading rhythm alive day after day.',
      );
  }
}

/// Identifies all distinct months and years with recorded reading events,
/// plus the current active month for live preview.
List<UnfoldPeriod> availableUnfoldPeriods({
  required List<ReadEventEntry> events,
  DateTime? now,
}) {
  final current = now ?? DateTime.now();
  final seenMonths = <String, UnfoldPeriod>{};

  // Always include the current month as Live Preview
  final currentPeriod =
      UnfoldPeriod.monthly(year: current.year, month: current.month);
  seenMonths['${current.year}-${current.month}'] = currentPeriod;

  for (final e in events) {
    final local = e.timestamp.toLocal();
    final key = '${local.year}-${local.month}';
    seenMonths.putIfAbsent(
      key,
      () => UnfoldPeriod.monthly(year: local.year, month: local.month),
    );
  }

  // Also offer past years if there are events across earlier years or complete year
  final seenYears = <int>{};
  for (final e in events) {
    final local = e.timestamp.toLocal();
    if (local.year < current.year) {
      seenYears.add(local.year);
    }
  }

  final result = seenMonths.values.toList()
    ..sort((a, b) => b.start.compareTo(a.start)); // Newest first

  final yearPeriods = seenYears.map((y) => UnfoldPeriod.yearly(year: y)).toList()
    ..sort((a, b) => b.start.compareTo(a.start));

  return [...yearPeriods, ...result];
}

/// Distinct calendar years present in [events] (descending), always including
/// [now.year].
List<int> availableUnfoldYears({
  required List<ReadEventEntry> events,
  DateTime? now,
}) {
  final current = now ?? DateTime.now();
  final years = <int>{current.year};
  for (final e in events) {
    final y = e.timestamp.toLocal().year;
    if (y <= current.year) {
      years.add(y);
    }
  }
  final sorted = years.toList()..sort((a, b) => b.compareTo(a));
  return sorted;
}

/// Month numbers (1..12) to show in the Replay month strip for [year].
///
/// For the current calendar year, caps at [now.month]. For past years,
/// exposes all months from the earliest recorded month in that year (or 1..12
/// when no events exist).
List<int> availableMonthsForYear({
  required int year,
  required List<ReadEventEntry> events,
  DateTime? now,
}) {
  final current = now ?? DateTime.now();
  if (year > current.year) return const <int>[];
  final maxMonth = year == current.year ? current.month : 12;
  return List<int>.generate(maxMonth, (int i) => i + 1, growable: false);
}

String _formatCommaInt(int value) {
  final s = value.toString();
  if (s.length <= 3) return s;
  final buf = StringBuffer();
  for (int i = 0; i < s.length; i++) {
    final remaining = s.length - i;
    if (i > 0 && remaining % 3 == 0) buf.write(',');
    buf.write(s[i]);
  }
  return buf.toString();
}

/// Whether the yearly Unfold Story card should be revealed for [year] on [now].
///
/// Past completed years are always available; the current calendar year stays
/// hidden until December 1 (mirroring Apple Music Replay / year-end recaps).
bool isYearlyUnfoldAvailable({
  required int year,
  required DateTime now,
}) {
  if (year < now.year) return true;
  if (year > now.year) return false;
  return now.month == 12;
}

/// Progressive 8-tier metallic/iridescent prestige finishes:
/// Tier 0: Amethyst -> Tier 1: Sapphire -> Tier 2: Glacier Cyan
/// -> Tier 3: Aurora Teal -> Tier 4: Emerald-Citrine -> Tier 5: Solar Rose-Gold
/// -> Tier 6: Crimson Ruby (Epic) -> Tier 7+: Prismatic Diamond (Mythic).
({int accentHex, int secondaryHex}) milestoneTierColors(int tier) {
  final meta = milestoneTierMeta(tier);
  return (accentHex: meta.accentHex, secondaryHex: meta.secondaryHex);
}

/// Full metadata for a milestone prestige tier.
({
  int accentHex,
  int secondaryHex,
  String name,
  String rankLabel,
  bool prismatic,
}) milestoneTierMeta(int tier) {
  const tiers = <({
    int accentHex,
    int secondaryHex,
    String name,
    String rankLabel,
    bool prismatic,
  })>[
    (
      accentHex: 0xFFC084FC,
      secondaryHex: 0xFF7C3AED,
      name: 'Amethyst',
      rankLabel: 'STARTER',
      prismatic: false,
    ),
    (
      accentHex: 0xFF60A5FA,
      secondaryHex: 0xFF4F46E5,
      name: 'Sapphire',
      rankLabel: 'RISING',
      prismatic: false,
    ),
    (
      accentHex: 0xFF38BDF8,
      secondaryHex: 0xFF06B6D4,
      name: 'Glacier Cyan',
      rankLabel: 'DEDICATED',
      prismatic: false,
    ),
    (
      accentHex: 0xFF2DD4BF,
      secondaryHex: 0xFF059669,
      name: 'Aurora Teal',
      rankLabel: 'SEASONED',
      prismatic: false,
    ),
    (
      accentHex: 0xFF34D399,
      secondaryHex: 0xFFEAB308,
      name: 'Emerald Citrine',
      rankLabel: 'VETERAN',
      prismatic: false,
    ),
    (
      accentHex: 0xFFFBBF24,
      secondaryHex: 0xFFF43F5E,
      name: 'Solar Rose-Gold',
      rankLabel: 'MASTER',
      prismatic: false,
    ),
    (
      accentHex: 0xFFFB7185,
      secondaryHex: 0xFFDC2626,
      name: 'Crimson Ruby',
      rankLabel: 'EPIC',
      prismatic: false,
    ),
    (
      accentHex: 0xFFE0F2FE,
      secondaryHex: 0xFFA855F7,
      name: 'Prismatic Diamond',
      rankLabel: 'MYTHIC',
      prismatic: true,
    ),
  ];
  return tiers[tier.clamp(0, tiers.length - 1)];
}

/// Compact bold numeral formatter for medallion faces (`25`, `500`, `1K`,
/// `2.5K`, `10K`, `50K`, `100K`) so large thresholds stay punchy at grid size.
String formatCompactMilestoneValue(int n) {
  if (n < 1000) return '$n';
  if (n % 1000 == 0) return '${n ~/ 1000}K';
  if (n % 100 == 0) {
    final tenths = n ~/ 100;
    return '${tenths ~/ 10}.${tenths % 10}K';
  }
  return _formatCommaInt(n);
}

const List<int> _kChapterThresholds = <int>[
  25,
  50,
  100,
  250,
  500,
  1000,
  2500,
  5000,
  10000,
  15000,
  20000,
  30000,
  40000,
  50000,
];
const List<int> _kMinuteThresholds = <int>[
  100,
  500,
  1000,
  2500,
  5000,
  10000,
  15000,
  20000,
  30000,
  40000,
  50000,
  100000,
];
const List<int> _kSeriesThresholds = <int>[
  5,
  10,
  25,
  50,
  100,
  200,
  300,
  400,
  500,
  1000,
];
const List<int> _kStreakThresholds = <int>[
  7,
  14,
  30,
  60,
  100,
  180,
  365,
  730,
  1095,
  1460,
  1825,
  3650,
];

String _formatStreakThreshold(int days) {
  if (days >= 365 && days % 365 == 0) {
    return '${days ~/ 365}y';
  }
  return '${days}d';
}

String _streakLabelFor(int days) => days >= 365 ? 'Year Streak' : 'Day Streak';

/// Computes the uninterrupted reading streak ending on Dec 31 of `year - 1`
/// so multi-year streaks (2y, 3y, 4y, 5y, 10y) carry over seamlessly into [year].
int _computeCarryOverStreak({
  required int year,
  required List<ReadEventEntry> events,
}) {
  final start = DateTime(year, 1, 1);
  final priorDays = <DateTime>{};
  for (final e in events) {
    final local = e.timestamp.toLocal();
    if (local.isBefore(start)) {
      priorDays.add(_dayOf(local));
    }
  }
  if (priorDays.isEmpty) return 0;

  var cursor = DateTime(year - 1, 12, 31);
  var streak = 0;
  while (priorDays.contains(cursor)) {
    streak++;
    cursor = DateTime(cursor.year, cursor.month, cursor.day - 1);
  }
  return streak;
}

/// Computes cumulative milestones reached during [year] with exact attainment
/// timestamps, ordered most-recently-reached first.
List<UnfoldMilestone> computeYearlyMilestones({
  required int year,
  required List<ReadEventEntry> events,
}) {
  final start = DateTime(year, 1, 1);
  final end = DateTime(year + 1, 1, 1);
  final yearEvents = events
      .where((e) => !e.timestamp.isBefore(start) && e.timestamp.isBefore(end))
      .toList()
    ..sort((a, b) => a.timestamp.compareTo(b.timestamp));

  if (yearEvents.isEmpty) return const <UnfoldMilestone>[];

  int chapterIdx = 0;
  int minuteIdx = 0;
  int seriesIdx = 0;

  // Carry over an active multi-year streak from Dec 31 of the prior year so
  // 2y / 3y / 4y / 5y / 10y streak milestones can unlock during [year].
  final carryStreak = _computeCarryOverStreak(year: year, events: events);
  int streakIdx = 0;
  while (streakIdx < _kStreakThresholds.length &&
      carryStreak >= _kStreakThresholds[streakIdx]) {
    streakIdx++;
  }

  int chapters = 0;
  final seenSeries = <String>{};
  DateTime? prevDay = carryStreak > 0 ? DateTime(year - 1, 12, 31) : null;
  int currentStreak = carryStreak;

  final unlocked = <UnfoldMilestone>[];

  for (final e in yearEvents) {
    final local = e.timestamp.toLocal();
    final day = _dayOf(local);
    chapters++;
    final minutes = (chapters * 2.5).round();
    seenSeries.add(e.bookmarkKey);

    if (prevDay == null) {
      currentStreak = 1;
      prevDay = day;
    } else if (day != prevDay) {
      final expectedNext = DateTime(prevDay.year, prevDay.month, prevDay.day + 1);
      currentStreak = (day == expectedNext) ? currentStreak + 1 : 1;
      prevDay = day;
    }

    while (chapterIdx < _kChapterThresholds.length &&
        chapters >= _kChapterThresholds[chapterIdx]) {
      final tier = chapterIdx;
      final threshold = _kChapterThresholds[chapterIdx++];
      final palette = milestoneTierColors(tier);
      unlocked.add(UnfoldMilestone(
        kind: UnfoldMilestoneKind.chapters,
        threshold: threshold,
        displayValue: formatCompactMilestoneValue(threshold),
        label: 'Chapters Read',
        reachedAt: local,
        accentHex: palette.accentHex,
        secondaryHex: palette.secondaryHex,
        tier: tier,
        unlocked: true,
        currentProgress: chapters,
      ));
    }

    while (minuteIdx < _kMinuteThresholds.length &&
        minutes >= _kMinuteThresholds[minuteIdx]) {
      final tier = minuteIdx;
      final threshold = _kMinuteThresholds[minuteIdx++];
      final palette = milestoneTierColors(tier);
      unlocked.add(UnfoldMilestone(
        kind: UnfoldMilestoneKind.minutes,
        threshold: threshold,
        displayValue: formatCompactMilestoneValue(threshold),
        label: 'Minutes Read',
        reachedAt: local,
        accentHex: palette.accentHex,
        secondaryHex: palette.secondaryHex,
        tier: tier,
        unlocked: true,
        currentProgress: minutes,
      ));
    }

    while (seriesIdx < _kSeriesThresholds.length &&
        seenSeries.length >= _kSeriesThresholds[seriesIdx]) {
      final tier = seriesIdx;
      final threshold = _kSeriesThresholds[seriesIdx++];
      final palette = milestoneTierColors(tier);
      unlocked.add(UnfoldMilestone(
        kind: UnfoldMilestoneKind.series,
        threshold: threshold,
        displayValue: formatCompactMilestoneValue(threshold),
        label: 'Series Explored',
        reachedAt: local,
        accentHex: palette.accentHex,
        secondaryHex: palette.secondaryHex,
        tier: tier,
        unlocked: true,
        currentProgress: seenSeries.length,
      ));
    }

    while (streakIdx < _kStreakThresholds.length &&
        currentStreak >= _kStreakThresholds[streakIdx]) {
      final tier = streakIdx;
      final threshold = _kStreakThresholds[streakIdx++];
      final palette = milestoneTierColors(tier);
      unlocked.add(UnfoldMilestone(
        kind: UnfoldMilestoneKind.streak,
        threshold: threshold,
        displayValue: _formatStreakThreshold(threshold),
        label: _streakLabelFor(threshold),
        reachedAt: local,
        accentHex: palette.accentHex,
        secondaryHex: palette.secondaryHex,
        tier: tier,
        unlocked: true,
        currentProgress: currentStreak,
      ));
    }
  }

  unlocked.sort((a, b) {
    final timeCmp = b.reachedAt.compareTo(a.reachedAt);
    if (timeCmp != 0) return timeCmp;
    return b.threshold.compareTo(a.threshold);
  });
  return unlocked;
}

/// Returns all unlocked milestones for [year] (most recent first) followed by
/// the next upcoming locked milestones across every category so the dedicated
/// Milestones page showcases both earned awards and upcoming targets.
List<UnfoldMilestone> computeYearlyMilestoneCatalog({
  required int year,
  required List<ReadEventEntry> events,
}) {
  final unlocked = computeYearlyMilestones(year: year, events: events);
  final start = DateTime(year, 1, 1);
  final end = DateTime(year + 1, 1, 1);
  final yearEvents = events
      .where((e) => !e.timestamp.isBefore(start) && e.timestamp.isBefore(end))
      .toList();

  final chapters = yearEvents.length;
  final minutes = (chapters * 2.5).round();
  final seriesCount = yearEvents.map((e) => e.bookmarkKey).toSet().length;
  final activeDays = yearEvents.map((e) => _dayOf(e.timestamp.toLocal())).toSet();
  final carryStreak = _computeCarryOverStreak(year: year, events: events);
  int longestStreak = _computeLongestStreak(activeDays);
  if (carryStreak > 0 && activeDays.contains(DateTime(year, 1, 1))) {
    var carriedRun = carryStreak;
    var cursor = DateTime(year, 1, 1);
    while (activeDays.contains(cursor)) {
      carriedRun++;
      cursor = DateTime(cursor.year, cursor.month, cursor.day + 1);
    }
    if (carriedRun > longestStreak) longestStreak = carriedRun;
  }

  final locked = <UnfoldMilestone>[];

  void addUpcoming({
    required UnfoldMilestoneKind kind,
    required List<int> thresholds,
    required int progress,
    required String label,
    required String Function(int) format,
  }) {
    for (int i = 0; i < thresholds.length; i++) {
      final threshold = thresholds[i];
      if (progress < threshold) {
        final palette = milestoneTierColors(i);
        locked.add(UnfoldMilestone(
          kind: kind,
          threshold: threshold,
          displayValue: format(threshold),
          label: label,
          reachedAt: DateTime(year, 1, 1),
          accentHex: palette.accentHex,
          secondaryHex: palette.secondaryHex,
          tier: i,
          unlocked: false,
          currentProgress: progress,
        ));
        break;
      }
    }
  }

  addUpcoming(
    kind: UnfoldMilestoneKind.chapters,
    thresholds: _kChapterThresholds,
    progress: chapters,
    label: 'Chapters Read',
    format: formatCompactMilestoneValue,
  );
  addUpcoming(
    kind: UnfoldMilestoneKind.minutes,
    thresholds: _kMinuteThresholds,
    progress: minutes,
    label: 'Minutes Read',
    format: formatCompactMilestoneValue,
  );
  addUpcoming(
    kind: UnfoldMilestoneKind.series,
    thresholds: _kSeriesThresholds,
    progress: seriesCount,
    label: 'Series Explored',
    format: formatCompactMilestoneValue,
  );
  for (int i = 0; i < _kStreakThresholds.length; i++) {
    final threshold = _kStreakThresholds[i];
    if (longestStreak < threshold) {
      final palette = milestoneTierColors(i);
      locked.add(UnfoldMilestone(
        kind: UnfoldMilestoneKind.streak,
        threshold: threshold,
        displayValue: _formatStreakThreshold(threshold),
        label: _streakLabelFor(threshold),
        reachedAt: DateTime(year, 1, 1),
        accentHex: palette.accentHex,
        secondaryHex: palette.secondaryHex,
        tier: i,
        unlocked: false,
        currentProgress: longestStreak,
      ));
      break;
    }
  }

  return <UnfoldMilestone>[...unlocked, ...locked];
}
