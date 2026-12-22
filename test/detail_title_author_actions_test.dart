import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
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
import 'package:koma/screens/search/search_screen.dart';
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
  _MockSource({this.sourceAuthors = const []});

  final List<String> sourceAuthors;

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
  Future<SourceEntry> details(SourceEntry entry) async =>
      entry.copyWith(authors: sourceAuthors);
}

TrackerTokenStore _tokensWith(Map<String, String> backing) => TrackerTokenStore(
      read: (k) async => backing[k],
      write: (k, v) async => v == null ? backing.remove(k) : backing[k] = v,
      delete: (k) async => backing.remove(k),
    );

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

Future<void> pumpDetail(WidgetTester tester, {List<String> authors = const []}) async {
  Intl.defaultLocale = 'en_US';
  addTearDown(() => Intl.defaultLocale = null);
  SharedPreferences.setMockInitialValues({});
  MangaMetadataService.instance.clearCache();
  final bookmarks = BookmarkProvider(
      uid: 'u', store: _FakeFirestore(), localProgress: LocalProgressStore());
  await bookmarks.ensureLocalProgressLoaded();
  await bookmarks.toggleEntry(
      key: 'mdS1',
      sourceId: 'source_beta',
      sourceKey: 'S1',
      title: 'One Piece',
      coverUrl: '');

  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  WebViewPlatform.instance = _StubWebViewPlatform();
  final tracker = TrackerProvider(
      uid: 'u',
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: _tokensWith({}));
  tracker.startListening();
  final pending = SourceEntry(
    sourceId: 'source_beta',
    key: 'S1',
    title: 'One Piece',
    coverUrl: '',
    authors: authors,
  );
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
      ChangeNotifierProvider<CatalogProvider>.value(
          value: CatalogProvider(
              chapterSources: [_MockSource(sourceAuthors: authors)])),
    ],
    child: MaterialApp(
      home: Builder(
        builder: (context) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => const MangaDetailScreen(),
              settings: RouteSettings(arguments: pending),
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
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('long press manga title copies title to clipboard and shows SnackBar',
      (tester) async {
    String? copiedText;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (MethodCall call) async {
        if (call.method == 'Clipboard.setData') {
          copiedText = (call.arguments as Map)['text'] as String?;
        }
        return null;
      },
    );

    await pumpDetail(tester, authors: ['Eiichiro Oda']);

    // Find the manga title in header
    final titleFinder = find.text('One Piece').first;
    expect(titleFinder, findsOneWidget);

    // Long press
    await tester.longPress(titleFinder);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(copiedText, 'One Piece');
    expect(find.text('Copied "One Piece" to clipboard'), findsOneWidget);
  });

  testWidgets('tapping single author navigates directly to SearchScreen with author query',
      (tester) async {
    await pumpDetail(tester, authors: ['Eiichiro Oda']);

    final authorFinder = find.text('Eiichiro Oda');
    expect(authorFinder, findsOneWidget);

    await tester.tap(authorFinder);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    expect(find.byType(SearchScreen), findsOneWidget);
    expect(find.text('Eiichiro Oda'), findsWidgets);
  });

  testWidgets('tapping multiple authors opens bottom sheet and selecting an author navigates to search',
      (tester) async {
    await pumpDetail(tester, authors: ['ONE', 'Murata Yusuke']);

    final authorsRowFinder = find.text('ONE, Murata Yusuke');
    expect(authorsRowFinder, findsOneWidget);

    await tester.tap(authorsRowFinder);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    expect(find.text('Search by Story'), findsOneWidget);
    expect(find.text('ONE'), findsOneWidget);
    expect(find.text('Murata Yusuke'), findsOneWidget);

    // Tap ONE
    await tester.tap(find.text('ONE'));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    expect(find.byType(SearchScreen), findsOneWidget);
    expect(find.text('ONE'), findsWidgets);
  });
}
