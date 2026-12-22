import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/library/library_screen.dart';
import 'package:koma/screens/migration/migration_sheet.dart';
import 'package:koma/services/chapter_source.dart';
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
  @override Future<TrackerAccount?> loadAccount(String uid, String trackerId) async => null;
  @override Stream<TrackerAccount?> watchAccount(String uid, String trackerId) => const Stream.empty();
  @override Future<void> saveAccount(String uid, TrackerAccount account) async {}
  @override Future<void> deleteAccount(String uid, String trackerId) async {}
  @override Stream<List<TrackerMangaMapping>> watchMappings(String uid, String trackerId) => const Stream.empty();
  @override Future<List<TrackerMangaMapping>> fetchMappings(String uid, String trackerId) async => const [];
  @override Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async {}
  @override Future<void> deleteMapping(String uid, String trackerId, int trackerMangaId) async {}
}

class _FakeSource extends ChapterSource {
  _FakeSource({required this.id, required this.name});
  @override final String id;
  @override final String name;
  @override String get keyPrefix => id.substring(0, 2);
  @override Future<List<Chapter>> chapters(SourceEntry entry) async => const [];
  @override Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();
  @override Future<List<String>> pages(Chapter chapter) async => const [];
  @override Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async => const [];
}

void main() {
  testWidgets('Library selection bar shows Migrate action when a saved title is selected', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final s1 = _FakeSource(id: 'source_gamma', name: 'SourceGamma');
    final catalog = CatalogProvider(chapterSources: [s1]);
    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await bookmarks.ensureLocalProgressLoaded();

    await bookmarks.toggleEntry(
      key: 'mktitle1',
      sourceId: 'source_gamma',
      sourceKey: 'title1',
      title: 'Manga Title 1',
      coverUrl: '',
    );

    final tracker = TrackerProvider(
      uid: 'u1',
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: LibraryScreen(),
          ),
        ),
      ),
    );

    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    // Switch to Saved tab
    await tester.tap(find.text('Saved'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    // Long-press the card to enter selection mode
    await tester.longPress(find.text('Manga Title 1'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    // Verify selection bar has the Migrate action
    expect(find.text('Migrate'), findsOneWidget);

    // Tap Migrate opens migration sheet
    await tester.tap(find.text('Migrate'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    expect(find.byType(MigrationSheet), findsOneWidget);
  });

  testWidgets('Library selection bar opens sequential MigrationSheet when multiple titles selected and Migrate tapped', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final s1 = _FakeSource(id: 'source_gamma', name: 'SourceGamma');
    final catalog = CatalogProvider(chapterSources: [s1]);
    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await bookmarks.ensureLocalProgressLoaded();

    await bookmarks.toggleEntry(
      key: 'mktitle1',
      sourceId: 'source_gamma',
      sourceKey: 'title1',
      title: 'Manga Title 1',
      coverUrl: '',
    );
    await bookmarks.toggleEntry(
      key: 'mktitle2',
      sourceId: 'source_gamma',
      sourceKey: 'title2',
      title: 'Manga Title 2',
      coverUrl: '',
    );

    final tracker = TrackerProvider(
      uid: 'u1',
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: LibraryScreen(),
          ),
        ),
      ),
    );

    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    // Switch to Saved tab
    await tester.tap(find.text('Saved'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    // Long-press Title 1, tap Title 2
    await tester.longPress(find.text('Manga Title 1'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.tap(find.text('Manga Title 2'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('library_selection_count')))
          .data,
      '2',
    );
    expect(find.text('Migrate'), findsOneWidget);

    await tester.tap(find.text('Migrate'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    expect(find.byType(MigrationSheet), findsOneWidget);
    expect(find.text('1 of 2'), findsOneWidget);
    expect(find.text('Skip'), findsOneWidget);
  });

  testWidgets('Selection bar renders cleanly without overflow on narrow 360dp width screen', (tester) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final s1 = _FakeSource(id: 'source_gamma', name: 'SourceGamma');
    final catalog = CatalogProvider(chapterSources: [s1]);
    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await bookmarks.ensureLocalProgressLoaded();

    await bookmarks.toggleEntry(
      key: 'mktitle1',
      sourceId: 'source_gamma',
      sourceKey: 'title1',
      title: 'Manga Title 1',
      coverUrl: '',
    );

    final tracker = TrackerProvider(
      uid: 'u1',
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: LibraryScreen(),
          ),
        ),
      ),
    );

    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    await tester.tap(find.text('Saved'));
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    await tester.longPress(find.text('Manga Title 1'));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    expect(find.byTooltip('Migrate'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
