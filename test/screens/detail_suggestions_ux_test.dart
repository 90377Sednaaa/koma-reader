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
import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:koma/services/metadata/suggestions_service.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/tracker/anilist/anilist_api.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:koma/widgets/skeleton.dart';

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
  _FakeMihonSource()
      : super(
          sourceId: '12345',
          sourceName: 'Test Extension',
          baseUrl: 'https://ext.example',
        );

  int similarCalls = 0;

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [
        Chapter(id: 'c1', number: 1, title: 'Ch 1'),
      ];

  @override
  Future<List<SourceEntry>> similar(SourceEntry entry) async {
    similarCalls++;
    return super.similar(entry);
  }
}

void main() {
  testWidgets(
    'DetailScreen on MihonSourceAdapter shows Suggestions skeleton while loading and skips similar()',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      SharedPreferences.setMockInitialValues({});

      final suggestionsGate = Completer<void>();
      final mockClient = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final query = body['query'] as String? ?? '';
        if (query.contains('recommendations')) {
          await suggestionsGate.future;
          return http.Response(
            jsonEncode({
              'data': {
                'Media': {
                  'id': 105398,
                  'recommendations': {
                    'nodes': [
                      {
                        'rating': 55,
                        'mediaRecommendation': {
                          'id': 119257,
                          'type': 'MANGA',
                          'format': 'MANGA',
                          'isAdult': false,
                          'title': {
                            'english': 'Omniscient Reader',
                            'romaji': 'Jeonjijeok Dokja Sijeom',
                            'userPreferred': 'Omniscient Reader',
                          },
                          'coverImage': {'extraLarge': '', 'large': ''},
                        },
                      },
                    ],
                  },
                  'relations': {'edges': []},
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
                    'type': 'MANGA',
                    'format': 'MANGA',
                    'isAdult': false,
                    'title': {
                      'english': 'Solo Leveling',
                      'romaji': 'Na Honjaman Level Up',
                      'userPreferred': 'Solo Leveling',
                    },
                    'description': 'Hunters fight monsters.',
                    'genres': ['Action'],
                    'coverImage': {'extraLarge': '', 'large': ''},
                  },
                ],
              },
            },
          }),
          200,
        );
      });

      final api =
          AniListApiClient(client: mockClient, minInterval: Duration.zero);
      final metadata = MangaMetadataService(apiClient: api);
      // Pre-seed metadata so Suggestions jumps straight into the gated fetch.
      metadata.seedMetadata(
        const UnifiedMangaMetadata(
          id: 105398,
          titleEnglish: 'Solo Leveling',
          titleRomaji: 'Na Honjaman Level Up',
          titleUserPreferred: 'Solo Leveling',
          coverUrl: '',
          description: 'Hunters fight monsters.',
          authors: ['Chugong'],
          genres: ['Action'],
        ),
      );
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

      // Flush initial post-frame callbacks while Suggestions is still in flight.
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));

      expect(
        extSource.similarCalls,
        0,
        reason: 'MihonSourceAdapter should short-circuit directly to Suggestions',
      );
      expect(
        find.text('Suggestions'),
        findsOneWidget,
        reason: 'Suggestions section header should render while loading',
      );
      expect(
        find.byType(SkeletonCover),
        findsWidgets,
        reason: 'Suggestions skeleton cards should render while loading',
      );

      // Complete the Suggestions request and verify the rail replaces skeleton.
      suggestionsGate.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));

      expect(find.text('Omniscient Reader'), findsOneWidget);
    },
  );

  test(
    'SuggestionsService.loadSuggestions cancels in-flight background metadata prefetch on cache miss',
    () async {
      SharedPreferences.setMockInitialValues({});
      final batchGate = Completer<void>();
      var batchCallCount = 0;

      final mockClient = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final query = body['query'] as String? ?? '';
        if (query.contains('recommendations')) {
          return http.Response(
            jsonEncode({
              'data': {
                'Media': {
                  'id': 42,
                  'recommendations': {'nodes': []},
                  'relations': {'edges': []},
                },
              },
            }),
            200,
          );
        }
        // Batch prefetch query (has q0:)
        batchCallCount++;
        if (batchCallCount == 1) {
          await batchGate.future;
        }
        return http.Response(jsonEncode({'data': {}}), 200);
      });

      final api =
          AniListApiClient(client: mockClient, minInterval: Duration.zero);
      final metadata = MangaMetadataService(apiClient: api);
      final suggestions = SuggestionsService(
        metadataService: metadata,
        apiClient: api,
      );

      // Enqueue 16 uncached entries -> 2 batches of 8.
      final entries = [
        for (var i = 0; i < 16; i++)
          SourceEntry(
            sourceId: 'mihon_1',
            key: '/m$i',
            title: 'Background Series $i',
            coverUrl: '',
          ),
      ];

      final prefetchFuture = metadata.prefetch(entries);
      await Future<void>.delayed(Duration.zero);
      expect(batchCallCount, 1);

      // Trigger interactive Suggestions load; this must cancel background prefetch.
      final suggestionsFuture = suggestions.loadSuggestions(
        title: 'Target Series',
        anilistId: 42,
      );

      // Release batch 1 -> batch 2 must NOT run because prefetch was cancelled.
      batchGate.complete();
      await Future.wait([prefetchFuture, suggestionsFuture]);

      expect(
        batchCallCount,
        1,
        reason: 'second background prefetch batch should abort after cancelPrefetch()',
      );
    },
  );
}
