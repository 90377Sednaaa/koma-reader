import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/manga_page_canvas.dart';
import 'package:koma/screens/reader/manga_paged_viewer.dart';
import 'package:koma/screens/reader/reader_page_image.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/download_cache_manager.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/widgets/marquee_text.dart';

class _NoopBookmarkStore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _ThreePageOnlineSource extends ChapterSource {
  @override
  String get id => 'test_src';
  @override
  String get name => 'Test';
  @override
  String get keyPrefix => 'md';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        Chapter(
          id: 'ch1',
          number: 1,
          title: 'Chapter 1',
          publishedAt: DateTime(2026, 1, 1),
        ),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async => const [
        'https://example.com/p1.png',
        'https://example.com/p2.png',
        'https://example.com/p3.png',
      ];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Future<List<SourceEntry>> search(
    String q, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();
}

class _OfflineFailingSource extends ChapterSource {
  @override
  String get id => 'ext_offline';
  @override
  String get name => 'Offline Ext';
  @override
  String get keyPrefix => 'ex';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    throw const SocketException('No internet connection');
  }

  @override
  Future<List<String>> pages(Chapter chapter) async {
    throw const SocketException('No internet connection');
  }

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Future<List<SourceEntry>> search(
    String q, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Priority 2 — Zoom Skip Bug', () {
    testWidgets(
      'MangaPagedViewer keeps FastPageScrollPhysics as parent when locked',
      (tester) async {
        final locked = ValueNotifier<bool>(true);
        addTearDown(locked.dispose);
        final controller = PageController();
        addTearDown(controller.dispose);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: MangaPagedViewer(
                itemCount: 4,
                pageController: controller,
                isZoomedListenable: locked,
                itemBuilder: (_, i) => Center(child: Text('Page $i')),
              ),
            ),
          ),
        );

        final pageView = tester.widget<PageView>(find.byType(PageView));
        expect(pageView.pageSnapping, isFalse);
        expect(pageView.physics, isA<NeverScrollableScrollPhysics>());
        expect(pageView.physics!.parent, isA<FastPageScrollPhysics>());
      },
    );

    testWidgets(
      'zooming on page 2, moving to page 3, and swiping back lands on page 2 without skipping',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});

        final bookmarks = BookmarkProvider(
          uid: 'u',
          store: _NoopBookmarkStore(),
          localProgress: LocalProgressStore(),
        );
        const entry = SourceEntry(
          sourceId: 'test_src',
          key: 'zoom-skip-1',
          title: 'Zoom Skip Title',
          coverUrl: '',
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
            ],
            child: MaterialApp(
              home: ReaderScreen(
                source: _ThreePageOnlineSource(),
                entry: entry,
              ),
            ),
          ),
        );
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 100));
        }

        final state = tester.state<ReaderScreenState>(
          find.byType(ReaderScreen),
        );
        // Move to page 1 (0-based, i.e. 2nd page) and zoom it in.
        state.debugJumpToPage(1);
        await tester.pump(const Duration(milliseconds: 100));
        expect(state.debugPageIndex, 1);

        final page1Canvas = tester.widget<MangaPageCanvas>(
          find.byType(MangaPageCanvas).first,
        );
        page1Canvas.controller.setTransform(
          zoom: 2.0,
          offset: Offset.zero,
          viewportSize: const Size(800, 1600),
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(state.debugPagedScaleForPage(1), closeTo(2.0, 0.01));

        // Move forward onto page 2 (unzoomed), then fling backward toward
        // zoomed page 1.
        state.debugJumpToPage(2);
        await tester.pump(const Duration(milliseconds: 100));
        expect(state.debugPageIndex, 2);

        await tester.fling(
          find.byType(MangaPagedViewer),
          const Offset(240, 0),
          1800,
        );
        for (var i = 0; i < 12; i++) {
          await tester.pump(const Duration(milliseconds: 80));
        }

        // Must land squarely on page 1 (NOT skip past it to page 0) AND
        // preserve page 1's zoom state.
        expect(state.debugPageIndex, 1);
        expect(state.debugPagedScaleForPage(1), closeTo(2.0, 0.01));
      },
    );
  });

  group('Priority 2 — Offline Loading UI & Download Chapter Misalignment', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('koma_offline_reader_');
    });

    tearDown(() async {
      DownloadAwareCacheManager.instance = null;
      if (tempDir.existsSync()) {
        try {
          await tempDir.delete(recursive: true);
        } catch (_) {}
      }
    });

    Future<DownloadStore> seedChapters80And81({
      required String bookmarkKey,
      required SourceEntry entry,
      required List<Chapter> catalog,
    }) async {
      final store = DownloadStore();
      await store.recordTitle(
        bookmarkKey,
        sourceId: entry.sourceId,
        title: entry.title,
        coverUrl: entry.coverUrl,
        sourceKey: entry.key,
      );

      final safeKey = DownloadStore.sanitize(bookmarkKey);
      final ch80Dir = Directory('${tempDir.path}/$safeKey/ch-80')
        ..createSync(recursive: true);
      final ch81Dir = Directory('${tempDir.path}/$safeKey/ch-81')
        ..createSync(recursive: true);
      final ch80P1 = File('${ch80Dir.path}/0.png')
        ..writeAsBytesSync(kTransparentPixel);
      final ch80P2 = File('${ch80Dir.path}/1.png')
        ..writeAsBytesSync(kTransparentPixel);
      final ch81P1 = File('${ch81Dir.path}/0.png')
        ..writeAsBytesSync(kTransparentPixel);

      await store.recordChapter(
        bookmarkKey,
        'ch-80',
        label: 'Ch. 80',
        number: 80,
        pages: const [
          'https://cdn.example/ch80/0.png',
          'https://cdn.example/ch80/1.png',
        ],
        bytes: ch80P1.lengthSync() + ch80P2.lengthSync(),
      );
      await store.recordChapter(
        bookmarkKey,
        'ch-81',
        label: 'Ch. 81',
        number: 81,
        pages: const ['https://cdn.example/ch81/0.png'],
        bytes: ch81P1.lengthSync(),
      );
      await store.recordTitleMetadata(bookmarkKey, allChapters: catalog);
      DownloadAwareCacheManager.instance = DownloadAwareCacheManager(
        store: store,
        root: tempDir,
      );
      return store;
    }

    testWidgets(
      'opening downloaded Chapter 80 offline renders Chapter 80 immediately with zero loading spinner',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});

        const entry = SourceEntry(
          sourceId: 'ext_offline',
          key: 'manga-80',
          title: 'Long Series',
          coverUrl: '',
        );
        final bookmarkKey = Bookmark.keyFor(prefix: 'ex', key: entry.key);
        final catalog = [
          for (var i = 1; i <= 81; i++)
            Chapter(
              id: 'ch-$i',
              number: i.toDouble(),
              title: 'Ch. $i',
              publishedAt: DateTime(2026, 1, 1),
            ),
        ];
        await seedChapters80And81(
          bookmarkKey: bookmarkKey,
          entry: entry,
          catalog: catalog,
        );
        final bookmarks = BookmarkProvider(
          uid: 'u',
          store: _NoopBookmarkStore(),
          localProgress: LocalProgressStore(),
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
            ],
            child: MaterialApp(
              home: ReaderScreen(
                source: _OfflineFailingSource(),
                entry: entry,
                initialChapters: catalog,
                initialChapterIndex: 79, // Chapter 80 (0-based)
                pageCacheManager: DownloadAwareCacheManager.instance,
              ),
            ),
          ),
        );
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 80));
        }

        // Must display Chapter 80 (NOT Chapter 81!) and must NOT show any
        // loading spinner on Page 1.
        expect(find.textContaining('Ch. 80'), findsWidgets);
        expect(find.textContaining('Ch. 81'), findsNothing);
        expect(find.byType(ReaderPageLoading), findsNothing);
      },
    );

    testWidgets(
      'opening downloaded Chapter 80 offline without initialChapters resolves Ch. 80 from catalogChaptersFor',
      (tester) async {
        tester.view.physicalSize = const Size(800, 1600);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        SharedPreferences.setMockInitialValues({});

        const entry = SourceEntry(
          sourceId: 'ext_offline',
          key: 'manga-80-nocat',
          title: 'Long Series',
          coverUrl: '',
        );
        final bookmarkKey = Bookmark.keyFor(prefix: 'ex', key: entry.key);
        final catalog = [
          for (var i = 1; i <= 81; i++)
            Chapter(
              id: 'ch-$i',
              number: i.toDouble(),
              title: 'Ch. $i',
              publishedAt: DateTime(2026, 1, 1),
            ),
        ];
        await seedChapters80And81(
          bookmarkKey: bookmarkKey,
          entry: entry,
          catalog: catalog,
        );
        final bookmarks = BookmarkProvider(
          uid: 'u',
          store: _NoopBookmarkStore(),
          localProgress: LocalProgressStore(),
        );

        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
            ],
            child: MaterialApp(
              home: ReaderScreen(
                source: _OfflineFailingSource(),
                entry: entry,
                initialChapterIndex: 79, // Full-catalog index of Ch. 80
                pageCacheManager: DownloadAwareCacheManager.instance,
              ),
            ),
          ),
        );
        for (var i = 0; i < 8; i++) {
          await tester.pump(const Duration(milliseconds: 80));
        }

        expect(find.textContaining('Ch. 80'), findsWidgets);
        expect(find.textContaining('Ch. 81'), findsNothing);
        expect(find.byType(ReaderPageLoading), findsNothing);
      },
    );
  });

  group('Priority 1 — Reader Performance Guards', () {
    testWidgets('MarqueeText(animate: false) does not start ticker when hidden',
        (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 80,
              child: MarqueeText(
                text: 'A Very Long Manga Title That Definitely Overflows',
                style: TextStyle(fontSize: 14),
                animate: false,
              ),
            ),
          ),
        ),
      );
      await tester.pump(const Duration(seconds: 2));
      final scroll = tester.widget<SingleChildScrollView>(
        find.byType(SingleChildScrollView),
      );
      expect(scroll.controller?.offset ?? 0.0, 0.0);
    });
  });
}
