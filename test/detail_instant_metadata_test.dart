import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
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

class _SlowSource extends ChapterSource {
  final Completer<List<Chapter>> chaptersCompleter = Completer();
  final Completer<SourceEntry> detailsCompleter = Completer();
  int detailsCallCount = 0;

  @override
  String get id => 'source_alpha';
  @override
  String get name => 'SourceAlpha';
  @override
  String get keyPrefix => 'wc';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) => chaptersCompleter.future;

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
  Future<List<String>> pages(Chapter chapter) async => const [];

  @override
  Future<SourceEntry> details(SourceEntry entry) {
    detailsCallCount++;
    return detailsCompleter.future;
  }
}

class _StubWebViewPlatform extends WebViewPlatform {
  @override
  PlatformWebViewController createPlatformWebViewController(
          PlatformWebViewControllerCreationParams params) =>
      _StubWebViewController(params);

  @override
  PlatformWebViewWidget createPlatformWebViewWidget(
          PlatformWebViewWidgetCreationParams params) =>
      _StubWebViewWidget(params);
}

class _StubWebViewController extends PlatformWebViewController {
  _StubWebViewController(super.params) : super.implementation();
  @override
  Future<void> setJavaScriptMode(JavaScriptMode mode) async {}
  @override
  Future<void> loadRequest(LoadRequestParams params) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubWebViewWidget extends PlatformWebViewWidget {
  _StubWebViewWidget(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

void main() {
  setUpAll(() {
    WebViewPlatform.instance = _StubWebViewPlatform();
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('renders details card and synopsis immediately on Frame 0 when metadata is cached', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final source = _SlowSource();
    final catalog = CatalogProvider(chapterSources: [source]);
    final firestore = _FakeFirestore();
    final progressStore = LocalProgressStore();
    await progressStore.load();
    final bookmarks = BookmarkProvider(uid: 'u', store: firestore, localProgress: progressStore);
    final tracker = TrackerProvider(
      uid: 'u',
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
      repository: _MemRepo(),
      bookmarks: bookmarks,
    );

    const entry = SourceEntry(
      sourceId: 'source_alpha',
      key: 'one-piece',
      title: 'One Piece',
      coverUrl: 'https://example.com/op.jpg',
    );

    const cachedMeta = UnifiedMangaMetadata(
      id: 13,
      titleRomaji: 'One Piece',
      titleEnglish: 'One Piece',
      description: 'Monkey D. Luffy sets out to become the Pirate King.',
      coverUrl: 'https://example.com/op-hd.jpg',
      bannerUrl: 'https://example.com/op-banner.jpg',
      genres: ['Action', 'Adventure'],
      authors: ['Eiichiro Oda'],
      status: 'RELEASING',
      format: 'MANGA',
      totalChapters: 1100,
    );

    // Pre-seed cache
    final service = MangaMetadataService(
      prefs: await SharedPreferences.getInstance(),
      resolveRemote: (_) async => [cachedMeta],
    );
    MangaMetadataService.instanceForTesting = service;
    await service.resolveMetadata(entry);

    // Verify it is cached in L1 memory
    expect(MangaMetadataService.instance.getCached('source_alpha', 'one-piece'), isNotNull);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: tracker),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const MangaDetailScreen(),
                    settings: const RouteSettings(arguments: entry),
                  ),
                );
              });
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      ),
    );

    // Pump post-frame callback
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Even though source.chapters and source.details are STILL PENDING (not completed),
    // the DetailsCard with author and synopsis must be visible immediately!
    expect(find.text('Eiichiro Oda'), findsOneWidget);
    expect(find.textContaining('Pirate King'), findsOneWidget);

    // Chapters are still pending, so chapter card shows skeleton
    expect(find.text('Ch. 1'), findsNothing);

    // Now complete chapters
    source.chaptersCompleter.complete([
      Chapter(id: 'c1', number: 1, title: 'Chapter 1'),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Chapters now visible
    expect(find.text('Ch. 1'), findsOneWidget);
  });

  testWidgets('uncached cold entry shows skeleton for details and does not flash isolated updated at', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final source = _SlowSource();
    final catalog = CatalogProvider(chapterSources: [source]);
    final firestore = _FakeFirestore();
    final progressStore = LocalProgressStore();
    await progressStore.load();
    final bookmarks = BookmarkProvider(uid: 'u', store: firestore, localProgress: progressStore);
    final tracker = TrackerProvider(
      uid: 'u',
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
      repository: _MemRepo(),
      bookmarks: bookmarks,
    );

    // Uncached entry carrying only browse card info (genres present, authors empty, synopsis null)
    const uncachedEntry = SourceEntry(
      sourceId: 'source_alpha',
      key: 'jujutsu-kaisen',
      title: 'Jujutsu Kaisen',
      coverUrl: 'https://example.com/jjk.jpg',
      genres: ['Action', 'Supernatural'],
    );

    final service = MangaMetadataService(
      prefs: await SharedPreferences.getInstance(),
      resolveRemote: (_) async => const [], // Not matched remotely yet
    );
    MangaMetadataService.instanceForTesting = service;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: tracker),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const MangaDetailScreen(),
                    settings: const RouteSettings(arguments: uncachedEntry),
                  ),
                );
              });
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      ),
    );

    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Initially, details and chapters are still pending.
    // The details card skeleton should be active (not an empty or partial card).
    expect(
      find.byWidgetPredicate((w) => w.runtimeType.toString() == '_DetailsCardSkeleton'),
      findsOneWidget,
    );
    expect(find.text('Author'), findsNothing);

    // Now chapters complete with a published date (which produces updatedAt).
    source.chaptersCompleter.complete([
      Chapter(
        id: 'c1',
        number: 1,
        title: 'Chapter 1',
        publishedAt: DateTime(2026, 10, 25),
      ),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Chapters are visible, but details are STILL loading in parallel.
    // The details card MUST STILL show the skeleton rather than flashing an isolated "Updated at" row!
    expect(find.text('Ch. 1'), findsOneWidget);
    expect(
      find.byWidgetPredicate((w) => w.runtimeType.toString() == '_DetailsCardSkeleton'),
      findsOneWidget,
    );
    expect(find.text('Updated at'), findsNothing);

    // Now source.details completes with author and synopsis.
    source.detailsCompleter.complete(
      uncachedEntry.copyWith(
        authors: ['Gege Akutami'],
        description: 'Yuji Itadori swallows a cursed finger.',
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Now author, synopsis, and updated at are all visible together!
    expect(
      find.byWidgetPredicate((w) => w.runtimeType.toString() == '_DetailsCardSkeleton'),
      findsNothing,
    );
    expect(find.text('Gege Akutami'), findsOneWidget);
    expect(find.textContaining('cursed finger'), findsOneWidget);
    expect(find.text('Updated at'), findsOneWidget);
  });

  testWidgets('revisiting title after scraper details enrichment retains all details on Frame 0', (tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());

    final source = _SlowSource();
    final catalog = CatalogProvider(chapterSources: [source]);
    final firestore = _FakeFirestore();
    final progressStore = LocalProgressStore();
    await progressStore.load();
    final bookmarks = BookmarkProvider(uid: 'u', store: firestore, localProgress: progressStore);
    final tracker = TrackerProvider(
      uid: 'u',
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
      repository: _MemRepo(),
      bookmarks: bookmarks,
    );

    const rawEntry = SourceEntry(
      sourceId: 'source_alpha',
      key: 'chainsaw-man',
      title: 'Chainsaw Man',
      coverUrl: 'https://example.com/csm.jpg',
      genres: ['Action', 'Comedy'],
    );

    final service = MangaMetadataService(
      prefs: await SharedPreferences.getInstance(),
      resolveRemote: (_) async => const [], // AniList returns no match
    );
    MangaMetadataService.instanceForTesting = service;

    late BuildContext rootContext;
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: tracker),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) {
              rootContext = context;
              return const Scaffold(body: Text('Home Root'));
            },
          ),
        ),
      ),
    );

    // 1. First Visit: Open title
    Navigator.of(rootContext).push(
      MaterialPageRoute(
        builder: (_) => const MangaDetailScreen(),
        settings: const RouteSettings(arguments: rawEntry),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // Scraper provides enriched metadata with authors, synopsis, status
    source.detailsCompleter.complete(
      rawEntry.copyWith(
        authors: ['Tatsuki Fujimoto'],
        description: 'Denji is a young man living as a Devil Hunter.',
        status: 'Ongoing',
      ),
    );
    source.chaptersCompleter.complete([
      Chapter(
        id: 'c1',
        number: 1,
        title: 'Chapter 1',
        publishedAt: DateTime(2026, 10, 28),
      ),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Tatsuki Fujimoto'), findsOneWidget);
    expect(find.textContaining('Devil Hunter'), findsOneWidget);

    // 2. User presses Back to return to Home Root
    Navigator.of(rootContext).pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Home Root'), findsOneWidget);

    // 3. Second Visit: Open same title again with raw browse card
    Navigator.of(rootContext).push(
      MaterialPageRoute(
        builder: (_) => const MangaDetailScreen(),
        settings: const RouteSettings(arguments: rawEntry),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    // On Frame 0 of second visit, author, synopsis, and status MUST BE VISIBLE immediately!
    expect(find.text('Tatsuki Fujimoto'), findsOneWidget);
    expect(find.textContaining('Devil Hunter'), findsOneWidget);
    expect(
      find.byWidgetPredicate((w) => w.runtimeType.toString() == '_DetailsCardSkeleton'),
      findsNothing,
    );
  });
}
