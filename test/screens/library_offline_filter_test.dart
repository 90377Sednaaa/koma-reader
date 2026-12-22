import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/library/library_screen.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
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
  Stream<List<TrackerMangaMapping>> watchMappings(String uid, String trackerId) =>
      const Stream.empty();
  @override
  Future<List<TrackerMangaMapping>> fetchMappings(String uid, String trackerId) async => [];
  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async {}
  @override
  Future<void> deleteMapping(String uid, String trackerId, int trackerMangaId) async {}
}

void main() {
  testWidgets('LibraryScreen shows Downloaded chip and filters to downloaded titles', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await bookmarks.ensureLocalProgressLoaded();
    await bookmarks.toggleEntry(
      key: 'md:m1',
      sourceId: 'source_beta',
      sourceKey: 'm1',
      title: 'Solo Leveling',
      coverUrl: '',
    );
    await bookmarks.toggleEntry(
      key: 'md:m2',
      sourceId: 'source_beta',
      sourceKey: 'm2',
      title: 'One Piece',
      coverUrl: '',
    );

    final downloadStore = DownloadStore();
    await downloadStore.load();
    await downloadStore.recordTitle(
      'md:m1',
      sourceId: 'source_beta',
      sourceKey: 'm1',
      title: 'Solo Leveling',
      coverUrl: '',
    );
    await downloadStore.recordChapter(
      'md:m1',
      'c1',
      label: 'Ch 1',
      number: 1.0,
      pages: ['https://example.com/1.jpg'],
      bytes: 1024,
    );

    final tempDir = Directory.systemTemp.createTempSync('koma_lib_test_');
    addTearDown(() {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final downloadService = DownloadService(
      store: downloadStore,
      root: tempDir,
    );

    final catalog = CatalogProvider(chapterSources: const []);
    final tracker = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (k, v) async {},
        delete: (_) async {},
      ),
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
          ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
          ChangeNotifierProvider<DownloadService>.value(value: downloadService),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: LibraryScreen(),
          ),
        ),
      ),
    );

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // Switch to Saved tab
    await tester.tap(find.text('Saved'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // Initially both titles are present and no top-bar Downloaded chip clutters Saved.
    expect(find.text('Solo Leveling'), findsOneWidget);
    expect(find.text('One Piece'), findsOneWidget);
    expect(find.textContaining('Downloaded (1)'), findsNothing);

    // Open Filter & display sheet -> Downloaded (1) lives in the Filter tab.
    await tester.tap(find.byIcon(Icons.tune_rounded));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.textContaining('Downloaded (1)'), findsOneWidget);

    await tester.tap(find.textContaining('Downloaded (1)'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.binding.handlePopRoute();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // Only Solo Leveling should be visible
    expect(find.text('Solo Leveling'), findsOneWidget);
    expect(find.text('One Piece'), findsNothing);

    // Clear filter via Filter sheet
    await tester.tap(find.byIcon(Icons.tune_rounded));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.text('Clear'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.binding.handlePopRoute();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.text('Solo Leveling'), findsOneWidget);
    expect(find.text('One Piece'), findsOneWidget);
  });

  testWidgets('category selection and downloaded filter can be active simultaneously and cards show source', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await bookmarks.ensureLocalProgressLoaded();
    await bookmarks.toggleEntry(
      key: 'loc:m1',
      sourceId: 'local',
      sourceKey: 'm1',
      title: 'Solo Leveling',
      coverUrl: '',
    );
    await bookmarks.setCategories(key: 'loc:m1', categories: ['Action']);

    await bookmarks.toggleEntry(
      key: 'ext1:m2',
      sourceId: 'Source Alpha',
      sourceKey: 'm2',
      title: 'One Piece',
      coverUrl: '',
    );
    await bookmarks.setCategories(key: 'ext1:m2', categories: ['Action']);

    await bookmarks.toggleEntry(
      key: 'ext2:m3',
      sourceId: 'Source Beta',
      sourceKey: 'm3',
      title: 'Naruto',
      coverUrl: '',
    );
    await bookmarks.setCategories(key: 'ext2:m3', categories: ['Fantasy']);

    final downloadStore = DownloadStore();
    await downloadStore.load();
    await downloadStore.recordTitle(
      'loc:m1',
      sourceId: 'local',
      sourceKey: 'm1',
      title: 'Solo Leveling',
      coverUrl: '',
    );
    await downloadStore.recordChapter(
      'loc:m1',
      'c1',
      label: 'Ch 1',
      number: 1.0,
      pages: ['https://example.com/1.jpg'],
      bytes: 1024,
    );

    final tempDir = Directory.systemTemp.createTempSync('koma_lib_test_');
    addTearDown(() {
      try {
        tempDir.deleteSync(recursive: true);
      } catch (_) {}
    });
    final downloadService = DownloadService(
      store: downloadStore,
      root: tempDir,
    );

    final catalog = CatalogProvider(chapterSources: const []);
    final tracker = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (k, v) async {},
        delete: (_) async {},
      ),
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
          ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
          ChangeNotifierProvider<DownloadService>.value(value: downloadService),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: LibraryScreen(),
          ),
        ),
      ),
    );

    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // Switch to Saved tab
    await tester.tap(find.text('Saved'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // Verify source indicators are rendered
    expect(find.textContaining('Local source'), findsOneWidget);
    expect(find.textContaining('Source Alpha'), findsOneWidget);
    expect(find.textContaining('Source Beta'), findsOneWidget);

    // Tap Action category tab
    await tester.tap(find.text('Action'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // Solo Leveling and One Piece should be visible, Naruto hidden
    expect(find.text('Solo Leveling'), findsOneWidget);
    expect(find.text('One Piece'), findsOneWidget);
    expect(find.text('Naruto'), findsNothing);

    // Now enable Downloaded (1) in the Filter sheet - both Action and Downloaded active
    await tester.tap(find.byIcon(Icons.tune_rounded));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.textContaining('Downloaded (1)'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.binding.handlePopRoute();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    // Only Solo Leveling is in Action AND has downloads
    expect(find.text('Solo Leveling'), findsOneWidget);
    expect(find.text('One Piece'), findsNothing);
    expect(find.text('Naruto'), findsNothing);

    // Return to Saved tab and reset Downloaded via Filter sheet Clear
    await tester.tap(find.text('Saved'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.byIcon(Icons.tune_rounded));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.tap(find.text('Clear'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.binding.handlePopRoute();
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.text('Solo Leveling'), findsOneWidget);
    expect(find.text('One Piece'), findsOneWidget);
    expect(find.text('Naruto'), findsOneWidget);
  });
}
