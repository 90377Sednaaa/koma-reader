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
import 'package:koma/widgets/mark_previous_read_icon.dart';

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
        Chapter(
          id: 'c2',
          number: 2,
          title: 'Chapter 2',
          publishedAt: DateTime(2025, 2, 2, 9, 30),
        ),
        Chapter(
          id: 'c3',
          number: 3,
          title: 'Chapter 3',
          publishedAt: DateTime(2025, 2, 3, 9, 30),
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
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _StubWebViewWidget extends PlatformWebViewWidget {
  _StubWebViewWidget(super.params) : super.implementation();
  @override
  Widget build(BuildContext context) => const SizedBox.expand();
}

Future<void> pumpDetail(WidgetTester tester) async {
  Intl.defaultLocale = 'en_US';
  addTearDown(() => Intl.defaultLocale = null);
  SharedPreferences.setMockInitialValues({});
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
      tokenStore: TrackerTokenStore(
        read: (k) async => null,
        write: (k, v) async {},
        delete: (k) async {},
      ));
  tracker.startListening();
  final pending = SourceEntry(
    sourceId: 'source_beta',
    key: 'S1',
    title: 'One Piece',
    coverUrl: '',
    authors: ['Oda'],
  );
  await tester.pumpWidget(MultiProvider(
    providers: [
      ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
      ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
      ChangeNotifierProvider<CatalogProvider>.value(
          value: CatalogProvider(chapterSources: [_MockSource()])),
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
  testWidgets('Mihon-style chapter selection: long press selects directly, shows top and bottom bars', (tester) async {
    await pumpDetail(tester);

    expect(find.text('Ch. 2'), findsOneWidget);

    // Long press on Chapter 2 to enter selection mode
    await tester.longPress(find.text('Ch. 2'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Selection top bar shows count 1 and close button
    expect(find.byKey(const ValueKey('selection_close_button')), findsOneWidget);
    expect(find.textContaining('1'), findsWidgets);

    // Selected row uses a bright highlight and has no radio-button dot
    final selectedRowMaterial = tester.widget<Material>(
      find.ancestor(
        of: find.text('Ch. 2'),
        matching: find.byType(Material),
      ).first,
    );
    expect(selectedRowMaterial.color, isNotNull);
    expect(selectedRowMaterial.color!.a, greaterThanOrEqualTo(0.20));
    expect(
      find.descendant(
        of: find.ancestor(
          of: find.text('Ch. 2'),
          matching: find.byType(Material),
        ).first,
        matching: find.byIcon(Icons.check_rounded),
      ),
      findsNothing,
    );

    // 1 chapter selected: Mark previous as read icon IS visible
    expect(find.byType(MarkPreviousReadIcon), findsOneWidget);

    // Single tap on Chapter 1 to add to selection
    await tester.tap(find.text('Ch. 1'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // 2 chapters selected: Mark previous as read icon is REMOVED
    expect(find.byType(MarkPreviousReadIcon), findsNothing);

    // Both Mark Read and Mark Unread icons are visible
    expect(find.byIcon(Icons.done_all_rounded), findsOneWidget);
    expect(find.byIcon(Icons.remove_done_rounded), findsOneWidget);

    // Tap Invert selection
    await tester.tap(find.byKey(const ValueKey('selection_invert_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Exactly Chapter 3 is selected now (1 selected)
    expect(find.byType(MarkPreviousReadIcon), findsOneWidget);

    // Tap Close button to end selection
    await tester.tap(find.byKey(const ValueKey('selection_close_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Selection mode exited
    expect(find.byKey(const ValueKey('selection_close_button')), findsNothing);
  });
}
