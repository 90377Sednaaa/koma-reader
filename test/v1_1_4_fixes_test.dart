import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/search/unified_feed_controller.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/feed_config_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/manga_preferences.dart';
import 'package:koma/services/saved_search_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/tracker/anilist/anilist_api.dart';
import 'package:koma/tracker/mal/mal_tracker_api.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_service_id.dart';
import 'package:koma/tracker/tracker_settings_store.dart';
import 'package:koma/tracker/tracker_status.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:koma/widgets/cover_image.dart';
import 'package:koma/widgets/manga_tracking_sheet.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubSource extends ChapterSource {
  _StubSource(this.entries);

  final List<SourceEntry> entries;

  @override
  String get id => 'stub_src';

  @override
  String get name => 'Stub';

  @override
  String get keyPrefix => 'stub';

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      SourceFeedPage(entries: entries, hasMore: false);

  @override
  Future<SourceFeedPage> searchPage(
    String query, {
    int page = 1,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      SourceFeedPage(entries: entries, hasMore: false);

  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      entries;

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
}

class _MemTrackerRepo implements TrackerRepository {
  final Map<String, TrackerAccount> accounts = {};
  final Map<String, TrackerMangaMapping> mappings = {};

  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async =>
      accounts['$uid/$trackerId'];

  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      Stream.value(accounts['$uid/$trackerId']);

  @override
  Future<void> saveAccount(String uid, TrackerAccount account) async {
    accounts['$uid/${account.trackerId}'] = account;
  }

  @override
  Future<void> deleteAccount(String uid, String trackerId) async {
    accounts.remove('$uid/$trackerId');
  }

  @override
  Stream<List<TrackerMangaMapping>> watchMappings(
    String uid,
    String trackerId,
  ) =>
      Stream.value(
        mappings.values.where((m) => m.tracker == trackerId).toList(),
      );

  @override
  Future<List<TrackerMangaMapping>> fetchMappings(
    String uid,
    String trackerId,
  ) async =>
      mappings.values.where((m) => m.tracker == trackerId).toList();

  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async {
    mappings[mapping.documentId] = mapping;
  }

  @override
  Future<void> deleteMapping(
    String uid,
    String trackerId,
    int trackerMangaId,
  ) async {
    mappings.remove('$trackerId:$trackerMangaId');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Manga Preferences + Show NSFW', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('showNsfw hides NSFW entries by default and reveals when enabled',
        () async {
      final prefs = MangaPreferencesStore();
      await prefs.load();
      expect(prefs.showNsfw, isFalse);

      const safeEntry = SourceEntry(
        sourceId: 'stub_src',
        key: 'safe',
        title: 'Safe Adventure',
        coverUrl: '',
        genres: ['Action', 'Adventure'],
      );
      const nsfwEntry = SourceEntry(
        sourceId: 'stub_src',
        key: 'nsfw',
        title: 'Adult Series',
        coverUrl: '',
        genres: ['Hentai'],
      );

      expect(
        isEntryVisible(
          safeEntry,
          hiddenTypes: prefs.hiddenTypes,
          hiddenGenres: prefs.hiddenGenres,
          showNsfw: prefs.showNsfw,
        ),
        isTrue,
      );
      expect(
        isEntryVisible(
          nsfwEntry,
          hiddenTypes: prefs.hiddenTypes,
          hiddenGenres: prefs.hiddenGenres,
          showNsfw: prefs.showNsfw,
        ),
        isFalse,
      );
      expect(
        isEntryVisible(
          safeEntry,
          hiddenTypes: prefs.hiddenTypes,
          hiddenGenres: prefs.hiddenGenres,
          showNsfw: false,
          sourceIsNsfw: true,
        ),
        isFalse,
      );

      await prefs.setShowNsfw(true);
      expect(
        isEntryVisible(
          nsfwEntry,
          hiddenTypes: prefs.hiddenTypes,
          hiddenGenres: prefs.hiddenGenres,
          showNsfw: prefs.showNsfw,
        ),
        isTrue,
      );
    });

    test(
        'CatalogProvider and UnifiedFeedController reactively filter on preference edits',
        () async {
      final prefs = MangaPreferencesStore();
      await prefs.load();
      const entries = [
        SourceEntry(
          sourceId: 'stub_src',
          key: 'm1',
          title: 'Tokyo Blade',
          coverUrl: '',
          format: 'manga',
          genres: ['Action'],
        ),
        SourceEntry(
          sourceId: 'stub_src',
          key: 'm2',
          title: 'Seoul Hunter',
          coverUrl: '',
          format: 'manhwa',
          genres: ['Action'],
        ),
        SourceEntry(
          sourceId: 'stub_src',
          key: 'm3',
          title: 'NSFW Title',
          coverUrl: '',
          format: 'manga',
          genres: ['Erotica'],
        ),
      ];
      final source = _StubSource(entries);
      final catalog = CatalogProvider(
        chapterSources: [source],
        mangaPreferences: prefs,
      );
      await catalog.loadHome();

      // Default: NSFW hidden, manga & manhwa visible.
      expect(catalog.homeTrending.map((e) => e.key), ['m1', 'm2']);

      // Hiding manhwa immediately updates homeTrending via notifyMangaPreferencesChanged.
      await prefs.setTypeHidden('manhwa', hidden: true);
      catalog.notifyMangaPreferencesChanged();
      expect(catalog.homeTrending.map((e) => e.key), ['m1']);

      // UnifiedFeedController attached to catalog applies the same filters reactively.
      final feedConfig = FeedConfigStore();
      await feedConfig.load();
      await feedConfig.add(
        const FeedEntryConfig(
          id: 'rail_1',
          sourceId: 'stub_src',
          kind: FeedKind.popular,
          label: 'Stub Popular',
        ),
      );
      final controller = UnifiedFeedController(
        feedConfigStore: feedConfig,
        savedSearchStore: SavedSearchStore(),
        catalog: catalog,
      );
      addTearDown(controller.dispose);
      await controller.refresh([source]);
      expect(controller.rails.single.entries.map((e) => e.key), ['m1']);

      // Enabling Show NSFW + unhiding manhwa restores both entries without refetching.
      await prefs.setTypeHidden('manhwa', hidden: false);
      await prefs.setShowNsfw(true);
      catalog.notifyMangaPreferencesChanged();
      expect(
        controller.rails.single.entries.map((e) => e.key),
        ['m1', 'm2', 'm3'],
      );
    });
  });

  group(
      'Tracking: unsaved progress -> Reading, auto start date, and typed chapter input',
      () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test(
        'reading unsaved manga up to Ch. 5 then saving as Reading syncs Reading, Ch. 5, and today start date',
        () async {
      final bookmarks = BookmarkProvider(
        uid: 'u1',
        store: BookmarkStore(inMemory: true),
        localProgress: LocalProgressStore(),
      );
      await bookmarks.ensureLocalProgressLoaded();

      // 1. User reads unsaved manga up to Chapter 5.
      await bookmarks.saveProgress(
        manga: const Manga(
          id: 0,
          title: 'Berserk',
          coverUrl: '',
        ),
        keyOverride: 'ext:berserk',
        sourceId: 'stub_src',
        sourceKey: 'berserk',
        chapterId: 'ch5',
        chapterLabel: 'Chapter 5',
        chapterIndex: 4,
        page: 18,
        totalPages: 20,
        chapterCompleted: true,
      );
      expect(bookmarks.isBookmarkedKey('ext:berserk'), isFalse);

      final pushedMutations = <Map<String, dynamic>>[];
      final mockHttp = MockClient((req) async {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final query = body['query'] as String? ?? '';
        if (query.contains('SaveMediaListEntry')) {
          pushedMutations.add(
            Map<String, dynamic>.from(body['variables'] as Map),
          );
          return http.Response(
            jsonEncode({
              'data': {
                'SaveMediaListEntry': {'id': 999},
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
                    'id': 30013,
                    'title': {
                      'userPreferred': 'Berserk',
                      'romaji': 'Berserk',
                      'english': 'Berserk',
                      'native': 'ベルセルク',
                    },
                    'synonyms': const <String>[],
                    'chapters': 376,
                    'coverImage': {'large': ''},
                  },
                ],
              },
            },
          }),
          200,
        );
      });

      final repo = _MemTrackerRepo();
      final tokenMap = <String, String>{};
      final tokens = TrackerTokenStore(
        read: (k) async => tokenMap[k],
        write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
        delete: (k) async => tokenMap.remove(k),
      );
      await tokens.writeAniListToken('al_tok');
      repo.accounts['u1/anilist'] = TrackerAccount(
        trackerId: 'anilist',
        trackerUserId: 1,
        username: 'reader',
        avatarUrl: '',
        connectedAt: DateTime(2026),
      );
      final settings = TrackerSettingsStore();
      await settings.load();

      final provider = TrackerProvider(
        uid: 'u1',
        api: AniListApiClient(client: mockHttp),
        repository: repo,
        tokenStore: tokens,
        settings: settings,
        bookmarks: bookmarks,
      );
      provider.startListening();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      addTearDown(provider.dispose);

      // 2. User saves to library and marks as Reading (same sequence as DetailScreen).
      await bookmarks.toggleEntry(
        key: 'ext:berserk',
        sourceId: 'stub_src',
        sourceKey: 'berserk',
        title: 'Berserk',
        coverUrl: '',
      );
      await bookmarks.setStatus(key: 'ext:berserk', status: 'reading');
      await provider.statusAndTrackIfNeeded(
        bookmarkKey: 'ext:berserk',
        status: TrackerStatus.reading,
        title: 'Berserk',
        externalAniListId: '30013',
      );
      await Future<void>.delayed(const Duration(milliseconds: 50));

      final mapping = provider.mappingForTracker(
        'ext:berserk',
        TrackerServiceId.anilist,
      );
      expect(mapping, isNotNull);
      expect(mapping!.status, TrackerStatus.reading);
      expect(mapping.progress, 5);
      final now = DateTime.now();
      expect(mapping.startedAt, DateTime(now.year, now.month, now.day));

      expect(pushedMutations, isNotEmpty);
      expect(
        pushedMutations.any(
          (v) =>
              v['status'] == 'CURRENT' &&
              v['progress'] == 5 &&
              v['startedAt'] is Map &&
              (v['startedAt'] as Map)['year'] == now.year &&
              (v['startedAt'] as Map)['month'] == now.month &&
              (v['startedAt'] as Map)['day'] == now.day,
        ),
        isTrue,
      );
    });

    testWidgets(
        'MangaTrackingSheet allows typing a chapter number directly with instant optimistic update',
        (tester) async {
      final tokenMap = <String, String>{};
      final tokens = TrackerTokenStore(
        read: (k) async => tokenMap[k],
        write: (k, v) async => v == null ? tokenMap.remove(k) : tokenMap[k] = v,
        delete: (k) async => tokenMap.remove(k),
      );
      final malMock = MockClient((req) async {
        if (req.url.path.endsWith('/oauth2/token')) {
          return http.Response(jsonEncode({'access_token': 'mal_tok'}), 200);
        }
        if (req.url.path.endsWith('/users/@me')) {
          return http.Response(jsonEncode({'id': 1, 'name': 'MalUser'}), 200);
        }
        if (req.url.path.endsWith('/my_list_status')) {
          return http.Response(
            jsonEncode({'status': 'reading', 'num_chapters_read': 42}),
            200,
          );
        }
        return http.Response('{}', 200);
      });

      final settings = TrackerSettingsStore();
      await settings.load();
      final provider = TrackerProvider(
        uid: 'u1',
        malApi: MalTrackerApiClient(client: malMock),
        repository: _MemTrackerRepo(),
        tokenStore: tokens,
        settings: settings,
      );
      addTearDown(provider.dispose);

      await provider.connectMal(code: 'c', codeVerifier: 'v', clientId: 'id');
      await provider.bindTrackerToBookmark(
        service: TrackerServiceId.mal,
        bookmarkKey: 'ext:solo',
        target: const TrackerSearchResult(
          service: TrackerServiceId.mal,
          remoteId: 121496,
          title: 'Solo Leveling',
          totalChapters: 200,
        ),
      );

      await tester.pumpWidget(
        ChangeNotifierProvider<TrackerProvider>.value(
          value: provider,
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => showMangaTrackingSheet(
                    ctx,
                    bookmarkKey: 'ext:solo',
                    title: 'Solo Leveling',
                  ),
                  child: const Text('Open tracking'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open tracking'));
      await tester.pumpAndSettle();

      // Tap chapter display to open direct numeric input.
      await tester.tap(find.byKey(const Key('tracking_chapter_edit_mal')));
      await tester.pumpAndSettle();

      final input = find.byKey(const Key('tracking_chapter_input_mal'));
      expect(input, findsOneWidget);
      await tester.enterText(input, '42');
      await tester.tap(find.byKey(const Key('tracking_chapter_confirm_mal')));
      await tester.pump();

      // Optimistic update lands immediately on Frame 0 before debounce fires.
      expect(
        provider.mappingForTracker('ext:solo', TrackerServiceId.mal)?.progress,
        42,
      );
      expect(find.text('42 / 200'), findsOneWidget);

      // Pump past debounce so background remote sync finishes cleanly.
      await tester.pump(const Duration(milliseconds: 650));
      await tester.pumpAndSettle();
    });
  });

  group('Cover image native source routing & All Sources infinite Discover', () {
    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    test('mihonNativeSourceIdFrom and normalizeCoverUrl normalize inputs safely', () {
      expect(mihonNativeSourceIdFrom('mihon_123456'), '123456');
      expect(mihonNativeSourceIdFrom('local'), isNull);
      expect(mihonNativeSourceIdFrom(''), isNull);
      expect(mihonNativeSourceIdFrom(null), isNull);

      expect(
        normalizeCoverUrl('//cdn.example.com/cover.jpg'),
        'https://cdn.example.com/cover.jpg',
      );
      expect(
        normalizeCoverUrl('  https://cdn.example.com/cover.jpg  '),
        'https://cdn.example.com/cover.jpg',
      );
    });

    test('CatalogProvider.searchPage paginates default All Sources Discover', () async {
      final source = _StubSource(const [
        SourceEntry(
          sourceId: 'stub_src',
          key: 'p1',
          title: 'Page Item',
          coverUrl: '',
        ),
      ]);
      final catalog = CatalogProvider(chapterSources: [source]);
      final page = await catalog.searchPage('', scope: null, page: 1);
      expect(page.entries.map((e) => e.key), ['p1']);
    });
  });
}
