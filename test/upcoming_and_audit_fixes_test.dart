import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/screens/search/unified_feed_controller.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/feed_config_store.dart';
import 'package:koma/services/koma_feed_snapshot_store.dart';
import 'package:koma/services/manga_preferences.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:koma/services/muted_updates_store.dart';
import 'package:koma/services/notification_read_store.dart';
import 'package:koma/services/saved_search_store.dart';
import 'package:koma/services/upcoming_release_service.dart';
import 'package:koma/services/update_known_store.dart';
import 'package:koma/services/updates_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/tracker/anilist/anilist_api.dart';
import 'package:koma/tracker/mangaupdates/mangaupdates_api_client.dart';
import 'package:koma/widgets/infinite_source_grid.dart';

class _DynamicFakeSource extends ChapterSource {
  _DynamicFakeSource(
    this.id, {
    required this.onChapters,
    this.entries = const [],
    this.pagesByNumber,
    this.onDetails,
  });

  @override
  final String id;
  @override
  String get name => id;
  @override
  String get keyPrefix => '$id:';

  final Future<List<Chapter>> Function(SourceEntry entry) onChapters;
  final List<SourceEntry> entries;
  final Map<int, SourceFeedPage>? pagesByNumber;
  final Future<SourceEntry> Function(SourceEntry entry)? onDetails;

  @override
  Future<SourceEntry> details(SourceEntry entry) =>
      onDetails != null ? onDetails!(entry) : Future.value(entry);

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) => onChapters(entry);

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];

  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      entries;

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async {
    if (pagesByNumber != null) {
      return pagesByNumber![page] ?? const SourceFeedPage.empty();
    }
    return SourceFeedPage(entries: page == 1 ? entries : const [], hasMore: false);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('UpdatesProvider count & sweep hardening', () {
    test('excludes missing sources & duplicates from totalBatchCount and resets counts before sweep starts', () async {
      final gate = Completer<List<Chapter>>();
      final liveSource = _DynamicFakeSource(
        'live_src',
        onChapters: (_) => gate.future,
      );
      final provider = UpdatesProvider(
        readStore: NotificationReadStore(),
        knownStore: UpdateKnownStore(),
        mutedStore: MutedUpdatesStore(),
        updatesStore: InMemoryUpdatesStore(),
        requestDelayOverride: Duration.zero,
      );

      final observedDuringSweep = <(bool checking, int checked, int total)>[];
      provider.addListener(() {
        observedDuringSweep.add(
          (provider.checking, provider.checkedCount, provider.totalBatchCount),
        );
      });

      final bookmarks = [
        Bookmark(
          key: 'live:1',
          title: 'Live One',
          sourceId: 'live_src',
          sourceKey: '1',
        ),
        // Duplicate bookmark key should not double-count
        Bookmark(
          key: 'live:1',
          title: 'Live One',
          sourceId: 'live_src',
          sourceKey: '1',
        ),
        // Uninstalled / missing source must NOT inflate totalBatchCount or lastSkippedCount
        Bookmark(
          key: 'missing:1',
          title: 'Uninstalled Source Title',
          sourceId: 'mihon_999999',
          sourceKey: 'gone',
        ),
      ];

      final fut = provider.refresh(bookmarks, sources: [liveSource], force: true);
      await Future<void>.delayed(const Duration(milliseconds: 20));

      // Before the live source responds, listeners already received totalBatchCount == 1
      expect(provider.checking, isTrue);
      expect(provider.checkedCount, 0);
      expect(provider.totalBatchCount, 1);
      expect(provider.lastSkippedCount, 0);

      gate.complete(const [
        Chapter(id: 'c1', number: 1, title: 'Ch. 1'),
        Chapter(id: 'c2', number: 2, title: 'Ch. 2'),
      ]);
      await fut;

      expect(provider.checking, isFalse);
      expect(provider.checkedCount, 1);
      expect(provider.totalBatchCount, 1);

      // Starting a 2nd sweep must immediately reset checkedCount/totalBatchCount
      // before notifying, never flashing (1/1) from the prior sweep.
      final gate2 = Completer<List<Chapter>>();
      final liveSource2 = _DynamicFakeSource(
        'live_src',
        onChapters: (_) => gate2.future,
      );
      observedDuringSweep.clear();
      final fut2 = provider.refresh(
        [
          Bookmark(key: 'live:1', title: 'Live One', sourceId: 'live_src', sourceKey: '1'),
          Bookmark(key: 'live:2', title: 'Live Two', sourceId: 'live_src', sourceKey: '2'),
        ],
        sources: [liveSource2],
        force: true,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(observedDuringSweep.first, (true, 0, 0));
      expect(observedDuringSweep.contains((true, 0, 2)), isTrue);
      expect(observedDuringSweep.any((s) => s.$1 && s.$2 == 1 && s.$3 == 1), isFalse);

      gate2.complete(const [Chapter(id: 'c1', number: 1, title: 'Ch. 1')]);
      await fut2;
      provider.dispose();
    });

    test('lowers baseline when a source trims duplicate chapters so the next release is detected', () async {
      final chaptersByKey = <String, List<Chapter>>{
        '1': const [
          Chapter(id: 'c1', number: 1, title: 'Ch. 1'),
          Chapter(id: 'c2', number: 2, title: 'Ch. 2'),
          Chapter(id: 'c3', number: 3, title: 'Ch. 3'),
          Chapter(id: 'c4', number: 4, title: 'Ch. 4'),
        ],
      };
      final source = _DynamicFakeSource(
        'src',
        onChapters: (e) async => chaptersByKey[e.key] ?? const [],
      );
      final known = UpdateKnownStore();
      final provider = UpdatesProvider(
        readStore: NotificationReadStore(),
        knownStore: known,
        mutedStore: MutedUpdatesStore(),
        updatesStore: InMemoryUpdatesStore(),
        requestDelayOverride: Duration.zero,
      );
      final bm = Bookmark(
        key: 'src:1',
        title: 'Shrinking Series',
        sourceId: 'src',
        sourceKey: '1',
      );

      // Sweep 1: baseline = 3 (4 chapters)
      await provider.refresh([bm], sources: [source], force: true);
      expect(known.get('src:1'), 3);

      // Source deletes 2 duplicate chapters -> 2 chapters left (latestIndex = 1)
      chaptersByKey['1'] = const [
        Chapter(id: 'c1', number: 1, title: 'Ch. 1'),
        Chapter(id: 'c2', number: 2, title: 'Ch. 2'),
      ];
      await provider.refresh([bm], sources: [source], force: true);
      expect(known.get('src:1'), 1);

      // Next real release lands -> index 2 > baseline 1 -> detected!
      chaptersByKey['1'] = const [
        Chapter(id: 'c1', number: 1, title: 'Ch. 1'),
        Chapter(id: 'c2', number: 2, title: 'Ch. 2'),
        Chapter(id: 'c5', number: 5, title: 'Ch. 5'),
      ];
      await provider.refresh([bm], sources: [source], force: true);
      expect(provider.newCountFor('src:1'), 1);
      provider.dispose();
    });
  });

  group('Comic Preferences Formats & Type fixes', () {
    test('normalizes ONE_SHOT Japanese manga, Hong Kong manhua, Kana native titles, and uppercase stored types', () async {
      final jpOneShot = UnifiedMangaMetadata.fromAniListJson({
        'id': 101,
        'title': {'english': 'Look Back'},
        'coverImage': {'large': ''},
        'format': 'ONE_SHOT',
        'countryOfOrigin': 'JP',
      });
      expect(jpOneShot.format, 'Manga');

      final hkManhua = UnifiedMangaMetadata.fromAniListJson({
        'id': 102,
        'title': {'english': 'Hong Kong Comic'},
        'coverImage': {'large': ''},
        'format': 'MANGA',
        'countryOfOrigin': 'HK',
      });
      expect(hkManhua.format, 'Manhua');

      const card = SourceEntry(sourceId: 's', key: '1', title: 'Look Back', coverUrl: '');
      // Even legacy disk-cached 'One_shot' metadata hides when manga is hidden
      const legacyCached = UnifiedMangaMetadata(
        id: 101,
        titleEnglish: 'Look Back',
        coverUrl: '',
        format: 'One_shot',
      );
      expect(
        isEntryVisible(card, hiddenTypes: {'manga'}, hiddenGenres: {}, metadata: legacyCached),
        isFalse,
      );

      // Native Japanese Kana altTitle classifies as manga offline
      const kanaCard = SourceEntry(
        sourceId: 's',
        key: '2',
        title: 'Frieren',
        altTitles: ['葬送のフリーレン'],
        coverUrl: '',
      );
      expect(inferEntryFormat(kanaCard), 'manga');
      expect(
        isEntryVisible(kanaCard, hiddenTypes: {'manga'}, hiddenGenres: {}),
        isFalse,
      );

      // Uppercase stored types normalize cleanly on load
      SharedPreferences.setMockInitialValues({
        MangaPreferencesStore.storageKey: '{"types":["Manhwa"," MANGA "],"genres":[]}',
      });
      final store = MangaPreferencesStore();
      await store.load();
      expect(store.hiddenTypes, {'manhwa', 'manga'});
    });

    test('MangaMetadataService cross-source cache matches edition-tagged titles', () async {
      const meta = UnifiedMangaMetadata(
        id: 202,
        titleEnglish: 'Solo Leveling',
        titleRomaji: 'Solo Leveling',
        coverUrl: '',
        format: 'Manhwa',
      );
      final service = MangaMetadataService(
        resolveRemote: (_) async => [meta],
        resolveRemoteById: (_) async => meta,
      );
      MangaMetadataService.instanceForTesting = service;
      addTearDown(MangaMetadataService.resetInstanceForTesting);

      await service.resolveMetadata(
        const SourceEntry(
          sourceId: 'src_a',
          key: 'sl',
          title: 'Solo Leveling',
          coverUrl: '',
        ),
      );

      const decoratedCard = SourceEntry(
        sourceId: 'src_b',
        key: 'sl-official',
        title: 'Solo Leveling (Official)',
        coverUrl: '',
      );
      expect(
        isEntryVisible(decoratedCard, hiddenTypes: {'manhwa'}, hiddenGenres: {}),
        isFalse,
      );
    });

    testWidgets('InfiniteSourceGrid restores previously hidden format titles when format is re-enabled',
        (tester) async {
      final store = MangaPreferencesStore();
      await store.load();
      await store.setTypeHidden('manhwa', hidden: true);

      final source = _DynamicFakeSource(
        'src',
        onChapters: (_) async => const [],
        entries: const [
          SourceEntry(
            sourceId: 'src',
            key: 'm1',
            title: 'One Piece',
            coverUrl: '',
            format: 'manga',
          ),
          SourceEntry(
            sourceId: 'src',
            key: 'w1',
            title: 'Solo Leveling',
            coverUrl: '',
            format: 'manhwa',
          ),
        ],
      );
      final catalog = CatalogProvider(
        chapterSources: [source],
        mangaPreferences: store,
      );

      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: catalog,
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: Scaffold(
              body: InfiniteSourceGrid(
                loader: (page) => catalog.loadSection(
                  CatalogSection.popularWeek,
                  page,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('One Piece'), findsOneWidget);
      expect(find.text('Solo Leveling'), findsNothing);

      // User re-enables Manhwa in Comic Preferences -> Solo Leveling returns!
      await store.setTypeHidden('manhwa', hidden: false);
      catalog.notifyMangaPreferencesChanged();
      await tester.pumpAndSettle();

      expect(find.text('One Piece'), findsOneWidget);
      expect(find.text('Solo Leveling'), findsOneWidget);
      catalog.dispose();
    });
  });

  group('Upcoming Releases hardened logic & MangaUpdates API v1', () {
    test('deduplicates multi-scanlator uploads, supports monthly cadence, anchors weekdays, and rejects dormant series', () {
      final now = DateTime(2026, 12, 22);

      // Weekly Sunday manga with duplicate scanlator upload on Ch. 101 & one break
      final weeklyObs = [
        DatedChapterObservation(publishedAt: DateTime(2026, 11, 8), chapterNumber: 100),
        DatedChapterObservation(publishedAt: DateTime(2026, 11, 15), chapterNumber: 101),
        DatedChapterObservation(publishedAt: DateTime(2026, 11, 16), chapterNumber: 101), // dup scanlator
        DatedChapterObservation(publishedAt: DateTime(2026, 11, 22), chapterNumber: 102),
        DatedChapterObservation(publishedAt: DateTime(2026, 12, 6), chapterNumber: 103), // 14d break
        DatedChapterObservation(publishedAt: DateTime(2026, 12, 13), chapterNumber: 104),
        DatedChapterObservation(publishedAt: DateTime(2026, 12, 20), chapterNumber: 105),
      ];
      final weekly = estimateUpcomingFromObservations(
        bookmarkKey: 'k_weekly',
        observations: weeklyObs,
        source: ReleasePredictionSource.mangaUpdates,
        now: now,
      );
      expect(weekly, isNotNull);
      expect(weekly!.cadenceDays, 7);
      expect(weekly.cadenceLabel, 'Weekly');
      expect(weekly.preferredWeekday, DateTime.sunday);
      expect(weekly.nextReleaseDate, DateTime(2026, 12, 27)); // Next Sunday!
      expect(weekly.predictedChapter, 106);
      expect(weekly.confidence, ReleasePredictionConfidence.high);

      // Monthly manga (30 days) — old estimator wrongly capped this at 7 days!
      final monthlyObs = [
        DatedChapterObservation(publishedAt: DateTime(2026, 9, 10), chapterNumber: 40),
        DatedChapterObservation(publishedAt: DateTime(2026, 10, 10), chapterNumber: 41),
        DatedChapterObservation(publishedAt: DateTime(2026, 11, 10), chapterNumber: 42),
        DatedChapterObservation(publishedAt: DateTime(2026, 12, 10), chapterNumber: 43),
      ];
      final monthly = estimateUpcomingFromObservations(
        bookmarkKey: 'k_monthly',
        observations: monthlyObs,
        source: ReleasePredictionSource.localChapters,
        now: now,
      );
      expect(monthly, isNotNull);
      expect(monthly!.cadenceDays, 30);
      expect(monthly.cadenceLabel, 'Monthly');
      expect(monthly.nextReleaseDate, DateTime(2027, 1, 9));
      expect(monthly.predictedChapter, 44);

      // Dormant / hiatus series (silent > 60 days) returns null
      final dormantObs = [
        DatedChapterObservation(publishedAt: DateTime(2026, 5, 1), chapterNumber: 1),
        DatedChapterObservation(publishedAt: DateTime(2026, 5, 8), chapterNumber: 2),
        DatedChapterObservation(publishedAt: DateTime(2026, 5, 15), chapterNumber: 3),
      ];
      expect(
        estimateUpcomingFromObservations(
          bookmarkKey: 'k_hiatus',
          observations: dormantObs,
          source: ReleasePredictionSource.mangaUpdates,
          now: now,
        ),
        isNull,
      );
    });

    test('projectUpcomingForMonth projects recurring weekly drops into future months', () {
      final bm = Bookmark(
        key: 'k_weekly',
        title: 'One Piece',
        sourceId: 'mihon_1',
        sourceKey: '/op',
      );
      final pred = UpcomingReleasePrediction(
        bookmarkKey: 'k_weekly',
        nextReleaseDate: DateTime(2026, 12, 27),
        cadenceDays: 7,
        preferredWeekday: DateTime.sunday,
        predictedChapter: 1203,
        confidence: ReleasePredictionConfidence.high,
        source: ReleasePredictionSource.mangaUpdates,
      );

      final jan = projectUpcomingForMonth(
        bookmarks: [bm],
        predictionsByKey: {'k_weekly': pred},
        year: 2027,
        month: 1,
      );
      // Sundays in Jan 2027: 3, 10, 17, 24, 31
      expect(
        jan.keys.toList()..sort(),
        [
          DateTime(2027, 1, 3),
          DateTime(2027, 1, 10),
          DateTime(2027, 1, 17),
          DateTime(2027, 1, 24),
          DateTime(2027, 1, 31),
        ],
      );
      expect(jan[DateTime(2027, 1, 3)]!.single.estimatedChapter, 1204);
      expect(jan[DateTime(2027, 1, 31)]!.single.estimatedChapter, 1208);
    });

    test('MangaUpdatesApiClient parses releases/status and UpcomingReleaseService syncs & excludes completed titles', () async {
      final mockHttp = MockClient((req) async {
        if (req.url.path.endsWith('/series/search')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final q = (body['search'] ?? '').toString();
          if (q.contains('One Piece')) {
            return http.Response(
              jsonEncode({
                'results': [
                  {
                    'record': {
                      'series_id': 55099564912,
                      'title': 'One Piece',
                      'type': 'Manga',
                    },
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'record': {
                    'series_id': 9999,
                    'title': 'Completed Classic',
                    'type': 'Manga',
                  },
                },
              ],
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/series/55099564912')) {
          return http.Response(
            jsonEncode({
              'series_id': 55099564912,
              'completed': false,
              'status': '116 Volumes (Ongoing)',
              'latest_chapter': 1202,
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/series/9999')) {
          return http.Response(
            jsonEncode({
              'series_id': 9999,
              'completed': true,
              'status': '27 Volumes (Complete)',
              'latest_chapter': 180,
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/releases/search')) {
          return http.Response(
            jsonEncode({
              'results': [
                {'record': {'id': 5, 'chapter': '1202', 'release_date': '2026-12-20'}},
                {'record': {'id': 4, 'chapter': '1201', 'release_date': '2026-12-13'}},
                {'record': {'id': 3, 'chapter': '1200', 'release_date': '2026-12-06'}},
                {'record': {'id': 2, 'chapter': '1199', 'release_date': '2026-11-29'}},
              ],
            }),
            200,
          );
        }
        return http.Response('{}', 404);
      });

      final muClient = MangaUpdatesApiClient(
        client: mockHttp,
        minInterval: Duration.zero,
        sleep: (_) async {},
      );
      final service = UpcomingReleaseService(mangaUpdatesClient: muClient);
      final now = DateTime(2026, 12, 22);

      final bookmarks = [
        Bookmark(
          key: 'm1:op',
          title: 'One Piece',
          sourceId: 'mihon_1',
          sourceKey: '/op',
          status: 'reading',
        ),
        Bookmark(
          key: 'm1:done',
          title: 'Completed Classic',
          sourceId: 'mihon_1',
          sourceKey: '/done',
          status: 'reading',
        ),
      ];

      await service.syncFromMangaUpdates(bookmarks, now: now);
      final resolved = service.resolvePredictions(bookmarks, now: now);

      expect(resolved.containsKey('m1:op'), isTrue);
      expect(resolved['m1:op']!.nextReleaseDate, DateTime(2026, 12, 27));
      expect(resolved['m1:op']!.predictedChapter, 1203);
      expect(resolved['m1:op']!.source, ReleasePredictionSource.mangaUpdates);
      // MangaUpdates marked Completed Classic as completed -> excluded!
      expect(resolved.containsKey('m1:done'), isFalse);
      muClient.close();
      service.dispose();
    });
  });

  group('Comic Preferences end-to-end classification & feed hiding', () {
    test(
      'prefetchForPreferences hides Manhwa/Manhua even when useAniListMetadata is OFF without leaking display metadata',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final mockHttp = MockClient((req) async {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final vars = Map<String, dynamic>.from(body['variables'] as Map);
          final data = <String, dynamic>{};
          vars.forEach((alias, query) {
            final q = query.toString();
            if (q.contains('Regressed Doctor')) {
              data[alias] = {
                'media': [
                  {
                    'id': 188731,
                    'format': 'MANGA',
                    'countryOfOrigin': 'KR',
                    'genres': ['Drama', 'Fantasy'],
                    'title': {
                      'romaji': 'Hoegwi Doctor',
                      'english': 'The Regressed Doctor Just Wanted to Live Quietly',
                      'userPreferred': 'Hoegwi Doctor',
                    },
                    'synonyms': const [],
                  },
                ],
              };
            } else if (q == 'Zero Game') {
              data[alias] = {
                'media': [
                  {
                    'id': 97808,
                    'format': 'MANGA',
                    'countryOfOrigin': 'KR',
                    'genres': ['Action', 'Fantasy'],
                    'title': {
                      'romaji': 'Zer0game',
                      'english': 'Zero Game',
                      'userPreferred': 'Zer0game',
                    },
                    'synonyms': const [],
                  },
                ],
              };
            } else if (q == 'Ogre Craft') {
              data[alias] = {
                'media': [
                  {
                    'id': 189752,
                    'format': 'MANGA',
                    'countryOfOrigin': 'JP',
                    'genres': ['Comedy', 'Fantasy'],
                    'title': {
                      'romaji': 'Ogre Craft',
                      'english': 'Ogre Craft',
                      'userPreferred': 'Ogre Craft',
                    },
                    'synonyms': const [],
                  },
                ],
              };
            } else {
              data[alias] = {'media': const []};
            }
          });
          return http.Response(jsonEncode({'data': data}), 200);
        });

        final api = AniListApiClient(
          client: mockHttp,
          minInterval: Duration.zero,
          sleep: (_) async {},
        );
        final service = MangaMetadataService(
          prefs: prefs,
          apiClient: api,
          sourceDetailDelay: Duration.zero,
        );
        MangaMetadataService.instanceForTesting = service;
        addTearDown(() {
          MangaMetadataService.resetInstanceForTesting();
          api.close();
        });

        await service.setUseAniListMetadata(false);

        const regressed = SourceEntry(
          sourceId: 'mihon_wc',
          key: '/series/regressed-doctor',
          title: 'The Regressed Doctor Just Wanted to Live Quietly',
          coverUrl: '',
        );
        const zeroGame = SourceEntry(
          sourceId: 'mihon_wc',
          key: '/series/zero-game',
          title: 'Zero Game',
          coverUrl: '',
        );
        const ogreCraft = SourceEntry(
          sourceId: 'mihon_mf',
          key: '/series/ogre-craft',
          title: 'Ogre Craft',
          coverUrl: '',
        );

        await service.prefetchForPreferences([regressed, zeroGame, ogreCraft]);

        // Display caches stay completely isolated when useAniListMetadata is false.
        expect(service.getCached('mihon_wc', '/series/regressed-doctor'), isNull);
        expect(service.getCachedForEntry(regressed), isNull);

        // Comic Preferences still classifies and hides both Manhwa entries.
        expect(
          isEntryVisible(
            regressed,
            hiddenTypes: const {'manhwa', 'manhua'},
            hiddenGenres: const {},
          ),
          isFalse,
        );
        expect(
          isEntryVisible(
            zeroGame,
            hiddenTypes: const {'manhwa', 'manhua'},
            hiddenGenres: const {},
          ),
          isFalse,
        );
        expect(
          isEntryVisible(
            ogreCraft,
            hiddenTypes: const {'manhwa', 'manhua'},
            hiddenGenres: const {},
          ),
          isTrue,
        );

        // Reloading from disk keeps filter classification warm on Frame 0
        // without leaking into display metadata.
        final reloaded = MangaMetadataService(prefs: prefs, apiClient: api);
        await reloaded.preload();
        expect(reloaded.useAniListMetadata, isFalse);
        expect(reloaded.getCachedForEntry(regressed), isNull);
        expect(reloaded.getFilterMetadataForEntry(regressed)?.format, 'Manhwa');
      },
    );

    test(
      'ambiguous short title ("Mistake") falls back to source.details() and source Manhwa overrides mismatched AniList Manga',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final mockHttp = MockClient((req) async {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final vars = Map<String, dynamic>.from(body['variables'] as Map);
          final data = <String, dynamic>{};
          vars.forEach((alias, _) {
            // Exact real AniList ambiguity for "Mistake": a JP anthology with
            // "Mistake" in synonyms + a JP ONE_SHOT titled "Mistake".
            data[alias] = {
              'media': [
                {
                  'id': 89782,
                  'format': 'MANGA',
                  'countryOfOrigin': 'JP',
                  'genres': ['Comedy'],
                  'title': {
                    'romaji': 'Jii Izonshou',
                    'english': null,
                    'userPreferred': 'Jii Izonshou',
                  },
                  'synonyms': ['Mistake', 'Other Story'],
                },
                {
                  'id': 149589,
                  'format': 'ONE_SHOT',
                  'countryOfOrigin': 'JP',
                  'genres': ['Drama'],
                  'title': {
                    'romaji': 'Mistake',
                    'english': null,
                    'userPreferred': 'Mistake',
                  },
                  'synonyms': const [],
                },
              ],
            };
          });
          return http.Response(jsonEncode({'data': data}), 200);
        });

        final api = AniListApiClient(
          client: mockHttp,
          minInterval: Duration.zero,
          sleep: (_) async {},
        );
        final service = MangaMetadataService(
          prefs: prefs,
          apiClient: api,
          sourceDetailDelay: Duration.zero,
        );
        MangaMetadataService.instanceForTesting = service;
        addTearDown(() {
          MangaMetadataService.resetInstanceForTesting();
          api.close();
        });

        var detailsCalls = 0;
        final source = _DynamicFakeSource(
          'mihon_wc',
          onChapters: (_) async => const [],
          onDetails: (e) async {
            detailsCalls++;
            return e.copyWith(genres: const ['Drama', 'Romance', 'Manhwa']);
          },
        );
        const mistake = SourceEntry(
          sourceId: 'mihon_wc',
          key: '/series/mistake',
          title: 'Mistake',
          coverUrl: '',
        );

        await service.prefetchForPreferences(
          [mistake],
          sourceResolver: (id) => id == source.id ? source : null,
        );

        expect(detailsCalls, 1);
        expect(
          isEntryVisible(
            mistake,
            hiddenTypes: const {'manhwa', 'manhua'},
            hiddenGenres: const {},
          ),
          isFalse,
        );
        expect(
          isEntryVisible(
            mistake,
            hiddenTypes: const {'manga'},
            hiddenGenres: const {},
          ),
          isTrue,
        );

        // Even if a mismatched AniList id>0 Manga entry exists in _memoryCache,
        // source-native updateCached(Manhwa) must still win for Comic Preferences.
        final wrongAniList = const UnifiedMangaMetadata(
          id: 89782,
          titleRomaji: 'Jii Izonshou',
          coverUrl: '',
          format: 'Manga',
          genres: ['Comedy'],
          synonyms: ['Mistake'],
        );
        const mistake2 = SourceEntry(
          sourceId: 'mihon_wc',
          key: '/series/mistake-2',
          title: 'Mistake',
          coverUrl: '',
        );
        final service2 = MangaMetadataService(
          prefs: prefs,
          resolveRemote: (_) async => [wrongAniList],
          sourceDetailDelay: Duration.zero,
        );
        MangaMetadataService.instanceForTesting = service2;
        await service2.resolveMetadata(mistake2);
        await service2.updateCached(
          mistake2.copyWith(genres: const ['Drama', 'Supernatural', 'Manhwa']),
        );
        expect(
          isEntryVisible(
            mistake2,
            hiddenTypes: const {'manhwa', 'manhua'},
            hiddenGenres: const {},
          ),
          isFalse,
        );
        expect(
          isEntryVisible(
            mistake2,
            hiddenTypes: const {'manga'},
            hiddenGenres: const {},
          ),
          isTrue,
        );
      },
    );

    test(
      'cancelPrefetch() does not abort in-flight prefetchForPreferences batches',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final batch1Gate = Completer<void>();
        var batchCalls = 0;

        final mockHttp = MockClient((req) async {
          batchCalls++;
          if (batchCalls == 1) {
            await batch1Gate.future;
          }
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final vars = Map<String, dynamic>.from(body['variables'] as Map);
          final data = <String, dynamic>{};
          vars.forEach((alias, q) {
            data[alias] = {
              'media': [
                {
                  'id': 5000 + batchCalls * 100 + alias.hashCode.abs() % 50,
                  'format': 'MANGA',
                  'countryOfOrigin': 'KR',
                  'genres': ['Action'],
                  'title': {
                    'romaji': q.toString(),
                    'english': q.toString(),
                    'userPreferred': q.toString(),
                  },
                  'synonyms': const [],
                },
              ],
            };
          });
          return http.Response(jsonEncode({'data': data}), 200);
        });

        final api = AniListApiClient(
          client: mockHttp,
          minInterval: Duration.zero,
          sleep: (_) async {},
        );
        final service = MangaMetadataService(
          prefs: prefs,
          apiClient: api,
          sourceDetailDelay: Duration.zero,
        );
        MangaMetadataService.instanceForTesting = service;
        addTearDown(() {
          MangaMetadataService.resetInstanceForTesting();
          api.close();
        });

        final entries = [
          for (var i = 0; i < 16; i++)
            SourceEntry(
              sourceId: 'mihon_wc',
              key: '/s$i',
              title: 'Manhwa Series Number $i',
              coverUrl: '',
            ),
        ];

        final future = service.prefetchForPreferences(entries);
        await Future<void>.delayed(Duration.zero);
        expect(batchCalls, 1);

        // Simulate TrackerProvider.maybeSyncOnStartup() / DetailScreen cancelPrefetch().
        service.cancelPrefetch();
        batch1Gate.complete();
        await future;

        expect(batchCalls, 2);
        expect(
          isEntryVisible(
            entries.last,
            hiddenTypes: const {'manhwa'},
            hiddenGenres: const {},
          ),
          isFalse,
        );
      },
    );

    test(
      'UnifiedFeedController hides untagged Manhwa via source.details() when AniList metadata is off and tops up page 2',
      () async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final mangaPrefs = MangaPreferencesStore(prefs: prefs);
        await mangaPrefs.setTypeHidden('manhwa', hidden: true);
        await mangaPrefs.setTypeHidden('manhua', hidden: true);

        final service = MangaMetadataService(
          prefs: prefs,
          sourceDetailDelay: Duration.zero,
        );
        await service.setUseAniListMetadata(false);
        MangaMetadataService.instanceForTesting = service;
        addTearDown(MangaMetadataService.resetInstanceForTesting);

        const regressed = SourceEntry(
          sourceId: 'mihon_wc',
          key: '/series/regressed',
          title: 'The Regressed Doctor Just Wanted to Live Quietly',
          coverUrl: '',
        );
        const mistake = SourceEntry(
          sourceId: 'mihon_wc',
          key: '/series/mistake',
          title: 'Mistake',
          coverUrl: '',
        );
        const ogreCraft = SourceEntry(
          sourceId: 'mihon_wc',
          key: '/series/ogre-craft',
          title: 'Ogre Craft',
          coverUrl: '',
          genres: ['Comedy', 'Manga'],
        );

        final wcSource = _DynamicFakeSource(
          'mihon_wc',
          onChapters: (_) async => const [],
          pagesByNumber: const {
            1: SourceFeedPage(entries: [regressed, mistake], hasMore: true),
            2: SourceFeedPage(entries: [ogreCraft], hasMore: false),
          },
          onDetails: (e) async => e.copyWith(
            genres: const ['Drama', 'Supernatural', 'Manhwa'],
          ),
        );

        final feedConfig = FeedConfigStore(prefs: prefs);
        await feedConfig.add(
          const FeedEntryConfig(
            id: 'wc-latest',
            sourceId: 'mihon_wc',
            kind: FeedKind.latest,
            label: 'Latest',
          ),
        );

        final catalog = CatalogProvider(
          chapterSources: [wcSource],
          mangaPreferences: mangaPrefs,
        );
        final controller = UnifiedFeedController(
          feedConfigStore: feedConfig,
          savedSearchStore: SavedSearchStore(prefs: prefs),
          snapshotStore: KomaFeedSnapshotStore(),
          catalog: catalog,
          metadataService: service,
        );
        addTearDown(() {
          controller.dispose();
          catalog.dispose();
        });

        await controller.refresh([wcSource]);
        // Wait for async source.details() classification + page-2 auto-top-up.
        for (var i = 0; i < 10; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }

        final rail = controller.rails.single;
        expect(rail.entries.map((e) => e.key).toList(), ['/series/ogre-craft']);
        expect(rail.filteredAll, isFalse);
      },
    );
  });
}
