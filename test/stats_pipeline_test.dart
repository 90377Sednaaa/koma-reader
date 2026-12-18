import 'package:flutter_test/flutter_test.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/screens/stats/stats_pipeline.dart';
import 'package:koma/services/read_event_store.dart';

Bookmark _row(String key, String title,
        {List<String> completed = const [],
        String status = '',
        String sourceId = '',
        bool progress = false}) =>
    Bookmark(
      key: key,
      title: title,
      completedChapterIds: completed,
      status: status,
      sourceId: sourceId,
      lastChapterId: progress ? 'c1' : '',
    );

ReadEventEntry _e(int daysAgo, {String key = 'mdA', int hour = 12}) =>
    ReadEventEntry(
      timestamp:
          DateTime(2026, 8, 31).subtract(Duration(days: daysAgo)).add(
                Duration(hours: hour),
              ),
      bookmarkKey: key,
      chapterId: 'c$daysAgo',
    );

void main() {
  group('sourceDisplayName', () {
    test('keeps the friendly built-in labels', () {
      expect(sourceDisplayName('local'), 'Local source');
      expect(sourceDisplayName(''), 'Unknown');
    });

    test('resolves a community id to its real source name', () {
      expect(
        sourceDisplayName(
          'mihon_8123456',
          resolved: const {'mihon_8123456': 'Asura Scans'},
        ),
        'Asura Scans',
      );
    });

    test('never exposes a raw mihon id when it cannot be resolved', () {
      expect(sourceDisplayName('mihon_8123456'), 'Community source');
      expect(sourceDisplayName('mihon_8123456'), isNot(contains('8123456')));
    });
  });

  final now = DateTime(2026, 8, 31, 20);

  test('totals count chapters across both tiers with saved winning',
      () {
    final saved = [
      _row('mdA', 'Berserk', completed: ['c1', 'c2'], sourceId: 'source_alpha'),
      _row('mdB', 'One Piece', completed: List.generate(10, (i) => 'c$i'),
          status: 'reading', sourceId: 'source_beta'),
    ];
    // mdA also exists as a device-local row with a DIFFERENT list - the
    // saved row must win so its chapters count exactly once.
    final local = [
      _row('mdA', 'Berserk', completed: ['c1', 'c2', 'c9']),
      _row('wcC', 'Soloist', completed: ['x1'], sourceId: 'source_gamma'),
    ];

    final stats = buildReadingStats(
        saved: saved, local: local, events: const [], now: now);

    expect(stats.chaptersRead, 13); // 2 + 10 + 1, mdA never double-counted.
    expect(stats.titlesSaved, 2);
    expect(stats.titlesInProgress, 0);
    expect(stats.topTitles.first, ('One Piece', 10));
    expect(stats.bySource['source_beta'], 10);
    expect(stats.bySource['source_alpha'], 2);
    expect(stats.bySource['source_gamma'], 1);
    expect(stats.byStatus['reading'], 10);
    expect(stats.byStatus[''], 3);
  });

  test('in-progress counts titles with reading position', () {
    final saved = [
      _row('mdA', 'Berserk', completed: ['c1'], progress: true),
      _row('mdB', 'One Piece', completed: ['c1']),
    ];
    final stats = buildReadingStats(
        saved: saved, local: const [], events: const [], now: now);
    expect(stats.titlesInProgress, 1);
  });

  test('streaks and 30-day window come from the event log', () {
    // Today, yesterday, the day before, plus a 5-day run 10 days ago.
    final events = [
      _e(0),
      _e(1),
      _e(2),
      _e(10), _e(11), _e(12), _e(13), _e(14),
    ];
    final stats = buildReadingStats(
        saved: const [], local: const [], events: events, now: now);

    expect(stats.currentStreak, 3);
    expect(stats.longestStreak, 5);
    expect(stats.last30Days, 8);
    expect(stats.bestDayChapters, 1);
  });

  test('current streak survives until the day after', () {
    // Nothing today; yesterday and the day before had chapters.
    final stats = buildReadingStats(
        saved: const [],
        local: const [],
        events: [_e(1), _e(2)],
        now: now);
    expect(stats.currentStreak, 2);
  });

  test('a broken streak reports zero', () {
    final stats = buildReadingStats(
        saved: const [],
        local: const [],
        events: [_e(2), _e(5)],
        now: now);
    expect(stats.currentStreak, 0);
    expect(stats.longestStreak, 1);
  });

  test('multiple events on one day count as one cell each', () {
    final events = [_e(0), _e(0, key: 'mdB'), _e(0, key: 'mdC', hour: 9)];
    final stats = buildReadingStats(
        saved: const [], local: const [], events: events, now: now);
    expect(stats.bestDayChapters, 3);
    expect(stats.currentStreak, 1);
  });

  test('events older than 30 days leave the window but keep the grid',
      () {
    final events = [_e(0), _e(45)];
    final stats = buildReadingStats(
        saved: const [], local: const [], events: events, now: now);
    expect(stats.last30Days, 1);
    expect(stats.longestStreak, 1);
  });

  test('future events never count', () {
    final events = [
      _e(0),
      ReadEventEntry(
        timestamp: now.add(const Duration(days: 1)),
        bookmarkKey: 'mdA',
        chapterId: 'cz',
      ),
    ];
    final stats = buildReadingStats(
        saved: const [], local: const [], events: events, now: now);
    expect(stats.last30Days, 1);
  });

  test('activityCells lays out oldest-first columns ending today', () {
    final cells = activityCells(
      [_e(0), _e(0, key: 'mdB'), _e(6)],
      columns: 7,
      now: now,
    );
    expect(cells, hasLength(7));
    expect(cells.last, 2); // today: two chapters.
    expect(cells.first, 1); // 6 days ago: one event, oldest cell.
    // A no-events day renders an empty cell, not a hole.
    expect(cells[3], 0);
  });

  test('empty inputs yield a zeroed, non-null stats object', () {
    final stats = buildReadingStats(
        saved: const [], local: const [], events: const [], now: now);
    expect(stats.chaptersRead, 0);
    expect(stats.currentStreak, 0);
    expect(stats.longestStreak, 0);
    expect(stats.topTitles, isEmpty);
    expect(stats.bySource, isEmpty);
  });

  test('activityWeeks aligns to Sunday-started calendar weeks oldest-left', () {
    // Aug 31 2026 is a Monday; the grid must start on a Sunday.
    final weeks = activityWeeks(const [], weeks: 12, now: now);
    expect(weeks, hasLength(12));
    expect(weeks.first.start.weekday, DateTime.sunday);
    expect(weeks.last.start.weekday, DateTime.sunday);
    // Oldest week is 11 weeks before the current week.
    expect(weeks.first.start, DateTime(2026, 6, 14));
    expect(weeks.last.start, DateTime(2026, 8, 30));
    // Inside the last week, today (Mon Aug 31) is the second row.
    expect(weeks.last.days[0].date, DateTime(2026, 8, 30)); // Sunday
    expect(weeks.last.days[1].date, DateTime(2026, 8, 31)); // Monday = today
    expect(weeks.last.days[1].isPlaceholder, isFalse);
    expect(weeks.last.days[6].date, DateTime(2026, 9, 5)); // Saturday
  });

  test('activityWeeks carries month anchors and marks the current month', () {
    final weeks = activityWeeks(const [], weeks: 12, now: now);
    // First column is always labeled.
    expect(weeks.first.monthLabel, 'Jun');
    // Week containing Jul 1 (Sun Jun 28 - Sat Jul 4) is labeled Jul.
    expect(weeks[2].monthLabel, 'Jul');
    // Week containing Aug 1 (Sun Jul 26 - Sat Aug 1) is labeled Aug.
    expect(weeks[6].monthLabel, 'Aug');
    expect(weeks[6].isCurrentMonth, isTrue); // Aug is the current month
    // Week containing Sep 1 (Sun Aug 30 - Sat Sep 5) is labeled Sep, not current.
    expect(weeks[11].monthLabel, 'Sep');
    expect(weeks[11].isCurrentMonth, isFalse);
    // Weeks without a 1st are unlabeled.
    expect(weeks[1].monthLabel, isNull);
  });

  test('activityWeeks counts chapters per weekday and blanks future days', () {
    final weeks = activityWeeks(
      [_e(0), _e(0, key: 'mdB'), _e(6)],
      weeks: 1,
      now: now,
    );
    // weeks=1 means only the current week Sun Aug 30 - Sat Sep 5.
    expect(weeks, hasLength(1));
    final w = weeks.single;
    // Monday Aug 31 had two chapters, Tuesday Aug 25 is not in this week.
    // In this single-week window only today and future matter.
    expect(w.days[1].count, 2); // Monday
    expect(w.days[0].count, 0); // Sunday no events
    // Future days Tue-Sat must be placeholders with zero counts even if an
    // event timestamp landed there (future events are ignored globally).
    for (var i = 2; i < 7; i++) {
      expect(w.days[i].isPlaceholder, isTrue);
      expect(w.days[i].count, 0);
    }
  });

  test('activityWeeks counts across weeks correctly', () {
    // With two weeks, an event 6 days ago (Tue Aug 25) falls in the
    // previous week's Tuesday row, while today's two events stay in the
    // current week's Monday row.
    final weeks = activityWeeks(
      [_e(0), _e(0, key: 'mdB'), _e(6)],
      weeks: 2,
      now: now,
    );
    expect(weeks, hasLength(2));
    // Previous week: Sun Aug 23 - Sat Aug 29, Tue Aug 25 is days[2].
    expect(weeks[0].days[2].date, DateTime(2026, 8, 25));
    expect(weeks[0].days[2].count, 1);
    // Current week: Mon Aug 31 is still days[1].
    expect(weeks[1].days[1].count, 2);
  });

  group('yearly vs overall stats scope', () {
    final eventsMultiYear = [
      ReadEventEntry(
        timestamp: DateTime(2025, 11, 10, 12),
        bookmarkKey: 'mdA',
        chapterId: 'y25-1',
      ),
      ReadEventEntry(
        timestamp: DateTime(2025, 11, 11, 12),
        bookmarkKey: 'mdA',
        chapterId: 'y25-2',
      ),
      ReadEventEntry(
        timestamp: DateTime(2026, 8, 30, 12),
        bookmarkKey: 'mdB',
        chapterId: 'y26-1',
      ),
      ReadEventEntry(
        timestamp: DateTime(2026, 8, 31, 12),
        bookmarkKey: 'mdB',
        chapterId: 'y26-2',
      ),
      ReadEventEntry(
        timestamp: DateTime(2026, 8, 31, 18),
        bookmarkKey: 'mdA',
        chapterId: 'y26-3',
      ),
    ];

    final saved = [
      _row('mdA', 'Berserk',
          completed: ['old1', 'old2', 'y25-1', 'y25-2', 'y26-3'],
          sourceId: 'source_alpha',
          status: 'reading'),
      _row('mdB', 'One Piece',
          completed: ['y26-1', 'y26-2'],
          sourceId: 'source_beta',
          status: 'completed'),
    ];

    test('availableStatsYears includes current year and event years descending',
        () {
      expect(
        availableStatsYears(eventsMultiYear, now: now),
        [2026, 2025],
      );
      expect(
        availableStatsYears(const [], now: DateTime(2027, 1, 1)),
        [2027],
      );
    });

    test('yearly scope isolates that calendar year and resets cleanly on a new year',
        () {
      final stats2026 = buildReadingStats(
        saved: saved,
        local: const [],
        events: eventsMultiYear,
        year: 2026,
        now: now,
      );
      expect(stats2026.year, 2026);
      expect(stats2026.chaptersRead, 3);
      expect(stats2026.titlesRead, 2);
      expect(stats2026.activeDays, 2);
      expect(stats2026.currentStreak, 2);
      expect(stats2026.longestStreak, 2);
      expect(stats2026.bestDayChapters, 2);
      expect(stats2026.last30Days, 3);
      expect(stats2026.topTitles, [('One Piece', 2), ('Berserk', 1)]);
      expect(stats2026.bySource, {'source_beta': 2, 'source_alpha': 1});
      expect(stats2026.byStatus, {'completed': 2, 'reading': 1});

      final stats2025 = buildReadingStats(
        saved: saved,
        local: const [],
        events: eventsMultiYear,
        year: 2025,
        now: now,
      );
      expect(stats2025.chaptersRead, 2);
      expect(stats2025.titlesRead, 1);
      expect(stats2025.activeDays, 2);
      expect(stats2025.longestStreak, 2);
      expect(stats2025.currentStreak, 0,
          reason: 'a completed past year has no active current streak');
      expect(stats2025.last30Days, 0);
      expect(stats2025.topTitles, [('Berserk', 2)]);

      // Brand-new year with zero events resets cleanly to 0.
      final stats2027 = buildReadingStats(
        saved: saved,
        local: const [],
        events: eventsMultiYear,
        year: 2027,
        now: DateTime(2027, 1, 2),
      );
      expect(stats2027.chaptersRead, 0);
      expect(stats2027.titlesRead, 0);
      expect(stats2027.activeDays, 0);
      expect(stats2027.topTitles, isEmpty);
      expect(stats2027.bySource, isEmpty);
    });

    test('overall scope (year: null) preserves undated pre-stats bookmark totals',
        () {
      final overall = buildReadingStats(
        saved: saved,
        local: const [],
        events: eventsMultiYear,
        year: null,
        now: now,
      );
      expect(overall.year, isNull);
      expect(overall.chaptersRead, 7); // includes old1, old2
      expect(overall.titlesRead, 2);
      expect(overall.activeDays, 4);
    });

    test('activityWeeksForYear keeps every cell at local midnight and matches UTC events', () {
      // Midnight UTC converts consistently via .toLocal() in both
      // buildReadingStats and activityWeeks/activityCells.
      final localSample = DateTime(2026, 6, 15, 14, 30);
      final utcEvent = ReadEventEntry(
        timestamp: localSample.toUtc(),
        bookmarkKey: 'k1',
        chapterId: 'ch_utc',
      );
      final weeks = activityWeeksForYear(
        [utcEvent],
        year: 2026,
        now: DateTime(2026, 6, 16, 12),
      );
      for (final w in weeks) {
        expect(w.start.hour, 0);
        expect(w.start.minute, 0);
        for (final d in w.days) {
          expect(d.date.hour, 0);
          expect(d.date.minute, 0);
        }
      }
      final hit = weeks
          .expand((w) => w.days)
          .singleWhere((d) =>
              d.date.year == localSample.year &&
              d.date.month == localSample.month &&
              d.date.day == localSample.day);
      expect(hit.count, 1);
    });
  });
}
