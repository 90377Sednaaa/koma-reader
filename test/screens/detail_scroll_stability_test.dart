import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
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

class _MockSource extends ChapterSource {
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
          publishedAt: DateTime(2025, 2, 1, 9, 30),
        ),
      ];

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
  Future<SourceEntry> details(SourceEntry entry) async => entry;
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
}

class _StubWebViewWidget extends PlatformWebViewWidget {
  _StubWebViewWidget(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

void main() {
  setUp(() {
    WebViewPlatform.instance = _StubWebViewPlatform();
    Intl.defaultLocale = 'en_US';
  });

  tearDown(() {
    Intl.defaultLocale = null;
  });

  testWidgets('MangaDetailScreen does not wrap CustomScrollView in FadeTransition', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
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
    final catalog = CatalogProvider(
      chapterSources: [_MockSource()],
    );

    final entry = SourceEntry(
      sourceId: 'source_beta',
      key: 'S1',
      title: 'One Piece',
      coverUrl: '',
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
        ],
        child: MaterialApp(
          routes: {
            '/detail': (_) => const MangaDetailScreen(),
          },
          home: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => Navigator.of(context).pushNamed('/detail', arguments: entry),
              child: const Text('Open Detail'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Detail'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    // CustomScrollView is rendered
    final scrollFinder = find.byType(CustomScrollView);
    expect(scrollFinder, findsOneWidget);

    // It should NOT be wrapped directly in a FadeTransition inside SafeArea
    final directFadeParent = find.ancestor(
      of: scrollFinder,
      matching: find.byWidgetPredicate(
        (w) => w is FadeTransition && w.child is CustomScrollView,
      ),
    );
    expect(directFadeParent, findsNothing);
  });
}
