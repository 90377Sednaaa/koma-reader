import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/screens/profile/download_queue_screen.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/connectivity_monitor.dart';
import 'package:koma/services/download_cache_manager.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:koma/widgets/cover_image.dart';
import 'package:koma/widgets/downloaded_manga_sheet.dart';

/// Minimal valid 1x1 PNG bytes written onto disk so `FileImage` decodes
/// genuine local downloaded pages just like on Android.
final Uint8List _kValidPngBytes = Uint8List.fromList(const [
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

class _FakeBookmarkStore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _MemTrackerRepo implements TrackerRepository {
  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async => null;
  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      const Stream.empty();
  @override
  Future<void> saveAccount(String uid, TrackerAccount account) async {}
  @override
  Future<void> deleteAccount(String uid, String trackerId) async {}
  @override
  Stream<List<TrackerMangaMapping>> watchMappings(
          String uid, String trackerId) =>
      const Stream.empty();
  @override
  Future<List<TrackerMangaMapping>> fetchMappings(
          String uid, String trackerId) async =>
      const [];
  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async {}
  @override
  Future<void> deleteMapping(
          String uid, String trackerId, int trackerMangaId) async {}
}

class _OfflineMihonLikeSource extends ChapterSource {
  _OfflineMihonLikeSource({
    this.sourceId = 'mihon_12345',
    this.returnEmptyInsteadOfThrow = false,
    this.headers = const {'Referer': 'https://ext.example/'},
  });

  final String sourceId;
  final bool returnEmptyInsteadOfThrow;
  final Map<String, String> headers;

  @override
  String get id => sourceId;
  @override
  String get name => 'ExtSource';
  @override
  String get keyPrefix => 'mx';
  @override
  Map<String, String> get imageHeaders => headers;
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    if (returnEmptyInsteadOfThrow) return const [];
    throw const SocketException('Offline');
  }

  @override
  Future<List<String>> pages(Chapter chapter) async =>
      throw const SocketException('Offline');

  @override
  Future<SourceEntry> details(SourceEntry entry) async =>
      throw const SocketException('Offline');

  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];

  @override
  Future<SourceFeedPage> discover(
          {int page = 1,
          SourceFeed feed = SourceFeed.latest,
          Map<String, dynamic> extraParams = const {}}) async =>
      const SourceFeedPage.empty();
}

List<Chapter> _catalog(int count) => [
      for (var i = 1; i <= count; i++)
        Chapter(
          id: 'c$i',
          number: i.toDouble(),
          title: 'Chapter $i',
          publishedAt: DateTime(2025, 3, 1).add(Duration(days: i)),
        ),
    ];

List<String> _urlsFor(String chapterId, int pages) => [
      for (var i = 0; i < pages; i++)
        'https://cdn.ext.example/$chapterId/p$i.png',
    ];

Future<void> _writeDownloadedChapter({
  required Directory root,
  required DownloadStore store,
  required String key,
  required String sourceId,
  required String sourceKey,
  required String title,
  required String coverUrl,
  required Chapter chapter,
  required int pageCount,
  List<Chapter>? fullCatalog,
}) async {
  await store.recordTitle(
    key,
    sourceId: sourceId,
    sourceKey: sourceKey,
    title: title,
    coverUrl: coverUrl,
  );
  final urls = _urlsFor(chapter.id, pageCount);
  final safeKey = DownloadStore.sanitize(key);
  final safeCh = DownloadStore.sanitize(chapter.id);
  final dir = Directory('${root.path}/$safeKey/$safeCh');
  dir.createSync(recursive: true);
  for (var i = 0; i < urls.length; i++) {
    File('${dir.path}/$i.png').writeAsBytesSync(_kValidPngBytes, flush: true);
  }
  await store.recordChapter(
    key,
    chapter.id,
    label: chapter.label,
    number: chapter.number,
    pages: urls,
    bytes: urls.length * _kValidPngBytes.length,
  );
  if (fullCatalog != null) {
    await store.recordTitleMetadata(
      key,
      allChapters: fullCatalog,
    );
  }
}

void _expectNotOnEndScreen() {
  expect(find.text('FINISHED'), findsNothing,
      reason: 'opening a downloaded chapter must not land on FINISHED');
  expect(find.text('NO MORE CHAPTERS'), findsNothing,
      reason: 'opening a downloaded chapter must not land on NO MORE CHAPTERS');
  expect(find.text('START OF BOOK'), findsNothing,
      reason: 'opening a downloaded chapter must not land on START OF BOOK');
}

Future<void> _settle(WidgetTester tester, {int steps = 12}) async {
  for (var i = 0; i < steps; i++) {
    await tester.pump(const Duration(milliseconds: 80));
  }
}

void main() {
  late Directory root;
  late DownloadStore store;

  const providerChannel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    Intl.defaultLocale = 'en_US';
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('koma_offline_fixes_test');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(providerChannel, (call) async {
      switch (call.method) {
        case 'getTemporaryDirectory':
        case 'getApplicationDocumentsDirectory':
        case 'getApplicationSupportDirectory':
          return root.path;
        default:
          return null;
      }
    });
    store = DownloadStore();
    await store.load();
    onlineCheckOverride = null;
  });

  tearDown(() async {
    onlineCheckOverride = null;
    DownloadAwareCacheManager.instance = null;
    PaintingBinding.instance.imageCache.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(providerChannel, null);
    Intl.defaultLocale = null;
    try {
      if (await root.exists()) await root.delete(recursive: true);
    } catch (_) {
      // Windows can hold a decoded FileImage handle briefly past test exit.
    }
  });

  group('Offline non-downloaded chapter toast & first downloaded chapter open',
      () {
    testWidgets(
      'DetailScreen offline tap on non-downloaded chapter shows "Chapter not downloaded" and tapping first downloaded chapter opens page 1',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({
          'reader_mode': 'vertical',
          'reader_display_cutout': false,
        });

        final source = _OfflineMihonLikeSource();
        const entry = SourceEntry(
          sourceId: 'mihon_12345',
          key: 'S1',
          title: 'Soloist',
          coverUrl: 'https://cdn.ext.example/cover.jpg',
        );
        final key = Bookmark.keyFor(prefix: source.keyPrefix, key: entry.key);
        final fullCatalog = _catalog(5);

        await _writeDownloadedChapter(
          root: root,
          store: store,
          key: key,
          sourceId: source.id,
          sourceKey: entry.key,
          title: entry.title,
          coverUrl: entry.coverUrl,
          chapter: fullCatalog[0],
          pageCount: 4,
          fullCatalog: fullCatalog,
        );
        DownloadAwareCacheManager.instance =
            DownloadAwareCacheManager(store: store, root: root);

        final connController = StreamController<List<ConnectivityResult>>();
        final monitor = ConnectivityMonitor(
          streamOverride: connController.stream,
        )..start();
        connController.add([ConnectivityResult.none]);
        await Future<void>.microtask(() {});
        addTearDown(() async {
          await monitor.dispose();
          await connController.close();
        });

        final service = DownloadService(
          store: store,
          root: root,
          sources: [source],
        );
        addTearDown(service.dispose);

        final bookmarks = BookmarkProvider(
          uid: 'u',
          store: _FakeBookmarkStore(),
          localProgress: LocalProgressStore(),
        );
        await bookmarks.ensureLocalProgressLoaded();
        addTearDown(bookmarks.dispose);

        final tracker = TrackerProvider(
          uid: 'u',
          bookmarks: bookmarks,
          repository: _MemTrackerRepo(),
          tokenStore: TrackerTokenStore(
            read: (_) async => null,
            write: (_, _) async {},
            delete: (_) async {},
          ),
        );
        addTearDown(tracker.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<ConnectivityMonitor>.value(value: monitor),
              ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
              ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
              ChangeNotifierProvider<CatalogProvider>.value(
                value: CatalogProvider(chapterSources: [source]),
              ),
              ChangeNotifierProvider<DownloadService>.value(value: service),
            ],
            child: MaterialApp(
              theme: AppTheme.pureDark,
              home: Builder(
                builder: (context) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const MangaDetailScreen(),
                        settings: const RouteSettings(arguments: entry),
                      ),
                    );
                  });
                  return const Scaffold(body: SizedBox.shrink());
                },
              ),
            ),
          ),
        );
        await _settle(tester);

        // Tap Chapter 2 (NOT downloaded) -> must display "Chapter not downloaded".
        await tester.tap(find.text('Ch. 2').first);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(find.text('Chapter not downloaded'), findsOneWidget);
        expect(find.text('No chapter downloaded'), findsNothing);
        expect(find.byType(ReaderScreen), findsNothing);

        // Now tap Chapter 1 (FIRST downloaded chapter) -> opens on page 1,
        // never jumping to the end screen.
        await tester.tap(find.text('Ch. 1').first);
        await _settle(tester, steps: 16);

        expect(find.byType(ReaderScreen), findsOneWidget);
        final readerState =
            tester.state<ReaderScreenState>(find.byType(ReaderScreen));
        expect(readerState.debugChapterIndex, 0);
        expect(readerState.debugPageIndex, 0);
        expect(readerState.debugChapters?.first.id, 'c1');
        _expectNotOnEndScreen();
      },
    );
  });

  group('Opening first downloaded chapter never goes to end screen', () {
    for (final mode in ['vertical', 'ltr', 'rtl']) {
      testWidgets(
        'opening the first downloaded chapter (single download from full catalog, real PNG files, $mode mode) lands on page 1',
        (tester) async {
          tester.view.physicalSize = const Size(800, 1600);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          SharedPreferences.setMockInitialValues({
            'reader_mode': mode,
            'reader_display_cutout': false,
          });

          final source = _OfflineMihonLikeSource();
          const entry = SourceEntry(
            sourceId: 'mihon_12345',
            key: 'S1',
            title: 'Soloist',
            coverUrl: '',
          );
          final key = Bookmark.keyFor(prefix: source.keyPrefix, key: entry.key);
          final fullCatalog = _catalog(30);

          await _writeDownloadedChapter(
            root: root,
            store: store,
            key: key,
            sourceId: source.id,
            sourceKey: entry.key,
            title: entry.title,
            coverUrl: '',
            chapter: fullCatalog[0],
            pageCount: 6,
            fullCatalog: fullCatalog,
          );
          DownloadAwareCacheManager.instance =
              DownloadAwareCacheManager(store: store, root: root);

          final bookmarks = BookmarkProvider(
            uid: 'u',
            store: _FakeBookmarkStore(),
            localProgress: LocalProgressStore(),
          );
          addTearDown(bookmarks.dispose);

          await tester.pumpWidget(
            MultiProvider(
              providers: [
                ChangeNotifierProvider<BookmarkProvider>.value(
                  value: bookmarks,
                ),
              ],
              child: MaterialApp(
                theme: AppTheme.pureDark,
                home: ReaderScreen(
                  source: source,
                  entry: entry,
                  initialChapters: fullCatalog,
                  allChapters: fullCatalog,
                  initialChapterIndex: 0,
                  resumePage: 0,
                  // Exact non-null arguments DetailScreen passes (used to run
                  // _applyPages synchronously inside initState).
                  hiddenOrigins: const <String>{},
                  downloadedOnly: false,
                ),
              ),
            ),
          );
          await _settle(tester, steps: 16);

          final state =
              tester.state<ReaderScreenState>(find.byType(ReaderScreen));
          expect(state.debugChapters?.length, 1);
          expect(state.debugChapters?.first.id, 'c1');
          expect(state.debugChapterIndex, 0);
          expect(state.debugPageIndex, 0);
          _expectNotOnEndScreen();
        },
      );
    }

    testWidgets(
      'opening the first downloaded chapter when earlier chapters are not downloaded (Ch. 5 of 30) lands on page 1',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({'reader_mode': 'vertical'});

        final source = _OfflineMihonLikeSource(returnEmptyInsteadOfThrow: true);
        const entry = SourceEntry(
          sourceId: 'mihon_12345',
          key: 'S2',
          title: 'Later Start',
          coverUrl: '',
        );
        final key = Bookmark.keyFor(prefix: source.keyPrefix, key: entry.key);
        final fullCatalog = _catalog(30);

        for (final ch in fullCatalog.sublist(4, 7)) {
          await _writeDownloadedChapter(
            root: root,
            store: store,
            key: key,
            sourceId: source.id,
            sourceKey: entry.key,
            title: entry.title,
            coverUrl: '',
            chapter: ch,
            pageCount: 5,
            fullCatalog: fullCatalog,
          );
        }
        DownloadAwareCacheManager.instance =
            DownloadAwareCacheManager(store: store, root: root);

        final connController = StreamController<List<ConnectivityResult>>();
        final monitor = ConnectivityMonitor(
          streamOverride: connController.stream,
        )..start();
        connController.add([ConnectivityResult.none]);
        await Future<void>.microtask(() {});
        addTearDown(() async {
          await monitor.dispose();
          await connController.close();
        });

        final bookmarks = BookmarkProvider(
          uid: 'u',
          store: _FakeBookmarkStore(),
          localProgress: LocalProgressStore(),
        );
        addTearDown(bookmarks.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              Provider<ConnectivityMonitor>.value(value: monitor),
              ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
            ],
            child: MaterialApp(
              theme: AppTheme.pureDark,
              home: ReaderScreen(
                source: source,
                entry: entry,
                initialChapters: fullCatalog,
                allChapters: fullCatalog,
                initialChapterIndex: 4, // Ch. 5, the first downloaded chapter
                resumePage: 0,
                hiddenOrigins: const <String>{},
                downloadedOnly: false,
              ),
            ),
          ),
        );
        await _settle(tester, steps: 16);

        final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
        expect(state.debugChapters?.map((c) => c.id).toList(),
            ['c5', 'c6', 'c7']);
        expect(state.debugChapterIndex, 0);
        expect(state.debugPageIndex, 0);
        _expectNotOnEndScreen();
      },
    );

    testWidgets(
      'marking a finished chapter unread resets stale last-page offset so re-opening lands on page 1',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({'reader_mode': 'vertical'});

        final source = _OfflineMihonLikeSource();
        const entry = SourceEntry(
          sourceId: 'mihon_12345',
          key: 'S3',
          title: 'Unread Reset',
          coverUrl: '',
        );
        final key = Bookmark.keyFor(prefix: source.keyPrefix, key: entry.key);
        final fullCatalog = _catalog(3);

        await _writeDownloadedChapter(
          root: root,
          store: store,
          key: key,
          sourceId: source.id,
          sourceKey: entry.key,
          title: entry.title,
          coverUrl: '',
          chapter: fullCatalog[0],
          pageCount: 5,
          fullCatalog: fullCatalog,
        );
        DownloadAwareCacheManager.instance =
            DownloadAwareCacheManager(store: store, root: root);

        final bookmarks = BookmarkProvider(
          uid: 'u',
          store: _FakeBookmarkStore(),
          localProgress: LocalProgressStore(),
        );
        await bookmarks.ensureLocalProgressLoaded();
        addTearDown(bookmarks.dispose);

        await bookmarks.saveProgress(
          manga: const Manga(id: 0, title: 'Unread Reset', coverUrl: ''),
          keyOverride: key,
          sourceId: source.id,
          sourceKey: entry.key,
          chapterId: 'c1',
          chapterLabel: 'Chapter 1',
          chapterIndex: 0,
          totalChapters: 3,
          page: 4,
          totalPages: 5,
          chapterCompleted: true,
        );
        await bookmarks.setChaptersRead(
          key: key,
          chapterIds: const ['c1'],
          read: false,
        );
        expect(bookmarks.progressFor(key)?.page, 0);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
            ],
            child: MaterialApp(
              theme: AppTheme.pureDark,
              home: ReaderScreen(
                source: source,
                entry: entry,
                initialChapters: fullCatalog,
                allChapters: fullCatalog,
                initialChapterIndex: 0,
                resumePage: 0,
                hiddenOrigins: const <String>{},
                downloadedOnly: false,
              ),
            ),
          ),
        );
        await _settle(tester, steps: 16);

        final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
        expect(state.debugChapterIndex, 0);
        expect(state.debugPageIndex, 0);
        _expectNotOnEndScreen();
      },
    );
  });

  group('Download queue & downloaded sheet cover loading', () {
    testWidgets(
      'DownloadQueueScreen passes nativeSourceId, httpHeaders, and fallback covers across Queue and Storage tabs',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final source = _OfflineMihonLikeSource(
          sourceId: 'mihon_98765',
          headers: const {'Referer': 'https://protected.example/'},
        );
        final key = Bookmark.keyFor(prefix: source.keyPrefix, key: 'S1');

        // Seed an already-downloaded chapter with a valid cover, then re-enqueue
        // another chapter with an EMPTY coverUrl — store must preserve the cover.
        await _writeDownloadedChapter(
          root: root,
          store: store,
          key: key,
          sourceId: source.id,
          sourceKey: 'S1',
          title: 'Protected Manga',
          coverUrl: 'https://protected.example/cover.jpg',
          chapter: _catalog(3)[0],
          pageCount: 2,
        );
        // Verify recordTitle never overwrites an existing cover with blank.
        await store.recordTitle(
          key,
          sourceId: source.id,
          sourceKey: 'S1',
          title: 'Protected Manga',
          coverUrl: '',
        );
        expect(
          store.titleOf(key)?['coverUrl'],
          'https://protected.example/cover.jpg',
        );

        final service = DownloadService(
          store: store,
          root: root,
          sources: [source],
          fetcher: (_, _) async => _kValidPngBytes,
          delay: (_) async {},
        );
        addTearDown(service.dispose);
        service.pause();

        await service.enqueue(
          key,
          source,
          const SourceEntry(
            sourceId: 'mihon_98765',
            key: 'S1',
            title: 'Protected Manga',
            coverUrl: '',
          ),
          [_catalog(3)[1], _catalog(3)[2]],
        );

        final bookmarks = BookmarkProvider(
          uid: 'u',
          store: _FakeBookmarkStore(),
          localProgress: LocalProgressStore(),
        );
        addTearDown(bookmarks.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<DownloadService>.value(value: service),
              ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
              ChangeNotifierProvider<CatalogProvider>.value(
                value: CatalogProvider(chapterSources: [source]),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.pureDark,
              home: const DownloadQueueScreen(),
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        // Queue tab covers must carry preserved coverUrl, nativeSourceId, and headers.
        final queueCovers =
            tester.widgetList<CoverImage>(find.byType(CoverImage)).toList();
        expect(queueCovers, isNotEmpty);
        for (final cover in queueCovers) {
          expect(cover.url, 'https://protected.example/cover.jpg');
          expect(cover.nativeSourceId, '98765');
          expect(
            cover.httpHeaders,
            const {'Referer': 'https://protected.example/'},
          );
        }

        // Switch to Storage tab and verify CoverImage there too.
        await tester.tap(find.text('Storage'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        final storageCovers =
            tester.widgetList<CoverImage>(find.byType(CoverImage)).toList();
        expect(storageCovers, hasLength(1));
        expect(storageCovers.single.url, 'https://protected.example/cover.jpg');
        expect(storageCovers.single.nativeSourceId, '98765');
        expect(
          storageCovers.single.httpHeaders,
          const {'Referer': 'https://protected.example/'},
        );
      },
    );

    testWidgets(
      'DownloadedMangaSheet passes nativeSourceId, httpHeaders, and BookmarkProvider fallback cover to CoverImage',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        final source = _OfflineMihonLikeSource(
          sourceId: 'mihon_54321',
          headers: const {'Referer': 'https://sheet.example/'},
        );
        final key = Bookmark.keyFor(prefix: source.keyPrefix, key: 'S9');

        await _writeDownloadedChapter(
          root: root,
          store: store,
          key: key,
          sourceId: source.id,
          sourceKey: 'S9',
          title: 'Fallback Cover Series',
          coverUrl: '',
          chapter: _catalog(1)[0],
          pageCount: 1,
        );

        final bookmarks = BookmarkProvider(
          uid: 'u',
          store: _FakeBookmarkStore(),
          localProgress: LocalProgressStore(),
        );
        await bookmarks.ensureLocalProgressLoaded();
        await bookmarks.toggleEntry(
          key: key,
          sourceId: source.id,
          sourceKey: 'S9',
          title: 'Fallback Cover Series',
          coverUrl: 'https://sheet.example/fallback.jpg',
        );
        addTearDown(bookmarks.dispose);

        final service = DownloadService(
          store: store,
          root: root,
          sources: [source],
          fetcher: (_, _) async => _kValidPngBytes,
          delay: (_) async {},
        );
        addTearDown(service.dispose);

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<DownloadService>.value(value: service),
              ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
              ChangeNotifierProvider<CatalogProvider>.value(
                value: CatalogProvider(chapterSources: [source]),
              ),
            ],
            child: MaterialApp(
              theme: AppTheme.pureDark,
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => ElevatedButton(
                    onPressed: () => showDownloadedMangaSheet(ctx),
                    child: const Text('Open'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Open'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));

        final covers =
            tester.widgetList<CoverImage>(find.byType(CoverImage)).toList();
        expect(covers, hasLength(1));
        expect(covers.single.url, 'https://sheet.example/fallback.jpg');
        expect(covers.single.nativeSourceId, '54321');
        expect(
          covers.single.httpHeaders,
          const {'Referer': 'https://sheet.example/'},
        );
      },
    );
  });
}
