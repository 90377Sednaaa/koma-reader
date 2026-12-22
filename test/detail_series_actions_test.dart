import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/screens/detail/series_webview_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:webview_flutter_platform_interface/webview_flutter_platform_interface.dart';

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

/// Chapter source whose series page is configurable: null falls back to
/// the interface default (no browser page).
class _ConfigurableSource extends ChapterSource {
  _ConfigurableSource(this.seriesPage);

  final String? seriesPage;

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
            publishedAt: DateTime(2025, 2, 1, 9, 30)),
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

  @override
  String? seriesUrl(SourceEntry entry) => seriesPage;
}

TrackerTokenStore _tokensWith(Map<String, String> backing) => TrackerTokenStore(
      read: (k) async => backing[k],
      write: (k, v) async => v == null ? backing.remove(k) : backing[k] = v,
      delete: (k) async => backing.remove(k),
    );

/// The webview platform plugin is absent under the test binding; a stub
/// platform keeps the SeriesWebViewScreen route buildable so the push can
/// be asserted. Only the members the screen calls behave; the rest throw
/// via noSuchMethod.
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

/// A community source whose chapter fetch is blocked by Cloudflare: the
/// detail card must show the reason and offer the one-tap solve action.
class _CloudflareBlockedAdapter extends MihonSourceAdapter {
  _CloudflareBlockedAdapter()
      : super(
          sourceId: '99999',
          sourceName: 'ManhuaUS',
          baseUrl: 'https://manhuaus.com',
          initialHeaders: const {'User-Agent': 'Extension UA'},
        );

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    throw const MihonSourceCallException('Source blocked by Cloudflare');
  }

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
}

Future<void> pumpDetail(
  WidgetTester tester, {
  String? seriesUrl,
  ChapterSource? source,
  SourceEntry? entry,
}) async {
  Intl.defaultLocale = 'en_US';
  addTearDown(() => Intl.defaultLocale = null);
  SharedPreferences.setMockInitialValues({});
  final bookmarks = BookmarkProvider(
      uid: 'u', store: _FakeFirestore(), localProgress: LocalProgressStore());
  await bookmarks.ensureLocalProgressLoaded();
  final activeEntry = entry ??
      const SourceEntry(
          sourceId: 'source_beta', key: 'S1', title: 'One Piece', coverUrl: '');
  await bookmarks.toggleEntry(
      key: 'mdS1',
      sourceId: activeEntry.sourceId,
      sourceKey: activeEntry.key,
      title: activeEntry.title,
      coverUrl: activeEntry.coverUrl);

  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  // Re-installed per test; the platform setter rejects a null reset, but
  // a fresh stub per test keeps runs isolated just the same.
  WebViewPlatform.instance = _StubWebViewPlatform();
  final tracker = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: _tokensWith({}));
  tracker.startListening();
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
      ChangeNotifierProvider<CatalogProvider>.value(
          value: CatalogProvider(
              chapterSources: [source ?? _ConfigurableSource(seriesUrl)])),
    ],
    child: MaterialApp(
      home: Builder(
        builder: (context) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => const MangaDetailScreen(),
              settings: RouteSettings(arguments: activeEntry),
            ));
          });
          return const Scaffold(body: SizedBox.shrink());
        },
      ),
    ),
  ));
  for (var i = 0; i < 14; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

void main() {
  testWidgets('web and share actions appear in overflow menu when the source has a series page',
      (tester) async {
    await pumpDetail(tester, seriesUrl: 'https://example.com/series/x');

    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.byIcon(Icons.open_in_new_rounded), findsOneWidget);
    expect(find.byIcon(Icons.share_rounded), findsOneWidget);
  });

  testWidgets('web and share actions hide in overflow menu when the source cannot build a series page',
      (tester) async {
    await pumpDetail(tester, seriesUrl: null);

    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    expect(find.byIcon(Icons.open_in_new_rounded), findsNothing);
    expect(find.byIcon(Icons.share_rounded), findsNothing);
  });

  testWidgets('tapping the web action in overflow menu pushes the in-app series WebView',
      (tester) async {
    await pumpDetail(tester, seriesUrl: 'https://example.com/series/x');

    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }

    await tester.tap(find.text('Open series page'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    expect(find.byType(SeriesWebViewScreen), findsOneWidget);
    expect(find.text('One Piece'), findsWidgets);
  });

  testWidgets('a Cloudflare-blocked community source shows the reason and a solve action',
      (tester) async {
    await pumpDetail(
      tester,
      source: _CloudflareBlockedAdapter(),
      entry: const SourceEntry(
        sourceId: 'mihon_99999',
        key: '/series/x',
        title: 'One Piece',
        coverUrl: '',
      ),
    );

    // The typed native failure must not be swallowed into "no chapters".
    expect(find.textContaining('Source blocked by Cloudflare'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.more_vert_rounded));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(find.text('Solve Cloudflare challenge'), findsOneWidget);
  });
}
