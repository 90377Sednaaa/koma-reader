import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/screens/preferences/manga_preferences_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/manga_preferences.dart';
import 'package:koma/services/mihon/mihon_extension_model.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Minimal CatalogProvider double: the screen only reads seenGenres and
// calls notifyMangaPreferencesChanged. Reuse the real provider with a
// FeedFakeSource (copied from test/catalog_filter_test.dart).

/// Fake with per-feed discover payloads and a call log so "no refetch"
/// assertions are observable. Mirrors test/catalog_home_test.dart.
class FeedFakeSource extends ChapterSource {
  FeedFakeSource(
    this.id, {
    String? displayName,
    this.trendingPages = const {},
    this.latestPages = const {},
    this.sourceKnownGenres = const [],
  }) : _displayName = displayName ?? id;

  @override
  final String id;

  final String _displayName;
  final Map<int, List<SourceEntry>> trendingPages;
  final Map<int, List<SourceEntry>> latestPages;
  final List<String> sourceKnownGenres;

  /// Every discover call in order: (feed, page).
  final List<(SourceFeed feed, int page)> discoverCalls = [];

  @override
  String get name => _displayName;

  @override
  String get keyPrefix => id.substring(0, 2);

  @override
  Map<String, String> get imageHeaders => const {};

  @override
  List<String> get knownGenres => sourceKnownGenres;

  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      trendingPages[1] ?? const [];

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async {
    discoverCalls.add((feed, page));
    final pages = feed == SourceFeed.trending ? trendingPages : latestPages;
    final entries = pages[page] ?? const [];
    // The fake honors the real contract: continue while the next page of
    // this feed exists in the script - regardless of entries count.
    return SourceFeedPage(
      entries: entries,
      hasMore: pages.containsKey(page + 1),
    );
  }

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
}

void main() {
  late MangaPreferencesStore store;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    store = MangaPreferencesStore();
    await store.load();
  });

  Widget wrap(WidgetTester tester, CatalogProvider catalog) {
    tester.view.devicePixelRatio = 1;
    return MultiProvider(
      providers: [
        ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
      ],
      child: MaterialApp(
        home: MangaPreferencesScreen(store: store, catalog: catalog),
      ),
    );
  }

  testWidgets('type chips toggle hidden state in the store', (tester) async {
    // pump with real CatalogProvider + store.
    await tester.pumpWidget(wrap(tester, buildCatalog(store)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Manhwa'));
    await tester.pumpAndSettle();
    expect(store.hiddenTypes, contains('manhwa'));

    await tester.tap(find.text('Manhwa'));
    await tester.pumpAndSettle();
    expect(store.hiddenTypes, isNot(contains('manhwa')));
  });

  testWidgets(
      'genre chips toggle, Show all clears hidden genres, and Reset clears everything',
      (tester) async {
    await tester.pumpWidget(wrap(tester, buildCatalog(store)));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Action'));
    await tester.pumpAndSettle();
    expect(store.hiddenGenres, contains('action'));
    expect(find.text('1 hidden · Show all'), findsOneWidget);

    await tester.tap(find.text('1 hidden · Show all'));
    await tester.pumpAndSettle();
    expect(store.hiddenGenres, isEmpty);

    await tester.tap(find.text('Action'));
    await tester.pumpAndSettle();
    expect(store.hiddenGenres, contains('action'));

    await tester.tap(find.text('Reset to defaults'));
    await tester.pumpAndSettle();
    expect(store.isDefault, isTrue);
  });

  testWidgets(
      'omits redundant preset buttons and updates status text when hiding formats',
      (tester) async {
    await tester.pumpWidget(wrap(tester, buildCatalog(store)));
    await tester.pumpAndSettle();

    expect(find.text('All Formats'), findsNothing);
    expect(find.text('Only Manga'), findsNothing);
    expect(find.text('Showing all formats (Manga, Manhwa, Manhua)'), findsOneWidget);

    await tester.tap(find.text('Manhwa'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manhua'));
    await tester.pumpAndSettle();

    expect(store.hiddenTypes, containsAll(['manhwa', 'manhua']));
    expect(store.hiddenTypes, isNot(contains('manga')));
    expect(
        find.text('Showing Manga only (Manhwa and Manhua are hidden)'),
        findsOneWidget);

    await tester.tap(find.text('Manhwa'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manhua'));
    await tester.pumpAndSettle();

    expect(store.hiddenTypes, isEmpty);
    expect(
        find.text('Showing all formats (Manga, Manhwa, Manhua)'),
        findsOneWidget);
  });

  testWidgets('chips render in compact size smaller than default 48dp pills',
      (tester) async {
    await tester.pumpWidget(wrap(tester, buildCatalog(store)));
    await tester.pumpAndSettle();

    final mangaSize = tester.getSize(find.ancestor(
      of: find.text('Manga'),
      matching: find.byType(AnimatedContainer),
    ));
    final actionSize = tester.getSize(find.ancestor(
      of: find.text('Action'),
      matching: find.byType(AnimatedContainer),
    ));
    expect(mangaSize.height, lessThan(40));
    expect(actionSize.height, lessThan(40));
  });

  testWidgets('cannot disable all formats simultaneously', (tester) async {
    await tester.pumpWidget(wrap(tester, buildCatalog(store)));
    await tester.pumpAndSettle();

    // Disable Manhwa
    await tester.tap(find.text('Manhwa'));
    await tester.pumpAndSettle();
    expect(store.hiddenTypes, contains('manhwa'));

    // Disable Manhua
    await tester.tap(find.text('Manhua'));
    await tester.pumpAndSettle();
    expect(store.hiddenTypes, containsAll(['manhwa', 'manhua']));

    // Try to disable Manga (the last remaining one)
    await tester.tap(find.text('Manga'));
    await tester.pumpAndSettle();

    // Manga should NOT be hidden
    expect(store.hiddenTypes, isNot(contains('manga')));
    expect(find.text('At least one format must remain enabled'), findsOneWidget);
  });

  testWidgets('toggling format and genre chips causes zero size or position shift',
      (tester) async {
    await tester.pumpWidget(wrap(tester, buildCatalog(store)));
    await tester.pumpAndSettle();

    final manhwaFinder = find.byKey(const ValueKey('comic_pref_type_manhwa'));
    final manhuaFinder = find.byKey(const ValueKey('comic_pref_type_manhua'));
    final actionFinder = find.byKey(const ValueKey('comic_pref_genre_action'));
    final comedyFinder = find.byKey(const ValueKey('comic_pref_genre_comedy'));

    final manhwaRectBefore = tester.getRect(manhwaFinder);
    final manhuaRectBefore = tester.getRect(manhuaFinder);
    final actionRectBefore = tester.getRect(actionFinder);
    final comedyRectBefore = tester.getRect(comedyFinder);

    await tester.tap(manhwaFinder);
    await tester.pumpAndSettle();
    expect(tester.getRect(manhwaFinder), manhwaRectBefore);
    expect(tester.getRect(manhuaFinder), manhuaRectBefore);

    await tester.tap(actionFinder);
    await tester.pumpAndSettle();
    expect(tester.getRect(actionFinder), actionRectBefore);
    expect(tester.getRect(comedyFinder), comedyRectBefore);
  });

  test('extractGenreTagsFromMihonFilters extracts genre/theme/demographic tags and ignores sort/status/placeholders',
      () {
    final filters = <MihonFilter>[
      MihonFilterSort('Sort by', values: const ['Latest', 'Popular']),
      MihonFilterSelect('Status', values: const ['All', 'Ongoing', 'Completed']),
      MihonFilterGroup('Genres', items: [
        MihonFilterTriState('Action'),
        MihonFilterTriState('Murim'),
        MihonFilterCheckBox('Regression'),
        MihonFilterCheckBox('All'),
      ]),
      MihonFilterGroup('Themes', items: [
        MihonFilterTriState('Villainess'),
        MihonFilterTriState('action'), // duplicate case-insensitively
      ]),
      MihonFilterSelect(
        'Demographic',
        values: const ['All', 'Seinen', 'Shoujo'],
      ),
    ];

    expect(
      extractGenreTagsFromMihonFilters(filters),
      ['Action', 'Murim', 'Regression', 'Villainess', 'Seinen', 'Shoujo'],
    );
  });

  testWidgets(
      'Comic Preferences adapts genre chips to installed sources and supports per-source switching',
      (tester) async {
    final sourceA = FeedFakeSource(
      'src_a',
      displayName: 'Asura',
      sourceKnownGenres: const ['Murim', 'Regression', 'System'],
    );
    final sourceB = FeedFakeSource(
      'src_b',
      displayName: 'MangaDex',
      sourceKnownGenres: const ['Villainess', 'Time Travel', 'Murim'],
    );
    final catalog = CatalogProvider(
      chapterSources: [sourceA, sourceB],
      mangaPreferences: store,
    );

    await tester.pumpWidget(wrap(tester, catalog));
    await tester.pumpAndSettle();

    // All sources adapts to the union of source-native tags (not hardcoded defaults).
    expect(find.byKey(const ValueKey('comic_pref_source_strip')), findsOneWidget);
    expect(find.text('Murim'), findsOneWidget);
    expect(find.text('Regression'), findsOneWidget);
    expect(find.text('Villainess'), findsOneWidget);
    expect(find.text('Time Travel'), findsOneWidget);
    expect(find.text('Mahou Shoujo'), findsNothing);

    // Switching to MangaDex shows only MangaDex's genre tags.
    await tester.tap(find.byKey(const ValueKey('comic_pref_source_src_b')));
    await tester.pumpAndSettle();
    expect(find.text('Villainess'), findsOneWidget);
    expect(find.text('Time Travel'), findsOneWidget);
    expect(find.text('Regression'), findsNothing);

    // Toggling a source-adapted tag hides it globally in the store.
    await tester.tap(find.text('Villainess'));
    await tester.pumpAndSettle();
    expect(store.hiddenGenres, contains('villainess'));
  });

  test('mihonFiltersNeedLazyRetry detects Madara placeholders and extractGenreTagsFromMihonFilters supports flat headers and multilingual tags', () {
    final lazyMadara = <MihonFilter>[
      const MihonFilterHeader('NOTE: Ignored if using text search!'),
      MihonFilterSelect('Order by', values: const ['Latest', 'Popular']),
      const MihonFilterHeader("Press 'Reset' to attempt to show the genres"),
    ];
    expect(mihonFiltersNeedLazyRetry(lazyMadara), isTrue);
    expect(extractGenreTagsFromMihonFilters(lazyMadara), isEmpty);

    final emptyGroup = <MihonFilter>[
      MihonFilterGroup('Genres', items: const []),
    ];
    expect(mihonFiltersNeedLazyRetry(emptyGroup), isTrue);

    final flatAndMultilingual = <MihonFilter>[
      const MihonFilterHeader('Genres'),
      MihonFilterCheckBox('Murim'),
      MihonFilterTriState('Regression'),
      const MihonFilterSeparator(''),
      MihonFilterCheckBox('Not A Genre After Separator'),
      MihonFilterGroup('Géneros', items: [
        MihonFilterCheckBox('Acción'),
        MihonFilterCheckBox('Loading...'),
      ]),
      MihonFilterGroup('ジャンル', items: [
        MihonFilterCheckBox('アクション'),
      ]),
    ];
    expect(mihonFiltersNeedLazyRetry(flatAndMultilingual), isFalse);
    expect(
      extractGenreTagsFromMihonFilters(flatAndMultilingual),
      ['Murim', 'Regression', 'Acción', 'アクション'],
    );
  });

  test('MihonSourceAdapter.loadKnownGenres retries lazy-loaded genres and CatalogProvider persists them across restarts', () async {
    var calls = 0;
    final fakeService = _LazyGenreMihonService(onGetFilters: (force) {
      calls++;
      if (calls == 1) {
        return MihonFilterFetch(
          filters: [
            const MihonFilterHeader("Press 'Reset' to attempt to show the genres"),
            MihonFilterGroup('Genres', items: const []),
          ],
        );
      }
      expect(force, isTrue);
      return MihonFilterFetch(
        filters: [
          MihonFilterGroup('Genres', items: [
            MihonFilterTriState('Murim'),
            MihonFilterTriState('Regression'),
            MihonFilterTriState('System'),
          ]),
        ],
      );
    });

    final adapter = MihonSourceAdapter(
      sourceId: '9001',
      sourceName: 'Asura',
      baseUrl: 'https://asura.example',
      service: fakeService,
    );
    final loaded = await adapter.loadKnownGenres(lazyRetryDelay: Duration.zero);
    expect(calls, 2);
    expect(loaded, ['Murim', 'Regression', 'System']);

    // Warm via CatalogProvider to persist to SharedPreferences.
    final catalog1 = CatalogProvider(
      chapterSources: [adapter],
      mangaPreferences: store,
    );
    await catalog1.loadPrimarySource();
    await catalog1.warmSourceGenreTags();
    catalog1.dispose();

    // Fresh adapter & CatalogProvider (cold restart) hydrates persisted tags
    // on Frame 0 without calling getFilters again!
    var coldCalls = 0;
    final coldService = _LazyGenreMihonService(onGetFilters: (_) {
      coldCalls++;
      return const MihonFilterFetch(filters: []);
    });
    final coldAdapter = MihonSourceAdapter(
      sourceId: '9001',
      sourceName: 'Asura',
      baseUrl: 'https://asura.example',
      service: coldService,
    );
    final catalog2 = CatalogProvider(
      chapterSources: [coldAdapter],
      mangaPreferences: store,
    );
    await catalog2.loadPrimarySource();
    expect(coldAdapter.knownGenres, ['Murim', 'Regression', 'System']);
    expect(catalog2.preferenceGenresForSource(coldAdapter.id), [
      'Murim',
      'Regression',
      'System',
    ]);
    expect(coldCalls, 0);
    catalog2.dispose();
  });
}

class _LazyGenreMihonService extends MihonExtensionService {
  _LazyGenreMihonService({required this.onGetFilters});

  final MihonFilterFetch Function(bool forceRefresh) onGetFilters;

  @override
  bool isLanguageEnabled(String lang) => true;

  @override
  Future<MihonFilterFetch> getFilters(
    String sourceId, {
    bool forceRefresh = false,
  }) async =>
      onGetFilters(forceRefresh);
}

CatalogProvider buildCatalog(MangaPreferencesStore store) {
  final entries = [
    SourceEntry(sourceId: 'md', key: 'a', title: 'A', coverUrl: '',
        genres: const ['Action', 'Comedy', 'Drama']),
    SourceEntry(sourceId: 'md', key: 'b', title: 'B', coverUrl: '',
        format: 'manhwa'),
  ];
  final source = FeedFakeSource('source_beta',
      trendingPages: {1: entries}, latestPages: {1: entries});
  final catalog = CatalogProvider(
      chapterSources: [source], mangaPreferences: store);
  // loadHome is async and not awaited inside a sync helper - the screen's
  // pumpAndSettle drains it; seenGenres reads the cached raw list.
  unawaited(catalog.loadHome());
  return catalog;
}
