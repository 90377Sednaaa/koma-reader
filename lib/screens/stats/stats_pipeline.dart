/// Pure aggregation over reading data for the stats screen.
///
/// Sources two layers: the event log ([ReadEventStore] entries, which
/// exist only from the moment stats shipped) for time-based views, and
/// the union of bookmark tiers (saved + device-local) for totals and
/// top titles - completed-chapter lists predate the event log and must
/// never be undercounted by it.
library;

import '../../models/bookmark.dart';
import '../../services/read_event_store.dart' show ReadEventEntry;

/// Local source display names.
const Map<String, String> kBuiltInSourceNames = {
  'local': 'Local source',
};

/// Human label for a [sourceId] in the "By source" breakdown.
///
/// Community sources are identified by `mihon_<numeric id>`, which is
/// meaningless to a reader. [resolved] carries the `id -> display name`
/// pairs looked up from installed extensions and registered catalog
/// sources. An id that can no longer be resolved (the extension was
/// uninstalled) degrades to `Community source`, never to the raw id.
String sourceDisplayName(
  String sourceId, {
  Map<String, String> resolved = const {},
}) {
  if (sourceId.isEmpty) return 'Unknown';
  final builtIn = kBuiltInSourceNames[sourceId];
  if (builtIn != null) return builtIn;
  final name = resolved[sourceId]?.trim();
  if (name != null && name.isNotEmpty) return name;
  if (sourceId.startsWith('mihon_')) return 'Community source';
  return sourceId;
}

/// Date helpers use a local calendar day: streaks and grid cells are
/// about sitting down to read, not UTC midnights.
DateTime _dayOf(DateTime t) => DateTime(t.year, t.month, t.day);

/// Calendar-day arithmetic avoids DST 23h/25h shifts that turn midnight
/// into 01:00 or 23:00 when using `Duration(days:)`.
DateTime _addDays(DateTime d, int days) => DateTime(d.year, d.month, d.day + days);

int _daysBetween(DateTime a, DateTime b) =>
    DateTime.utc(b.year, b.month, b.day)
        .difference(DateTime.utc(a.year, a.month, a.day))
        .inDays;

DateTime _startOfWeek(DateTime day) {
  // Sunday-start weeks (GitHub style). Dart weekday: Mon 1 .. Sun 7.
  final offset = day.weekday % 7;
  return _addDays(day, -offset);
}

const _monthAbbrs = [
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

String _monthAbbr(DateTime d) => _monthAbbrs[d.month - 1];

class ReadingStats {
  const ReadingStats({
    this.year,
    required this.chaptersRead,
    required this.titlesSaved,
    required this.titlesInProgress,
    this.titlesRead = 0,
    this.activeDays = 0,
    required this.last30Days,
    required this.bestDayChapters,
    required this.currentStreak,
    required this.longestStreak,
    required this.topTitles,
    required this.bySource,
    required this.byStatus,
    this.recordedDurationMs = 0,
  });

  /// Calendar year represented by these stats, or null for Overall (all time).
  final int? year;
  final int chaptersRead;
  final int titlesSaved;
  final int titlesInProgress;
  final int recordedDurationMs;

  /// Distinct titles with at least one chapter completed in this scope.
  final int titlesRead;

  /// Distinct calendar days with at least one chapter completed in this scope.
  final int activeDays;
  final int last30Days;
  final int bestDayChapters;

  /// Consecutive calendar days with at least one completed chapter,
  /// counting today (or yesterday, so a morning-after streak survives
  /// until bedtime). Always 0 for completed past years.
  final int currentStreak;
  final int longestStreak;

  /// (title, chapters read) pairs, most-read first.
  final List<(String, int)> topTitles;

  /// Chapters read per sourceId ('' for legacy/unknown).
  final Map<String, int> bySource;

  /// Chapters read per status name ('' = unset), from the same tier
  /// union as the totals.
  final Map<String, int> byStatus;

  bool get isYearly => year != null;
}

/// Distinct calendar years present in [events] (up to [now]'s year), always
/// including the current calendar year so the stats screen resets cleanly on
/// Jan 1. Returned newest-first (e.g. `[2026, 2025]`).
List<int> availableStatsYears(
  List<ReadEventEntry> events, {
  DateTime? now,
}) {
  final nowResolved = now ?? DateTime.now();
  final years = <int>{nowResolved.year};
  for (final e in events) {
    if (e.timestamp.isAfter(nowResolved)) continue;
    years.add(e.timestamp.toLocal().year);
  }
  final sorted = years.toList()..sort((a, b) => b.compareTo(a));
  return sorted;
}

/// Aggregates totals for either Overall ([year] == null) or a specific
/// calendar [year] (Jan 1 .. Dec 31).
///
/// - Overall (`year == null`): totals, top titles, and breakdowns aggregate
///   over BOTH bookmark tiers (saved + device-local, saved winning) so
///   undated pre-stats history is never lost.
/// - Yearly (`year != null`): every metric resets cleanly to [year], derived
///   strictly from [events] completed in that calendar year and joined with
///   bookmarks for display titles, sources, and statuses.
ReadingStats buildReadingStats({
  required List<Bookmark> saved,
  required List<Bookmark> local,
  required List<ReadEventEntry> events,
  int? year,
  DateTime? now,
}) {
  final nowResolved = now ?? DateTime.now();
  final merged = <String, Bookmark>{
    for (final b in local) b.key: b,
    for (final b in saved) b.key: b,
  };
  final rows = merged.values.toList();

  var chaptersRead = 0;
  var titlesRead = 0;
  final perTitle = <String, int>{};
  final bySource = <String, int>{};
  final byStatus = <String, int>{};

  final scopedEvents = <ReadEventEntry>[
    for (final e in events)
      if (!e.timestamp.isAfter(nowResolved) &&
          (year == null || e.timestamp.toLocal().year == year))
        e,
  ];

  if (year == null) {
    for (final b in rows) {
      final count = b.completedChapterIds.length;
      if (count == 0) continue;
      chaptersRead += count;
      titlesRead++;
      perTitle[b.title] = (perTitle[b.title] ?? 0) + count;
      final source = b.sourceId.isEmpty ? '' : b.sourceId;
      bySource[source] = (bySource[source] ?? 0) + count;
      final status = b.status.isEmpty ? '' : b.status;
      byStatus[status] = (byStatus[status] ?? 0) + count;
    }
  } else {
    final seenKeys = <String>{};
    for (final e in scopedEvents) {
      chaptersRead++;
      seenKeys.add(e.bookmarkKey);
      final b = merged[e.bookmarkKey];
      final title = (b != null && b.title.isNotEmpty)
          ? b.title
          : _fallbackTitle(e.bookmarkKey);
      perTitle[title] = (perTitle[title] ?? 0) + 1;
      final source = (b != null && b.sourceId.isNotEmpty) ? b.sourceId : '';
      bySource[source] = (bySource[source] ?? 0) + 1;
      final status = (b != null && b.status.isNotEmpty) ? b.status : '';
      byStatus[status] = (byStatus[status] ?? 0) + 1;
    }
    titlesRead = seenKeys.length;
  }

  // Time-based views: event log only. A chapter counts once per day it
  // was completed on; the store already deduped by key+chapterId.
  final perDay = <DateTime, int>{};
  for (final e in scopedEvents) {
    final day = _dayOf(e.timestamp.toLocal());
    perDay[day] = (perDay[day] ?? 0) + 1;
  }

  final isPastYear = year != null && year != nowResolved.year;
  var last30Days = 0;
  var bestDayChapters = 0;
  perDay.forEach((day, count) {
    if (!isPastYear && _daysBetween(day, nowResolved) < 30) {
      last30Days += count;
    }
    if (count > bestDayChapters) bestDayChapters = count;
  });

  // Streaks over consecutive calendar days.
  int streakFrom(DateTime anchor) {
    var day = anchor;
    var streak = 0;
    while (perDay.containsKey(day)) {
      streak++;
      day = _addDays(day, -1);
    }
    return streak;
  }

  final today = _dayOf(nowResolved);
  final yesterday = _addDays(today, -1);
  final currentStreak = isPastYear
      ? 0
      : (perDay.containsKey(today)
          ? streakFrom(today)
          : (perDay.containsKey(yesterday) ? streakFrom(yesterday) : 0));

  var longestStreak = 0;
  for (final day in perDay.keys) {
    // streakFrom walks BACKWARD, so anchor at run ENDS: a day whose
    // next day carries no events. Anchoring at run starts would count
    // only the single anchor day.
    if (perDay.containsKey(_addDays(day, 1))) continue;
    final run = streakFrom(day);
    if (run > longestStreak) longestStreak = run;
  }

  final top = perTitle.entries.toList()
    ..sort((a, b) {
      final byCount = b.value.compareTo(a.value);
      if (byCount != 0) return byCount;
      return a.key.toLowerCase().compareTo(b.key.toLowerCase());
    });

  return ReadingStats(
    year: year,
    chaptersRead: chaptersRead,
    titlesSaved: saved.length,
    titlesInProgress: rows.where((b) => b.hasProgress).length,
    titlesRead: titlesRead,
    activeDays: perDay.length,
    last30Days: last30Days,
    bestDayChapters: bestDayChapters,
    currentStreak: currentStreak,
    longestStreak: longestStreak,
    topTitles: [
      for (final e in top.take(5)) (e.key, e.value),
    ],
    bySource: bySource,
    byStatus: byStatus,
  );
}

String _fallbackTitle(String key) {
  var s = key;
  if (s.startsWith('mkak')) {
    s = s.substring(4);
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

/// One calendar day inside the activity grid.
class ActivityDay {
  const ActivityDay({
    required this.date,
    required this.count,
    required this.isPlaceholder,
  });

  /// The calendar date (local, midnight).
  final DateTime date;

  /// Chapters completed on [date] (0 if none or placeholder).
  final int count;

  /// True for the future cells after today - they render as blank
  /// placeholders, exactly like GitHub's upcoming days in the current
  /// week, and are never counted.
  final bool isPlaceholder;
}

/// One Sunday-started week column in the GitHub-style grid.
class ActivityWeek {
  const ActivityWeek({
    required this.start,
    required this.days,
    this.monthLabel,
    this.isCurrentMonth = false,
  });

  /// Sunday midnight starting this column.
  final DateTime start;

  /// 7 days, Sunday .. Saturday, top to bottom.
  final List<ActivityDay> days;

  /// Abbreviated month to paint above this column (e.g. "Aug"), or
  /// null when this week carries no label.
  ///
  /// Labeled when the week's first day is the very first column OR
  /// when the week contains the 1st of a month - the smallest
  /// unambiguous rule that keeps the header readable on 12 columns.
  final String? monthLabel;

  /// True when [monthLabel]'s month is the current month.
  final bool isCurrentMonth;
}

/// GitHub-style year grid: weeks covering the calendar year of [now],
/// Jan -> Dec left to right. Used for the full-year heatmap (like the
/// reference image); weekdays stay fixed while months + grid scroll.
List<ActivityWeek> activityWeeksForYear(
  List<ReadEventEntry> events, {
  int? year,
  DateTime? now,
}) {
  final nowResolved = now ?? DateTime.now();
  final y = year ?? nowResolved.year;
  final jan1 = _dayOf(DateTime(y, 1, 1));
  final dec31 = _dayOf(DateTime(y, 12, 31));
  final firstWeekStart = _startOfWeek(jan1);
  final lastWeekStart = _startOfWeek(dec31);
  final weeks = _daysBetween(firstWeekStart, lastWeekStart) ~/ 7 + 1;
  // Reuse the generic builder but only label months within the target year.
  return activityWeeks(events, weeks: weeks, now: nowResolved, firstWeekStart: firstWeekStart, labelYear: y);
}

/// GitHub-style calendar grid: [weeks] Sunday-started columns ending
/// with the week that contains today, oldest left, newest right.
/// Inside each column days flow top (Sunday) -> bottom (Saturday).
///
/// Counts come from [events]; future days after today are emitted as
/// zero-count placeholders.
List<ActivityWeek> activityWeeks(
  List<ReadEventEntry> events, {
  int weeks = 12,
  DateTime? now,
  DateTime? firstWeekStart,
  int? labelYear,
}) {
  assert(weeks > 0);
  final nowResolved = now ?? DateTime.now();
  final today = _dayOf(nowResolved);
  final resolvedFirstWeekStart = firstWeekStart ??
      _addDays(_startOfWeek(today), -(weeks - 1) * 7);
  final firstWeekStartResolved = resolvedFirstWeekStart;

  final perDay = <DateTime, int>{};
  for (final e in events) {
    if (e.timestamp.isAfter(nowResolved)) continue;
    final day = _dayOf(e.timestamp.toLocal());
    perDay[day] = (perDay[day] ?? 0) + 1;
  }

  final result = <ActivityWeek>[];
  for (var w = 0; w < weeks; w++) {
    final weekStart = _addDays(firstWeekStartResolved, w * 7);

    // Month label: search the week for a 1st; if none and w==0, fall back
    // to the week's starting month. When labelYear is set (year view) only
    // 1sts within that year are considered, so Dec 28->Jan 3's Jan is ignored.
    String? label;
    bool isCurrent = false;
    for (var d = 0; d < 7; d++) {
      final date = _addDays(weekStart, d);
      if (date.day == 1) {
        if (labelYear != null && date.year != labelYear) continue;
        label = _monthAbbr(date);
        isCurrent = date.month == today.month && date.year == today.year;
        break;
      }
    }
    if (label == null && w == 0) {
      label = _monthAbbr(weekStart);
      isCurrent = weekStart.month == today.month && weekStart.year == today.year;
      // For a year view, a Dec-start week should show Jan instead, but Jan
      // was already found above; this fallback only fires for sliding windows
      // like Jun 14 whose week holds no 1st — keep its Jun label.
      if (labelYear != null && weekStart.year != labelYear) {
        // Year view's first week is Dec 28 2025 for 2026 — it does contain
        // Jan 1, so we never hit this branch; this is defensive.
        label = null;
        isCurrent = false;
      }
    }

    final days = <ActivityDay>[];
    for (var d = 0; d < 7; d++) {
      final date = _addDays(weekStart, d);
      final isOutsideYear = labelYear != null && date.year != labelYear;
      final isPlaceholder = date.isAfter(today) || isOutsideYear;
      final count = isPlaceholder ? 0 : (perDay[date] ?? 0);
      days.add(ActivityDay(
        date: date,
        count: count,
        isPlaceholder: isPlaceholder,
      ));
    }

    result.add(ActivityWeek(
      start: weekStart,
      days: days,
      monthLabel: label,
      isCurrentMonth: isCurrent,
    ));
  }
  return result;
}

/// Grid data for the activity strip: [columns] days ending today,
/// oldest first, each cell counting that day's completed chapters.
///
/// Kept for backward compatibility - new code should prefer
/// [activityWeeks], which aligns to calendar weeks and carries month
/// anchors and weekday rows.
List<int> activityCells(List<ReadEventEntry> events,
    {int columns = 84, DateTime? now}) {
  final nowResolved = now ?? DateTime.now();
  final today = _dayOf(nowResolved);
  final cells = List<int>.filled(columns, 0);
  final perDay = <DateTime, int>{};
  for (final e in events) {
    if (e.timestamp.isAfter(nowResolved)) continue;
    final day = _dayOf(e.timestamp.toLocal());
    perDay[day] = (perDay[day] ?? 0) + 1;
  }
  for (var i = 0; i < columns; i++) {
    final day = _addDays(today, -(columns - 1 - i));
    cells[i] = perDay[day] ?? 0;
  }
  return cells;
}

/// Returns real recorded reading duration when available, falling back to the
/// 2.5 minutes/chapter estimate for pre-history chapters.
Duration resolveReadingDuration({
  required int chaptersRead,
  required int recordedDurationMs,
}) {
  if (recordedDurationMs > 0) {
    return Duration(milliseconds: recordedDurationMs);
  }
  return Duration(milliseconds: (chaptersRead * 150000).round());
}
