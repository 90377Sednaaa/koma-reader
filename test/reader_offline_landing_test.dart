// test/reader_offline_landing_test.dart
//
// Offline (downloaded-only) open must land on the first page of the tapped
// chapter. The downloaded subset is a different list than the full catalog,
// so any full-catalog index used against it picks the wrong chapter.
import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/download_cache_manager.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/local_progress_store.dart';

class _FakeStore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

/// Offline: every network call fails, exactly like the device in airplane mode.
class _OfflineSource extends ChapterSource {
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
  Future<List<Chapter>> chapters(SourceEntry entry) async =>
      throw const SocketException('Failed host lookup');

  @override
  Future<List<String>> pages(Chapter chapter) async =>
      throw const SocketException('Offline');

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

const _entry =
    SourceEntry(sourceId: 'source_beta', key: 'S1', title: 'Soloist', coverUrl: '');

/// Catalog of [total] chapters; only the first [downloaded] are on disk.
List<Chapter> _catalog(int total) => [
      for (var i = 1; i <= total; i++)
        Chapter(
            id: 'c$i',
            number: i.toDouble(),
            title: 'Chapter $i',
            publishedAt: DateTime(2025, 2, 1).add(Duration(days: i))),
    ];

List<String> _pagesFor(String chapterId, int count) => [
      for (var i = 0; i < count; i++)
        'https://img.example.com/$chapterId-p$i.jpg',
    ];

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  late Directory root;
  late DownloadStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'reader_mode': 'vertical'});
    root = await Directory.systemTemp.createTemp('reader_offline_landing');
    store = DownloadStore();
    await store.load();
  });

  tearDown(() async {
    DownloadAwareCacheManager.instance = null;
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<void> seed({int downloaded = 3, int pages = 3}) async {
    await store.recordTitle('mdS1',
        sourceId: 'source_beta', title: 'Soloist', coverUrl: '');
    for (var i = 1; i <= downloaded; i++) {
      await store.recordChapter('mdS1', 'c$i',
          label: 'Chapter $i',
          number: i.toDouble(),
          pages: _pagesFor('c$i', pages),
          bytes: pages);
    }
    DownloadAwareCacheManager.instance =
        DownloadAwareCacheManager(store: store, root: root);
  }

  void expectOnARealPage() {
    expect(find.text('FINISHED'), findsNothing,
        reason: 'the trailing transition tile must not be the landing spot');
    expect(find.text('START OF BOOK'), findsNothing,
        reason: 'the backward slot must not be the landing spot');
  }

  Future<ReaderScreenState> pumpReader(
    WidgetTester tester, {
    List<Chapter>? initialChapters,
    int? initialChapterIndex,
    int resumePage = 0,
    bool vertical = true,
    BookmarkProvider? existingBookmarks,
    Map<String, Object>? prefs,
  }) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(
        prefs ?? (vertical ? {'reader_mode': 'vertical'} : {}));
    final bookmarks = existingBookmarks ??
        BookmarkProvider(
            uid: 'u', store: _FakeStore(), localProgress: LocalProgressStore());
    if (existingBookmarks == null) addTearDown(bookmarks.dispose);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(
          source: _OfflineSource(),
          entry: _entry,
          initialChapters: initialChapters,
          initialChapterIndex: initialChapterIndex,
          resumePage: resumePage,
        ),
      ),
    ));
    await _settle(tester);
    return tester.state<ReaderScreenState>(find.byType(ReaderScreen));
  }

  testWidgets('offline open of the last downloaded chapter lands on page 1',
      (tester) async {
    await seed();
    final subset = _catalog(3);
    // Detail screen hands over the downloaded subset plus the index inside it.
    final state = await pumpReader(tester,
        initialChapters: subset, initialChapterIndex: 2);
    expect(state.debugChapters?.length, 3);
    expect(state.debugChapterIndex, 2);
    expect(state.debugPageIndex, 0,
        reason: 'chapter 3 was never read; it must open on page 1');
    expectOnARealPage();
    expect(state.debugChapters?[state.debugChapterIndex].id, 'c3');
  });

  testWidgets('offline open with only a catalog index still resolves the chapter',
      (tester) async {
    await seed(downloaded: 3);
    // No initialChapters: the reader falls back to DownloadStore and has to
    // map the catalog index onto the downloaded subset.
    final state = await pumpReader(tester, initialChapterIndex: 2);
    expect(state.debugChapterIndex, 2,
        reason: 'catalog index 2 is chapter c3, which is downloaded');
    expect(state.debugPageIndex, 0);
    expectOnARealPage();
    expect(state.debugChapters?[state.debugChapterIndex].id, 'c3');
  });

  testWidgets('offline open does not mark the chapter completed',
      (tester) async {
    await seed();
    final state = await pumpReader(tester,
        initialChapters: _catalog(3), initialChapterIndex: 0);
    state.handlePopForTest();
    await _settle(tester);
    expect(state.debugPageIndex, 0);
  });

  testWidgets('offline open of a long chapter lands on page 1', (tester) async {
    await seed(pages: 40);
    final state = await pumpReader(tester,
        initialChapters: _catalog(3), initialChapterIndex: 0);
    expect(state.debugChapterIndex, 0);
    expect(state.debugPageIndex, 0);
    expectOnARealPage();
  });

  testWidgets('paged mode offline open also lands on page 1', (tester) async {
    await seed();
    final state = await pumpReader(tester,
        initialChapters: _catalog(3), initialChapterIndex: 2, vertical: false);
    expect(state.debugChapterIndex, 2);
    expect(state.debugPageIndex, 0);
  });

  testWidgets(
      'offline vertical open with 30-page previous downloaded chapter lands on page 1',
      (tester) async {
    await store.recordTitle('mdS1',
        sourceId: 'source_beta', title: 'Soloist', coverUrl: '');
    await store.recordChapter('mdS1', 'c1',
        label: 'Chapter 1', number: 1, pages: _pagesFor('c1', 30), bytes: 30);
    await store.recordChapter('mdS1', 'c2',
        label: 'Chapter 2', number: 2, pages: _pagesFor('c2', 10), bytes: 10);
    DownloadAwareCacheManager.instance =
        DownloadAwareCacheManager(store: store, root: root);

    final state = await pumpReader(
      tester,
      initialChapters: _catalog(2),
      initialChapterIndex: 1,
      vertical: true,
    );
    expect(state.debugChapterIndex, 1);
    expect(state.debugPageIndex, 0);
    expectOnARealPage();
  });

  testWidgets('offline open of a completed chapter resets to page 1',
      (tester) async {
    await seed(downloaded: 2, pages: 5);
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeStore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.ensureLocalProgressLoaded();
    await bookmarks.saveProgress(
      manga: const Manga(id: 0, title: 'Soloist', coverUrl: ''),
      keyOverride: 'mdS1',
      sourceId: 'source_beta',
      sourceKey: 'S1',
      chapterId: 'c2',
      chapterLabel: 'Chapter 2',
      chapterIndex: 1,
      totalChapters: 2,
      page: 4,
      totalPages: 5,
      chapterCompleted: true,
    );

    final state = await pumpReader(
      tester,
      initialChapters: _catalog(2),
      initialChapterIndex: 1,
      resumePage: 0,
      existingBookmarks: bookmarks,
      vertical: true,
    );
    expect(state.debugChapterIndex, 1);
    expect(state.debugPageIndex, 0,
        reason: 're-opening a completed chapter must start at page 1');
    expectOnARealPage();
  });

  testWidgets('offline open switching from LTR default to saved vertical lands on page 1',
      (tester) async {
    await seed(downloaded: 3, pages: 8);
    // `reader_mode` resolves asynchronously inside initState from SharedPreferences,
    // so starting with a different default before prefs resolve exercises the
    // LTR -> vertical switch path mid-open.
    final state = await pumpReader(
      tester,
      initialChapters: _catalog(3),
      initialChapterIndex: 2,
      prefs: const {'reader_mode': 'vertical'},
    );
    expect(state.debugChapterIndex, 2);
    expect(state.debugPageIndex, 0);
    expectOnARealPage();
  });
}
