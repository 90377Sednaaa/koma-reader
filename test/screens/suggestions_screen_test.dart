import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/detail_args.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/screens/detail/suggestions_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:koma/services/metadata/suggestions_preferences.dart';
import 'package:koma/services/metadata/suggestions_service.dart';
import 'package:koma/services/mihon/mihon_extension_service.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/tracker/anilist/anilist_api.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_service_id.dart';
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

class _FakeTrackerRepo implements TrackerRepository {
  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async =>
      null;
  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      const Stream.empty();
  @override
  Future<void> saveAccount(String uid, TrackerAccount account) async {}
  @override
  Future<void> deleteAccount(String uid, String trackerId) async {}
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

class _FakeMihonSource extends MihonSourceAdapter {
  _FakeMihonSource({
    super.sourceId = '12345',
    super.sourceName = 'Test Extension',
    super.lang = 'en',
    super.service,
    this.onSearch,
    String? initialLastError,
  })  : _overrideLastError = initialLastError,
        super(
          baseUrl: 'https://ext.example',
        );

  final Future<List<SourceEntry>> Function(String query)? onSearch;
  final String? _overrideLastError;

  @override
  String? get lastError => _overrideLastError ?? super.lastError;

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => [
        Chapter(
          id: 'c1',
          number: 1,
          title: 'Chapter 1',
          publishedAt: DateTime(2026, 10, 1),
        ),
      ];

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];

  @override
  Future<List<SourceEntry>> search(String query,
      {Map<String, dynamic> extraParams = const {}}) async {
    if (onSearch != null) return onSearch!(query);
    return const [];
  }
}

class _SlowSecondarySource extends ChapterSource {
  _SlowSecondarySource(this._searchCompleter);

  final Completer<List<SourceEntry>> _searchCompleter;

  @override
  String get id => 'slow_source';

  @override
  String get name => 'Slow Source';

  @override
  String get keyPrefix => 'slow';

  @override
  Map<String, String> get imageHeaders => const {};

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();

  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) =>
      _searchCompleter.future;

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
}

void main() {
  testWidgets(
      'SuggestionsScreen displays Recommended and Related tabs and passes preferredSourceId on tap',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    DetailArgs? pushedArgs;
    final bundle = MangaSuggestionsBundle(
      anilistId: 105398,
      recommended: [
        MangaSuggestion(
          metadata: const UnifiedMangaMetadata(
            id: 105778,
            titleEnglish: 'Omniscient Reader',
            coverUrl: '',
            genres: ['Action', 'Fantasy'],
          ),
          kind: SuggestionKind.recommended,
          rating: 88,
        ),
      ],
      related: [
        MangaSuggestion(
          metadata: const UnifiedMangaMetadata(
            id: 160000,
            titleEnglish: 'Solo Leveling: Ragnarok',
            coverUrl: '',
            genres: ['Action'],
          ),
          kind: SuggestionKind.related,
          relationLabel: 'Sequel',
        ),
      ],
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        routes: {
          '/detail': (ctx) {
            pushedArgs = ModalRoute.of(ctx)?.settings.arguments as DetailArgs?;
            return const Scaffold(body: Text('Detail Page'));
          },
        },
        home: SuggestionsScreen(
          baseTitle: 'Solo Leveling',
          initialBundle: bundle,
          preferredSourceId: 'mihon_12345',
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Suggestions'), findsOneWidget);
    expect(find.text('Based on Solo Leveling'), findsOneWidget);
    expect(find.text('Recommended'), findsOneWidget);
    expect(find.text('Related'), findsOneWidget);
    expect(find.text('Recommended (1)'), findsNothing);
    expect(find.text('Related (1)'), findsNothing);
    expect(find.byIcon(Icons.check), findsNothing);
    expect(find.text('Omniscient Reader'), findsOneWidget);
    expect(find.text('+88'), findsNothing);

    // Swipe horizontally to Related tab
    await tester.fling(find.byType(PageView), const Offset(-500, 0), 1200);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text('Solo Leveling: Ragnarok'), findsOneWidget);
    expect(find.text('Sequel'), findsOneWidget);

    // Tap Recommended tab to switch back, then tap Related again
    await tester.tap(find.text('Recommended'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('Omniscient Reader'), findsOneWidget);

    await tester.tap(find.text('Related'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 450));
    expect(find.text('Solo Leveling: Ragnarok'), findsOneWidget);
    expect(find.text('Sequel'), findsOneWidget);

    // Tap suggested title -> navigates to Detail with preferredSourceId & anilistId
    await tester.tap(find.text('Solo Leveling: Ragnarok'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('Detail Page'), findsOneWidget);
    expect(pushedArgs?.preferredSourceId, 'mihon_12345');
    expect(pushedArgs?.anilistId, 160000);
    expect(pushedArgs?.manga?.displayTitle, 'Solo Leveling: Ragnarok');
  });

  testWidgets(
      'SuggestionsScreen displays In library badge for bookmarked suggestions',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.toggleEntry(
      key: 'ext:orv',
      sourceId: 'mihon_12345',
      sourceKey: 'orv',
      title: 'Omniscient Reader',
      coverUrl: '',
    );

    final bundle = MangaSuggestionsBundle(
      anilistId: 105398,
      recommended: [
        MangaSuggestion(
          metadata: const UnifiedMangaMetadata(
            id: 105778,
            titleEnglish: 'Omniscient Reader',
            coverUrl: '',
          ),
          kind: SuggestionKind.recommended,
          rating: 88,
        ),
        MangaSuggestion(
          metadata: const UnifiedMangaMetadata(
            id: 105779,
            titleEnglish: 'Not Saved Series',
            coverUrl: '',
          ),
          kind: SuggestionKind.recommended,
          rating: 12,
        ),
      ],
      related: const [],
    );

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: bookmarks,
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: SuggestionsScreen(
            baseTitle: 'Solo Leveling',
            initialBundle: bundle,
            preferredSourceId: 'mihon_12345',
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('In library'), findsOneWidget);
  });

  testWidgets(
      'Bookmarking a resolved suggestion saves under Community Extension bookmarkKey instead of mal:<id>',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.ensureLocalProgressLoaded();

    final tracker = TrackerProvider(
      uid: 'u',
      repository: _FakeTrackerRepo(),
      tokenStore: TrackerTokenStore(),
    );
    addTearDown(tracker.dispose);

    final extSource = _FakeMihonSource(
      onSearch: (q) async => [
        const SourceEntry(
          sourceId: 'mihon_12345',
          key: '/series/omniscient-reader',
          title: 'Omniscient Reader',
          coverUrl: '',
        ),
      ],
    );
    final catalog = CatalogProvider(chapterSources: [extSource]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: tracker),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: Navigator(
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              settings: const RouteSettings(
                name: '/detail',
                arguments: DetailArgs(
                  manga: Manga(
                    id: 105778,
                    title: 'Omniscient Reader',
                    coverUrl: '',
                  ),
                  preferredSourceId: 'mihon_12345',
                  anilistId: 105778,
                ),
              ),
              builder: (_) => const MangaDetailScreen(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Ch. 1'), findsOneWidget);

    await tester.tap(find.byIcon(Icons.bookmark_border_rounded));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final expectedKey = Bookmark.keyFor(
      prefix: extSource.keyPrefix,
      key: '/series/omniscient-reader',
    );
    expect(bookmarks.items.containsKey(expectedKey), isTrue);
    expect(bookmarks.items[expectedKey]?.sourceId, 'mihon_12345');
    expect(bookmarks.items[expectedKey]?.sourceKey, '/series/omniscient-reader');
    expect(bookmarks.items[expectedKey]?.malId, 0);
    expect(bookmarks.items.containsKey('mal:105778'), isFalse);
  });

  testWidgets(
      'DetailScreen falls back to Romaji search when English displayTitle misses on extension',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});

    final queries = <String>[];
    final extSource = _FakeMihonSource(
      onSearch: (q) async {
        queries.add(q);
        if (q == 'Sousou no Frieren') {
          return const [
            SourceEntry(
              sourceId: 'mihon_12345',
              key: '/frieren',
              title: 'Sousou no Frieren',
              coverUrl: '',
            ),
          ];
        }
        return const [];
      },
    );

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.ensureLocalProgressLoaded();

    final tracker = TrackerProvider(
      uid: 'u',
      repository: _FakeTrackerRepo(),
      tokenStore: TrackerTokenStore(),
    );
    addTearDown(tracker.dispose);

    final catalog = CatalogProvider(chapterSources: [extSource]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: tracker),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: Navigator(
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              settings: const RouteSettings(
                name: '/detail',
                arguments: DetailArgs(
                  manga: Manga(
                    id: 118586,
                    title: 'Sousou no Frieren',
                    titleEnglish: "Frieren: Beyond Journey's End",
                    coverUrl: '',
                  ),
                  preferredSourceId: 'mihon_12345',
                  anilistId: 118586,
                ),
              ),
              builder: (_) => const MangaDetailScreen(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(queries, ["Frieren: Beyond Journey's End", 'Sousou no Frieren']);
    expect(find.text('Ch. 1'), findsOneWidget);
  });

  testWidgets(
      'DetailScreen publishes preferred extension chapters immediately without waiting on slow secondary sources',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});

    final neverCompletes = Completer<List<SourceEntry>>();
    final extSource = _FakeMihonSource(
      onSearch: (_) async => const [
        SourceEntry(
          sourceId: 'mihon_12345',
          key: '/fast-hit',
          title: 'Fast Series',
          coverUrl: '',
        ),
      ],
    );
    final slowSource = _SlowSecondarySource(neverCompletes);

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.ensureLocalProgressLoaded();

    final tracker = TrackerProvider(
      uid: 'u',
      repository: _FakeTrackerRepo(),
      tokenStore: TrackerTokenStore(),
    );
    addTearDown(tracker.dispose);

    final catalog = CatalogProvider(chapterSources: [slowSource, extSource]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: tracker),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: Navigator(
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              settings: const RouteSettings(
                name: '/detail',
                arguments: DetailArgs(
                  manga: Manga(
                    id: 777,
                    title: 'Fast Series',
                    coverUrl: '',
                  ),
                  preferredSourceId: 'mihon_12345',
                  anilistId: 777,
                ),
              ),
              builder: (_) => const MangaDetailScreen(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.pump(const Duration(milliseconds: 250));

    expect(find.text('Ch. 1'), findsOneWidget);
  });

  testWidgets(
      'DetailScreen surfaces preferred source Cloudflare error instead of "No source carries this title yet."',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});

    final extSource = _FakeMihonSource(
      initialLastError: 'Source blocked by Cloudflare',
      onSearch: (_) async => const [],
    );

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.ensureLocalProgressLoaded();

    final tracker = TrackerProvider(
      uid: 'u',
      repository: _FakeTrackerRepo(),
      tokenStore: TrackerTokenStore(),
    );
    addTearDown(tracker.dispose);

    final catalog = CatalogProvider(chapterSources: [extSource]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: tracker),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: Navigator(
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              settings: const RouteSettings(
                name: '/detail',
                arguments: DetailArgs(
                  manga: Manga(
                    id: 888,
                    title: 'Blocked Series',
                    coverUrl: '',
                  ),
                  preferredSourceId: 'mihon_12345',
                  anilistId: 888,
                ),
              ),
              builder: (_) => const MangaDetailScreen(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Source blocked by Cloudflare'), findsOneWidget);
    expect(find.text('No source carries this title yet.'), findsNothing);
  });

  testWidgets(
      'DetailScreen shows Suggestions rail for Community Extension and Search all sources when unmatched',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});

    final mockClient = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final query = body['query'] as String;
      if (query.contains('recommendations')) {
        return http.Response(
          jsonEncode({
            'data': {
              'Media': {
                'id': 105398,
                'relations': {'edges': []},
                'recommendations': {
                  'nodes': [
                    {
                      'rating': 64,
                      'mediaRecommendation': {
                        'id': 105778,
                        'type': 'MANGA',
                        'format': 'MANGA',
                        'title': {'english': 'Omniscient Reader'},
                        'coverImage': {'large': ''},
                      },
                    },
                  ],
                },
              },
            },
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'data': {
            'Page': {
              'media': [
                {
                  'id': 105398,
                  'format': 'MANGA',
                  'countryOfOrigin': 'KR',
                  'title': {'english': 'Solo Leveling'},
                  'coverImage': {'large': ''},
                },
              ],
            },
          },
        }),
        200,
      );
    });

    final api = AniListApiClient(client: mockClient, minInterval: Duration.zero);
    final metadata = MangaMetadataService(apiClient: api);
    final suggestions = SuggestionsService(
      metadataService: metadata,
      apiClient: api,
    );
    MangaMetadataService.instanceForTesting = metadata;
    SuggestionsService.instanceForTesting = suggestions;
    addTearDown(() {
      MangaMetadataService.resetInstanceForTesting();
      SuggestionsService.instanceForTesting = null;
    });

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.ensureLocalProgressLoaded();

    final tracker = TrackerProvider(
      uid: 'u',
      repository: _FakeTrackerRepo(),
      tokenStore: TrackerTokenStore(),
    );
    addTearDown(tracker.dispose);

    final extSource = _FakeMihonSource();
    final catalog = CatalogProvider(chapterSources: [extSource]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: tracker),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: Navigator(
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              settings: const RouteSettings(
                name: '/detail',
                arguments: DetailArgs(
                  entry: SourceEntry(
                    sourceId: 'mihon_12345',
                    key: '/solo-leveling',
                    title: 'Solo Leveling',
                    coverUrl: '',
                  ),
                ),
              ),
              builder: (_) => const MangaDetailScreen(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Suggestions'), findsOneWidget);
    expect(find.text('See all'), findsOneWidget);
    expect(find.text('Omniscient Reader'), findsOneWidget);
    expect(find.text('+64'), findsNothing);
  });

  testWidgets(
      'DetailScreen shows Search all sources fallback when unmatched suggestion has no source',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.ensureLocalProgressLoaded();

    final tracker = TrackerProvider(
      uid: 'u',
      repository: _FakeTrackerRepo(),
      tokenStore: TrackerTokenStore(),
    );
    addTearDown(tracker.dispose);

    final extSource = _FakeMihonSource();
    final catalog = CatalogProvider(chapterSources: [extSource]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: tracker),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: Navigator(
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              settings: const RouteSettings(
                name: '/detail',
                arguments: DetailArgs(
                  manga: Manga(
                    id: 999999,
                    title: 'Unmatched Manga',
                    coverUrl: '',
                  ),
                  preferredSourceId: 'mihon_12345',
                ),
              ),
              builder: (_) => const MangaDetailScreen(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Search all sources'), findsOneWidget);
  });

  testWidgets(
      'SuggestionsScreen syncs PageView to Related tab when initial async load has only related entries',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});

    final mockClient = MockClient((_) async {
      return http.Response(
        jsonEncode({
          'data': {
            'Media': {
              'id': 404,
              'recommendations': {'nodes': []},
              'relations': {
                'edges': [
                  {
                    'relationType': 'SEQUEL',
                    'node': {
                      'id': 405,
                      'type': 'MANGA',
                      'format': 'MANGA',
                      'title': {'english': 'Direct Sequel Title'},
                      'coverImage': {'large': ''},
                    },
                  },
                ],
              },
            },
          },
        }),
        200,
      );
    });

    final api = AniListApiClient(client: mockClient, minInterval: Duration.zero);
    final metadata = MangaMetadataService(apiClient: api);
    final service = SuggestionsService(metadataService: metadata, apiClient: api);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: SuggestionsScreen(
          baseTitle: 'Base Series',
          anilistId: 404,
          suggestionsService: service,
          metadataService: metadata,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();

    // Both the Related pill AND the PageView content must show the Sequel.
    expect(find.text('Direct Sequel Title'), findsOneWidget);
    expect(
      find.text('No community recommendations listed on AniList.'),
      findsNothing,
    );
  });

  testWidgets(
      'SuggestionsScreen matches library bookmarks via synonyms and opens saved SourceEntry directly',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.toggleEntry(
      key: 'mihon_99:/orv-saved',
      sourceId: 'mihon_99',
      sourceKey: '/orv-saved',
      title: "Omniscient Reader's Viewpoint",
      coverUrl: '',
    );

    DetailArgs? pushedArgs;
    final bundle = MangaSuggestionsBundle(
      anilistId: 105398,
      recommended: [
        const MangaSuggestion(
          metadata: UnifiedMangaMetadata(
            id: 105778,
            titleEnglish: 'Omniscient Reader',
            synonyms: ["Omniscient Reader's Viewpoint"],
            coverUrl: '',
          ),
          kind: SuggestionKind.recommended,
          rating: 90,
        ),
      ],
      related: const [],
    );

    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: bookmarks,
        child: MaterialApp(
          theme: AppTheme.pureDark,
          routes: {
            '/detail': (ctx) {
              pushedArgs = ModalRoute.of(ctx)?.settings.arguments as DetailArgs?;
              return const Scaffold(body: Text('Detail Page'));
            },
          },
          home: SuggestionsScreen(
            baseTitle: 'Solo Leveling',
            initialBundle: bundle,
            preferredSourceId: 'mihon_12345',
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('In library'), findsOneWidget);

    await tester.tap(find.text('Omniscient Reader'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));

    expect(pushedArgs?.entry?.sourceId, 'mihon_99');
    expect(pushedArgs?.entry?.key, '/orv-saved');
    expect(pushedArgs?.anilistId, 105778);
  });

  testWidgets(
      'DetailScreen falls back to metadata synonym and ignores hidden-language extensions on suggestion open',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});

    final extService = MihonExtensionService();
    await extService.initialize();
    await extService.setEnabledLanguages({'en'});

    final enQueries = <String>[];
    final idQueries = <String>[];

    final enSource = _FakeMihonSource(
      sourceId: '1001',
      sourceName: 'English Ext',
      lang: 'en',
      service: extService,
      onSearch: (q) async {
        enQueries.add(q);
        if (q == "Omniscient Reader's Viewpoint") {
          return const [
            SourceEntry(
              sourceId: 'mihon_1001',
              key: '/orv',
              title: "Omniscient Reader's Viewpoint",
              coverUrl: '',
            ),
          ];
        }
        return const [];
      },
    );
    final idSource = _FakeMihonSource(
      sourceId: '1002',
      sourceName: 'Indonesian Ext',
      lang: 'id',
      service: extService,
      onSearch: (q) async {
        idQueries.add(q);
        return const [
          SourceEntry(
            sourceId: 'mihon_1002',
            key: '/orv-id',
            title: 'Omniscient Reader',
            coverUrl: '',
          ),
        ];
      },
    );

    final metadata = MangaMetadataService();
    metadata.seedMetadata(
      const UnifiedMangaMetadata(
        id: 105778,
        titleEnglish: 'Omniscient Reader',
        titleRomaji: 'Jeonjijeok Dokja Sijeom',
        synonyms: ["Omniscient Reader's Viewpoint"],
        coverUrl: '',
      ),
    );
    MangaMetadataService.instanceForTesting = metadata;
    addTearDown(MangaMetadataService.resetInstanceForTesting);

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    addTearDown(bookmarks.dispose);
    await bookmarks.ensureLocalProgressLoaded();

    final tracker = TrackerProvider(
      uid: 'u',
      repository: _FakeTrackerRepo(),
      tokenStore: TrackerTokenStore(),
    );
    addTearDown(tracker.dispose);

    final catalog = CatalogProvider(chapterSources: [enSource, idSource]);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: tracker),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ],
        child: MaterialApp(
          theme: AppTheme.pureDark,
          home: Navigator(
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              settings: const RouteSettings(
                name: '/detail',
                arguments: DetailArgs(
                  manga: Manga(
                    id: 105778,
                    title: 'Jeonjijeok Dokja Sijeom',
                    titleEnglish: 'Omniscient Reader',
                    coverUrl: '',
                  ),
                  preferredSourceId: 'mihon_1001',
                  anilistId: 105778,
                ),
              ),
              builder: (_) => const MangaDetailScreen(),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump(const Duration(milliseconds: 300));

    expect(
      enQueries,
      [
        'Omniscient Reader',
        'Jeonjijeok Dokja Sijeom',
        "Omniscient Reader's Viewpoint",
      ],
    );
    expect(
      idQueries,
      isEmpty,
      reason: 'Hidden-language extension must not be searched on suggestion open',
    );
    expect(find.text('Ch. 1'), findsOneWidget);
  });

  testWidgets(
      'SuggestionsScreen shows side-by-side provider filter chips and source attribution pills',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});

    final prefs = SuggestionsPreferences();
    await prefs.load();

    const sharedItem = MangaSuggestion(
      metadata: UnifiedMangaMetadata(
        id: 105778,
        titleEnglish: 'Omniscient Reader',
        coverUrl: '',
      ),
      kind: SuggestionKind.recommended,
      sources: {TrackerServiceId.anilist, TrackerServiceId.mal},
      malId: 132214,
    );
    const malOnly = MangaSuggestion(
      metadata: UnifiedMangaMetadata(
        id: 0,
        titleEnglish: 'MAL Pick',
        coverUrl: '',
      ),
      kind: SuggestionKind.recommended,
      sources: {TrackerServiceId.mal},
      malId: 9001,
    );
    const kitsuOnly = MangaSuggestion(
      metadata: UnifiedMangaMetadata(
        id: 0,
        titleEnglish: 'Kitsu Pick',
        coverUrl: '',
      ),
      kind: SuggestionKind.recommended,
      sources: {TrackerServiceId.kitsu},
      kitsuId: '777',
    );
    const muOnly = MangaSuggestion(
      metadata: UnifiedMangaMetadata(
        id: 0,
        titleEnglish: 'MU Pick',
        coverUrl: '',
      ),
      kind: SuggestionKind.recommended,
      sources: {TrackerServiceId.mangaupdates},
      mangaUpdatesId: 888,
    );

    const bundle = MangaSuggestionsBundle(
      anilistId: 105398,
      malId: 121496,
      kitsuId: '40870',
      mangaUpdatesId: 50741911589,
      recommended: [sharedItem, malOnly, kitsuOnly, muOnly],
      related: [],
      queriedProviders: {
        TrackerServiceId.anilist,
        TrackerServiceId.mal,
        TrackerServiceId.kitsu,
        TrackerServiceId.mangaupdates,
      },
      recommendedByProvider: {
        TrackerServiceId.anilist: [sharedItem],
        TrackerServiceId.mal: [sharedItem, malOnly],
        TrackerServiceId.kitsu: [kitsuOnly],
        TrackerServiceId.mangaupdates: [muOnly],
      },
      relatedByProvider: {
        TrackerServiceId.anilist: [],
        TrackerServiceId.mal: [],
        TrackerServiceId.kitsu: [],
        TrackerServiceId.mangaupdates: [],
      },
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: SuggestionsScreen(
          baseTitle: 'Solo Leveling',
          initialBundle: bundle,
          suggestionsPreferences: prefs,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    final filterStrip = find.byKey(const Key('suggestions_provider_filter'));
    expect(filterStrip, findsOneWidget);
    expect(find.descendant(of: filterStrip, matching: find.text('All')), findsOneWidget);
    expect(find.descendant(of: filterStrip, matching: find.text('AniList')), findsOneWidget);
    expect(find.descendant(of: filterStrip, matching: find.text('MAL')), findsOneWidget);
    expect(find.descendant(of: filterStrip, matching: find.text('Kitsu')), findsOneWidget);
    expect(find.descendant(of: filterStrip, matching: find.text('MU')), findsOneWidget);
    // Cover attribution pills are removed; provider labels appear only once
    // inside the top filter strip.
    expect(find.text('AniList · MAL'), findsNothing);
    expect(find.text('MAL'), findsOneWidget);
    expect(find.text('Kitsu'), findsOneWidget);
    expect(find.text('MU'), findsOneWidget);
    expect(find.text('Omniscient Reader'), findsOneWidget);
    expect(find.text('MAL Pick'), findsOneWidget);
    expect(find.text('Kitsu Pick'), findsOneWidget);
    expect(find.text('MU Pick'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsNothing);

    await tester.tap(find.byKey(const Key('suggestions_filter_kitsu')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Kitsu Pick'), findsOneWidget);
    expect(find.text('MAL Pick'), findsNothing);
    expect(find.text('MU Pick'), findsNothing);
    expect(find.text('Omniscient Reader'), findsNothing);

    await tester.tap(find.byKey(const Key('suggestions_filter_mangaupdates')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('MU Pick'), findsOneWidget);
    expect(find.text('Kitsu Pick'), findsNothing);
    expect(find.text('MAL Pick'), findsNothing);
    expect(find.text('Omniscient Reader'), findsNothing);

    await tester.tap(find.byKey(const Key('suggestions_filter_mal')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('MAL Pick'), findsOneWidget);
    expect(find.text('Omniscient Reader'), findsOneWidget);
    expect(find.text('Kitsu Pick'), findsNothing);
    expect(find.text('MU Pick'), findsNothing);
  });

  testWidgets(
      'SuggestionsScreen top bar opens Suggestion sources sheet and enforces minimum 1 provider',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});

    final prefs = SuggestionsPreferences();
    await prefs.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.pureDark,
        home: SuggestionsScreen(
          baseTitle: 'Solo Leveling',
          initialBundle: const MangaSuggestionsBundle(
            anilistId: 105398,
            recommended: [
              MangaSuggestion(
                metadata: UnifiedMangaMetadata(
                  id: 1,
                  titleEnglish: 'Rec A',
                  coverUrl: '',
                ),
                kind: SuggestionKind.recommended,
              ),
            ],
            related: [],
            queriedProviders: {
              TrackerServiceId.anilist,
              TrackerServiceId.mal,
              TrackerServiceId.kitsu,
            },
          ),
          suggestionsPreferences: prefs,
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    await tester.tap(find.byKey(const ValueKey('suggestions_sources_button')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    expect(find.text('Suggestion sources'), findsOneWidget);
    await tester.tap(find.byKey(const Key('suggestion_source_switch_mal')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('suggestion_source_switch_kitsu')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byKey(const Key('suggestion_source_switch_mangaupdates')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(prefs.orderedEnabledProviders, [TrackerServiceId.anilist]);

    // Attempting to turn off the final enabled source keeps it active and shows toast.
    await tester.tap(find.byKey(const Key('suggestion_source_switch_anilist')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));

    expect(prefs.orderedEnabledProviders, [TrackerServiceId.anilist]);
    expect(find.text('Keep at least one suggestion source enabled'), findsOneWidget);

    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(milliseconds: 300));
  });
}
