import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/services/read_event_store.dart';
import 'package:koma/screens/unfold/unfold_models.dart';
import 'package:koma/screens/unfold/unfold_pipeline.dart';

void main() {
  group('Koma Unfold Pipeline', () {
    final t1 = DateTime(2026, 10, 5, 23, 30); // 11:30 PM (late night)
    final t2 = DateTime(2026, 10, 5, 23, 45); // 11:45 PM
    final t3 = DateTime(2026, 10, 12, 14, 0); // afternoon
    final t4 = DateTime(2026, 9, 20, 10, 0); // September (out of October range)

    final events = [
      ReadEventEntry(timestamp: t1, bookmarkKey: 'title-a', chapterId: 'c1'),
      ReadEventEntry(timestamp: t2, bookmarkKey: 'title-a', chapterId: 'c2'),
      ReadEventEntry(timestamp: t3, bookmarkKey: 'title-b', chapterId: 'c1'),
      ReadEventEntry(timestamp: t4, bookmarkKey: 'title-c', chapterId: 'c1'),
    ];

    final bookmarks = {
      'title-a': Bookmark(
        key: 'title-a',
        title: 'Solo Leveling',
        coverUrl: 'https://example.com/solo.jpg',
        sourceId: 'source_alpha',
      ),
      'title-b': Bookmark(
        key: 'title-b',
        title: 'One Piece',
        coverUrl: 'https://example.com/op.jpg',
        sourceId: 'source_beta',
      ),
    };

    test(
        'buildKomaUnfold aggregates chapters, calculates top titles and sets Midnight Binger persona',
        () {
      final period = UnfoldPeriod.monthly(year: 2026, month: 10);
      final unfold = buildKomaUnfold(
        period: period,
        events: events,
        bookmarks: bookmarks,
      );

      expect(unfold.totalChapters, equals(3));
      expect(unfold.activeDays, equals(2));
      expect(unfold.topTitle.title, equals('Solo Leveling'));
      expect(unfold.topTitle.chaptersRead, equals(2));
      expect(unfold.top5.length, equals(2));
      expect(unfold.top5.first.title, equals('Solo Leveling'));
      expect(unfold.top5.last.title, equals('One Piece'));
      expect(unfold.persona.type, equals(PersonaType.midnightBinger));
      expect(unfold.peakDayChapters, equals(2));
      expect(unfold.longestStreak, equals(1));
      expect(unfold.uniqueSeriesRead, equals(2));
      expect(unfold.favoriteWeekday, equals('Monday'));
      expect(unfold.peakReadingWindow, equals('Late Night'));
      expect(unfold.peakMonth, isNull);
      expect(unfold.peakMonthChapters, equals(0));
      expect(unfold.proceduralSeed, isNotNull);
    });

    test(
        'buildKomaUnfold computes longestStreak, weekday, reading window, and yearly peakMonth',
        () {
      // 2026-03-07 is Saturday; consecutive 4-day streak Mar 7..10
      final yearlyEvents = [
        ReadEventEntry(
          timestamp: DateTime(2026, 3, 7, 19, 0), // Sat Evening
          bookmarkKey: 'a',
          chapterId: '1',
        ),
        ReadEventEntry(
          timestamp: DateTime(2026, 3, 7, 20, 0), // Sat Evening
          bookmarkKey: 'a',
          chapterId: '2',
        ),
        ReadEventEntry(
          timestamp: DateTime(2026, 3, 8, 19, 30), // Sun Evening
          bookmarkKey: 'b',
          chapterId: '1',
        ),
        ReadEventEntry(
          timestamp: DateTime(2026, 3, 9, 18, 0), // Mon Evening
          bookmarkKey: 'c',
          chapterId: '1',
        ),
        ReadEventEntry(
          timestamp: DateTime(2026, 3, 10, 9, 0), // Tue Morning
          bookmarkKey: 'a',
          chapterId: '3',
        ),
        // Separate 2-day streak in November (smaller than March's 5 chapters)
        ReadEventEntry(
          timestamp: DateTime(2026, 11, 14, 19, 0), // Sat Evening
          bookmarkKey: 'b',
          chapterId: '2',
        ),
        ReadEventEntry(
          timestamp: DateTime(2026, 11, 15, 19, 0), // Sun Evening
          bookmarkKey: 'b',
          chapterId: '3',
        ),
      ];

      final yearly = buildKomaUnfold(
        period: UnfoldPeriod.yearly(year: 2026),
        events: yearlyEvents,
        bookmarks: {},
      );

      expect(yearly.totalChapters, equals(7));
      expect(yearly.activeDays, equals(6));
      expect(yearly.longestStreak, equals(4));
      expect(yearly.uniqueSeriesRead, equals(3));
      expect(yearly.favoriteWeekday, equals('Saturday'));
      expect(yearly.peakReadingWindow, equals('Evening'));
      expect(yearly.peakMonth, equals('March'));
      expect(yearly.peakMonthChapters, equals(5));
    });

    test(
        'availableUnfoldPeriods extracts distinct historical months and active month',
        () {
      final periods = availableUnfoldPeriods(
        events: events,
        now: DateTime(2026, 10, 19),
      );

      expect(periods.any((p) => p.year == 2026 && p.month == 9), isTrue);
      expect(periods.any((p) => p.year == 2026 && p.month == 10), isTrue);
    });

    test('buildKomaUnfold detects newly started manga in period and ignores prior started', () {
      final septEvent = ReadEventEntry(
        timestamp: DateTime(2026, 9, 15),
        bookmarkKey: 'existing-title',
        chapterId: 'c1',
      );
      final octEventExisting = ReadEventEntry(
        timestamp: DateTime(2026, 10, 2),
        bookmarkKey: 'existing-title',
        chapterId: 'c2',
      );
      final octEventBrandNew = ReadEventEntry(
        timestamp: DateTime(2026, 10, 8),
        bookmarkKey: 'brand-new-title',
        chapterId: 'c1',
      );

      final allEvents = [septEvent, octEventExisting, octEventBrandNew];
      final bookMap = {
        'existing-title': Bookmark(
          key: 'existing-title',
          title: 'Naruto',
          coverUrl: 'https://example.com/naruto.jpg',
        ),
        'brand-new-title': Bookmark(
          key: 'brand-new-title',
          title: 'Dandadan',
          coverUrl: 'https://example.com/dandadan.jpg',
        ),
      };

      final octPeriod = UnfoldPeriod.monthly(year: 2026, month: 10);
      final unfold = buildKomaUnfold(
        period: octPeriod,
        events: allEvents,
        bookmarks: bookMap,
      );

      expect(unfold.newlyStarted.length, equals(1));
      expect(unfold.newlyStarted.first.title, equals('Dandadan'));
      expect(unfold.newlyStarted.first.key, equals('brand-new-title'));
      expect(unfold.newlyStarted.first.startedAt, equals(DateTime(2026, 10, 8)));
      expect(unfold.hasNewDiscoveries, isTrue);
    });

    test('buildKomaUnfold sanitizes missing bookmark slugs into readable titles', () {
      final octEvent = ReadEventEntry(
        timestamp: DateTime(2026, 10, 10),
        bookmarkKey: 'mkberserk-deluxe-edition',
        chapterId: 'c1',
      );

      final octPeriod = UnfoldPeriod.monthly(year: 2026, month: 10);
      final unfold = buildKomaUnfold(
        period: octPeriod,
        events: [octEvent],
        bookmarks: {}, // Empty bookmarks map
      );

      expect(unfold.topTitle.title, equals('Berserk Deluxe Edition'));
      expect(unfold.top5.first.title, equals('Berserk Deluxe Edition'));
      expect(unfold.topSeries.first.title, equals('Berserk Deluxe Edition'));
    });

    test('computeYearlyMilestones unlocks cumulative chapters, minutes, series, and streak badges with dates', () {
      final milestoneEvents = <ReadEventEntry>[];
      // 25 chapters across 5 distinct series over 7 consecutive days in March 2026
      int seq = 0;
      for (int day = 1; day <= 7; day++) {
        for (int c = 0; c < 4 && seq < 25; c++) {
          final seriesIdx = seq % 5;
          milestoneEvents.add(
            ReadEventEntry(
              timestamp: DateTime(2026, 3, day, 20, c),
              bookmarkKey: 'series-$seriesIdx',
              chapterId: 'ch-$seq',
            ),
          );
          seq++;
        }
      }
      // Out-of-year event must be ignored
      milestoneEvents.add(
        ReadEventEntry(
          timestamp: DateTime(2025, 12, 31, 23, 0),
          bookmarkKey: 'old-series',
          chapterId: 'old-1',
        ),
      );

      final milestones = computeYearlyMilestones(
        year: 2026,
        events: milestoneEvents,
      );

      expect(
        milestones.any((m) =>
            m.kind == UnfoldMilestoneKind.chapters && m.threshold == 25),
        isTrue,
      );
      expect(
        milestones.any(
            (m) => m.kind == UnfoldMilestoneKind.series && m.threshold == 5),
        isTrue,
      );
      expect(
        milestones.any(
            (m) => m.kind == UnfoldMilestoneKind.streak && m.threshold == 7),
        isTrue,
      );

      final streak = milestones.firstWhere(
          (m) => m.kind == UnfoldMilestoneKind.streak && m.threshold == 7);
      expect(streak.displayValue, equals('7d'));
      expect(streak.reachedAt.year, equals(2026));
      expect(streak.reachedAt.month, equals(3));
      expect(streak.reachedAt.day, equals(7));
    });

    test('multi-year streak carries over across calendar years to unlock 1y and 2y', () {
      // 730 consecutive days spanning 2025 (365 days) + 2026 (365 days)
      final events = <ReadEventEntry>[];
      var day = DateTime(2025, 1, 1, 19, 0);
      for (int i = 0; i < 730; i++) {
        events.add(
          ReadEventEntry(
            timestamp: day,
            bookmarkKey: 's1',
            chapterId: 'c-$i',
          ),
        );
        day = DateTime(day.year, day.month, day.day + 1, 19, 0);
      }

      final year2025 = computeYearlyMilestones(year: 2025, events: events);
      expect(
        year2025.any((m) =>
            m.kind == UnfoldMilestoneKind.streak &&
            m.threshold == 365 &&
            m.displayValue == '1y' &&
            m.label == 'Year Streak'),
        isTrue,
      );

      final year2026 = computeYearlyMilestones(year: 2026, events: events);
      expect(
        year2026.any((m) =>
            m.kind == UnfoldMilestoneKind.streak &&
            m.threshold == 730 &&
            m.displayValue == '2y' &&
            m.label == 'Year Streak'),
        isTrue,
      );
      // Catalog shows 3y (1095d) as the next locked streak target with 730 progress
      final catalog2026 =
          computeYearlyMilestoneCatalog(year: 2026, events: events);
      final nextStreak = catalog2026.firstWhere(
        (m) => m.kind == UnfoldMilestoneKind.streak && !m.unlocked,
      );
      expect(nextStreak.threshold, 1095);
      expect(nextStreak.displayValue, '3y');
      expect(nextStreak.currentProgress, 730);
    });

    test('availableUnfoldYears and availableMonthsForYear return expected ranges', () {
      final now = DateTime(2026, 11, 27);
      final yearEvents = [
        ReadEventEntry(
          timestamp: DateTime(2025, 6, 10),
          bookmarkKey: 'k1',
          chapterId: 'c1',
        ),
        ReadEventEntry(
          timestamp: DateTime(2026, 10, 5),
          bookmarkKey: 'k1',
          chapterId: 'c2',
        ),
      ];

      expect(
        availableUnfoldYears(events: yearEvents, now: now),
        equals([2026, 2025]),
      );
      expect(
        availableMonthsForYear(year: 2026, events: yearEvents, now: now),
        equals([1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11]),
      );
      expect(
        availableMonthsForYear(year: 2025, events: yearEvents, now: now).length,
        equals(12),
      );
    });

    test('isYearlyUnfoldAvailable hides current year until Dec 1 and shows past years', () {
      final nov30 = DateTime(2026, 11, 30, 23, 59);
      final dec1 = DateTime(2026, 12, 1, 0, 0);

      expect(isYearlyUnfoldAvailable(year: 2026, now: nov30), isFalse);
      expect(isYearlyUnfoldAvailable(year: 2025, now: nov30), isTrue);
      expect(isYearlyUnfoldAvailable(year: 2026, now: dec1), isTrue);
      expect(isYearlyUnfoldAvailable(year: 2027, now: dec1), isFalse);
    });

    test('milestone tiers assign 8 progressive prestige palettes up to Mythic Prismatic', () {
      final accents = <int>{};
      for (int i = 0; i < 8; i++) {
        final meta = milestoneTierMeta(i);
        accents.add(meta.accentHex);
        expect(meta.prismatic, i == 7);
      }
      expect(accents.length, 8);
      expect(milestoneTierMeta(12).prismatic, isTrue);

      expect(formatCompactMilestoneValue(25), '25');
      expect(formatCompactMilestoneValue(500), '500');
      expect(formatCompactMilestoneValue(1000), '1K');
      expect(formatCompactMilestoneValue(2500), '2.5K');
      expect(formatCompactMilestoneValue(10000), '10K');
      expect(formatCompactMilestoneValue(50000), '50K');
      expect(formatCompactMilestoneValue(100000), '100K');
    });
  });
}
