import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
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

class _StubWebViewController extends PlatformWebViewController {
  _StubWebViewController(super.params) : super.implementation();
}

class _StubWebViewPlatform extends WebViewPlatform {
  @override
  PlatformWebViewController createPlatformWebViewController(
          PlatformWebViewControllerCreationParams params) =>
      _StubWebViewController(params);
}

class _MultiSource extends ChapterSource {
  _MultiSource({required this.id, required this.name, required this.keyPrefix});
  @override final String id;
  @override final String name;
  @override final String keyPrefix;

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        Chapter(
          id: '$id-ch1',
          title: '$name Chapter 1',
          number: 1,
          publishedAt: DateTime(2026, 1, 1),
        ),
      ];

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];

  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      [
        SourceEntry(
          sourceId: id,
          key: 'key-$id',
          title: id == 'src1' ? 'Frieren: Beyond Journey\'s End' : 'Sousou no Frieren (MK)',
          coverUrl: '',
        ),
      ];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
}

void main() {
  testWidgets('DetailScreen maintains canonical title when switching sources', (tester) async {
    SharedPreferences.setMockInitialValues({});
    WebViewPlatform.instance = _StubWebViewPlatform();

    final s1 = _MultiSource(id: 'src1', name: 'Source 1', keyPrefix: 's1');
    final s2 = _MultiSource(id: 'src2', name: 'Source 2', keyPrefix: 's2');

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await bookmarks.ensureLocalProgressLoaded();

    final tracker = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (k) async => null,
        write: (k, v) async {},
        delete: (k) async {},
      ),
    );

    const entry = SourceEntry(
      sourceId: 'src1',
      key: 'key-src1',
      title: 'Frieren: Beyond Journey\'s End',
      coverUrl: '',
      description: 'Canonical elf description',
    );

    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
        ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
        ChangeNotifierProvider<CatalogProvider>.value(
          value: CatalogProvider(chapterSources: [s1, s2]),
        ),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const MangaDetailScreen(),
                settings: const RouteSettings(arguments: entry),
              ));
            });
            return const Scaffold(body: SizedBox.shrink());
          },
        ),
      ),
    ));

    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    // Verify canonical title is rendered in header
    expect(find.text('Frieren: Beyond Journey\'s End'), findsWidgets);
  });

  testWidgets('DetailScreen renders cached canonical metadata immediately on Frame 0', (tester) async {
    SharedPreferences.setMockInitialValues({});
    WebViewPlatform.instance = _StubWebViewPlatform();

    final s1 = _MultiSource(id: 'src1', name: 'Source 1', keyPrefix: 's1');

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await bookmarks.ensureLocalProgressLoaded();

    final tracker = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (k) async => null,
        write: (k, v) async {},
        delete: (k) async {},
      ),
    );

    const cachedMeta = UnifiedMangaMetadata(
      id: 108635,
      titleEnglish: 'Frieren Canonical Title',
      coverUrl: '',
    );

    // Warm the cache in MangaMetadataService without real network calls
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'unified_manga_metadata_cache_v2',
      jsonEncode({'src1:key-frieren': cachedMeta.toJson()}),
    );
    int remoteCalls = 0;
    final service = MangaMetadataService(
      resolveRemote: (_) async {
        remoteCalls++;
        return [];
      },
      resolveRemoteById: (_) async => null,
      prefs: prefs,
    );
    await service.preload();
    MangaMetadataService.instanceForTesting = service;
    addTearDown(MangaMetadataService.resetInstanceForTesting);

    const entry = SourceEntry(
      sourceId: 'src1',
      key: 'key-frieren',
      title: 'Frieren (Scraped Title)',
      coverUrl: '',
    );

    tester.view.physicalSize = const Size(800, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MultiProvider(
      providers: [
        ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
        ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
        ChangeNotifierProvider<CatalogProvider>.value(
          value: CatalogProvider(chapterSources: [s1]),
        ),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (context) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              Navigator.of(context).push(PageRouteBuilder(
                pageBuilder: (_, _, _) => const MangaDetailScreen(),
                settings: const RouteSettings(arguments: entry),
                transitionDuration: Duration.zero,
              ));
            });
            return const Scaffold(body: SizedBox.shrink());
          },
        ),
      ),
    ));

    // Pump once to trigger postFrameCallback and mount MangaDetailScreen
    await tester.pump();
    await tester.pump();

    // Verify canonical title is rendered immediately on Frame 0, NOT the scraped title!
    expect(find.text('Frieren Canonical Title'), findsWidgets);
    expect(find.text('Frieren (Scraped Title)'), findsNothing);
    expect(remoteCalls, 0);
  });
}
