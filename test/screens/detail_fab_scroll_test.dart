import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    return List.generate(
      40,
      (i) => Chapter(
        id: 'ch-$i',
        title: 'Chapter $i',
        number: (i + 1).toDouble(),
      ),
    );
  }
  @override
  Future<SourceFeedPage> discover({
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
  testWidgets('FAB directional folding: scrolls down folds, scrolls up expands', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final stub = _StubSource(id: 'stub', name: 'Stub');
    final catalog = CatalogProvider(chapterSources: [stub]);
    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestore(),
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

    const entry = SourceEntry(
      sourceId: 'stub',
      key: 'k1',
      title: 'Stub Manga Title',
      coverUrl: '',
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: tracker),
        ],
        child: MaterialApp(
          routes: {
            '/detail': (_) => const MangaDetailScreen(),
          },
          home: Builder(
            builder: (ctx) => TextButton(
              onPressed: () => Navigator.of(ctx).pushNamed('/detail', arguments: entry),
              child: const Text('Open Detail'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Detail'));
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    final scrollable = find.byType(CustomScrollView);
    expect(scrollable, findsOneWidget);

    // Initial state: FAB is expanded (displays Start or Continue label) and
    // uses the play arrow icon.
    final fabFinder = find.byKey(const Key('detail_continue_fab'));
    expect(find.textContaining('Start'), findsOneWidget);
    expect(
      find.descendant(
        of: fabFinder,
        matching: find.byIcon(Icons.play_arrow_rounded),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: fabFinder,
        matching: find.byIcon(Icons.menu_book_rounded),
      ),
      findsNothing,
    );

    // Scroll down (drag up on content)
    await tester.drag(scrollable, const Offset(0, -120));
    await tester.pump();
    // The fold runs on a spring now, not a 280ms curve: give it the time it
    // needs to settle before pinning the collapsed width.
    await tester.pump(const Duration(milliseconds: 800));

    // Verify FAB has collapsed (label hidden or width collapsed)
    // When collapsed, width is 56.0. When expanded, width is > 100.
    final collapsedSize = tester.getSize(fabFinder);
    expect(collapsedSize.width, 56.0);

    // Scroll up (drag down on content)
    await tester.drag(scrollable, const Offset(0, 80));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 800));

    // Verify FAB expanded back
    final expandedSize = tester.getSize(fabFinder);
    expect(expandedSize.width > 56.0, isTrue);
  });
}
