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
import 'package:koma/theme/app_theme.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';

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
  testWidgets('MangaDetailScreen renders frosted glass cover backdrop with ImageFiltered',
      (tester) async {
    final entry = const SourceEntry(
      sourceId: 'source_alpha',
      key: 'solo-leveling',
      title: 'Solo Leveling',
      coverUrl: 'https://example.com/cover.jpg',
    );

    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestoreService(),
      localProgress: _FakeLocalProgressStore(),
    );
    final catalog = CatalogProvider(chapterSources: [
      _StubSource(id: 'source_alpha', name: 'SourceAlpha'),
    ]);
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

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: tracker),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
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
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    // Verify ImageFiltered is used for the glass backdrop
    expect(find.byType(ImageFiltered), findsWidgets);
  });

  testWidgets(
      'MangaDetailScreen header icons use dark ink under Light theme',
      (tester) async {
    const entry = SourceEntry(
      sourceId: 'source_alpha',
      key: 'solo-leveling',
      title: 'Solo Leveling',
      coverUrl: 'https://example.com/cover.jpg',
    );

    final bookmarks = BookmarkProvider(
      uid: 'u1',
      store: _FakeFirestoreService(),
      localProgress: _FakeLocalProgressStore(),
    );
    final catalog = CatalogProvider(chapterSources: [
      _StubSource(id: 'source_alpha', name: 'SourceAlpha'),
    ]);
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

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: tracker),
        ],
        child: MaterialApp(
          theme: AppTheme.light,
          routes: {
            '/detail': (_) => const MangaDetailScreen(),
          },
          home: Builder(
            builder: (ctx) => TextButton(
              onPressed: () =>
                  Navigator.of(ctx).pushNamed('/detail', arguments: entry),
              child: const Text('Open Detail'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Detail'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    final backIcon = tester.widget<Icon>(find.byIcon(Icons.arrow_back_rounded));
    final bookmarkIcon =
        tester.widget<Icon>(find.byIcon(Icons.bookmark_border_rounded));
    final tuneIcon = tester.widget<Icon>(find.byIcon(Icons.tune_rounded));
    final moreIcon = tester.widget<Icon>(find.byIcon(Icons.more_vert_rounded));

    expect(backIcon.color, AppTheme.lightPalette.textPrimary);
    expect(bookmarkIcon.color, AppTheme.lightPalette.textPrimary);
    expect(tuneIcon.color, AppTheme.lightPalette.textPrimary);
    expect(moreIcon.color, AppTheme.lightPalette.textPrimary);
  });
}
