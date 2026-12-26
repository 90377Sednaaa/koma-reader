import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/migration_service.dart';
import 'package:koma/tracker/matching/match_engine.dart';

class _FakeSource extends ChapterSource {
  _FakeSource({
    required this.id,
    required this.name,
    this.searchResults = const [],
    this.searchHandler,
    this.fakeLastError,
  });

  @override
  final String id;
  @override
  final String name;
  final List<SourceEntry> searchResults;
  final Future<List<SourceEntry>> Function(String query)? searchHandler;
  String? fakeLastError;
  final List<String> queriedTerms = [];

  @override
  String? get lastError => fakeLastError;

  @override
  String get keyPrefix => id.substring(0, 2);

  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async {
    queriedTerms.add(query);
    if (searchHandler != null) return searchHandler!(query);
    return searchResults;
  }

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
}

void main() {
  group('MigrationService - buildSearchQueries', () {
    test('generates queries from title, altTitles, and shortSearchQuery token', () {
      final origin = const SourceEntry(
        sourceId: 'source_gamma',
        key: 'under-doctor.27779',
        title: "Doctor's Rebirth",
        coverUrl: '',
        altTitles: ['Doctor Player', 'Ui-sa Huan-saeng'],
      );

      final queries = buildSearchQueries(origin);
      expect(queries, contains("Doctor's Rebirth"));
      expect(queries, contains("Doctor Player"));
      expect(queries, contains("Ui-sa Huan-saeng"));
      // shortSearchQuery extracts the first valid token 'Doctor'
      expect(queries, contains("Doctor"));
    });

    test('adds a shortened query when the leading token is a source-side '
        'misspelling', () {
      const origin = SourceEntry(
        sourceId: 'source_alpha',
        key: '01KYA1SF6MQCRNC4E1E3K5J7YK',
        title: 'Deliheal Yondara Moto Doukyuusei ga Kita',
        coverUrl: '',
      );

      final queries = buildSearchQueries(origin);

      expect(queries, contains('Yondara Moto Doukyuusei ga Kita'));
    });

    test('strips subtitles before falling back to single-word query', () {
      const origin = SourceEntry(
        sourceId: 'source_alpha',
        key: 'solo-arise',
        title: 'Solo Leveling: Arise from the Shadow',
        coverUrl: '',
      );

      final queries = buildSearchQueries(origin);

      final strippedIdx = queries.indexOf('Solo Leveling');
      final singleWordIdx = queries.indexOf('Solo');
      expect(strippedIdx, greaterThan(0));
      expect(singleWordIdx, greaterThan(strippedIdx));
    });
  });

  group('MigrationService - findCandidates', () {
    test('ranks exact title match as Tier 2 and fuzzy match as Tier 3', () async {
      final origin = const SourceEntry(
        sourceId: 'source_gamma',
        key: 'attack-on-titan',
        title: 'Attack on Titan',
        coverUrl: '',
        altTitles: ['Shingeki no Kyojin'],
      );

      final fakeTarget = _FakeSource(
        id: 'source_alpha',
        name: 'SourceAlpha',
        searchResults: [
          const SourceEntry(
            sourceId: 'source_alpha',
            key: '01J76XY-UNRELATED',
            title: 'Titan Junior High',
            coverUrl: '',
          ),
          const SourceEntry(
            sourceId: 'source_alpha',
            key: '01J76XY-MATCH',
            title: 'Shingeki no Kyojin',
            coverUrl: '',
          ),
        ],
      );

      final candidates = await findCandidates(
        origin: origin,
        targetSource: fakeTarget,
      );

      expect(candidates, isNotEmpty);
      expect(candidates.first.entry.key, '01J76XY-MATCH');
      expect(candidates.first.tier, MatchTier.exactTitle);
    });

    test('ranks shared AniList ID as Tier 1 idLink', () async {
      final origin = const SourceEntry(
        sourceId: 'source_gamma',
        key: 'op-1',
        title: 'One Piece English',
        coverUrl: '',
        externalIds: {'al': '30013'},
      );

      final fakeTarget = _FakeSource(
        id: 'source_alpha',
        name: 'SourceAlpha',
        searchResults: [
          const SourceEntry(
            sourceId: 'source_alpha',
            key: '01J76XY-ONEPIECE',
            title: 'One Piece (Official)',
            coverUrl: '',
            externalIds: {'al': '30013'},
          ),
        ],
      );

      final candidates = await findCandidates(
        origin: origin,
        targetSource: fakeTarget,
      );

      expect(candidates.first.tier, MatchTier.idLink);
    });

    test('findCandidates resolves Romaji variant when English title has zero hits', () async {
      final origin = const SourceEntry(
        sourceId: 'source_alpha',
        key: 'attack-on-titan',
        title: 'Attack on Titan',
        coverUrl: '',
      );
      final fakeTarget = _FakeSource(
        id: 'source_gamma',
        name: 'SourceGamma',
        searchResults: [
          const SourceEntry(
            sourceId: 'source_gamma',
            key: 'shingeki-no-kyojin',
            title: 'Shingeki no Kyojin',
            altTitles: ['Attack on Titan'],
            coverUrl: '',
          ),
        ],
      );

      final candidates = await findCandidates(
        origin: origin,
        targetSource: fakeTarget,
        romajiFallback: 'Shingeki no Kyojin',
      );

      expect(candidates, isNotEmpty);
      expect(candidates.first.entry.title, 'Shingeki no Kyojin');
      expect(candidates.first.tier, MatchTier.exactTitle);
    });

    test('retries with Title Case when search returns empty for lowercase manualQuery', () async {
      const origin = SourceEntry(
        sourceId: 'source_alpha',
        key: 'wc-1',
        title: 'Some Long Title',
        coverUrl: '',
      );
      final fakeTarget = _FakeSource(
        id: 'mangafire',
        name: 'MangaFire',
        searchHandler: (query) async {
          if (query == 'Solo Leveling') {
            return const [
              SourceEntry(
                sourceId: 'mangafire',
                key: '/manga/solo-leveling',
                title: 'Solo Leveling',
                coverUrl: '',
              ),
            ];
          }
          return const [];
        },
      );

      final candidates = await findCandidates(
        origin: origin,
        targetSource: fakeTarget,
        manualQuery: 'solo leveling',
      );

      expect(fakeTarget.queriedTerms, ['solo leveling', 'Solo Leveling']);
      expect(candidates.single.entry.title, 'Solo Leveling');
    });

    test('does not stop early at 20 noisy hits before finding exact match on later query', () async {
      const origin = SourceEntry(
        sourceId: 'source_alpha',
        key: 'wc-pick',
        title: 'Pick Me Up: Infinite Gacha',
        coverUrl: '',
        altTitles: ['Pick Me Up'],
      );
      final noisy20 = [
        for (var i = 0; i < 20; i++)
          SourceEntry(
            sourceId: 'mangafire',
            key: '/manga/unrelated-$i',
            title: 'Unrelated Infinite World $i',
            coverUrl: '',
          ),
      ];
      final fakeTarget = _FakeSource(
        id: 'mangafire',
        name: 'MangaFire',
        searchHandler: (query) async {
          if (query == 'Pick Me Up: Infinite Gacha') return noisy20;
          if (query == 'Pick Me Up') {
            return const [
              SourceEntry(
                sourceId: 'mangafire',
                key: '/manga/pick-me-up',
                title: 'Pick Me Up',
                coverUrl: '',
              ),
            ];
          }
          return const [];
        },
      );

      final candidates = await findCandidates(
        origin: origin,
        targetSource: fakeTarget,
      );

      expect(candidates.first.entry.title, 'Pick Me Up');
      expect(candidates.first.tier, MatchTier.exactTitle);
    });

    test('findCandidatesWithStatus surfaces targetSource.lastError when empty', () async {
      const origin = SourceEntry(
        sourceId: 'source_alpha',
        key: 'wc-1',
        title: 'Solo Leveling',
        coverUrl: '',
      );
      final fakeTarget = _FakeSource(
        id: 'mangafire',
        name: 'MangaFire',
        fakeLastError: 'Blocked by Cloudflare — solve challenge to continue',
      );

      final result = await findCandidatesWithStatus(
        origin: origin,
        targetSource: fakeTarget,
        manualQuery: 'Solo Leveling',
      );

      expect(result.candidates, isEmpty);
      expect(result.error, contains('Cloudflare'));
    });

    test('strips edition tags to hit exact match on first query and streams partial results', () async {
      const origin = SourceEntry(
        sourceId: 'source_alpha',
        key: 'sl-official',
        title: 'Solo Leveling (Official)',
        coverUrl: '',
        altTitles: ['Na Honjaman Level Up'],
      );
      final fakeTarget = _FakeSource(
        id: 'source_beta',
        name: 'SourceBeta',
        searchHandler: (query) async {
          if (query == 'Solo Leveling') {
            return const [
              SourceEntry(
                sourceId: 'source_beta',
                key: 'sl',
                title: 'Solo Leveling',
                coverUrl: '',
              ),
            ];
          }
          return const [];
        },
      );

      final partials = <List<MigrationCandidate>>[];
      final result = await findCandidatesWithStatus(
        origin: origin,
        targetSource: fakeTarget,
        onPartialResults: (c) => partials.add(List.of(c)),
      );

      expect(fakeTarget.queriedTerms, ['Solo Leveling']);
      expect(result.candidates.single.tier, MatchTier.exactTitle);
      expect(partials, isNotEmpty);
      expect(partials.first.single.entry.title, 'Solo Leveling');
    });
  });

  group('MigrationService - remapProgress', () {
    test('maps completed chapters, last-read chapter, and pin by chapter number', () {
      final sourceChapters = [
        const Chapter(id: 'src_c1', number: 1.0, title: 'Chapter 1'),
        const Chapter(id: 'src_c2', number: 2.0, title: 'Chapter 2'),
        const Chapter(id: 'src_c3', number: 3.0, title: 'Chapter 3'),
        const Chapter(id: 'src_c4', number: 4.0, title: 'Chapter 4'),
      ];

      final targetChapters = [
        const Chapter(id: 'tgt_c1', number: 1.0, title: 'Ch. 1'),
        const Chapter(id: 'tgt_c2', number: 2.0, title: 'Ch. 2'),
        const Chapter(id: 'tgt_c3', number: 3.0, title: 'Ch. 3'),
        const Chapter(id: 'tgt_c4', number: 4.0, title: 'Ch. 4'),
      ];

      final originBookmark = Bookmark(
        key: 'mksrc',
        title: 'Original Title',
        sourceId: 'source_gamma',
        sourceKey: 'src',
        lastChapterId: 'src_c3',
        lastChapterLabel: 'Chapter 3',
        lastChapterIndex: 2,
        page: 15,
        totalPages: 24,
        completedChapterIds: ['src_c1', 'src_c2', 'src_c3'],
        pinnedChapterId: 'src_c4',
        pinnedChapterIndex: 3,
        status: 'reading',
        categories: ['Action', 'Favorites'],
      );

      final result = remapProgress(
        sourceChapters: sourceChapters,
        targetChapters: targetChapters,
        originBookmark: originBookmark,
      );

      expect(result.completedChapterIds, ['tgt_c1', 'tgt_c2', 'tgt_c3']);
      expect(result.matchedCompletedCount, 3);
      expect(result.totalSourceCompletedCount, 3);
      expect(result.newLastChapter?.id, 'tgt_c3');
      expect(result.newLastIndex, 2);
      expect(result.page, 15);
      expect(result.totalPages, 24);
      expect(result.newPinnedChapter?.id, 'tgt_c4');
      expect(result.newPinnedIndex, 3);
    });

    test('falls back gracefully when target is missing chapters', () {
      final sourceChapters = [
        const Chapter(id: 'src_c1', number: 1.0, title: 'Ch 1'),
        const Chapter(id: 'src_c2', number: 2.0, title: 'Ch 2'),
        const Chapter(id: 'src_c3', number: 3.0, title: 'Ch 3'),
      ];
      // Target only has chapter 1
      final targetChapters = [
        const Chapter(id: 'tgt_c1', number: 1.0, title: 'Ch 1'),
      ];

      final originBookmark = Bookmark(
        key: 'mksrc',
        title: 'Original Title',
        lastChapterId: 'src_c3',
        completedChapterIds: ['src_c1', 'src_c2', 'src_c3'],
      );

      final result = remapProgress(
        sourceChapters: sourceChapters,
        targetChapters: targetChapters,
        originBookmark: originBookmark,
      );

      expect(result.completedChapterIds, ['tgt_c1']);
      expect(result.matchedCompletedCount, 1);
      expect(result.totalSourceCompletedCount, 3);
      // Last read falls back to highest matched chapter
      expect(result.newLastChapter?.id, 'tgt_c1');
    });

    test('buildMigratedBookmark creates a valid Bookmark for target source', () {
      final targetChapters = [
        const Chapter(id: 'tgt_c1', number: 1.0, title: 'Ch 1'),
      ];
      final targetSource = _FakeSource(id: 'source_alpha', name: 'SourceAlpha');
      final targetEntry = const SourceEntry(
        sourceId: 'source_alpha',
        key: '01J76XY',
        title: 'Target Title',
        coverUrl: 'https://example.com/cover.jpg',
      );
      final originBookmark = Bookmark(
        key: 'mksrc',
        title: 'Old Title',
        status: 'reading',
        categories: ['Manga'],
      );
      const chapterResult = ChapterMigrationResult(
        completedChapterIds: ['tgt_c1'],
        matchedCompletedCount: 1,
        totalSourceCompletedCount: 1,
        newLastChapter: Chapter(id: 'tgt_c1', number: 1.0, title: 'Ch 1'),
        newLastIndex: 0,
        newPinnedChapter: null,
        newPinnedIndex: 0,
        page: 5,
        totalPages: 20,
      );

      final newBookmark = buildMigratedBookmark(
        originBookmark: originBookmark,
        targetEntry: targetEntry,
        targetSource: targetSource,
        targetChapters: targetChapters,
        chapterResult: chapterResult,
      );

      expect(newBookmark.key, 'so01J76XY');
      expect(newBookmark.sourceId, 'source_alpha');
      expect(newBookmark.sourceKey, '01J76XY');
      expect(newBookmark.title, 'Target Title');
      expect(newBookmark.coverUrl, 'https://example.com/cover.jpg');
      expect(newBookmark.status, 'reading');
      expect(newBookmark.categories, ['Manga']);
      expect(newBookmark.completedChapterIds, ['tgt_c1']);
      expect(newBookmark.lastChapterId, 'tgt_c1');
      expect(newBookmark.page, 5);
      expect(newBookmark.totalPages, 20);
    });
  });
}

