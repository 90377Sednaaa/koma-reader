import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/library/library_pipeline.dart';
import 'package:koma/screens/library/library_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _MemRepo implements TrackerRepository {
  final accounts = <String, TrackerAccount>{};
  final mappings = <String, TrackerMangaMapping>{};

  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async =>
      accounts['$uid/$trackerId'];
  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      const Stream.empty();
  @override
  Future<void> saveAccount(String uid, TrackerAccount account) async =>
      accounts['$uid/${account.trackerId}'] = account;
  @override
  Future<void> deleteAccount(String uid, String trackerId) async =>
      accounts.remove('$uid/$trackerId');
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

TrackerTokenStore _tokensWith(Map<String, String> backing) => TrackerTokenStore(
      read: (k) async => backing[k],
      write: (k, v) async => v == null ? backing.remove(k) : backing[k] = v,
      delete: (k) async => backing.remove(k),
    );

Bookmark _b(String key, String title, int chapterCount, List<String> read) =>
    Bookmark(
      key: key,
      title: title,
      coverUrl: '',
      chapterCount: chapterCount,
      completedChapterIds: read,
    );

void main() {
  test('unreadCount sort puts the most unread first, ties by title', () {
    final items = [
      _b('a', 'Beta', 10, ['1', '2']), // 8 unread
      _b('b', 'Alpha', 10, ['1']), // 9 unread
      _b('c', 'Gamma', 0, const []), // unknown total -> sinks below real counts
      _b('d', 'Delta', 5, ['1', '2', '3', '4', '5']), // fully read
    ];
    final sorted = applyLibraryPipeline(
        items, const LibraryQuery(sort: LibrarySort.unreadCount));
    expect(
        sorted.map((b) => b.title).toList(), ['Alpha', 'Beta', 'Delta', 'Gamma']);
  });

  testWidgets('Saved covers show the unread badge only with a known count',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final bookmarks = BookmarkProvider(
        uid: 'u', store: _FakeFirestore(), localProgress: LocalProgressStore());
    await bookmarks.ensureLocalProgressLoaded();
    await bookmarks.toggleEntry(
        key: 'mdU1', sourceId: 'source_beta', sourceKey: 'u1',
        title: 'Badge Me', coverUrl: '');
    await bookmarks.saveProgress(
      manga: const Manga(id: 0, title: 'Badge Me', coverUrl: ''),
      chapterId: 'c1', chapterLabel: 'Ch. 1', chapterIndex: 0,
      page: 0, totalPages: 20, totalChapters: 4,
      sourceId: 'source_beta', sourceKey: 'u1', keyOverride: 'mdU1',
      chapterCompleted: true,
    );
    await bookmarks.toggleEntry(
        key: 'mdU2', sourceId: 'source_beta', sourceKey: 'u2',
        title: 'No Count', coverUrl: '');
    await bookmarks.saveProgress(
      manga: const Manga(id: 0, title: 'No Count', coverUrl: ''),
      chapterId: 'c1', chapterLabel: 'Ch. 1', chapterIndex: 0,
      page: 0, totalPages: 20,
      sourceId: 'source_beta', sourceKey: 'u2', keyOverride: 'mdU2',
    );

    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final tracker = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: _tokensWith({}),
    );
    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
        ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
        ChangeNotifierProvider<CatalogProvider>.value(
            value: CatalogProvider(chapterSources: const [])),
      ],
      child: MaterialApp(home: LibraryScreen(onExplore: (_) {})),
    ));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.tap(find.text('Saved'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    // 4 total - 1 read = 3 unread, rendered once on the badge; the
    // unknown-count title renders no numeric badge at all.
    expect(find.text('3'), findsOneWidget);
    expect(find.text('No Count'), findsOneWidget);
    expect(find.text('Badge Me'), findsOneWidget);
    // Saved tab no longer renders the New chapters chip or corner play button.
    expect(find.byKey(const ValueKey('library_new_chapters_pill')), findsNothing);
    expect(find.byIcon(Icons.play_arrow_rounded), findsNothing);
  });
}
