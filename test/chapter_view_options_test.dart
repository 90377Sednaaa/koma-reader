import 'package:koma/models/chapter.dart';
import 'package:koma/models/chapter_view_options.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('uniqueChapterTitle', () {
    test('keeps a title the source made up', () {
      expect(
        uniqueChapterTitle(const Chapter(
          id: 'c1',
          number: 50,
          title: 'The Final Battle',
        )),
        'The Final Battle',
      );
    });

    test('drops a title that only repeats the number', () {
      expect(
        uniqueChapterTitle(
            const Chapter(id: 'c1', number: 1, title: 'Chapter 1')),
        isNull,
      );
    });

    test('does not split a decimal chapter number into its fraction', () {
      // "Ch. 12.1" used to yield the title "1" because the regex handed
      // the decimal point to the separator class.
      expect(
        uniqueChapterTitle(
            const Chapter(id: 'c1', number: 12.1, title: 'Ch. 12.1')),
        isNull,
      );
      expect(
        uniqueChapterTitle(
            const Chapter(id: 'c2', number: 12.2, title: 'Ch. 12.2')),
        isNull,
      );
      expect(
        uniqueChapterTitle(
            const Chapter(id: 'c3', number: 123.5, title: 'Ch. 123.5')),
        isNull,
      );
    });

    test('does not treat a bare number suffix as a title', () {
      expect(
        uniqueChapterTitle(const Chapter(
          id: 'c1',
          number: 12.2,
          title: 'Ch. 12.2 - 2',
        )),
        isNull,
      );
    });

    test('strips a real prefix', () {
      expect(
        uniqueChapterTitle(const Chapter(
          id: 'c1',
          number: 12,
          title: 'Chapter 12 - The Fight',
        )),
        'The Fight',
      );
      expect(
        uniqueChapterTitle(
            const Chapter(id: 'c2', number: 12, title: 'Ch. 12: The Fight')),
        'The Fight',
      );
      expect(
        uniqueChapterTitle(const Chapter(
          id: 'c3',
          number: 12,
          title: 'Ch. 12. The Fight',
        )),
        'The Fight',
      );
    });

    test('drops a full-word title that repeats a decimal number', () {
      expect(
        uniqueChapterTitle(
            const Chapter(id: 'c1', number: 12.2, title: 'Chapter 12.2')),
        isNull,
      );
    });

    test('returns null when there is no title at all', () {
      expect(
        uniqueChapterTitle(const Chapter(id: 'c1', number: 12)),
        isNull,
      );
    });
  });

  group('chapterRowLabel', () {
    test('source title mode appends the source title', () {
      expect(
        chapterRowLabel(
          const Chapter(id: 'c1', number: 50, title: 'The Final Battle'),
          ChapterDisplayMode.sourceTitle,
        ),
        'Ch. 50 - The Final Battle',
      );
    });

    test('source title mode stays bare when there is no real title', () {
      expect(
        chapterRowLabel(
          const Chapter(id: 'c1', number: 12.1, title: 'Ch. 12.1'),
          ChapterDisplayMode.sourceTitle,
        ),
        'Ch. 12.1',
      );
    });

    test('chapter number mode drops the source title', () {
      expect(
        chapterRowLabel(
          const Chapter(id: 'c1', number: 50, title: 'The Final Battle'),
          ChapterDisplayMode.chapterNumber,
        ),
        'Chapter 50',
      );
    });

    test('chapter number mode keeps a decimal number readable', () {
      expect(
        chapterRowLabel(
          const Chapter(id: 'c1', number: 12.5, title: 'Ch. 12.5'),
          ChapterDisplayMode.chapterNumber,
        ),
        'Chapter 12.5',
      );
    });

    test('chapter number mode falls back to the title for one-shots', () {
      expect(
        chapterRowLabel(
          const Chapter(id: 'c1', number: 0, title: 'One Shot'),
          ChapterDisplayMode.chapterNumber,
        ),
        'One Shot',
      );
    });
  });

  group('chapter origins', () {
    test('an official release carries the official origin', () {
      const chapter = Chapter(id: 'c1', number: 1, official: true);
      expect(chapterOriginKey(chapter), kOfficialOrigin);
      expect(chapterOriginLabel(chapter), 'Official');
    });

    test('a fan scanlation carries the unofficial origin', () {
      const chapter = Chapter(id: 'c1', number: 1, official: false);
      expect(chapterOriginKey(chapter), kUnofficialOrigin);
      expect(chapterOriginLabel(chapter), 'Unofficial');
    });

    test('a named group carries its own origin', () {
      const chapter = Chapter(id: 'c1', number: 1, scanlator: 'Asura');
      expect(chapterOriginKey(chapter), '${kGroupOriginPrefix}Asura');
      expect(chapterOriginLabel(chapter), 'Asura');
    });

    test('a release type spelled in scanlator folds into the canonical origin',
        () {
      for (final spelling in ['Official', 'official', ' OFFICIAL ']) {
        final chapter = Chapter(id: 'c1', number: 1, scanlator: spelling);
        expect(chapterOriginKey(chapter), kOfficialOrigin, reason: spelling);
        expect(chapterOriginLabel(chapter), 'Official', reason: spelling);
      }
      for (final spelling in ['Unofficial', 'unofficial', 'UNOFFICIAL']) {
        final chapter = Chapter(id: 'c2', number: 2, scanlator: spelling);
        expect(chapterOriginKey(chapter), kUnofficialOrigin, reason: spelling);
        expect(chapterOriginLabel(chapter), 'Unofficial', reason: spelling);
      }
    });

    test('the origin list never duplicates a release type', () {
      final keys = chapterOriginKeys([
        const Chapter(id: 'c1', number: 1, scanlator: 'Official'),
        const Chapter(id: 'c2', number: 2, scanlator: 'official'),
        const Chapter(id: 'c3', number: 3, scanlator: 'Unofficial'),
        const Chapter(id: 'c4', number: 4, scanlator: 'unofficial'),
      ]);
      expect(keys, [kOfficialOrigin, kUnofficialOrigin]);
    });

    test('group names dedupe case-insensitively', () {
      final keys = chapterOriginKeys([
        const Chapter(id: 'c1', number: 1, scanlator: 'Asura'),
        const Chapter(id: 'c2', number: 2, scanlator: 'ASURA'),
      ]);
      expect(keys, ['${kGroupOriginPrefix}Asura']);
    });

    test('chapterOriginIsOfficial classifies keys', () {
      expect(chapterOriginIsOfficial(kOfficialOrigin), isTrue);
      expect(chapterOriginIsOfficial(kUnofficialOrigin), isFalse);
      expect(chapterOriginIsOfficial('${kGroupOriginPrefix}Asura'), isNull);
      expect(chapterOriginIsOfficial(null), isNull);
    });

    test('a chapter the source does not classify has no origin', () {
      const chapter = Chapter(id: 'c1', number: 1);
      expect(chapterOriginKey(chapter), isNull);
      expect(chapterOriginLabel(chapter), isNull);
    });

    test('the origin list keeps official and unofficial first', () {
      final keys = chapterOriginKeys([
        const Chapter(id: 'c1', number: 1, scanlator: 'Asura'),
        const Chapter(id: 'c2', number: 2, official: false),
        const Chapter(id: 'c3', number: 3, official: true),
      ]);
      expect(keys, [
        kOfficialOrigin,
        kUnofficialOrigin,
        '${kGroupOriginPrefix}Asura',
      ]);
    });

    test('a hidden origin drops only its own chapters', () {
      const official = Chapter(id: 'c1', number: 1, official: true);
      const unofficial = Chapter(id: 'c2', number: 2, official: false);
      const unknown = Chapter(id: 'c3', number: 3);
      final hidden = {kUnofficialOrigin};

      expect(chapterPassesOriginFilter(official, hidden), isTrue);
      expect(chapterPassesOriginFilter(unofficial, hidden), isFalse);
      // A source that says nothing may not be filtered away.
      expect(chapterPassesOriginFilter(unknown, hidden), isTrue);
    });

    test('hiding a named group matches case-insensitively', () {
      const upper = Chapter(id: 'c1', number: 1, scanlator: 'Asura');
      const lower = Chapter(id: 'c2', number: 2, scanlator: 'asura');
      const caps = Chapter(id: 'c3', number: 3, scanlator: 'ASURA');
      const other = Chapter(id: 'c4', number: 4, scanlator: 'Reaper');
      final hidden = {'${kGroupOriginPrefix}Asura'};

      expect(chapterPassesOriginFilter(upper, hidden), isFalse);
      expect(chapterPassesOriginFilter(lower, hidden), isFalse);
      expect(chapterPassesOriginFilter(caps, hidden), isFalse);
      expect(chapterPassesOriginFilter(other, hidden), isTrue);
    });

    test('chapterOriginCounts tallies official, unofficial, and deduped groups',
        () {
      final counts = chapterOriginCounts(const [
        Chapter(id: 'c1', number: 1, official: true),
        Chapter(id: 'c2', number: 2, scanlator: 'official'),
        Chapter(id: 'c3', number: 3, official: false),
        Chapter(id: 'c4', number: 4, scanlator: 'Asura'),
        Chapter(id: 'c5', number: 5, scanlator: 'asura'),
        Chapter(id: 'c6', number: 6),
      ]);

      expect(counts, {
        kOfficialOrigin: 2,
        kUnofficialOrigin: 1,
        '${kGroupOriginPrefix}Asura': 2,
      });
    });

    test('filterChaptersForReading enforces origin and downloadedOnly only',
        () {
      const chapters = [
        Chapter(id: 'c1', number: 1, official: true),
        Chapter(id: 'c2', number: 1, official: false),
        Chapter(id: 'c3', number: 2, official: true),
        Chapter(id: 'c4', number: 2, official: false),
      ];

      final unofficialOnly = filterChaptersForReading(
        chapters,
        hiddenOrigins: const {kOfficialOrigin},
      );
      expect(unofficialOnly.map((c) => c.id), ['c2', 'c4']);

      final downloadedUnofficial = filterChaptersForReading(
        chapters,
        hiddenOrigins: const {kOfficialOrigin},
        downloadedOnly: true,
        isDownloaded: (c) => c.id == 'c1' || c.id == 'c4',
      );
      expect(downloadedUnofficial.map((c) => c.id), ['c4']);
    });

    test('filterChaptersForView composes unread, downloaded, and origin', () {
      const chapters = [
        Chapter(id: 'c1', number: 1, official: false),
        Chapter(id: 'c2', number: 2, official: false),
        Chapter(id: 'c3', number: 3, official: true),
      ];
      const options = ChapterViewOptions(
        unreadOnly: true,
        downloadedOnly: true,
        hiddenOrigins: {kOfficialOrigin},
      );

      final visible = filterChaptersForView(
        chapters,
        options,
        isRead: (c) => c.id == 'c1',
        isDownloaded: (c) => c.id != 'c3',
      );
      expect(visible.map((c) => c.id), ['c2']);
    });

    test('resolveFilteredResumeIndex matches chapter number across releases',
        () {
      const all = [
        Chapter(id: 'o1', number: 1, official: true),
        Chapter(id: 'u1', number: 1, official: false),
        Chapter(id: 'o2', number: 2, official: true),
        Chapter(id: 'u2', number: 2, official: false),
        Chapter(id: 'o3', number: 3, official: true),
        Chapter(id: 'u3', number: 3, official: false),
      ];
      final unofficial = [all[1], all[3], all[5]];

      // Last read was Ch. 2 Official (now hidden) -> lands on Ch. 2 Unofficial (index 1).
      expect(
        resolveFilteredResumeIndex(
          filteredChapters: unofficial,
          allChapters: all,
          pinnedChapterId: '',
          lastChapterId: 'o2',
          lastChapterIndex: 2,
        ),
        1,
      );

      // Exact ID match inside filtered list wins directly.
      expect(
        resolveFilteredResumeIndex(
          filteredChapters: unofficial,
          allChapters: all,
          pinnedChapterId: 'u3',
          pinnedChapterIndex: 5,
          lastChapterId: 'o2',
          lastChapterIndex: 2,
        ),
        2,
      );

      // No progress defaults to 0.
      expect(
        resolveFilteredResumeIndex(
          filteredChapters: unofficial,
          allChapters: all,
          pinnedChapterId: '',
          lastChapterId: '',
        ),
        0,
      );
    });

    test('describeOriginFilter returns human-readable summaries', () {
      expect(
        describeOriginFilter(
          originKeys: const [kOfficialOrigin, kUnofficialOrigin],
          hiddenOrigins: const {},
        ),
        'Showing official and unofficial releases',
      );
      expect(
        describeOriginFilter(
          originKeys: const [kOfficialOrigin, kUnofficialOrigin],
          hiddenOrigins: const {kOfficialOrigin},
        ),
        'Unofficial only',
      );
      expect(
        describeOriginFilter(
          originKeys: const [kOfficialOrigin, kUnofficialOrigin],
          hiddenOrigins: const {kOfficialOrigin, kUnofficialOrigin},
        ),
        'All origins hidden',
      );
      expect(
        describeOriginFilter(
          originKeys: const [
            kOfficialOrigin,
            kUnofficialOrigin,
            '${kGroupOriginPrefix}Asura',
          ],
          hiddenOrigins: const {},
        ),
        'Showing all scanlators',
      );
      expect(
        describeOriginFilter(
          originKeys: const [
            kOfficialOrigin,
            kUnofficialOrigin,
            '${kGroupOriginPrefix}Asura',
          ],
          hiddenOrigins: const {kOfficialOrigin},
        ),
        'Showing Unofficial & Asura',
      );
    });

    test('named-group-only sources do not inject phantom Official/Unofficial rows',
        () {
      const groups = [
        '${kGroupOriginPrefix}Asura Scans',
        '${kGroupOriginPrefix}Reaper Scans',
      ];
      expect(displayOriginKeys(originKeys: groups), groups);
      expect(
        describeOriginFilter(originKeys: groups, hiddenOrigins: const {}),
        'Showing all scanlators',
      );
      expect(
        describeOriginFilter(
          originKeys: groups,
          hiddenOrigins: const {'${kGroupOriginPrefix}Reaper Scans'},
        ),
        'Asura Scans only',
      );
      expect(
        describeOriginFilter(
          originKeys: groups,
          hiddenOrigins: const {
            '${kGroupOriginPrefix}Asura Scans',
            '${kGroupOriginPrefix}Reaper Scans',
          },
        ),
        'All origins hidden',
      );
    });

    test('empty originKeys reports no scanlator info and surfaces stale hidden keys',
        () {
      expect(displayOriginKeys(originKeys: const []), isEmpty);
      expect(
        describeOriginFilter(originKeys: const [], hiddenOrigins: const {}),
        'No scanlator info from this source',
      );
      expect(
        displayOriginKeys(
          originKeys: const [],
          hiddenOrigins: const {'${kGroupOriginPrefix}Old Group'},
        ),
        ['${kGroupOriginPrefix}Old Group'],
      );
    });

    test('chapterOriginKey collapses repeated internal whitespace', () {
      const a = Chapter(id: 'c1', number: 1, scanlator: 'Asura  Scans');
      const b = Chapter(id: 'c2', number: 2, scanlator: 'Asura Scans');
      expect(chapterOriginKey(a), '${kGroupOriginPrefix}Asura Scans');
      expect(chapterOriginKeys(const [a, b]), ['${kGroupOriginPrefix}Asura Scans']);
    });
  });

  group('ChapterViewOptions', () {
    test('round-trips through JSON', () {
      const options = ChapterViewOptions(
        ascending: true,
        unreadOnly: true,
        downloadedOnly: true,
        displayMode: ChapterDisplayMode.chapterNumber,
        hiddenOrigins: {kUnofficialOrigin},
      );

      final restored = ChapterViewOptions.fromJson(options.toJson());

      expect(restored, options);
      expect(restored.displayMode, ChapterDisplayMode.chapterNumber);
      expect(restored.hiddenOrigins, {kUnofficialOrigin});
    });

    test('falls back to the defaults on a corrupt payload', () {
      final restored = ChapterViewOptions.fromJson({
        'displayMode': 'nonsense',
        'hiddenOrigins': 'not-a-list',
      });

      expect(restored.displayMode, ChapterDisplayMode.sourceTitle);
      expect(restored.hiddenOrigins, isEmpty);
      expect(restored.ascending, isFalse);
    });

    test('copyWith keeps the untouched fields', () {
      const options = ChapterViewOptions(
        ascending: true,
        displayMode: ChapterDisplayMode.chapterNumber,
      );

      final next = options.copyWith(unreadOnly: true);

      expect(next.ascending, isTrue);
      expect(next.displayMode, ChapterDisplayMode.chapterNumber);
      expect(next.unreadOnly, isTrue);
      expect(next, isNot(options));
    });
  });
}
