import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/detail_args.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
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
      [];

  @override
  Future<void> saveMapping(
          String uid, TrackerMangaMapping mapping) async =>
      mappings['$uid:${mapping.trackerMangaId}'] = mapping;

  @override
  Future<void> deleteMapping(
          String uid, String trackerId, int trackerMangaId) async =>
      mappings.remove('$trackerId:$trackerMangaId');
}

class _FakeExtensionSourceAdapter extends MihonSourceAdapter {
  _FakeExtensionSourceAdapter()
      : super(
          sourceId: '99999',
          sourceName: 'Fake Scans',
          baseUrl: 'https://example.com',
        );

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    return [
      Chapter(id: '/ch1', number: 1.0, title: 'Chapter 1'),
      Chapter(id: '/ch2', number: 2.0, title: 'Chapter 2'),
    ];
  }

  @override
  Future<SourceEntry> details(SourceEntry entry) async {
    return entry.copyWith(
      description: 'A great test synopsis',
      authors: const ['Test Author'],
    );
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> settleFrames(WidgetTester tester) async {
    for (var i = 0; i < 15; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  testWidgets('DetailScreen loads chapters and details for community extension entry even when primary source is SourceAlpha', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final adapter = _FakeExtensionSourceAdapter();
    final catalog = CatalogProvider();
    await catalog.registerExtensionSources([adapter]);
    await catalog.setPrimarySource('source_alpha');

    final bookmarks = BookmarkProvider(
      uid: 'test_uid',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    final repo = _MemRepo();
    final tracker = TrackerProvider(
      uid: 'test_uid',
      bookmarks: bookmarks,
      repository: repo,
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, val) async {},
        delete: (_) async {},
      ),
    );

    final entry = SourceEntry(
      sourceId: adapter.id,
      key: '/series/test',
      title: 'Test Manga',
      coverUrl: 'https://example.com/cover.jpg',
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
          ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
          ChangeNotifierProvider<TrackerProvider>.value(value: tracker),
        ],
        child: MaterialApp(
          home: Builder(
            builder: (context) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) => const MangaDetailScreen(),
                  settings: RouteSettings(
                    arguments: DetailArgs(entry: entry),
                  ),
                ));
              });
              return const Scaffold(body: SizedBox.shrink());
            },
          ),
        ),
      ),
    );

    await settleFrames(tester);

    expect(find.text('Test Manga'), findsOneWidget);
    expect(find.text('Test Author'), findsOneWidget);
    expect(find.text('A great test synopsis'), findsOneWidget);
  });
}
