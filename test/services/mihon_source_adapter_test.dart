import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_page_list_cache.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';

import '../helpers/memory_koma_database.dart';

final List<Map<String, dynamic>> _defaultChapters = [
  {
    'url': '/manga/solo-leveling/ch-2',
    'name': 'Chapter 2',
    'chapter_number': 2.0,
    'date_upload': 1600000000000,
    'scanlator': 'Asura',
  },
  {
    'url': '/manga/solo-leveling/ch-1',
    'name': 'Chapter 1',
    'chapter_number': 1.0,
    'date_upload': 1500000000000,
    'scanlator': 'Asura',
  },
];

class _MockMihonService extends MihonExtensionService {
  /// Raw chapter payload, swappable so tests can reproduce the host's
  /// `-1` sentinel behaviour.
  List<Map<String, dynamic>> chapterPayload = _defaultChapters;

  /// Failure injected into [getLatest], mirroring a native timeout.
  Object? latestError;

  /// Failures injected into [getChapters] / [getPages]: a
  /// [MihonSourceCallException] mirrors the native host's typed error
  /// reply; anything else mirrors an unexpected Dart-side fault.
  Object? chaptersError;
  Object? pagesError;

  /// When set, [getLatest] returns this payload instead of the default one.
  Map<String, dynamic>? latestPayloadOverride;

  /// When set, [getDetails] returns this payload instead of the default one.
  Map<String, dynamic>? detailsPayloadOverride;

  /// Memo args the adapter last forwarded, for the round-trip contract.
  String? lastDetailsMemo;
  String? lastChaptersMemo;
  String? lastPagesMemo;

  int popularCalls = 0;
  int latestCalls = 0;
  int headerCalls = 0;
  int pagesCalls = 0;

  /// Makes the first `getImageHeaders` reply empty, reproducing the cold-start
  /// race the adapter has to retry.
  bool emptyHeadersFirst = false;

  @override
  Future<Map<String, dynamic>> getPopular(String sourceId, {int page = 1}) async {
    popularCalls++;
    return {
      'entries': [
        {
          'url': '/manga/solo-leveling',
          'title': 'Solo Leveling',
          'thumbnail_url': 'https://asuracomic.net/cover.jpg',
          'author': 'Chugong',
          'description': 'Sung Jinwoo...',
          'genre': 'Action, Fantasy',
          'status': 2,
          'memo': '{"browse":"1"}',
        }
      ],
      'hasMore': true,
    };
  }

  @override
  Future<Map<String, dynamic>> getLatest(String sourceId, {int page = 1}) async {
    latestCalls++;
    final failure = latestError;
    if (failure != null) throw failure;
    final override = latestPayloadOverride;
    if (override != null) return override;
    return {
      'entries': [
        {
          'url': '/manga/omniscient-reader',
          'title': 'Omniscient Reader',
          'thumbnail_url': 'https://asuracomic.net/orv.jpg',
          'author': 'Sing Shong',
          'genre': 'Action',
          'status': 1,
        }
      ],
      'hasMore': false,
    };
  }

  @override
  Future<Map<String, dynamic>> search(
    String sourceId,
    String query, {
    int page = 1,
    List<Map<String, dynamic>> filters = const [],
  }) async {
    return {
      'entries': [
        {
          'url': '/manga/search-result',
          'title': 'Search: $query',
          'thumbnail_url': 'https://asuracomic.net/result.jpg',
          'author': 'Author',
          'genre': 'Adventure',
          'status': 1,
        }
      ],
      'hasMore': false,
    };
  }

  @override
  Future<List<Map<String, dynamic>>> getChapters(
    String sourceId,
    String url, {
    String? title,
    String? memo,
  }) async {
    lastChaptersMemo = memo;
    final failure = chaptersError;
    if (failure != null) throw failure;
    // Default payload is newest first (typical for Mihon extensions).
    return chapterPayload;
  }

  /// Optional gate to suspend `getPages` for single-flight tests.
  Completer<void>? pagesGate;

  @override
  Future<List<Map<String, dynamic>>> getPages(
    String sourceId,
    String url, {
    String? memo,
    bool lazy = false,
  }) async {
    pagesCalls++;
    lastPagesMemo = memo;
    final gate = pagesGate;
    if (gate != null) await gate.future;
    final failure = pagesError;
    if (failure != null) throw failure;
    return [
      {'index': 0, 'url': 'https://cdn.example.com/p1.jpg', 'imageUrl': 'https://cdn.example.com/p1.jpg'},
      {'index': 1, 'url': 'https://cdn.example.com/p2.jpg', 'imageUrl': 'https://cdn.example.com/p2.jpg'},
    ];
  }

  @override
  Future<Map<String, dynamic>> getDetails(
    String sourceId,
    String url, {
    String? title,
    String? memo,
  }) async {
    lastDetailsMemo = memo;
    if (detailsPayloadOverride != null) return detailsPayloadOverride!;
    return {
      'url': url,
      'title': 'Solo Leveling (Enriched)',
      'author': 'Chugong',
      'artist': 'DUBU',
      'description': 'Full synopsis...',
      'genre': 'Action, Fantasy, System',
      'status': 2,
      'thumbnail_url': 'https://asuracomic.net/cover_hd.jpg',
    };
  }

  @override
  Future<Map<String, String>> getImageHeaders(
    String sourceId, {
    String? url,
  }) async {
    headerCalls++;
    if (emptyHeadersFirst && headerCalls == 1) return const {};
    lastHeaderUrl = url;
    if (solvedCookie != null && url != null) {
      return {
        'Referer': 'https://cdn.example.com/',
        'Cookie': solvedCookie!,
        'User-Agent': 'Chrome/131 solver UA',
      };
    }
    return {
      'Referer': 'https://cdn.example.com/',
      'User-Agent': 'Koma test',
    };
  }

  String? lastHeaderUrl;
  String? solvedCookie;
}

void main() {
  group('MihonSourceAdapter', () {
    late MihonSourceAdapter adapter;
    late _MockMihonService mockService;

    setUp(() {
      mockService = _MockMihonService();
      adapter = MihonSourceAdapter(
        sourceId: '2499283573021220255',
        sourceName: 'Asura Scans',
        baseUrl: 'https://asuracomic.net',
        lang: 'en',
        service: mockService,
        // A private cache per test: the shared instance would otherwise
        // carry one case's page lists into the next.
        pageCache: MihonPageListCache(db: MemoryKomaDatabase()),
      );
    });

    test('exposes correct identity and key prefix', () {
      expect(adapter.id, 'mihon_2499283573021220255');
      expect(adapter.name, 'Asura Scans');
      expect(adapter.keyPrefix.startsWith('mhn'), true);
      expect(adapter.seriesUrl(const SourceEntry(
        sourceId: 'mihon_2499283573021220255',
        key: '/manga/solo-leveling',
        title: 'Solo Leveling',
        coverUrl: '',
      )), 'https://asuracomic.net/manga/solo-leveling');
    });

    test('discovers trending feed correctly', () async {
      final page = await adapter.discover(page: 1, feed: SourceFeed.trending);
      expect(page.hasMore, true);
      expect(page.entries.length, 1);
      final entry = page.entries.first;
      expect(entry.title, 'Solo Leveling');
      expect(entry.authors, ['Chugong']);
      expect(entry.genres, ['Action', 'Fantasy']);
      expect(entry.status, 'Completed');
    });

    test('discovers latest feed correctly', () async {
      final page = await adapter.discover(page: 1, feed: SourceFeed.latest);
      expect(page.hasMore, false);
      expect(page.entries.first.title, 'Omniscient Reader');
      expect(page.entries.first.status, 'Ongoing');
    });

    test('orders chapters oldest first', () async {
      final entry = const SourceEntry(
        sourceId: 'mihon_2499283573021220255',
        key: '/manga/solo-leveling',
        title: 'Solo Leveling',
        coverUrl: '',
      );
      final chapters = await adapter.chapters(entry);
      expect(chapters.length, 2);
      expect(chapters.first.title, 'Chapter 1');
      expect(chapters.first.number, 1.0);
      expect(chapters.last.title, 'Chapter 2');
      expect(chapters.last.number, 2.0);
    });

    test('recovers chapter numbers from names when the host sends -1', () async {
      // Regression: SChapterImpl defaults chapter_number to -1f. The old
      // adapter never parsed `name` in that case, so every chapter got
      // number 0 and an all-equal comparator jumbled the list.
      mockService.chapterPayload = [
        {'url': '/ch/3', 'name': 'Chapter 3', 'chapter_number': -1.0, 'date_upload': 3000},
        {'url': '/ch/1', 'name': 'Chapter 1', 'chapter_number': -1.0, 'date_upload': 1000},
        {'url': '/ch/2.5', 'name': 'Ch. 2.5', 'chapter_number': -1.0, 'date_upload': 2500},
        {'url': '/ch/2', 'name': 'Chapter 2', 'chapter_number': -1.0, 'date_upload': 2000},
      ];
      final entry = const SourceEntry(
        sourceId: 'mihon_2499283573021220255',
        key: '/manga/solo-leveling',
        title: 'Solo Leveling',
        coverUrl: '',
      );
      final chapters = await adapter.chapters(entry);
      expect(chapters.map((c) => c.title), [
        'Chapter 1',
        'Chapter 2',
        'Ch. 2.5',
        'Chapter 3',
      ]);
      expect(chapters.map((c) => c.number), [1.0, 2.0, 2.5, 3.0]);
      expect(chapters.map((c) => c.id), ['/ch/1', '/ch/2', '/ch/2.5', '/ch/3']);
    });

    test('sorts a long sentinel-only list into ascending order', () async {
      mockService.chapterPayload = [
        for (var i = 40; i >= 1; i--)
          {
            'url': '/ch/$i',
            'name': 'Chapter $i',
            'chapter_number': -1.0,
            'date_upload': 0,
          },
      ];
      final entry = const SourceEntry(
        sourceId: 'mihon_2499283573021220255',
        key: '/manga/solo-leveling',
        title: 'Solo Leveling',
        coverUrl: '',
      );
      final chapters = await adapter.chapters(entry);
      expect(chapters.length, 40);
      expect(chapters.map((c) => c.number),
          [for (var i = 1; i <= 40; i++) i.toDouble()]);
    });

    test('falls back to upload date when names carry no numbers', () async {
      mockService.chapterPayload = [
        {'url': '/ch/c', 'name': 'The Finale', 'chapter_number': -1.0, 'date_upload': 3000},
        {'url': '/ch/a', 'name': 'Prologue', 'chapter_number': -1.0, 'date_upload': 1000},
        {'url': '/ch/b', 'name': 'Interlude', 'chapter_number': -1.0, 'date_upload': 2000},
      ];
      final entry = const SourceEntry(
        sourceId: 'mihon_2499283573021220255',
        key: '/manga/solo-leveling',
        title: 'Solo Leveling',
        coverUrl: '',
      );
      final chapters = await adapter.chapters(entry);
      expect(chapters.map((c) => c.title), ['Prologue', 'Interlude', 'The Finale']);
    });

    test('fetches pages and image headers', () async {
      final chapter = const Chapter(
        id: '/manga/solo-leveling/ch-1',
        number: 1.0,
        title: 'Chapter 1',
      );
      final pages = await adapter.pages(chapter);
      expect(pages, [
        'https://cdn.example.com/p1.jpg',
        'https://cdn.example.com/p2.jpg',
      ]);

      // The getter kicks off the native header fetch asynchronously; the
      // base-URL Referer is the immediate fallback until it lands.
      adapter.imageHeaders;
      await Future<void>.delayed(Duration.zero);
      expect(adapter.imageHeaders, {
        'Referer': 'https://cdn.example.com/',
        'User-Agent': 'Koma test',
      });
    });

    test('latest does not fall back to popular when the native call fails',
        () async {
      mockService.latestError = TimeoutException('did not answer within 20s');

      final page = await adapter.discover(feed: SourceFeed.latest);

      expect(page.entries, isEmpty);
      expect(page.hasMore, isFalse);
      expect(mockService.popularCalls, 0,
          reason: 'a failure is not "this source has no latest feed"');
      expect(adapter.lastError, contains('20s'));
    });

    test('latest preserves the native error instead of showing popular',
        () async {
      mockService.latestPayloadOverride = {
        'entries': <Map<String, dynamic>>[],
        'hasMore': false,
        'error': 'Cloudflare challenge could not be solved',
      };

      final page = await adapter.discover(feed: SourceFeed.latest);

      expect(page.entries, isEmpty);
      expect(mockService.popularCalls, 0);
      expect(adapter.lastError, 'Cloudflare challenge could not be solved');
    });

    test('latest falls back to popular only for a clean empty page', () async {
      mockService.latestPayloadOverride = {
        'entries': <Map<String, dynamic>>[],
        'hasMore': false,
      };

      final page = await adapter.discover(feed: SourceFeed.latest);

      expect(mockService.latestCalls, 1);
      expect(mockService.popularCalls, 1);
      expect(page.entries.single.title, 'Solo Leveling');
      expect(adapter.lastError, isNull);
    });

    test('a page past the first does not fall back to popular', () async {
      mockService.latestPayloadOverride = {
        'entries': <Map<String, dynamic>>[],
        'hasMore': false,
      };

      final page = await adapter.discover(feed: SourceFeed.latest, page: 2);

      expect(page.entries, isEmpty);
      expect(mockService.popularCalls, 0);
    });

    test('imageHeaders retries after an empty native reply', () async {
      mockService.emptyHeadersFirst = true;
      final retrying = MihonSourceAdapter(
        sourceId: '2499283573021220255',
        sourceName: 'Asura Scans',
        baseUrl: 'https://asuracomic.net',
        lang: 'en',
        service: mockService,
        headersRetryDelay: Duration.zero,
      );

      expect(retrying.imageHeaders['Referer'], 'https://asuracomic.net/');
      await Future<void>.delayed(Duration.zero);
      expect(mockService.headerCalls, 1);

      // An empty reply is not accepted as "the source has no headers": the
      // next read retries and takes the real map.
      expect(retrying.imageHeaders['Referer'], 'https://asuracomic.net/');
      await Future<void>.delayed(Duration.zero);
      expect(mockService.headerCalls, 2);
      expect(retrying.imageHeaders, {
        'Referer': 'https://cdn.example.com/',
        'User-Agent': 'Koma test',
      });
    });

    test('refreshImageHeadersAfterSolve folds the cookie and solver UA in',
        () async {
      final url = 'https://asuracomic.net/series/solo-leveling';
      mockService.solvedCookie = 'cf_clearance=abc123';

      // Warm the pre-solve headers first, as a real reader would.
      adapter.imageHeaders;
      await Future<void>.delayed(Duration.zero);
      expect(adapter.imageHeaders.containsKey('Cookie'), isFalse);

      await adapter.refreshImageHeadersAfterSolve(url);

      expect(mockService.lastHeaderUrl, url);
      expect(adapter.imageHeaders['Cookie'], 'cf_clearance=abc123');
      expect(adapter.imageHeaders['User-Agent'], 'Chrome/131 solver UA');
      // The source's own Referer wins over the base-URL fallback.
      expect(adapter.imageHeaders['Referer'], 'https://cdn.example.com/');
    });

    test('a refresh during an in-flight fetch still applies the cookie',
        () async {
      final url = 'https://asuracomic.net/series/solo-leveling';
      mockService.solvedCookie = 'cf_clearance=abc123';

      // The reader reads imageHeaders first (starting a pre-solve fetch),
      // then solves the challenge before that reply lands. The stale reply
      // must not win.
      adapter.imageHeaders;
      await adapter.refreshImageHeadersAfterSolve(url);

      expect(adapter.imageHeaders['Cookie'], 'cf_clearance=abc123');
      expect(adapter.imageHeaders['User-Agent'], 'Chrome/131 solver UA');
    });

    test('enriches details properly', () async {
      final raw = const SourceEntry(
        sourceId: 'mihon_2499283573021220255',
        key: '/manga/solo-leveling',
        title: 'Solo Leveling',
        coverUrl: '',
      );
      final enriched = await adapter.details(raw);
      expect(enriched.title, 'Solo Leveling (Enriched)');
      expect(enriched.description, 'Full synopsis...');
      expect(enriched.genres, ['Action', 'Fantasy', 'System']);
    });

    test('chapters parse row memo into Chapter.memo and forward the entry memo',
        () async {
      mockService.chapterPayload = [
        {
          'url': '/manga/solo-leveling/ch-1',
          'name': 'Chapter 1',
          'chapter_number': 1.0,
          'date_upload': 1000,
          'memo': '{"prev":"img"}',
        },
        {
          'url': '/manga/solo-leveling/ch-2',
          'name': 'Chapter 2',
          'chapter_number': 2.0,
          'date_upload': 2000,
        },
      ];
      const entry = SourceEntry(
        sourceId: 'mihon_2499283573021220255',
        key: '/manga/solo-leveling',
        title: 'Solo Leveling',
        coverUrl: '',
        memo: '{"manga":"state"}',
      );

      final chapters = await adapter.chapters(entry);

      expect(mockService.lastChaptersMemo, '{"manga":"state"}');
      expect(chapters.first.memo, '{"prev":"img"}');
      expect(chapters.last.memo, isNull,
          reason: 'a row without a memo stays null, never an empty string');
    });

    test('pages forward the chapter memo to the service', () async {
      const chapter = Chapter(
        id: '/manga/solo-leveling/ch-1',
        number: 1.0,
        title: 'Chapter 1',
        memo: '{"chapter":"state"}',
      );

      await adapter.pages(chapter);

      expect(mockService.lastPagesMemo, '{"chapter":"state"}');
    });

    test('a second open of the same chapter skips the native call', () async {
      const chapter = Chapter(
        id: '/manga/solo-leveling/ch-1',
        number: 1.0,
        title: 'Chapter 1',
      );

      final first = await adapter.pages(chapter);
      final second = await adapter.pages(chapter);

      expect(first, isNotEmpty);
      expect(second, first);
      expect(mockService.pagesCalls, 1,
          reason: 'the page list is cached per chapter, so reopening is free');
    });

    test('concurrent opens of the same chapter share one native call',
        () async {
      mockService.pagesGate = Completer<void>();
      const chapter = Chapter(
        id: '/manga/solo-leveling/ch-1',
        number: 1.0,
        title: 'Chapter 1',
      );

      final firstFuture = adapter.pages(chapter);
      final secondFuture = adapter.pages(chapter);
      await Future<void>.delayed(Duration.zero);

      mockService.pagesGate!.complete();
      final results = await Future.wait([firstFuture, secondFuture]);

      expect(results[0], isNotEmpty);
      expect(results[1], results[0]);
      expect(mockService.pagesCalls, 1,
          reason: 'prewarm and reader opening together must not run getPages twice');
    });

    test('a failed page fetch is not cached, so a retry reaches the source',
        () async {
      mockService.pagesError =
          const MihonSourceCallException('Source blocked by Cloudflare');
      const chapter = Chapter(
        id: '/manga/solo-leveling/ch-1',
        number: 1.0,
        title: 'Chapter 1',
      );

      await expectLater(
        adapter.pages(chapter),
        throwsA(isA<MihonSourceCallException>()),
      );

      mockService.pagesError = null;
      final urls = await adapter.pages(chapter);

      expect(urls, isNotEmpty);
      expect(mockService.pagesCalls, 2,
          reason: 'a thrown fetch must not poison the cache for the whole ttl');
    });

    test('details forward the entry memo to the service', () async {
      const entry = SourceEntry(
        sourceId: 'mihon_2499283573021220255',
        key: '/manga/solo-leveling',
        title: 'Solo Leveling',
        coverUrl: '',
        memo: '{"manga":"state"}',
      );

      await adapter.details(entry);

      expect(mockService.lastDetailsMemo, '{"manga":"state"}');
    });

    test('a typed chapters failure carries the native reason to the caller',
        () async {
      mockService.chaptersError =
          const MihonSourceCallException('chapters timed out after 20s');
      const entry = SourceEntry(
        sourceId: 'mihon_2499283573021220255',
        key: '/manga/solo-leveling',
        title: 'Solo Leveling',
        coverUrl: '',
      );

      await expectLater(
        adapter.chapters(entry),
        throwsA(isA<MihonSourceCallException>()
            .having((e) => e.message, 'message', 'chapters timed out after 20s')),
      );
    });

    test('an unexpected chapters fault still degrades to an empty list',
        () async {
      mockService.chaptersError = StateError('unexpected Dart fault');
      const entry = SourceEntry(
        sourceId: 'mihon_2499283573021220255',
        key: '/manga/solo-leveling',
        title: 'Solo Leveling',
        coverUrl: '',
      );

      expect(await adapter.chapters(entry), isEmpty);
    });

    test('a typed pages failure carries the native reason to the reader',
        () async {
      mockService.pagesError =
          const MihonSourceCallException('Source blocked by Cloudflare');
      const chapter = Chapter(
        id: '/manga/solo-leveling/ch-1',
        number: 1.0,
        title: 'Chapter 1',
      );

      await expectLater(
        adapter.pages(chapter),
        throwsA(isA<MihonSourceCallException>()
            .having((e) => e.message, 'message', 'Source blocked by Cloudflare')),
      );
    });

    test('details surface the response memo onto the returned entry', () async {
      mockService.detailsPayloadOverride = {
        'url': '/manga/solo-leveling',
        'title': 'Solo Leveling (Enriched)',
        'memo': '{"fresh":"1"}',
      };
      const raw = SourceEntry(
        sourceId: 'mihon_2499283573021220255',
        key: '/manga/solo-leveling',
        title: 'Solo Leveling',
        coverUrl: '',
      );

      final enriched = await adapter.details(raw);

      expect(enriched.memo, '{"fresh":"1"}');
    });

    test('details keep the entry memo when the response carries none', () async {
      const raw = SourceEntry(
        sourceId: 'mihon_2499283573021220255',
        key: '/manga/solo-leveling',
        title: 'Solo Leveling',
        coverUrl: '',
        memo: '{"keep":"1"}',
      );

      final enriched = await adapter.details(raw);

      expect(enriched.memo, '{"keep":"1"}');
    });

    test('browse rows carry the memo the host serialized', () async {
      final page = await adapter.discover(feed: SourceFeed.trending);
      expect(page.entries.single.memo, '{"browse":"1"}');
    });
  });

  group('MihonSourceAdapter.seriesUrl', () {
    test('passes through absolute http and https URLs untouched', () {
      final adapter = MihonSourceAdapter(
        sourceId: '12345',
        sourceName: 'Asura Scans',
        baseUrl: 'https://asuracomic.net',
      );

      final entryHttps = const SourceEntry(
        sourceId: '12345',
        key: 'https://asuracomic.net/series/solo-leveling',
        title: 'Solo Leveling',
        coverUrl: '',
      );
      expect(
        adapter.seriesUrl(entryHttps),
        equals('https://asuracomic.net/series/solo-leveling'),
      );

      final entryHttp = const SourceEntry(
        sourceId: '12345',
        key: 'http://custom-mirror.net/series/100',
        title: 'Custom Title',
        coverUrl: '',
      );
      expect(
        adapter.seriesUrl(entryHttp),
        equals('http://custom-mirror.net/series/100'),
      );
    });

    test('joins relative keys with baseUrl cleanly', () {
      final adapter = MihonSourceAdapter(
        sourceId: '12345',
        sourceName: 'SourceGamma',
        baseUrl: 'https://source_gamma.com/',
      );

      final entryWithSlash = const SourceEntry(
        sourceId: '12345',
        key: '/manga/one-piece',
        title: 'One Piece',
        coverUrl: '',
      );
      expect(
        adapter.seriesUrl(entryWithSlash),
        equals('https://source_gamma.com/manga/one-piece'),
      );

      final entryWithoutSlash = const SourceEntry(
        sourceId: '12345',
        key: 'manga/one-piece',
        title: 'One Piece',
        coverUrl: '',
      );
      expect(
        adapter.seriesUrl(entryWithoutSlash),
        equals('https://source_gamma.com/manga/one-piece'),
      );
    });

    test('returns null for relative keys when baseUrl is empty', () {
      final adapter = MihonSourceAdapter(
        sourceId: '12345',
        sourceName: 'Unknown Source',
        baseUrl: '',
      );

      final relativeEntry = const SourceEntry(
        sourceId: '12345',
        key: '/manga/one-piece',
        title: 'One Piece',
        coverUrl: '',
      );
      expect(adapter.seriesUrl(relativeEntry), isNull);
    });

    test('still resolves absolute URL even if baseUrl is empty', () {
      final adapter = MihonSourceAdapter(
        sourceId: '12345',
        sourceName: 'Unknown Source',
        baseUrl: '',
      );

      final absoluteEntry = const SourceEntry(
        sourceId: '12345',
        key: 'https://external-site.com/title/123',
        title: 'External',
        coverUrl: '',
      );
      expect(
        adapter.seriesUrl(absoluteEntry),
        equals('https://external-site.com/title/123'),
      );
    });
  });
}
