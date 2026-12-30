import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/screens/library/library_pipeline.dart';
import 'package:koma/screens/search/global_search_controller.dart';
import 'package:koma/screens/updates/update_errors_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/comic_info_xml.dart';
import 'package:koma/services/download_cleanup_prefs.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/koma_database.dart';
import 'package:koma/services/reader_prefs_store.dart';
import 'package:koma/services/source_matcher.dart';
import 'package:koma/services/update_error_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/tracker/anilist/anilist_api.dart';
import 'package:koma/tracker/kitsu/kitsu_tracker_api.dart';
import 'package:koma/tracker/mal/mal_tracker_api.dart';
import 'package:koma/tracker/tracker_score_format.dart';
import 'package:koma/tracker/tracker_status.dart';
import 'package:koma/widgets/source_entry_card.dart';

class _StubSource extends ChapterSource {
  _StubSource({
    required this.id,
    this.pageUrls = const [
      'https://example.test/0.jpg',
      'https://example.test/1.jpg',
    ],
    this.chapterList,
    this.searchResults = const [],
    this.chaptersError,
  });

  @override
  final String id;

  @override
  String get name => 'Stub $id';

  @override
  String get keyPrefix => 'stub_${id}_';

  final List<String> pageUrls;
  final List<Chapter>? chapterList;
  final List<SourceEntry> searchResults;
  final Object? chaptersError;

  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      searchResults;

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    if (chaptersError != null) throw chaptersError!;
    return chapterList ??
        const [
          Chapter(id: 'c1', number: 1, title: 'Ch. 1'),
        ];
  }

  @override
  Future<List<String>> pages(Chapter chapter) async => pageUrls;
}

Bookmark _makeBookmark(
  String key,
  String title, {
  String sourceId = 'src_a',
  String status = 'reading',
  int unreadCount = 0,
  int chapterCount = 10,
  int lastChapterIndex = 0,
  int score100 = 0,
  DateTime? updatedAt,
}) =>
    Bookmark(
      key: key,
      title: title,
      coverUrl: '',
      sourceId: sourceId,
      sourceKey: key,
      status: status,
      chapterCount: chapterCount,
      lastChapterIndex: lastChapterIndex,
      completedChapterIds: [
        for (var i = 0;
            i < (chapterCount - unreadCount).clamp(0, chapterCount);
            i++)
          'c$i',
      ],
      score100: score100,
      updatedAt: updatedAt ?? DateTime(2026, 1, 1),
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DownloadCleanupPrefs.instance.resetSessionForTesting();
  });

  group('P1.#13 Reader prefetchAhead preference', () {
    test('defaults to 5, clamps to 2..12, and persists', () async {
      final store = ReaderPrefsStore();
      await store.load();
      expect(store.prefetchAhead, 5);

      await store.setPrefetchAhead(1);
      expect(store.prefetchAhead, 2);

      await store.setPrefetchAhead(99);
      expect(store.prefetchAhead, 12);

      await store.setPrefetchAhead(8);
      final reloaded = ReaderPrefsStore();
      await reloaded.load();
      expect(reloaded.prefetchAhead, 8);
    });
  });

  group('P1.#14 Downloads ComicInfo.xml, resume, retry, queue actions, grace buffer', () {
    test('buildComicInfoXml escapes XML and omits empty optional tags', () {
      final xml = buildComicInfoXml(
        series: 'A & B <Series>',
        title: 'Chapter "1" \'Special\'',
        number: 1.5,
        writers: ['Author One', ''],
        genres: ['Action', 'Drama'],
        publishedAt: DateTime(2025, 3, 9),
        pageCount: 24,
      );
      expect(xml, contains('<Series>A &amp; B &lt;Series&gt;</Series>'));
      expect(
        xml,
        contains('<Title>Chapter &quot;1&quot; &apos;Special&apos;</Title>'),
      );
      expect(xml, contains('<Number>1.5</Number>'));
      expect(xml, contains('<Writer>Author One</Writer>'));
      expect(xml, contains('<Genre>Action, Drama</Genre>'));
      expect(xml, contains('<Year>2025</Year>'));
      expect(xml, contains('<Month>3</Month>'));
      expect(xml, contains('<Day>9</Day>'));
      expect(xml, contains('<PageCount>24</PageCount>'));
      expect(xml, isNot(contains('<Summary>')));
      expect(xml, isNot(contains('<ScanInformation>')));
    });

    test('retries transient page error, resumes from _tmp, writes ComicInfo.xml, and renames atomically', () async {
      final tmpRoot = await Directory.systemTemp.createTemp('koma_p1_dl_');
      addTearDown(() async {
        if (await tmpRoot.exists()) await tmpRoot.delete(recursive: true);
      });

      final source = _StubSource(
        id: 'dlsrc',
        pageUrls: const [
          'https://example.test/p0.jpg',
          'https://example.test/p1.jpg',
        ],
      );
      const entry = SourceEntry(
        sourceId: 'dlsrc',
        key: 'k1',
        title: 'Test Manga',
        coverUrl: '',
      );
      const chapter = Chapter(id: 'ch1', number: 1, title: 'Ch. 1');

      final store = DownloadStore();
      final tempDir = Directory('${tmpRoot.path}/stub_dlsrc_k1/ch1_tmp');

      final requested = <String>[];
      final delays = <Duration>[];
      var p1Attempts = 0;

      final service = DownloadService(
        store: store,
        root: tmpRoot,
        sources: [source],
        availableSpaceProvider: (_) async => 10 * 1024 * 1024 * 1024,
        delay: (d) async {
          delays.add(d);
        },
        fetcher: (url, _) async {
          requested.add(url);
          if (url.endsWith('p1.jpg')) {
            p1Attempts++;
            if (p1Attempts < 3) {
              throw DioException.connectionError(
                requestOptions: RequestOptions(path: url),
                reason: 'transient blip',
              );
            }
          }
          return Uint8List.fromList([5, 6, 7, 8]);
        },
      );

      await service.initialize();
      // Pre-seed _tmp directory with page 0 already saved (as left by a prior
      // failed download before retry/resume).
      await tempDir.create(recursive: true);
      await File('${tempDir.path}/0.jpg').writeAsBytes([1, 2, 3, 4]);

      await service.enqueue('stub_dlsrc_k1', source, entry, [chapter]);
      await service.onIdle;

      // Page 0 was reused from _tmp; page 1 retried twice before succeeding.
      expect(requested.where((u) => u.endsWith('p0.jpg')), isEmpty);
      expect(p1Attempts, 3);
      expect(
        delays,
        containsAll([const Duration(seconds: 2), const Duration(seconds: 4)]),
      );

      final finalDir = Directory('${tmpRoot.path}/stub_dlsrc_k1/ch1');
      expect(await finalDir.exists(), isTrue);
      expect(await tempDir.exists(), isFalse);
      final comicInfo = File('${finalDir.path}/ComicInfo.xml');
      expect(await comicInfo.exists(), isTrue);
      expect(
        await comicInfo.readAsString(),
        contains('<Series>Test Manga</Series>'),
      );
      await service.clearQueue();
      service.dispose();
    });

    test('moveToTop, moveToBottom, and cancelSeries reorder and prune queued tasks', () async {
      final tmpRoot = await Directory.systemTemp.createTemp('koma_p1_q_');
      addTearDown(() async {
        if (await tmpRoot.exists()) await tmpRoot.delete(recursive: true);
      });

      final gate = Completer<Uint8List>();
      final source = _StubSource(
        id: 'qsrc',
        pageUrls: const ['https://example.test/0.jpg'],
      );
      final service = DownloadService(
        store: DownloadStore(),
        root: tmpRoot,
        sources: [source],
        availableSpaceProvider: (_) async => 10 * 1024 * 1024 * 1024,
        delay: (_) async {},
        fetcher: (_, _) => gate.future,
      );
      await service.initialize();

      const e1 = SourceEntry(
        sourceId: 'qsrc',
        key: 'a',
        title: 'Series A',
        coverUrl: '',
      );
      const e2 = SourceEntry(
        sourceId: 'qsrc',
        key: 'b',
        title: 'Series B',
        coverUrl: '',
      );

      // Task c0 becomes active immediately.
      await service.enqueue('ka', source, e1, const [
        Chapter(id: 'c0', number: 0, title: '0'),
        Chapter(id: 'c1', number: 1, title: '1'),
      ]);
      await service.enqueue('kb', source, e2, const [
        Chapter(id: 'c2', number: 2, title: '2'),
      ]);
      await service.enqueue('ka', source, e1, const [
        Chapter(id: 'c3', number: 3, title: '3'),
      ]);

      service.moveToTop('ka', 'c3');
      expect(service.queue, ['c3', 'c1', 'c2']);

      service.moveToBottom('ka', 'c3');
      expect(service.queue, ['c1', 'c2', 'c3']);

      await service.cancelSeries('ka');
      // After cancelling ka (including active c0), c2 immediately promotes to active.
      expect([...service.activeTasks, ...service.queue], ['c2']);

      if (!gate.isCompleted) gate.complete(Uint8List.fromList([1, 2]));
      await service.clearQueue();
      service.dispose();
    });

    test('DownloadCleanupPrefs autoDownloadAheadCount and grace buffer work', () async {
      final prefs = DownloadCleanupPrefs();
      final deleted = <String>[];
      prefs.onDeleteChapter = (key, ch) => deleted.add('$key:$ch');

      await prefs.setAutoDownloadAheadCount(15);
      expect(prefs.autoDownloadAheadCount, 10);
      await prefs.setAutoDownloadAheadCount(0);
      expect(prefs.autoDownloadAheadCount, 1);

      await prefs.setAutoDeleteAfterReading(true);
      await prefs.setRemoveAfterReadSlots(2);
      expect(prefs.recordReadForGraceCleanup(key: 's1', chapterId: 'c1'), isEmpty);
      expect(prefs.recordReadForGraceCleanup(key: 's1', chapterId: 'c2'), isEmpty);
      expect(prefs.recordReadForGraceCleanup(key: 's1', chapterId: 'c3'), ['c1']);
      expect(deleted, ['s1:c1']);
    });
  });

  group('P1.#8 In-library badge, global progress, and duplicate title warning', () {
    testWidgets('SourceEntryCard shows badge only when inLibrary is true', (tester) async {
      const entry = SourceEntry(
        sourceId: 's',
        key: 'k',
        title: 'Alpha',
        coverUrl: '',
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.buildTheme(
            preset: AppThemePreset.monochrome,
            brightness: Brightness.dark,
          ),
          home: Scaffold(
            body: Row(
              children: [
                SizedBox(
                  width: 160,
                  child: SourceEntryCard(
                    entry: entry,
                    inLibrary: false,
                    onTap: () {},
                  ),
                ),
                SizedBox(
                  width: 160,
                  child: SourceEntryCard(
                    entry: entry,
                    inLibrary: true,
                    onTap: () {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      expect(
        find.byKey(const ValueKey('source_entry_in_library_badge')),
        findsOneWidget,
      );
      expect(find.text('In library'), findsOneWidget);
    });

    test('GlobalSearchController reports totalCount, completedCount, and isSearching', () async {
      final s1 = _StubSource(
        id: 's1',
        searchResults: const [
          SourceEntry(sourceId: 's1', key: '1', title: 'One', coverUrl: ''),
        ],
      );
      final s2 = _StubSource(id: 's2', searchResults: const []);
      final catalog = CatalogProvider(chapterSources: [s1, s2]);
      final controller = GlobalSearchController(catalog: catalog);

      await controller.search('one', [s1, s2]);

      expect(controller.totalCount, 2);
      expect(controller.completedCount, 2);
      expect(controller.isSearching, isFalse);
      controller.dispose();
    });

    test('findDuplicateLibraryTitles matches normalized titles and excludes self', () {
      final saved = [
        _makeBookmark('k1', 'Solo Leveling!'),
        _makeBookmark('k2', 'solo-leveling'),
        _makeBookmark('k3', 'Other Title'),
      ];
      final dups = findDuplicateLibraryTitles(
        saved,
        title: 'Solo Leveling',
        excludeKey: 'k1',
      );
      expect(dups.map((b) => b.key).toList(), ['k2']);
    });
  });

  group('P1.#3 Persistent update errors store, provider, and screen', () {
    test('KomaDatabase v7 creates update_errors table and UpdateErrorStore round-trips', () async {
      final db = KomaDatabase(
        factory: databaseFactoryFfi,
        pathOverride: inMemoryDatabasePath,
      );
      final store = UpdateErrorStore(database: db);
      const entry = UpdateErrorEntry(
        bookmarkKey: 'k1',
        title: 'Failed Series',
        coverUrl: '',
        sourceId: 's1',
        sourceKey: 'sk1',
        errorType: 'Cloudflare',
        errorMessage: 'Cloudflare challenge required',
        occurredAtMs: 123456,
      );

      await store.upsert(entry);
      final all = await store.loadAll();
      expect(all.length, 1);
      expect(all.first.errorType, 'Cloudflare');
      await store.remove('k1');
      expect(await store.loadAll(), isEmpty);
      await db.close();
    });

    test('classifyUpdateError categorizes errors accurately', () {
      expect(classifyUpdateError('Cloudflare challenge').$1, 'Cloudflare');
      expect(classifyUpdateError(TimeoutException('slow')).$1, 'Network / Timeout');
      expect(classifyUpdateError('Source missing from registry').$1, 'Source Missing');
      expect(classifyUpdateError('HTTP 503 Service Unavailable').$1, 'HTTP Error');
      expect(classifyUpdateError(const FormatException('bad json')).$1, 'Parse Error');
      expect(classifyUpdateError('boom').$1, 'Extension Error');
    });

    test('UpdatesProvider persists error and auto-clears on successful retry', () async {
      final errStore = UpdateErrorStore.inMemory();
      final provider = UpdatesProvider(errorStore: errStore);
      final bm = _makeBookmark('stub_fail_k1', 'Failing Manga', sourceId: 'fail');

      final failingSource = _StubSource(
        id: 'fail',
        chaptersError: 'HTTP 502 Bad Gateway',
      );
      final ok = await provider.retryError(bm, [failingSource]);
      expect(ok, isFalse);
      expect(provider.persistentErrors.length, 1);
      expect(provider.persistentErrors.first.errorType, 'HTTP Error');

      final healthySource = _StubSource(
        id: 'fail',
        chapterList: const [Chapter(id: 'c1', number: 1, title: 'Ch. 1')],
      );
      final retried = await provider.retryError(bm, [healthySource]);
      expect(retried, isTrue);
      expect(provider.persistentErrors, isEmpty);
      provider.dispose();
    });

    testWidgets('UpdateErrorsScreen groups entries and Clear all wipes them', (tester) async {
      final errStore = UpdateErrorStore.inMemory();
      await errStore.upsert(
        const UpdateErrorEntry(
          bookmarkKey: 'k1',
          title: 'CF Manga',
          coverUrl: '',
          sourceId: 's1',
          sourceKey: 'sk1',
          errorType: 'Cloudflare',
          errorMessage: 'Challenge',
          occurredAtMs: 200,
        ),
      );
      await errStore.upsert(
        const UpdateErrorEntry(
          bookmarkKey: 'k2',
          title: 'Timeout Manga',
          coverUrl: '',
          sourceId: 's1',
          sourceKey: 'sk2',
          errorType: 'Network / Timeout',
          errorMessage: 'Timed out',
          occurredAtMs: 100,
        ),
      );

      final updates = UpdatesProvider(errorStore: errStore);
      await updates.loadPersisted();
      final bookmarks = BookmarkProvider();
      final catalog = CatalogProvider(chapterSources: const []);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: updates),
            ChangeNotifierProvider.value(value: bookmarks),
            ChangeNotifierProvider.value(value: catalog),
          ],
          child: MaterialApp(
            theme: AppTheme.buildTheme(
              preset: AppThemePreset.monochrome,
              brightness: Brightness.dark,
            ),
            home: const UpdateErrorsScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('CF Manga'), findsOneWidget);
      expect(find.text('Timeout Manga'), findsOneWidget);
      await tester.tap(find.text('Clear all'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(updates.persistentErrors, isEmpty);
    });

    testWidgets(
      'UpdateErrorsScreen removes persisted error from UI when Retry succeeds with no new chapters',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final errStore = UpdateErrorStore.inMemory();
        await errStore.upsert(
          const UpdateErrorEntry(
            bookmarkKey: 'stub_s1_sk1',
            title: 'Recovered Manga',
            coverUrl: '',
            sourceId: 's1',
            sourceKey: 'sk1',
            errorType: 'Network / Timeout',
            errorMessage: 'Timed out',
            occurredAtMs: 200,
          ),
        );

        final source = _StubSource(
          id: 's1',
          chapterList: const [Chapter(id: 'c1', number: 1, title: 'Ch. 1')],
        );
        final updates = UpdatesProvider(errorStore: errStore);
        await updates.loadPersisted();

        final bookmarks = BookmarkProvider();
        await bookmarks.toggleEntry(
          key: 'stub_s1_sk1',
          sourceId: 's1',
          sourceKey: 'sk1',
          title: 'Recovered Manga',
          coverUrl: '',
        );
        final catalog = CatalogProvider(chapterSources: [source]);

        var notifications = 0;
        updates.addListener(() => notifications++);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: updates),
              ChangeNotifierProvider.value(value: bookmarks),
              ChangeNotifierProvider.value(value: catalog),
            ],
            child: MaterialApp(
              theme: AppTheme.buildTheme(
                preset: AppThemePreset.monochrome,
                brightness: Brightness.dark,
              ),
              home: const UpdateErrorsScreen(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text('Recovered Manga'), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);

        await tester.tap(find.text('Retry'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(notifications, greaterThan(0));
        expect(updates.persistentErrors, isEmpty);
        expect(await errStore.loadAll(), isEmpty);
        expect(find.text('Recovered Manga'), findsNothing);
        expect(find.text('No update errors'), findsOneWidget);
        expect(find.text('Updated Recovered Manga'), findsOneWidget);
      },
    );

    testWidgets(
      'UpdateErrorsScreen keeps error in UI when Retry fails',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final errStore = UpdateErrorStore.inMemory();
        await errStore.upsert(
          const UpdateErrorEntry(
            bookmarkKey: 'stub_s1_sk1',
            title: 'Still Failing Manga',
            coverUrl: '',
            sourceId: 's1',
            sourceKey: 'sk1',
            errorType: 'HTTP Error',
            errorMessage: 'HTTP 503',
            occurredAtMs: 200,
          ),
        );

        final failingSource = _StubSource(
          id: 's1',
          chaptersError: 'HTTP 502 Bad Gateway',
        );
        final updates = UpdatesProvider(errorStore: errStore);
        await updates.loadPersisted();

        final bookmarks = BookmarkProvider();
        await bookmarks.toggleEntry(
          key: 'stub_s1_sk1',
          sourceId: 's1',
          sourceKey: 'sk1',
          title: 'Still Failing Manga',
          coverUrl: '',
        );
        final catalog = CatalogProvider(chapterSources: [failingSource]);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: updates),
              ChangeNotifierProvider.value(value: bookmarks),
              ChangeNotifierProvider.value(value: catalog),
            ],
            child: MaterialApp(
              theme: AppTheme.buildTheme(
                preset: AppThemePreset.monochrome,
                brightness: Brightness.dark,
              ),
              home: const UpdateErrorsScreen(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        await tester.tap(find.text('Retry'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));

        expect(updates.persistentErrors.length, 1);
        expect(find.text('Still Failing Manga'), findsOneWidget);
        expect(find.text('Retry'), findsOneWidget);
        expect(find.text('Retry failed for Still Failing Manga'), findsOneWidget);
      },
    );
  });

  group('P1.#15 Library tri-state filters, rich search, grouping & sorts', () {
    test('tri-state filters, LibraryQuery persistence, rich search, and 0-sinking sorts', () async {
      final a = _makeBookmark(
        'a',
        'Dragon Quest',
        sourceId: 'mangadex',
        unreadCount: 0,
        score100: 0,
        updatedAt: DateTime(2026, 1, 1),
      );
      final b = _makeBookmark(
        'b',
        'Dragon Ball',
        sourceId: 'local',
        unreadCount: 3,
        score100: 80,
        updatedAt: DateTime(2026, 1, 3),
      );
      final c = _makeBookmark(
        'c',
        'Frieren',
        sourceId: 'mangadex',
        unreadCount: 7,
        score100: 95,
        updatedAt: DateTime(2026, 1, 2),
      );

      final searched = applyLibraryPipeline(
        [a, b, c],
        const LibraryQuery(search: 'dragon -local'),
        searchableMeta: (bm) => bm.key == 'a' ? 'Fantasy' : '',
      );
      expect(searched.map((x) => x.key).toList(), ['a']);

      final excludeUnread = applyLibraryPipeline(
        [a, b, c],
        const LibraryQuery(unreadFilter: LibraryFilterState.exclude),
      );
      expect(excludeUnread.map((x) => x.key).toList(), ['a']);

      final byUnreadAsc = applyLibraryPipeline(
        [a, b, c],
        const LibraryQuery(sort: LibrarySort.unreadCount, ascending: true),
      );
      expect(byUnreadAsc.map((x) => x.key).toList(), ['b', 'c', 'a']);

      final byScoreDesc = applyLibraryPipeline(
        [a, b, c],
        const LibraryQuery(sort: LibrarySort.trackerMean, ascending: false),
      );
      expect(byScoreDesc.map((x) => x.key).toList(), ['c', 'b', 'a']);

      final byAdded = applyLibraryPipeline(
        [a, b, c],
        const LibraryQuery(sort: LibrarySort.dateAdded, ascending: true),
        dateAddedAt: (bm) => switch (bm.key) {
          'c' => DateTime(2025, 1, 1),
          'a' => DateTime(2025, 2, 1),
          _ => DateTime(2025, 3, 1),
        },
      );
      expect(byAdded.map((x) => x.key).toList(), ['c', 'a', 'b']);

      const q = LibraryQuery(
        downloadedFilter: LibraryFilterState.exclude,
        groupBy: LibraryGroupBy.source,
      );
      await q.save();
      final loaded = await LibraryQuery.load();
      expect(loaded.downloadedFilter, LibraryFilterState.exclude);
      expect(loaded.groupBy, LibraryGroupBy.source);
    });
  });

  group('P1.#16 Tracker repeating status, score formats, dates, private & remote delete', () {
    test('TrackerStatus.repeating round-trips cleanly', () {
      expect(trackerStatusFor('REPEATING'), TrackerStatus.repeating);
      expect(anilistStatusFor(TrackerStatus.repeating), 'REPEATING');
      expect(trackerStatusLabel(TrackerStatus.repeating), 'Rereading');
    });

    test('formatTrackerScore and normalizeTrackerScore handle all 6 formats', () {
      expect(formatTrackerScore(85, kScoreFormatPoint100), '85/100');
      expect(formatTrackerScore(85, kScoreFormatPoint10Decimal), '8.5/10');
      expect(formatTrackerScore(84, kScoreFormatPoint10), '8/10');
      expect(formatTrackerScore(80, kScoreFormatPoint5), '4/5');
      expect(formatTrackerScore(85, kScoreFormatPoint3), '3/3');
      expect(formatTrackerScore(75, kScoreFormatHalfStars), '7.5/10');
      expect(formatTrackerScore(0, kScoreFormatPoint100), 'Unrated');

      expect(normalizeTrackerScore(85, kScoreFormatPoint100), 85);
      expect(normalizeTrackerScore(8.5, kScoreFormatPoint10Decimal), 85);
      expect(normalizeTrackerScore(8, kScoreFormatPoint10), 80);
      expect(normalizeTrackerScore(4, kScoreFormatPoint5), 80);
      expect(normalizeTrackerScore(2, kScoreFormatPoint3), 60);
      expect(normalizeTrackerScore(7.5, kScoreFormatHalfStars), 75);
    });

    test('AniListApiClient sends dates/private in saveEntry and supports deleteEntry', () async {
      final bodies = <Map<String, dynamic>>[];
      final mockClient = MockClient((req) async {
        final decoded = jsonDecode(req.body) as Map<String, dynamic>;
        bodies.add(decoded);
        final query = decoded['query'] as String;
        if (query.contains('DeleteMediaListEntry')) {
          return http.Response(
            jsonEncode({'data': {'DeleteMediaListEntry': {'deleted': true}}}),
            200,
          );
        }
        return http.Response(
          jsonEncode({'data': {'SaveMediaListEntry': {'id': 42}}}),
          200,
        );
      });

      final api = AniListApiClient(
        client: mockClient,
        minInterval: Duration.zero,
        sleep: (_) async {},
      );
      await api.saveEntry(
        accessToken: 'tok',
        mediaId: 10,
        status: TrackerStatus.repeating,
        startedAt: DateTime(2025, 4, 12),
        completedAt: DateTime(2025, 5, 1),
        isPrivate: true,
      );
      final saveVars = bodies.last['variables'] as Map<String, dynamic>;
      expect(saveVars['status'], 'REPEATING');
      expect(saveVars['startedAt'], {'year': 2025, 'month': 4, 'day': 12});
      expect(saveVars['completedAt'], {'year': 2025, 'month': 5, 'day': 1});
      expect(saveVars['private'], isTrue);

      final deleted = await api.deleteEntry(accessToken: 'tok', entryId: 42);
      expect(deleted, isTrue);
    });

    test('MAL and Kitsu APIs forward repeating, dates, and private flags', () async {
      String? malBody;
      final malClient = MockClient((req) async {
        malBody = req.body;
        return http.Response('{}', 200);
      });
      final malApi = MalTrackerApiClient(
        client: malClient,
        minRequestInterval: Duration.zero,
        delay: (_) async {},
      );
      await malApi.updateMangaListStatus(
        accessToken: 'tok',
        mangaId: 1,
        status: TrackerStatus.repeating,
        startDate: DateTime(2025, 1, 2),
        finishDate: DateTime(2025, 2, 3),
      );
      expect(malBody, contains('is_rereading=true'));
      expect(malBody, contains('start_date=2025-01-02'));
      expect(malBody, contains('finish_date=2025-02-03'));

      Map<String, dynamic>? kitsuBody;
      final kitsuClient = MockClient((req) async {
        kitsuBody = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(jsonEncode({'data': {'id': '99'}}), 200);
      });
      final kitsuApi = KitsuTrackerApiClient(
        client: kitsuClient,
        minRequestInterval: Duration.zero,
        delay: (_) async {},
      );
      await kitsuApi.upsertLibraryEntry(
        accessToken: 'tok',
        userId: '7',
        mangaId: 1,
        status: TrackerStatus.repeating,
        startedAt: DateTime.utc(2025, 1, 2),
        finishedAt: DateTime.utc(2025, 2, 3),
        isPrivate: true,
      );
      final attrs = (kitsuBody!['data'] as Map)['attributes'] as Map;
      expect(attrs['reconsuming'], isTrue);
      expect(attrs['private'], isTrue);
      expect(attrs['startedAt'], contains('2025-01-02'));
      expect(attrs['finishedAt'], contains('2025-02-03'));
    });
  });
}
