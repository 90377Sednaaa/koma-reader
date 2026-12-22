// test/reader_offline_remap_landing_test.dart
//
// Offline, the reader opens from the chapter list Detail handed over, then the
// chapter fetch fails and the reader collapses that list onto the downloaded
// subset. The remap used to clear the per-index chapter caches, which removed a
// preloaded PREVIOUS chapter from the front of the strip while the scroll
// offset still counted its pages: the list clamped to its new (shorter) end and
// the reader was parked on the trailing FINISHED tile, with the last page
// recorded as the reading position. Online the list keeps its shape, so only
// offline reading ever showed the panel.
import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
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

/// Fully offline, and slow about it: a real DNS/connect failure takes seconds,
/// which is what lets the neighbour preload land before the fallback runs.
class _SlowOfflineSource extends ChapterSource {
  static const Duration delay = Duration(milliseconds: 1500);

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
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    await Future<void>.delayed(delay);
    throw const SocketException('Failed host lookup');
  }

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

const _entry = SourceEntry(
    sourceId: 'source_beta', key: 'S1', title: 'Soloist', coverUrl: '');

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

void main() {
  late Directory root;
  late DownloadStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({'reader_mode': 'vertical'});
    root = await Directory.systemTemp.createTemp('reader_offline_remap');
    store = DownloadStore();
    await store.load();
  });

  tearDown(() async {
    DownloadAwareCacheManager.instance = null;
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<void> seed({
    required int first,
    required int last,
    int pages = 20,
  }) async {
    await store.recordTitle('mdS1',
        sourceId: 'source_beta', title: 'Soloist', coverUrl: '');
    for (var i = first; i <= last; i++) {
      await store.recordChapter('mdS1', 'c$i',
          label: 'Chapter $i',
          number: i.toDouble(),
          pages: _pagesFor('c$i', pages),
          bytes: pages);
    }
    DownloadAwareCacheManager.instance =
        DownloadAwareCacheManager(store: store, root: root);
  }

  Future<ReaderScreenState> pumpReader(
    WidgetTester tester, {
    required List<Chapter> initialChapters,
    required int initialChapterIndex,
    int resumePage = 0,
    bool vertical = true,
  }) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues(
        vertical ? {'reader_mode': 'vertical'} : {'reader_mode': 'paged'});
    final bookmarks = BookmarkProvider(
        uid: 'u', store: _FakeStore(), localProgress: LocalProgressStore());
    addTearDown(bookmarks.dispose);
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ],
      child: MaterialApp(
        home: ReaderScreen(
          source: _SlowOfflineSource(),
          entry: _entry,
          initialChapters: initialChapters,
          initialChapterIndex: initialChapterIndex,
          resumePage: resumePage,
        ),
      ),
    ));
    // Past the fallback (1.5s) and then some, so the remap has been applied.
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    return tester.state<ReaderScreenState>(find.byType(ReaderScreen));
  }

  void expectOnARealPage() {
    expect(find.text('FINISHED'), findsNothing,
        reason: 'the trailing transition tile must not be the landing spot');
    expect(find.text('START OF BOOK'), findsNothing,
        reason: 'the backward slot must not be the landing spot');
  }

  testWidgets('the remap keeps the reader on its page, not on FINISHED',
      (tester) async {
    // c57 is the previous chapter and is on disk, so it is preloaded into the
    // front of the strip before the slow failure triggers the remap.
    await seed(first: 57, last: 59);
    final state = await pumpReader(
      tester,
      initialChapters: _catalog(60),
      initialChapterIndex: 57,
      resumePage: 5,
    );

    expect(state.debugChapters?.length, 3,
        reason: 'the offline remap collapses the catalog onto the downloads');
    expect(state.debugChapters?[state.debugChapterIndex].id, 'c58');
    expect(state.debugPageIndex, 5,
        reason: 'the saved page must survive the remap');
    expectOnARealPage();
  });

  testWidgets('a later chapter remap also stays off the panel', (tester) async {
    await seed(first: 58, last: 60);
    final state = await pumpReader(
      tester,
      initialChapters: _catalog(60),
      initialChapterIndex: 59,
      resumePage: 3,
    );

    expect(state.debugChapters?[state.debugChapterIndex].id, 'c60');
    expect(state.debugPageIndex, 3);
    expectOnARealPage();
  });

  testWidgets('the remap does not mark the chapter completed', (tester) async {
    await seed(first: 57, last: 59);
    final state = await pumpReader(
      tester,
      initialChapters: _catalog(60),
      initialChapterIndex: 57,
      resumePage: 5,
    );
    state.handlePopForTest();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(state.debugPageIndex, 5,
        reason: 'leaving on page 6 must not be recorded as the last page');
  });

  testWidgets('paged mode also keeps its page across the remap',
      (tester) async {
    await seed(first: 57, last: 59);
    final state = await pumpReader(
      tester,
      initialChapters: _catalog(60),
      initialChapterIndex: 57,
      resumePage: 5,
      vertical: false,
    );

    expect(state.debugChapters?[state.debugChapterIndex].id, 'c58');
    expect(state.debugPageIndex, 5);
    expect(find.text('FINISHED'), findsNothing);
  });
}
