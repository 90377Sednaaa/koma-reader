import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/screens/home/catalog_list_screen.dart';
import 'package:koma/screens/home/home_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/widgets/app_top_bar.dart';
import 'package:koma/widgets/pressable.dart';
import 'package:koma/widgets/section_header.dart';

class _StubKomaSource extends ChapterSource {
  _StubKomaSource({
    required this.id,
    required this.trendingEntries,
    required this.latestEntries,
    required this.recentEntries,
  });

  @override
  final String id;

  final List<SourceEntry> trendingEntries;
  final List<SourceEntry> latestEntries;
  final List<SourceEntry> recentEntries;

  @override
  String get name => 'Koma $id';

  @override
  String get keyPrefix => 'k';

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async {
    if (page > 1) return const SourceFeedPage.empty();
    return switch (feed) {
      SourceFeed.trending => SourceFeedPage(entries: trendingEntries, hasMore: false),
      SourceFeed.latest => SourceFeedPage(entries: latestEntries, hasMore: false),
      SourceFeed.recentlyAdded => SourceFeedPage(entries: recentEntries, hasMore: false),
    };
  }

  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
}

class _StubExtensionSource extends MihonSourceAdapter {
  _StubExtensionSource({
    required this.trendingEntries,
    required this.latestEntries,
    super.sourceId = '99999',
    super.sourceName = 'Community Ext',
  }) : super(baseUrl: 'https://ext.example');

  final List<SourceEntry> trendingEntries;
  final List<SourceEntry> latestEntries;
  int trendingDiscoverCalls = 0;

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async {
    if (page > 1) return const SourceFeedPage.empty();
    switch (feed) {
      case SourceFeed.trending:
        trendingDiscoverCalls++;
        return SourceFeedPage(entries: trendingEntries, hasMore: false);
      case SourceFeed.latest:
        return SourceFeedPage(entries: latestEntries, hasMore: false);
      case SourceFeed.recentlyAdded:
        return const SourceFeedPage.empty();
    }
  }

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MangaMetadataService.resetInstanceForTesting();
  });

  tearDown(() {
    MangaMetadataService.resetInstanceForTesting();
  });

  test(
    'Community Extension Recommended Picks scores via cached AniList genres, excludes cross-source saved titles, and avoids duplicate Popular fetch',
    () async {
      final metadata = MangaMetadataService();
      MangaMetadataService.instanceForTesting = metadata;

      // Reader has deeply read an Action + Fantasy title saved on SourceAlpha.
      metadata.seedMetadata(
        const UnifiedMangaMetadata(
          id: 1,
          titleEnglish: 'Saved Hero',
          titleRomaji: 'Saved Hero',
          titleUserPreferred: 'Saved Hero',
          coverUrl: '',
          genres: ['Action', 'Fantasy'],
          authors: ['Fav Author'],
        ),
      );
      // Candidate 1 on extension: Slice of Life (unrelated).
      metadata.seedMetadata(
        const UnifiedMangaMetadata(
          id: 2,
          titleEnglish: 'Quiet Cafe',
          titleRomaji: 'Quiet Cafe',
          titleUserPreferred: 'Quiet Cafe',
          coverUrl: '',
          genres: ['Slice of Life'],
          authors: ['Other Author'],
        ),
      );
      // Candidate 2 on extension: Action + Fantasy + same author -> must rank #1!
      metadata.seedMetadata(
        const UnifiedMangaMetadata(
          id: 3,
          titleEnglish: 'Blade Awakening',
          titleRomaji: 'Blade Awakening',
          titleUserPreferred: 'Blade Awakening',
          coverUrl: '',
          genres: ['Action', 'Fantasy'],
          authors: ['Fav Author'],
        ),
      );

      final ext = _StubExtensionSource(
        trendingEntries: const [
          SourceEntry(
            sourceId: 'mihon_99999',
            key: '/saved-hero',
            title: 'Saved Hero', // Same title as SourceAlpha bookmark -> must be excluded
            coverUrl: '',
          ),
          SourceEntry(
            sourceId: 'mihon_99999',
            key: '/quiet-cafe',
            title: 'Quiet Cafe',
            coverUrl: '',
          ),
          SourceEntry(
            sourceId: 'mihon_99999',
            key: '/blade-awakening',
            title: 'Blade Awakening',
            coverUrl: '',
          ),
        ],
        latestEntries: const [],
      );

      final catalog = CatalogProvider(chapterSources: [ext]);
      await catalog.setPrimarySource(ext.id);

      final bookmarks = [
        Bookmark(
          key: 'ext1',
          title: 'Saved Hero',
          sourceId: 'sample_ext',
          sourceKey: 'ext1',
          completedChapterIds: const ['c1', 'c2', 'c3', 'c4', 'c5', 'c6', 'c7', 'c8', 'c9', 'c10'],
        ),
      ];

      await catalog.loadHome(bookmarks: bookmarks);
      // Give background rails a tick to finish.
      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(
        ext.trendingDiscoverCalls,
        1,
        reason: 'loadHome must reuse firstTrending instead of calling getPopular twice',
      );
      expect(
        catalog.homeRecommended.map((e) => e.title).toList(),
        ['Blade Awakening', 'Quiet Cafe'],
        reason: 'taste-matched title must rank above unrelated title and cross-source saved title must be excluded',
      );
    },
  );

  testWidgets(
    'HomeScreen renders exact Koma rail order (Recommended -> Latest -> Trending -> Recently Added) and skips top 5 in Trending rail',
    (tester) async {
      tester.view.physicalSize = const Size(800, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final trending = [
        for (var i = 1; i <= 8; i++)
          SourceEntry(
            sourceId: 'sample_ext',
            key: 't$i',
            title: 'Trend $i',
            coverUrl: '',
          ),
      ];
      final latest = [
        const SourceEntry(
          sourceId: 'sample_ext',
          key: 'l1',
          title: 'Latest 1',
          coverUrl: '',
        ),
      ];
      final recent = [
        const SourceEntry(
          sourceId: 'sample_ext',
          key: 'r1',
          title: 'Recent 1',
          coverUrl: '',
        ),
      ];

      final source = _StubKomaSource(
        id: 'sample_ext',
        trendingEntries: trending,
        latestEntries: latest,
        recentEntries: recent,
      );
      final catalog = CatalogProvider(chapterSources: [source]);
      final bookmarks = BookmarkProvider(
        store: BookmarkStore.inMemory(),
        localProgress: LocalProgressStore(),
      );
      addTearDown(bookmarks.dispose);
      final updates = UpdatesProvider();
      addTearDown(updates.dispose);

      await catalog.loadHome(bookmarks: const []);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: bookmarks),
            ChangeNotifierProvider.value(value: catalog),
            ChangeNotifierProvider.value(value: updates),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: const Scaffold(body: HomeScreen()),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      final recY = tester.getTopLeft(find.text('Recommended Picks')).dy;
      final latY = tester.getTopLeft(find.text('Latest Updates')).dy;
      final trdY = tester.getTopLeft(find.text('Trending')).dy;
      final rctY = tester.getTopLeft(find.text('Recently Added')).dy;

      expect(recY, lessThan(latY));
      expect(latY, lessThan(trdY));
      expect(trdY, lessThan(rctY));

      // Trend 6 should appear in the Trending rail (first 5 are in the Hero carousel).
      expect(find.text('Trend 6'), findsWidgets);
    },
  );

  testWidgets(
    'HomeScreen renders exact Community Extension rail order (Recommended -> Latest -> Trending) and falls back when <= 5 trending items',
    (tester) async {
      tester.view.physicalSize = const Size(800, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      final ext = _StubExtensionSource(
        trendingEntries: const [
          SourceEntry(
            sourceId: 'mihon_99999',
            key: '/t1',
            title: 'Small Trend 1',
            coverUrl: '',
          ),
          SourceEntry(
            sourceId: 'mihon_99999',
            key: '/t2',
            title: 'Small Trend 2',
            coverUrl: '',
          ),
        ],
        latestEntries: const [
          SourceEntry(
            sourceId: 'mihon_99999',
            key: '/l1',
            title: 'Ext Latest 1',
            coverUrl: '',
          ),
        ],
      );
      final catalog = CatalogProvider(chapterSources: [ext]);
      await catalog.setPrimarySource(ext.id);
      await catalog.loadHome(bookmarks: const []);

      final bookmarks = BookmarkProvider(
        store: BookmarkStore.inMemory(),
        localProgress: LocalProgressStore(),
      );
      addTearDown(bookmarks.dispose);
      final updates = UpdatesProvider();
      addTearDown(updates.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: bookmarks),
            ChangeNotifierProvider.value(value: catalog),
            ChangeNotifierProvider.value(value: updates),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: const Scaffold(body: HomeScreen()),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));

      final recY = tester.getTopLeft(find.text('Recommended Picks')).dy;
      final latY = tester.getTopLeft(find.text('Latest Updates')).dy;
      final trdY = tester.getTopLeft(find.text('Trending')).dy;

      expect(recY, lessThan(latY));
      expect(latY, lessThan(trdY));
      expect(find.text('Recently Added'), findsNothing);
    },
  );

  testWidgets(
    'SectionHeader removes TextButton circle background and makes both title and See all tappable',
    (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: Scaffold(
            body: SectionHeader(
              title: 'Trending',
              actionLabel: 'See all',
              onAction: () => taps++,
            ),
          ),
        ),
      );

      expect(
        find.byType(TextButton),
        findsNothing,
        reason: 'See all must not render a Material TextButton with a circle/stadium overlay',
      );
      expect(find.byType(PressableScale), findsWidgets);

      // Tapping "See all" triggers onAction.
      await tester.tap(find.text('See all'));
      await tester.pump();
      expect(taps, 1);

      // Tapping the section title word itself also triggers onAction.
      await tester.tap(find.text('Trending'));
      await tester.pump();
      expect(taps, 2);
    },
  );

  testWidgets(
    'CatalogListScreen removes circular containers from back button and Community Extension filter button',
    (tester) async {
      final ext = _StubExtensionSource(
        trendingEntries: const [
          SourceEntry(
            sourceId: 'mihon_99999',
            key: '/t1',
            title: 'Ext Title 1',
            coverUrl: '',
          ),
        ],
        latestEntries: const [],
      );
      final catalog = CatalogProvider(chapterSources: [ext]);
      await catalog.setPrimarySource(ext.id);

      final bookmarks = BookmarkProvider(
        store: BookmarkStore.inMemory(),
        localProgress: LocalProgressStore(),
      );
      addTearDown(bookmarks.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: bookmarks),
            ChangeNotifierProvider.value(value: catalog),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: CatalogListScreen(
              title: 'Recommended Picks',
              provider: catalog,
              section: CatalogSection.recommended,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      final topBar = tester.widget<AppTopBar>(find.byType(AppTopBar));
      expect(
        topBar.plainBack,
        isTrue,
        reason: 'See-all pages must render a borderless back button',
      );
      expect(
        find.byType(GlassIconButton),
        findsNothing,
        reason:
            'Neither the back button nor the Community Extension filter button should sit in a circular GlassIconButton',
      );
      expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
      expect(find.byIcon(Icons.tune_rounded), findsOneWidget);
      expect(
        find.ancestor(
          of: find.byIcon(Icons.tune_rounded),
          matching: find.byType(IconButton),
        ),
        findsOneWidget,
      );
    },
  );
}
