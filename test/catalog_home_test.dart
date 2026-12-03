import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/services/chapter_source.dart';

SourceEntry _entry(String key) => SourceEntry(
      sourceId: 'source_alpha',
      key: key,
      title: 'Title $key',
      coverUrl: 'https://example.test/source_alpha/$key.jpg',
    );

Bookmark _bookmark(String sourceKey) => Bookmark(
      key: 'wc$sourceKey',
      title: 'Title $sourceKey',
      sourceId: 'source_alpha',
      sourceKey: sourceKey,
    );

/// Fake with per-feed discover payloads, failure injection, a call log and
/// details() enrichment so recommendation seeding is observable.
class FeedFakeSource extends ChapterSource {
  FeedFakeSource(
    this.id, {
    this.trendingPages = const {},
    this.latestPages = const {},
    this.failFeeds = const {},
    this.detailGenres = const {},
  });

  @override
  final String id;

  final Map<int, List<SourceEntry>> trendingPages;
  final Map<int, List<SourceEntry>> latestPages;
  final Set<SourceFeed> failFeeds;
  final Map<String, List<String>> detailGenres;

  /// Every discover call in order: (feed, page, extraParams received).
  final List<(SourceFeed feed, int page, Map<String, dynamic> extraParams)>
      discoverCalls = [];

  /// Keys whose details() enrichment was requested, in order.
  final List<String> detailCalls = [];

  @override
  String get name => id;

  @override
  String get keyPrefix => id.substring(0, 2);

  @override
  Map<String, String> get imageHeaders => const {};

  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async => const [];

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async {
    discoverCalls.add((feed, page, extraParams));
    if (failFeeds.contains(feed)) throw Exception('$feed down');
    final pages = feed == SourceFeed.trending ? trendingPages : latestPages;
    final entries = pages[page] ?? const [];
    // The fake honors the real contract: continue while the next page of
    // this feed exists in the script - regardless of entries count.
    return SourceFeedPage(
      entries: entries,
      hasMore: pages.containsKey(page + 1),
    );
  }

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];

  @override
  Future<SourceEntry> details(SourceEntry entry) async {
    detailCalls.add(entry.key);
    return entry.copyWith(genres: detailGenres[entry.key] ?? const []);
  }
}

/// Drains pending microtasks so best-effort section writes are visible.
Future<void> _settle() => pumpEventQueue();

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('loadHome', () {
    test('routes trending and latest feeds into their own getters', () async {
      final source = FeedFakeSource(
        'source_alpha',
        trendingPages: {
          1: [_entry('t-1'), _entry('t-2')],
        },
        latestPages: {
          1: [_entry('n-1')],
        },
      );
      final catalog = CatalogProvider(chapterSources: [source]);

      await catalog.loadHome();
      await _settle();

      expect(catalog.homeTrending.map((e) => e.key), ['t-1', 't-2']);
      expect(catalog.homeNewReleases.map((e) => e.key), ['n-1']);
      expect(catalog.loading, isFalse);
      expect(catalog.error, isNull);
    });

    test('a trending failure sets the retry error but latest still lands',
        () async {
      final source = FeedFakeSource(
        'source_alpha',
        trendingPages: {
          1: [_entry('t-1')],
        },
        latestPages: {
          1: [_entry('n-1')],
        },
        failFeeds: {SourceFeed.trending},
      );
      final catalog = CatalogProvider(chapterSources: [source]);

      await catalog.loadHome();
      await _settle();

      expect(catalog.error, contains('Could not load'));
      expect(catalog.loading, isFalse);
      expect(catalog.homeTrending, isEmpty);
      // Best-effort sections survive an unrelated trending failure.
      expect(catalog.homeNewReleases.map((e) => e.key), ['n-1']);
    });

    test('a latest failure leaves only that section empty', () async {
      final source = FeedFakeSource(
        'source_alpha',
        trendingPages: {
          1: [_entry('t-1'), _entry('t-2')],
        },
        latestPages: {
          1: [_entry('n-1')],
        },
        failFeeds: {SourceFeed.latest},
      );
      final catalog = CatalogProvider(chapterSources: [source]);

      await catalog.loadHome();
      await _settle();

      expect(catalog.error, isNull);
      expect(catalog.homeTrending.map((e) => e.key), ['t-1', 't-2']);
      expect(catalog.homeNewReleases, isEmpty);
    });

    test('fills the recommended rail from library bookmarks', () async {
      final source = FeedFakeSource(
        'source_alpha',
        trendingPages: {
          1: [_entry('pick-1'), _entry('saved-1')],
        },
        detailGenres: {
          'saved-1': ['Action'],
        },
      );
      final catalog = CatalogProvider(chapterSources: [source]);

      await catalog.loadHome(bookmarks: [
        Bookmark(
          key: 'wcsaved-1',
          title: 'Saved',
          sourceId: 'source_alpha',
          sourceKey: 'saved-1',
        ),
      ]);
      await _settle();

      expect(catalog.homeRecommended.map((e) => e.key), ['pick-1']);
    });
  });

  group('buildRecommendations', () {
    test('drops saved keys, dedupes pairs and caps at 12', () async {
      final candidates = [
        _entry('saved-1'),
        _entry('dup'),
        _entry('dup'),
        for (var i = 0; i < 13; i++) _entry('extra-$i'),
      ];
      final source =
          FeedFakeSource('source_alpha', trendingPages: {1: candidates});
      final catalog = CatalogProvider(chapterSources: [source]);

      final recs = await catalog.buildRecommendations([
        _bookmark('saved-1'),
        // Legacy identity-less bookmark - skipped entirely.
        Bookmark(key: 'mal123', title: 'Legacy'),
      ]);

      expect(recs, hasLength(12));
      expect(recs.any((e) => e.key == 'saved-1'), isFalse);
      expect(recs.where((e) => e.key == 'dup'), hasLength(1));
    });

    test('seeds the primary-source tag browse through discover extraParams',
        () async {
      final source = FeedFakeSource(
        'source_alpha',
        trendingPages: {
          1: [_entry('pick-1')],
        },
        detailGenres: {
          'bm-1': ['Action', 'Drama'],
          'bm-2': ['Action'],
        },
      );
      final catalog = CatalogProvider(chapterSources: [source]);

      final recs = await catalog.buildRecommendations([
        _bookmark('bm-1'),
        _bookmark('bm-2'),
      ]);

      expect(recs.map((e) => e.key), ['pick-1']);
      expect(source.discoverCalls, hasLength(1));
      final (feed, page, _) = source.discoverCalls.single;
      expect(feed, SourceFeed.trending);
      expect(page, 1);
    });

    test('returns empty without identity-bearing bookmarks', () async {
      final source = FeedFakeSource('sample_ext');
      final catalog = CatalogProvider(chapterSources: [source]);

      expect(await catalog.buildRecommendations(const []), isEmpty);
      expect(
        await catalog.buildRecommendations([
          Bookmark(key: 'mal9', title: 'Legacy only'),
        ]),
        isEmpty,
      );
      expect(source.discoverCalls, isEmpty);
    });

    test('excludes bookmarked titles without paying per-title details() round trips', () async {
      final source = FeedFakeSource(
        'sample_ext',
        trendingPages: {
          1: [_entry('bm-20'), _entry('fresh-1')],
        },
      );
      final catalog = CatalogProvider(chapterSources: [source]);

      final recs = await catalog.buildRecommendations([
        for (var i = 1; i <= 20; i++) _bookmark('bm-$i'),
      ]);

      // Taste scoring reads cached metadata locally without spamming details().
      expect(source.detailCalls, isEmpty);
      // Bookmarked titles still exclude themselves from results.
      expect(recs.map((e) => e.key), ['fresh-1']);
    });

    test('SourceGamma recommendations never pay per-title details() calls',
        () async {
      final source = FeedFakeSource(
        'source_gamma',
        trendingPages: {
          1: [
            const SourceEntry(
                sourceId: 'source_gamma', key: 'fresh-1', title: 'Fresh',
                coverUrl: ''),
          ],
        },
      );
      final catalog = CatalogProvider(chapterSources: [source]);

      final recs = await catalog.buildRecommendations([
        Bookmark(
          key: 'mkbm-1',
          title: 'Bookmarked',
          sourceId: 'source_gamma',
          sourceKey: 'bm-1',
        ),
      ]);

      // Seeds only feed SourceAlpha/SourceBeta tag browse; SourceGamma picks
      // are plain trending, so the enrichment burst (one throttled request
      // per bookmark) is pure latency and failure surface there.
      expect(source.detailCalls, isEmpty);
      expect(recs.map((e) => e.key), ['fresh-1']);
    });
  });

  test('switching the primary source clears all three sections', () async {
    final wc = FeedFakeSource(
      'source_alpha',
      trendingPages: {
        1: [_entry('t-1')],
      },
      latestPages: {
        1: [_entry('n-1')],
      },
    );
    final md = FeedFakeSource('source_beta');
    final catalog = CatalogProvider(chapterSources: [wc, md]);

    await catalog.loadHome();
    await _settle();
    expect(catalog.homeTrending, isNotEmpty);

    await catalog.setPrimarySource('source_beta');

    expect(catalog.homeTrending, isEmpty);
    expect(catalog.homeNewReleases, isEmpty);
    expect(catalog.homeRecommended, isEmpty);
  });

  group('loadSection', () {
    test('ranked sections browse the trending feed by page', () async {
      final source = FeedFakeSource(
        'source_alpha',
        trendingPages: {
          2: [_entry('week-p2')],
        },
      );
      final catalog = CatalogProvider(chapterSources: [source]);

      expect(
        (await catalog.loadSection(CatalogSection.popularWeek, 2))
            .entries
            .single
            .key,
        'week-p2',
      );
      expect(
        (await catalog.loadSection(CatalogSection.topMonth, 4)).entries,
        isEmpty,
      );
      expect(
        (await catalog.loadSection(CatalogSection.topRated, 9)).entries,
        isEmpty,
      );

      expect(
        source.discoverCalls.map((c) => c.$1),
        everyElement(SourceFeed.trending),
      );
      expect(source.discoverCalls.map((c) => c.$2), [2, 4, 9]);
    });

    test('newReleases browses the latest feed by page', () async {
      final source = FeedFakeSource(
        'source_alpha',
        latestPages: {
          3: [_entry('fresh-p3')],
        },
      );
      final catalog = CatalogProvider(chapterSources: [source]);

      expect(
        (await catalog.loadSection(CatalogSection.newReleases, 3))
            .entries
            .single
            .key,
        'fresh-p3',
      );
      expect(source.discoverCalls.single.$1, SourceFeed.latest);
      expect(source.discoverCalls.single.$2, 3);
    });

    test('recommended serves the cached rail, deeper pages stay empty',
        () async {
      final source = FeedFakeSource(
        'source_alpha',
        trendingPages: {
          1: [_entry('t-1'), _entry('t-2'), _entry('t-3')],
        },
      );
      final catalog = CatalogProvider(chapterSources: [source]);
      await catalog.loadHome(bookmarks: [_bookmark('t-1')]);
      await _settle();
      expect(catalog.homeRecommended.map((e) => e.key), ['t-2', 't-3']);

      expect(
        (await catalog.loadSection(CatalogSection.recommended, 1))
            .entries
            .map((e) => e.key),
        ['t-2', 't-3'],
      );
      expect(
        (await catalog.loadSection(CatalogSection.recommended, 2)).entries,
        isEmpty,
      );
    });
  });

  test('loadHome requests SourceFeed.trending first before secondary feeds',
      () async {
    final source = FeedFakeSource(
      'source_alpha',
      trendingPages: {
        1: [_entry('t-1')],
      },
      latestPages: {
        1: [_entry('n-1')],
      },
    );
    final catalog = CatalogProvider(chapterSources: [source]);

    await catalog.loadHome();
    await _settle();

    expect(source.discoverCalls.first.$1, SourceFeed.trending,
        reason: 'Trending gates the Home skeleton and must claim slot #1');
  });

  test(
      'switching back to a previously loaded source restores its snapshot '
      'immediately', () async {
    final wc = FeedFakeSource(
      'source_alpha',
      trendingPages: {
        1: [_entry('wc-1')],
      },
    );
    final mk = FeedFakeSource(
      'source_gamma',
      trendingPages: {
        1: [
          const SourceEntry(
            sourceId: 'source_gamma',
            key: 'mk-1',
            title: 'MK 1',
            coverUrl: '',
          ),
        ],
      },
    );
    final catalog = CatalogProvider(chapterSources: [wc, mk]);
    await catalog.loadHome();
    await _settle();
    expect(catalog.homeTrending.map((e) => e.key), ['wc-1']);

    await catalog.setPrimarySource('source_gamma');
    await catalog.loadHome();
    await _settle();
    expect(catalog.homeTrending.map((e) => e.key), ['mk-1']);

    // Switching back must repaint from the cached rails before loadHome()
    // runs: a blank Home is exactly what the snapshot exists to prevent.
    await catalog.setPrimarySource('source_alpha');
    expect(catalog.homeTrending.map((e) => e.key), ['wc-1']);
  });

  test('a cached Home keeps its cards while it revalidates', () async {
    final source = FeedFakeSource(
      'source_alpha',
      trendingPages: {
        1: [_entry('t-1')],
      },
    );
    final catalog = CatalogProvider(chapterSources: [source]);
    await catalog.loadHome();
    await _settle();
    expect(catalog.homeTrending, isNotEmpty);

    // The first notify of a warm load must already say "revalidating, not
    // loading" - that is what keeps the skeleton off the screen.
    final states = <(bool, bool)>[];
    void listener() =>
        states.add((catalog.loading, catalog.refreshingInBackground));
    catalog.addListener(listener);
    await catalog.loadHome();
    await _settle();
    catalog.removeListener(listener);

    expect(states.first, (false, true),
        reason: 'a warm Home must not flash its skeleton');
    expect(catalog.refreshingInBackground, isFalse);
  });
}
