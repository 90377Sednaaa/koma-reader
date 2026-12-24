import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/reader_prefetch.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _PrecacheTrackingSource extends ChapterSource {
  final List<String> requestedChapters = [];

  @override
  String get id => 'source_beta';
  @override
  String get name => id;
  @override
  String get keyPrefix => 'md';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        Chapter(
            id: 'c1',
            number: 1,
            title: 'Chapter 1',
            publishedAt: DateTime(2025, 2, 6, 9, 30)),
        Chapter(
            id: 'c2',
            number: 2,
            title: 'Chapter 2',
            publishedAt: DateTime(2025, 2, 6, 9, 30)),
        Chapter(
            id: 'c3',
            number: 3,
            title: 'Chapter 3',
            publishedAt: DateTime(2025, 2, 6, 9, 30)),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async {
    requestedChapters.add(chapter.id);
    if (chapter.id == 'c1') {
      return List.generate(10, (i) => 'https://img.example.com/c1_p$i.jpg');
    } else if (chapter.id == 'c2') {
      return List.generate(5, (i) => 'https://img.example.com/c2_p$i.jpg');
    }
    // A long chapter: decoding every page of it would overrun the image
    // cache and evict the pages the reader is on.
    return List.generate(30, (i) => 'https://img.example.com/c3_p$i.jpg');
  }

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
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

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('page one warms the next five pages', () {
    expect(
      forwardPrefetchIndices(currentIndex: 0, length: 8),
      [1, 2, 3, 4, 5],
    );
  });

  test('window is clipped at the end', () {
    expect(
      forwardPrefetchIndices(currentIndex: 6, length: 8),
      [7],
    );
  });

  test('empty and final pages produce no work', () {
    expect(forwardPrefetchIndices(currentIndex: 0, length: 0), isEmpty);
    expect(forwardPrefetchIndices(currentIndex: 3, length: 4), isEmpty);
  });

  test('backward window mirrors the forward one', () {
    expect(
      backwardPrefetchIndices(currentIndex: 6, length: 8),
      [1, 2, 3, 4, 5],
    );
    expect(
      backwardPrefetchIndices(currentIndex: 2, length: 8),
      [0, 1],
    );
    expect(backwardPrefetchIndices(currentIndex: 0, length: 8), isEmpty);
    expect(backwardPrefetchIndices(currentIndex: 3, length: 0), isEmpty);
  });

  test('pre-buffer head is capped so a long chapter cannot overrun the cache',
      () {
    // A whole chapter of full-resolution pages decodes to hundreds of
    // megabytes - more than the app's 180 MB image cache budget. Only the
    // head is ever decoded ahead of the switch, and the head has to share
    // that budget with the live window the reader is still swiping through.
    final long = List.generate(57, (i) => 'https://img.example.com/p$i.jpg');
    final head = prebufferImageHead(long);
    expect(head.length, 3);
    expect(head.first, 'https://img.example.com/p0.jpg');
    expect(head.last, 'https://img.example.com/p2.jpg');
    expect(head, isNot(contains('https://img.example.com/p3.jpg')));

    // A short chapter still fits entirely.
    expect(prebufferImageHead(long.take(3).toList()).length, 3);
    expect(prebufferImageHead(const []), isEmpty);
  });

  test('recommendedPrebufferMaxImages scales with active ImageCache budget', () {
    const mb = 1024 * 1024;
    expect(recommendedPrebufferMaxImages(128 * mb), 1);
    expect(recommendedPrebufferMaxImages(192 * mb), 3);
    expect(recommendedPrebufferMaxImages(256 * mb), 4);
  });

  test('shouldPrebufferNextChapter returns true within final 5 pages or >= 80%', () {
    expect(shouldPrebufferNextChapter(pageIndex: 0, totalPages: 10), isFalse);
    expect(shouldPrebufferNextChapter(pageIndex: 4, totalPages: 10), isFalse);
    // Page 6 (index 5) of 10 pages is within the final 5 pages (10 - 5 = 5)
    expect(shouldPrebufferNextChapter(pageIndex: 5, totalPages: 10), isTrue);
    expect(shouldPrebufferNextChapter(pageIndex: 8, totalPages: 10), isTrue);
    // Short chapter with 4 pages: index 0 is already within final 5
    expect(shouldPrebufferNextChapter(pageIndex: 0, totalPages: 4), isTrue);
    // 20-page chapter: index 16 is 80% (16 / 20 = 0.8)
    expect(shouldPrebufferNextChapter(pageIndex: 16, totalPages: 20), isTrue);
    // Boundary and invalid checks
    expect(shouldPrebufferNextChapter(pageIndex: -1, totalPages: 10), isFalse);
    expect(shouldPrebufferNextChapter(pageIndex: 0, totalPages: 0), isFalse);
  });

  test('shouldPrebufferPrevChapter returns true within first 5 pages or < 20%', () {
    expect(shouldPrebufferPrevChapter(pageIndex: 0, totalPages: 10), isTrue);
    expect(shouldPrebufferPrevChapter(pageIndex: 4, totalPages: 10), isTrue);
    expect(shouldPrebufferPrevChapter(pageIndex: 5, totalPages: 20), isFalse,
        reason: 'index 5 is the sixth page: outside the first-5 tail and '
            'at 25% depth, past the 20% ratio');
    expect(shouldPrebufferPrevChapter(pageIndex: 6, totalPages: 20), isFalse);
    expect(shouldPrebufferPrevChapter(pageIndex: 9, totalPages: 10), isFalse);
    // Short chapter: page 0 is always within the first tail.
    expect(shouldPrebufferPrevChapter(pageIndex: 0, totalPages: 4), isTrue);
    // Boundary and invalid checks
    expect(shouldPrebufferPrevChapter(pageIndex: -1, totalPages: 10), isFalse);
    expect(shouldPrebufferPrevChapter(pageIndex: 0, totalPages: 0), isFalse);
    expect(shouldPrebufferPrevChapter(pageIndex: 10, totalPages: 10), isFalse);
  });

  test('pre-buffer prev tail keeps only the last pages (landing spot)', () {
    final long = List.generate(10, (i) => 'https://img.example.com/p$i.jpg');
    final tail = prebufferPrevTail(long);
    expect(tail.length, 3);
    expect(tail.first, 'https://img.example.com/p7.jpg');
    expect(tail.last, 'https://img.example.com/p9.jpg');
    expect(tail, isNot(contains('https://img.example.com/p0.jpg')));
    expect(prebufferPrevTail(long.take(2).toList()).length, 2);
    expect(prebufferPrevTail(const []), isEmpty);
  });

  testWidgets('initial page 0 only precaches two neighbor pages of next chapter',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final source = _PrecacheTrackingSource();
    final entry = SourceEntry(
      sourceId: 'source_beta',
      key: 'S1',
      title: 'Soloist',
      coverUrl: '',
    );
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(source: source, entry: entry),
      ),
    ));

    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.nextChapterPrefetched, isFalse);
    expect(state.prefetchedImageUrls.contains('https://img.example.com/c2_p0.jpg'),
        isTrue);
    expect(state.prefetchedImageUrls.contains('https://img.example.com/c2_p1.jpg'),
        isTrue);
    expect(state.prefetchedImageUrls.contains('https://img.example.com/c2_p4.jpg'),
        isFalse);
  });

  testWidgets('approaching end of chapter pre-buffers the next chapter',
      (tester) async {
    final prevCacheBytes = PaintingBinding.instance.imageCache.maximumSizeBytes;
    PaintingBinding.instance.imageCache.maximumSizeBytes = 192 << 20;
    addTearDown(() =>
        PaintingBinding.instance.imageCache.maximumSizeBytes = prevCacheBytes);
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final source = _PrecacheTrackingSource();
    final entry = SourceEntry(
      sourceId: 'source_beta',
      key: 'S1',
      title: 'Soloist',
      coverUrl: '',
    );
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(
          source: source,
          entry: entry,
          initialChapterIndex: 0,
          resumePage: 5,
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.nextChapterPrefetched, isTrue);
    // The head of the next chapter is warmed within the shared budget.
    for (var i = 0; i < 3; i++) {
      expect(
        state.prefetchedImageUrls.contains('https://img.example.com/c2_p$i.jpg'),
        isTrue,
        reason: 'Page $i of next chapter should be pre-buffered',
      );
    }
  });

  testWidgets('a long next chapter is only decoded up to the pre-buffer budget',
      (tester) async {
    final prevCacheBytes = PaintingBinding.instance.imageCache.maximumSizeBytes;
    PaintingBinding.instance.imageCache.maximumSizeBytes = 192 << 20;
    addTearDown(() =>
        PaintingBinding.instance.imageCache.maximumSizeBytes = prevCacheBytes);
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final source = _PrecacheTrackingSource();
    final entry = SourceEntry(
      sourceId: 'source_beta',
      key: 'S1',
      title: 'Soloist',
      coverUrl: '',
    );
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(
          source: source,
          entry: entry,
          initialChapterIndex: 1,
          resumePage: 4,
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.nextChapterPrefetched, isTrue);
    // The head of the long chapter is warm...
    expect(
      state.prefetchedImageUrls
          .contains('https://img.example.com/c3_p0.jpg'),
      isTrue,
    );
    expect(
      state.prefetchedImageUrls
          .contains('https://img.example.com/c3_p2.jpg'),
      isTrue,
    );
    // ...but the tail is NOT decoded into the image cache: the head has to
    // share the cache budget with the live window the reader is still on, or
    // the pre-buffer evicts the pages being read right now.
    expect(
      state.prefetchedImageUrls
          .contains('https://img.example.com/c3_p3.jpg'),
      isFalse,
    );
    expect(
      state.prefetchedImageUrls
          .contains('https://img.example.com/c3_p29.jpg'),
      isFalse,
    );
  });

  testWidgets('opening near chapter start pre-buffers the previous chapter tail',
      (tester) async {
    final prevCacheBytes = PaintingBinding.instance.imageCache.maximumSizeBytes;
    PaintingBinding.instance.imageCache.maximumSizeBytes = 192 << 20;
    addTearDown(() =>
        PaintingBinding.instance.imageCache.maximumSizeBytes = prevCacheBytes);
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final source = _PrecacheTrackingSource();
    final entry = SourceEntry(
      sourceId: 'source_beta',
      key: 'S1',
      title: 'Soloist',
      coverUrl: '',
    );
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(
          source: source,
          entry: entry,
          // Chapter 2 at its first page: swiping back lands on Chapter 1's
          // last page, so its tail must already be warm (the breathing
          // room Mihon's last-5-pages preload gives the forward direction).
          initialChapterIndex: 1,
        ),
      ),
    ));

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    final state = tester.state<ReaderScreenState>(find.byType(ReaderScreen));
    expect(state.prevChapterPrefetched, isTrue);
    // c1 has 10 pages: only the last three (the backward landing window)
    // are decoded ahead, mirroring the next-chapter head budget.
    for (var i = 7; i < 10; i++) {
      expect(
        state.prefetchedImageUrls
            .contains('https://img.example.com/c1_p$i.jpg'),
        isTrue,
        reason: 'Page $i of previous chapter should be pre-buffered',
      );
    }
    expect(
      state.prefetchedImageUrls.contains('https://img.example.com/c1_p0.jpg'),
      isFalse,
      reason: 'previous chapter head is not the backward landing spot',
    );
  });
}
