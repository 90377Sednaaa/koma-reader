import 'dart:async';
import 'dart:io';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/detail_args.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/connectivity_monitor.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';

class _FakeBookmarkStore extends BookmarkStore {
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
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async =>
      null;
  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      const Stream.empty();
  @override
  Future<void> saveAccount(
      String uid, TrackerAccount account) async {}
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
  Future<void> saveMapping(
      String uid, TrackerMangaMapping mapping) async {}
  @override
  Future<void> deleteMapping(
          String uid, String trackerId, int trackerMangaId) async {}
}

class _RecoverableSource extends ChapterSource {
  int failCount = 1;
  int chaptersCalls = 0;

  @override
  String get id => 'sample_ext';
  @override
  String get name => 'SampleExt';
  @override
  String get keyPrefix => 'se';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    chaptersCalls++;
    if (failCount > 0) {
      failCount--;
      throw Exception('SocketException: Failed host lookup');
    }
    return [
      Chapter(id: 'ch1', number: 1, title: 'Chapter 1'),
      Chapter(id: 'ch2', number: 2, title: 'Chapter 2'),
    ];
  }

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Future<List<SourceEntry>> search(String q,
          {Map<String, dynamic> extraParams = const {}}) async =>
      const [];

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();

  @override
  Future<List<String>> pages(Chapter chapter) async =>
      ['https://img.example.com/${chapter.id}-0.jpg'];

  @override
  Future<List<SourceEntry>> similar(SourceEntry entry) async => const [];
}

void main() {
  late Directory root;
  late DownloadStore store;
  const providerChannel = MethodChannel('plugins.flutter.io/path_provider');

  setUp(() async {
    Intl.defaultLocale = 'en_US';
    SharedPreferences.setMockInitialValues({});
    root = await Directory.systemTemp.createTemp('detail_reconnect_test');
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
  });

  tearDown(() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(providerChannel, null);
    Intl.defaultLocale = null;
    if (await root.exists()) await root.delete(recursive: true);
  });

  testWidgets(
      'DetailScreen auto-recovers from offline chapter error when connectivity returns',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final connStream = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(connStream.close);
    final monitor = ConnectivityMonitor(streamOverride: connStream.stream)
      ..start();
    addTearDown(monitor.dispose);
    connStream.add(const [ConnectivityResult.none]);
    await tester.pump();

    final source = _RecoverableSource()..failCount = 1;
    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeBookmarkStore(),
      localProgress: LocalProgressStore(),
    );
    await bookmarks.ensureLocalProgressLoaded();
    final tracker = TrackerProvider(
      uid: 'u1',
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
      connectivityMonitor: monitor,
    );
    final catalog = CatalogProvider(chapterSources: [source]);
    final downloads = DownloadService(
      store: store,
      rootResolver: () async => root,
      sources: [source],
    );
    await downloads.initialize();

    const entry = SourceEntry(
      sourceId: 'sample_ext',
      key: 's1',
      title: 'Offline Error Title',
      coverUrl: '',
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
          ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
          ChangeNotifierProvider<DownloadService>.value(value: downloads),
          Provider<ConnectivityMonitor>.value(value: monitor),
        ],
        child: MaterialApp(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            settings: const RouteSettings(
              arguments: DetailArgs(entry: entry),
            ),
            builder: (_) => const MangaDetailScreen(),
          ),
        ),
      ),
    );

    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    // Initially offline with no downloads -> shows Retry button, no chapters.
    expect(find.text('Retry'), findsOneWidget);
    expect(find.text('Chapter 1'), findsNothing);

    // Network comes back online -> DetailScreen auto-reloads chapters.
    connStream.add(const [ConnectivityResult.wifi]);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Retry'), findsNothing);
    expect(find.text('Ch. 1'), findsAtLeastNWidgets(1));
    expect(find.text('Ch. 2'), findsAtLeastNWidgets(1));
  });

  testWidgets(
      'DetailScreen retries once after settle delay when immediate reconnect fails transiently',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final connStream = StreamController<List<ConnectivityResult>>.broadcast();
    addTearDown(connStream.close);
    final monitor = ConnectivityMonitor(streamOverride: connStream.stream)
      ..start();
    addTearDown(monitor.dispose);
    connStream.add(const [ConnectivityResult.none]);
    await tester.pump();

    // Fails initial offline load AND fails the first immediate reconnect call
    // (simulating Android DNS not ready yet), then succeeds on settle retry.
    final source = _RecoverableSource()..failCount = 2;
    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeBookmarkStore(),
      localProgress: LocalProgressStore(),
    );
    await bookmarks.ensureLocalProgressLoaded();
    final tracker = TrackerProvider(
      uid: 'u1',
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
      connectivityMonitor: monitor,
    );
    final catalog = CatalogProvider(chapterSources: [source]);
    final downloads = DownloadService(
      store: store,
      rootResolver: () async => root,
      sources: [source],
    );
    await downloads.initialize();

    const entry = SourceEntry(
      sourceId: 'sample_ext',
      key: 's2',
      title: 'DNS Settle Title',
      coverUrl: '',
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
          ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
          ChangeNotifierProvider<DownloadService>.value(value: downloads),
          Provider<ConnectivityMonitor>.value(value: monitor),
        ],
        child: MaterialApp(
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            settings: const RouteSettings(
              arguments: DetailArgs(entry: entry),
            ),
            builder: (_) => const MangaDetailScreen(),
          ),
        ),
      ),
    );

    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Retry'), findsOneWidget);

    // Network reports wifi, immediate attempt fails (DNS settling).
    connStream.add(const [ConnectivityResult.wifi]);
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(source.chaptersCalls, 2);

    // After the 1.5s settle window, the bounded retry fires and succeeds.
    await tester.pump(const Duration(milliseconds: 1600));
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Ch. 1'), findsAtLeastNWidgets(1));
    expect(find.text('Ch. 2'), findsAtLeastNWidgets(1));
  });
}
