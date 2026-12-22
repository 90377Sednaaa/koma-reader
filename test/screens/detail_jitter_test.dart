import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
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
import 'package:koma/widgets/app_top_bar.dart';

class _FakeFirestoreService extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() => const Stream.empty();
}

class _FakeLocalProgressStore implements LocalProgressStore {
  @override Future<void> load() async {}
  @override Bookmark? get(String key) => null;
  @override List<Bookmark> entries() => const [];
  @override Future<void> upsert(Bookmark bookmark) async {}
  @override Future<void> remove(String key) async {}
  @override Future<void> clear() async {}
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

class _StubSource extends ChapterSource {
  _StubSource({required this.id, required this.name});
  @override final String id;
  @override final String name;
  @override String get keyPrefix => 'st';
  @override String? seriesUrl(SourceEntry entry) => 'https://example.com/series';
  @override Future<List<Chapter>> chapters(SourceEntry entry) async => const [];
  @override Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();
  @override Future<List<String>> pages(Chapter chapter) async => const [];
  @override Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async => const [];
}

void main() {
  testWidgets('detail screen top bar position and scroll state remain invariant', (tester) async {
    final stub = _StubSource(id: 'stub', name: 'Stub');
    final catalog = CatalogProvider(chapterSources: [stub]);
    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestoreService(),
      localProgress: _FakeLocalProgressStore(),
    );
    final tracker = TrackerProvider(
      uid: 'u1',
      bookmarks: bookmarks,
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(
        read: (_) async => null,
        write: (_, _) async {},
        delete: (_) async {},
      ),
    );

    final entry = const SourceEntry(
      sourceId: 'stub',
      key: 'k1',
      title: 'Stub Manga',
      coverUrl: '',
    );

    double topPadding = 36.0;
    double viewTopPadding = 36.0;

    late StateSetter setMedia;

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: tracker),
        ],
        child: StatefulBuilder(
          builder: (context, setState) {
            setMedia = setState;
            return MediaQuery(
              data: MediaQueryData(
                size: const Size(449, 1024),
                padding: EdgeInsets.only(top: topPadding),
                viewPadding: EdgeInsets.only(top: viewTopPadding),
              ),
              child: MaterialApp(
                routes: {
                  '/detail': (_) => const MangaDetailScreen(),
                },
                home: Builder(
                  builder: (ctx) => TextButton(
                    onPressed: () => Navigator.of(ctx).pushNamed('/detail', arguments: entry),
                    child: const Text('Open'),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    final topBarFinder = find.byType(AppTopBar);
    expect(topBarFinder, findsOneWidget);
    final initialPos = tester.getTopLeft(topBarFinder);
    expect(initialPos.dy, 36.0);

    // Simulate entering immersive mode: padding.top collapses to 0
    setMedia(() {
      topPadding = 0.0;
    });
    await tester.pump();
    final immersivePos = tester.getTopLeft(topBarFinder);
    expect(immersivePos.dy, 36.0);

    // Simulate returning to edge-to-edge: padding.top restores to 36.0
    setMedia(() {
      topPadding = 36.0;
    });
    await tester.pump();
    final restoredPos = tester.getTopLeft(topBarFinder);
    expect(restoredPos.dy, 36.0);

    final sliverPadding = tester.widget<SliverPadding>(find.byType(SliverPadding));
    expect(sliverPadding.padding, const EdgeInsets.only(top: 36.0, bottom: 90.0));
  });
}
