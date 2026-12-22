import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/screens/reader/reader_screen.dart';
import 'package:koma/services/chapter_source.dart';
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

class _ThrowingChapterSource extends ChapterSource {
  int chaptersCallCount = 0;

  @override
  String get id => 'sample_ext';
  @override
  String get name => id;
  @override
  String get keyPrefix => 'se';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    chaptersCallCount++;
    throw Exception('Connection failed (offline)');
  }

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

  @override
  Future<List<String>> pages(Chapter chapter) async =>
      ['https://img.example.com/p0.jpg'];

  @override
  Future<SourceEntry> details(SourceEntry entry) async {
    throw Exception('Offline');
  }

  @override
  Future<List<SourceEntry>> similar(SourceEntry entry) async {
    throw Exception('Offline');
  }
}

void main() {
  late Directory root;
  late DownloadStore store;
  late _ThrowingChapterSource source;

  const providerChannel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    Intl.defaultLocale = 'en_US';
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('detail_offline_test');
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
    source = _ThrowingChapterSource();
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(providerChannel, null);
    Intl.defaultLocale = null;
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<void> pumpOfflineDetail(
    WidgetTester tester, {
    SourceEntry? entry,
    Manga? manga,
    DownloadService? service,
  }) async {

    final bookmarks = BookmarkProvider(
        uid: 'u', store: _FakeFirestore(), localProgress: LocalProgressStore());
    await bookmarks.ensureLocalProgressLoaded();

    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final tracker = TrackerProvider(
        uid: 'u', bookmarks: bookmarks, repository: _MemRepo(),
        tokenStore: TrackerTokenStore(
          read: (_) async => null,
          write: (_, _) async {},
          delete: (_) async {},
        ));

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
        ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
        ChangeNotifierProvider<CatalogProvider>.value(
            value: CatalogProvider(chapterSources: [source])),
        if (service != null)
          ChangeNotifierProvider<DownloadService>.value(value: service),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const MangaDetailScreen(),
                settings: RouteSettings(arguments: entry ?? manga),
              ));
            });
            return const Scaffold(body: SizedBox.shrink());
          },
        ),
      ),
    ));
    await tester.pump();
  }

  testWidgets('offline detail screen does not loop infinitely and loads downloaded chapters',
      (tester) async {
    final bookmarkKey = Bookmark.keyFor(prefix: 'se', key: 'S1');
    const entry = SourceEntry(
        sourceId: 'sample_ext', key: 'S1', title: 'One Piece', coverUrl: '');

    // Pre-seed downloaded chapters
    await store.recordTitle(bookmarkKey,
        sourceId: 'sample_ext', sourceKey: 'S1', title: 'One Piece', coverUrl: '');
    await store.recordChapter(bookmarkKey, 'c1',
        label: 'Ch. 1', number: 1.0, pages: ['https://example.com/p0.jpg'], bytes: 1000);
    await store.recordChapter(bookmarkKey, 'c2',
        label: 'Ch. 2', number: 2.0, pages: ['https://example.com/p1.jpg'], bytes: 1000);

    final service = DownloadService(store: store, root: root, sources: [source]);
    await pumpOfflineDetail(tester, entry: entry, service: service);

    // Pump a few frames
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 500));

    // Verify it didn't call source.chapters endlessly in a loop
    expect(source.chaptersCallCount, lessThanOrEqualTo(2));

    // Verify downloaded chapters are visible in the chapters card!
    expect(find.text('Ch. 1'), findsAtLeastNWidgets(1));
    expect(find.text('Ch. 2'), findsAtLeastNWidgets(1));

    // Tapping a chapter row opens ReaderScreen
    await tester.tap(find.text('Ch. 1').first);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(ReaderScreen), findsOneWidget);
    service.dispose();
  });

  testWidgets('offline detail screen opened via Manga model matches downloaded title and renders chapters',
      (tester) async {
    final bookmarkKey = Bookmark.keyFor(prefix: 'se', key: 'S1');
    const manga = Manga(id: 101, title: 'One Piece', coverUrl: '');

    await store.recordTitle(bookmarkKey,
        sourceId: 'sample_ext', sourceKey: 'S1', title: 'One Piece', coverUrl: '');
    await store.recordChapter(bookmarkKey, 'c1',
        label: 'Ch. 1', number: 1.0, pages: ['https://example.com/p0.jpg'], bytes: 1000);

    final service = DownloadService(store: store, root: root, sources: [source]);
    await pumpOfflineDetail(tester, manga: manga, service: service);

    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Ch. 1'), findsAtLeastNWidgets(1));
    service.dispose();
  });
}
