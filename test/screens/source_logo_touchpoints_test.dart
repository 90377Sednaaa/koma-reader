import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/screens/profile/profile_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:koma/widgets/source_logo.dart';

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
  @override String get keyPrefix => id.substring(0, 2);
  @override Map<String, String> get imageHeaders => const {};
  @override List<String> get knownGenres => const [];
  @override Future<List<Chapter>> chapters(SourceEntry entry) async => [
    Chapter(id: 'c1', title: 'Chapter 1', number: 1.0),
  ];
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
  }) async => [
    SourceEntry(sourceId: id, key: 'k-$id', title: 'Solo Leveling', coverUrl: ''),
  ];
}

void main() {
  testWidgets('ProfileScreen renders SourceLogo in Primary Source setting row', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final catalog = CatalogProvider(
      chapterSources: [
        _StubSource(id: 'sample_ext', name: 'Sample Extension'),
      ],
    );
    final bookmarks = BookmarkProvider(
      store: BookmarkStore.inMemory(),
      localProgress: _FakeLocalProgressStore(),
    );
    final tracker = TrackerProvider(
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
          ChangeNotifierProvider.value(value: ThemeProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: const ProfileScreen(),
        ),
      ),
    );
    await tester.pump();

    await tester.ensureVisible(find.text('Settings'));
    await tester.pump();
    await tester.tap(find.text('Settings'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    // Verify Primary source tile inside Settings renders SourceLogo
    expect(find.byType(SourceLogo), findsWidgets);
  });

  testWidgets('DetailScreen hides source switcher chips while keeping inline source label', (tester) async {
    final manga = const Manga(
      id: 1,
      title: 'Solo Leveling',
      coverUrl: 'https://example.com/cover.jpg',
    );

    final bookmarks = BookmarkProvider(
      store: BookmarkStore.inMemory(),
      localProgress: _FakeLocalProgressStore(),
    );
    final catalog = CatalogProvider(chapterSources: [
      _StubSource(id: 'sample_a', name: 'Sample Source A'),
      _StubSource(id: 'sample_b', name: 'Sample Source B'),
    ]);
    final tracker = TrackerProvider(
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
              onPressed: () => Navigator.of(ctx).pushNamed('/detail', arguments: manga),
              child: const Text('Open Detail'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open Detail'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump(const Duration(milliseconds: 100));

    // Source switcher chips are removed; inline source text stays on the title block.
    expect(find.byType(SourceLogo), findsNothing);
    expect(find.textContaining('Sample Source A'), findsOneWidget);
  });
}
