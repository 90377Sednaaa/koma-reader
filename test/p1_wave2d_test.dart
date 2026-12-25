import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/screens/home/home_screen.dart';
import 'package:koma/screens/migration/mass_migration_queue_screen.dart';
import 'package:koma/screens/migration/migration_hub_screen.dart';
import 'package:koma/screens/profile/download_queue_screen.dart';
import 'package:koma/screens/profile/settings_screen.dart';
import 'package:koma/screens/search/search_screen.dart';
import 'package:koma/screens/search/unified_feed_controller.dart';
import 'package:koma/screens/search/unified_feed_view.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/download_service.dart';
import 'package:koma/services/download_store.dart';
import 'package:koma/services/feed_config_store.dart';
import 'package:koma/services/koma_feed_snapshot_store.dart';
import 'package:koma/services/mass_migration_engine.dart';
import 'package:koma/services/migration_service.dart';
import 'package:koma/services/saved_search_store.dart';
import 'package:koma/theme/app_theme.dart';
import 'package:koma/tracker/matching/match_engine.dart';
import 'package:koma/widgets/app_top_bar.dart';
import 'package:koma/widgets/home_source_switcher_pill.dart';
import 'package:koma/theme/koma_typography.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeFeedSource extends ChapterSource {
  _FakeFeedSource({
    required this.id,
    required this.name,
    this.popularEntries = const [],
    this.latestEntries = const [],
    this.searchEntries = const [],
    this.fail = false,
    this.delay = Duration.zero,
    this.onStart,
    this.onEnd,
  });

  @override
  final String id;

  @override
  final String name;

  @override
  String get keyPrefix => 'fake_${id}_';

  final List<SourceEntry> popularEntries;
  final List<SourceEntry> latestEntries;
  final List<SourceEntry> searchEntries;
  final bool fail;
  final Duration delay;
  final VoidCallback? onStart;
  final VoidCallback? onEnd;

  List<Map<String, dynamic>>? lastSearchFilters;
  String? lastSearchQuery;

  @override
  String? get lastError => fail ? 'Simulated source error' : null;

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async {
    onStart?.call();
    try {
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      if (fail) return const SourceFeedPage.empty();
      final list =
          feed == SourceFeed.trending ? popularEntries : latestEntries;
      return SourceFeedPage(entries: list, hasMore: false);
    } finally {
      onEnd?.call();
    }
  }

  @override
  Future<SourceFeedPage> searchPage(
    String query, {
    Map<String, dynamic> extraParams = const {},
    int page = 1,
  }) async {
    lastSearchQuery = query;
    final raw = extraParams['filters'];
    lastSearchFilters = raw is List
        ? [for (final f in raw) if (f is Map) Map<String, dynamic>.from(f)]
        : null;
    onStart?.call();
    try {
      if (delay > Duration.zero) await Future<void>.delayed(delay);
      if (fail) return const SourceFeedPage.empty();
      return SourceFeedPage(entries: searchEntries, hasMore: false);
    } finally {
      onEnd?.call();
    }
  }

  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async {
    final p = await searchPage(query, extraParams: extraParams);
    return p.entries;
  }

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];

  @override
  Future<List<String>> pages(Chapter chapter, {SourceEntry? entry}) async =>
      const [];
}

class _FakeSnapshotStore extends KomaFeedSnapshotStore {
  _FakeSnapshotStore(this.seeded);

  final Map<String, KomaSourceSnapshot> seeded;
  final Map<String, KomaSourceSnapshot> saved = {};

  @override
  Future<Map<String, KomaSourceSnapshot>> load() async => Map.from(seeded);

  @override
  Future<void> saveSource(String sourceId, KomaSourceSnapshot snapshot) async {
    saved[sourceId] = snapshot;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('SavedSearchStore & FeedConfigStore', () {
    test('SavedSearchStore saves, filters by source, reloads, and deletes',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final store = SavedSearchStore(prefs: prefs);
      await store.save(
        const SavedSearch(
          id: 'ss1',
          sourceId: 'mihon_1',
          name: 'Action Completed',
          query: 'knight',
          filters: [
            {'type': 'checkbox', 'name': 'Completed', 'state': true},
          ],
          createdAtMs: 100,
        ),
      );
      await store.save(
        const SavedSearch(
          id: 'ss2',
          sourceId: 'mihon_2',
          name: 'Slice of Life',
          query: '',
          createdAtMs: 200,
        ),
      );

      expect(store.forSource('mihon_1').length, 1);
      expect(store.forSource('mihon_1').first.name, 'Action Completed');

      final reloaded = SavedSearchStore(prefs: prefs);
      await reloaded.load(force: true);
      expect(reloaded.all.length, 2);
      expect(reloaded.byId('ss1')?.query, 'knight');

      await reloaded.delete('ss1');
      expect(reloaded.byId('ss1'), isNull);
    });

    test('FeedConfigStore enforces dedup, 20-feed cap, and reorder', () async {
      final prefs = await SharedPreferences.getInstance();
      final store = FeedConfigStore(prefs: prefs);
      await store.load(force: true);

      final first = const FeedEntryConfig(
        id: 'f0',
        sourceId: 's0',
        kind: FeedKind.popular,
        label: 'Popular',
      );
      expect(await store.add(first), isTrue);
      // Duplicate target rejected
      expect(
        await store.add(
          const FeedEntryConfig(
            id: 'f0-dup',
            sourceId: 's0',
            kind: FeedKind.popular,
            label: 'Popular',
          ),
        ),
        isFalse,
      );

      for (var i = 1; i < FeedConfigStore.maxFeeds; i++) {
        expect(
          await store.add(
            FeedEntryConfig(
              id: 'f$i',
              sourceId: 's$i',
              kind: FeedKind.latest,
              label: 'Latest',
            ),
          ),
          isTrue,
        );
      }
      expect(store.items.length, FeedConfigStore.maxFeeds);
      expect(store.canAdd, isFalse);
      // 21st rejected
      expect(
        await store.add(
          const FeedEntryConfig(
            id: 'f-overflow',
            sourceId: 's99',
            kind: FeedKind.popular,
            label: 'Popular',
          ),
        ),
        isFalse,
      );

      await store.reorder(0, 3);
      expect(store.items[2].id, 'f0');

      final reloaded = FeedConfigStore(prefs: prefs);
      await reloaded.load(force: true);
      expect(reloaded.items.length, FeedConfigStore.maxFeeds);
      expect(reloaded.items[2].id, 'f0');
    });
  });

  group('UnifiedFeedController', () {
    test('hydrates SWR snapshots, respects bounded concurrency, and routes saved searches',
        () async {
      final prefs = await SharedPreferences.getInstance();
      final feedConfig = FeedConfigStore(prefs: prefs);
      final savedSearches = SavedSearchStore(prefs: prefs);
      await savedSearches.save(
        const SavedSearch(
          id: 'ss-action',
          sourceId: 'src_0',
          name: 'Action',
          query: 'solo',
          filters: [
            {'type': 'select', 'name': 'Sort', 'state': 1},
          ],
          createdAtMs: 500,
        ),
      );

      var active = 0;
      var maxObserved = 0;
      void trackStart() {
        active++;
        if (active > maxObserved) maxObserved = active;
      }

      void trackEnd() {
        active--;
      }

      final sources = [
        for (var i = 0; i < 6; i++)
          _FakeFeedSource(
            id: 'src_$i',
            name: 'Source $i',
            popularEntries: [
              SourceEntry(
                sourceId: 'src_$i',
                key: 'p$i',
                title: 'Popular $i',
                coverUrl: '',
              ),
            ],
            searchEntries: [
              SourceEntry(
                sourceId: 'src_$i',
                key: 'q$i',
                title: 'Search Hit $i',
                coverUrl: '',
              ),
            ],
            delay: const Duration(milliseconds: 25),
            onStart: trackStart,
            onEnd: trackEnd,
          ),
      ];

      for (var i = 0; i < 5; i++) {
        await feedConfig.add(
          FeedEntryConfig(
            id: 'pop_$i',
            sourceId: 'src_$i',
            kind: FeedKind.popular,
            label: 'Popular',
          ),
        );
      }
      await feedConfig.add(
        const FeedEntryConfig(
          id: 'saved_0',
          sourceId: 'src_0',
          kind: FeedKind.savedSearch,
          savedSearchId: 'ss-action',
          label: 'Action',
        ),
      );

      final snapshots = _FakeSnapshotStore({
        'src_0': const KomaSourceSnapshot(
          trending: [
            SourceEntry(
              sourceId: 'src_0',
              key: 'stale0',
              title: 'Cached Title',
              coverUrl: '',
            ),
          ],
        ),
      });

      final controller = UnifiedFeedController(
        feedConfigStore: feedConfig,
        savedSearchStore: savedSearches,
        snapshotStore: snapshots,
        maxConcurrency: 3,
      );

      await controller.refresh(sources);
      expect(maxObserved, lessThanOrEqualTo(3));
      expect(controller.rails.length, 6);
      expect(controller.rails.first.entries.first.title, 'Popular 0');
      expect(controller.rails.last.entries.first.title, 'Search Hit 0');
      expect(sources[0].lastSearchQuery, 'solo');
      expect(sources[0].lastSearchFilters?.first['name'], 'Sort');
      expect(snapshots.saved.containsKey('src_0'), isTrue);
      controller.dispose();
    });

    test('retryFeed recovers a failed rail', () async {
      final prefs = await SharedPreferences.getInstance();
      final feedConfig = FeedConfigStore(prefs: prefs);
      await feedConfig.add(
        const FeedEntryConfig(
          id: 'r1',
          sourceId: 's_err',
          kind: FeedKind.latest,
          label: 'Latest',
        ),
      );
      final controller = UnifiedFeedController(
        feedConfigStore: feedConfig,
        savedSearchStore: SavedSearchStore(prefs: prefs),
        snapshotStore: _FakeSnapshotStore(const {}),
      );

      await controller.refresh([
        _FakeFeedSource(id: 's_err', name: 'Flaky', fail: true),
      ]);
      expect(controller.rails.first.error, isNotNull);

      await controller.retryFeed('r1', [
        _FakeFeedSource(
          id: 's_err',
          name: 'Flaky',
          latestEntries: const [
            SourceEntry(
              sourceId: 's_err',
              key: 'k1',
              title: 'Recovered Title',
              coverUrl: '',
            ),
          ],
        ),
      ]);
      expect(controller.rails.first.error, isNull);
      expect(controller.rails.first.entries.first.title, 'Recovered Title');
      controller.dispose();
    });
  });

  group('MigrationFlags & MassMigrationEngine', () {
    test('remapProgress fillReadUpToMax backfills earlier target chapters', () {
      final sourceChapters = [
        Chapter(id: 's1', number: 1, title: 'Ch 1', pageCount: 10),
        Chapter(id: 's5', number: 5, title: 'Ch 5', pageCount: 10),
      ];
      final targetChapters = [
        for (var i = 1; i <= 7; i++)
          Chapter(id: 't$i', number: i.toDouble(), title: 'Ch $i', pageCount: 10),
      ];
      final origin = Bookmark(
        key: 'old:1',
        title: 'Test Series',
        sourceId: 'old',
        sourceKey: '1',
        lastChapterId: 's5',
        completedChapterIds: const ['s5'],
        categories: const ['Favorites'],
        coverUrl: 'https://origin/cover.jpg',
      );

      final result = remapProgress(
        sourceChapters: sourceChapters,
        targetChapters: targetChapters,
        originBookmark: origin,
        fillReadUpToMax: true,
      );
      expect(result.completedChapterIds, ['t1', 't2', 't3', 't4', 't5']);
      expect(result.newLastChapter?.id, 't5');

      final targetSource = _FakeFeedSource(id: 'new', name: 'New Source');
      final entry = const SourceEntry(
        sourceId: 'new',
        key: '99',
        title: 'Test Series',
        coverUrl: 'https://target/cover.jpg',
      );

      final keepCover = buildMigratedBookmark(
        originBookmark: origin,
        targetEntry: entry,
        targetSource: targetSource,
        targetChapters: targetChapters,
        chapterResult: result,
        flags: const MigrationFlags(
          categories: false,
          customCover: true,
        ),
      );
      expect(keepCover.coverUrl, 'https://origin/cover.jpg');
      expect(keepCover.categories, isEmpty);

      final cleanSlate = buildMigratedBookmark(
        originBookmark: origin,
        targetEntry: entry,
        targetSource: targetSource,
        targetChapters: targetChapters,
        chapterResult: result,
        flags: const MigrationFlags(chapters: false),
      );
      expect(cleanSlate.completedChapterIds, isEmpty);
      expect(cleanSlate.lastChapterId, isEmpty);
    });

    test('MassMigrationEngine respects priority order, concurrency cap, and commits matched',
        () async {
      final srcA = _FakeFeedSource(id: 'src_a', name: 'Priority A');
      final srcB = _FakeFeedSource(id: 'src_b', name: 'Priority B');
      final origin = _FakeFeedSource(id: 'src_old', name: 'Old Source');

      final bookmarksList = [
        for (var i = 0; i < 5; i++)
          Bookmark(
            key: 'old_$i',
            title: 'Manga $i',
            sourceId: 'src_old',
            sourceKey: '/m/$i',
          ),
      ];

      var active = 0;
      var maxConcurrent = 0;
      final engine = MassMigrationEngine(
        bookmarks: bookmarksList,
        originSourcesById: {'src_old': origin},
        orderedTargetSources: [srcA, srcB],
        maxConcurrency: 3,
        searchFn: (entry, target) async {
          active++;
          if (active > maxConcurrent) maxConcurrent = active;
          await Future<void>.delayed(const Duration(milliseconds: 20));
          active--;
          if (entry.key == '/m/0' && target.id == 'src_a') {
            return const MigrationSearchResult(candidates: []);
          }
          return MigrationSearchResult(
            candidates: [
              MigrationCandidate(
                entry: SourceEntry(
                  sourceId: target.id,
                  key: 'new_${entry.key}',
                  title: entry.title,
                  coverUrl: '',
                ),
                tier: MatchTier.exactTitle,
                score: 1.0,
              ),
            ],
          );
        },
        chaptersFn: (source, entry) async => [
          Chapter(id: 'c1', number: 1, title: 'Ch 1', pageCount: 10),
        ],
      );

      await engine.startSearch();
      expect(maxConcurrent, lessThanOrEqualTo(3));
      expect(engine.matchedCount, 5);
      // Manga 0 fell through to Priority B; others matched Priority A.
      expect(engine.rows[0].matchedSource?.id, 'src_b');
      expect(engine.rows[1].matchedSource?.id, 'src_a');

      engine.toggleSkip('old_2');
      expect(engine.matchedCount, 4);

      final store = BookmarkStore.inMemory(seed: bookmarksList);
      final bmProvider = BookmarkProvider(store: store);
      bmProvider.startListening();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final committed = await engine.commitAllMatched(bookmarks: bmProvider);
      expect(committed, 4);
      expect(engine.migratedCount, 4);
      expect(bmProvider.forKey('old_2'), isNotNull); // skipped stayed intact
      engine.dispose();
    });
  });

  group('Wave 2D Widget Smoke Tests', () {
    testWidgets('UnifiedFeedView renders empty state CTA cleanly',
        (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final controller = UnifiedFeedController(
        feedConfigStore: FeedConfigStore(prefs: prefs),
        savedSearchStore: SavedSearchStore(prefs: prefs),
        snapshotStore: _FakeSnapshotStore(const {}),
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: Scaffold(
            body: UnifiedFeedView(
              controller: controller,
              sources: [
                _FakeFeedSource(id: 's1', name: 'Sample Source'),
              ],
              onOpenRail: (_) {},
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Your reading feed'), findsOneWidget);
      expect(find.text('Add first feed'), findsOneWidget);
      expect(tester.takeException(), isNull);
      controller.dispose();
    });

    testWidgets('MigrationHubScreen shows stub badge for missing source',
        (tester) async {
      final store = BookmarkStore.inMemory(seed: [
        Bookmark(
          key: 'mihon_999:a',
          title: 'Missing Source Manga',
          sourceId: 'mihon_999',
          sourceKey: '/a',
        ),
      ]);
      final bmProvider = BookmarkProvider(store: store);
      bmProvider.startListening();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      final catalog = CatalogProvider();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<BookmarkProvider>.value(value: bmProvider),
            ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: const MigrationHubScreen(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Migrate library'), findsOneWidget);
      expect(find.text('Not installed'), findsOneWidget);
      expect(find.text('1 title'), findsOneWidget);
      // Bare back arrow guardrail: no circular GlassIconButton on Migrate library.
      expect(find.byType(GlassIconButton), findsNothing);
      expect(find.byIcon(Icons.arrow_back_rounded), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('HomeScreen opens Feed first and switches to Discover cleanly',
        (tester) async {
      final source = _FakeFeedSource(
        id: 's1',
        name: 'Sample Source',
        popularEntries: const [
          SourceEntry(
            sourceId: 's1',
            key: 'k1',
            title: 'Hero Manga',
            coverUrl: '',
          ),
        ],
      );
      final catalog = CatalogProvider(chapterSources: [source]);
      final bookmarks = BookmarkProvider(
        store: BookmarkStore.inMemory(seed: [
          Bookmark(
            key: 'fake_s1_k1',
            title: 'Continue Manga',
            sourceId: 's1',
            sourceKey: 'k1',
            lastChapterId: 'c1',
            lastChapterLabel: 'Ch. 1',
            page: 3,
            totalPages: 20,
            updatedAt: DateTime.now(),
          ),
        ]),
      );
      bookmarks.startListening();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      final updates = UpdatesProvider();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<CatalogProvider>.value(value: catalog),
            ChangeNotifierProvider<BookmarkProvider>.value(value: bookmarks),
            ChangeNotifierProvider<UpdatesProvider>.value(value: updates),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: const Scaffold(body: HomeScreen()),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 250));

      expect(find.byKey(const ValueKey('home_mode_feed')), findsOneWidget);
      expect(find.byKey(const ValueKey('home_mode_discover')), findsOneWidget);
      expect(find.byKey(const ValueKey('home_quick_search_button')), findsNothing);
      final pillFinder = find.byKey(const ValueKey('home_mode_active_pill'));
      final startX = tester.getTopLeft(pillFinder).dx;

      await tester.tap(find.byKey(const ValueKey('home_mode_discover')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      final midX = tester.getTopLeft(pillFinder).dx;
      expect(midX, greaterThan(startX));

      await tester.pump(const Duration(milliseconds: 350));
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.getTopLeft(pillFinder).dx, greaterThan(midX));
      // Active Discover capsule must fit strictly inside the track border + inset.
      final trackRect = tester.getRect(
        find.ancestor(
          of: pillFinder,
          matching: find.byType(Container),
        ).first,
      );
      final discoverPillRect = tester.getRect(pillFinder);
      expect(discoverPillRect.right, lessThanOrEqualTo(trackRect.right - 3.9));
      expect(discoverPillRect.left, greaterThan(trackRect.left));
      expect(find.byType(SearchScreen), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets(
        'FeedRailSection uses title scale, avoids Spacer truncation, and opens on title tap',
        (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      var seeAllTaps = 0;
      final rail = FeedRailState(
        config: const FeedEntryConfig(
          id: 'r1',
          sourceId: 's1',
          kind: FeedKind.latest,
          label: 'Latest',
        ),
        entries: const [
          SourceEntry(
            sourceId: 's1',
            key: 'k1',
            title: 'Manga One',
            coverUrl: '',
          ),
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.pureDark,
          home: Scaffold(
            body: FeedRailSection(
              rail: rail,
              sourceName: 'Weeb Central',
              source: _FakeFeedSource(id: 's1', name: 'Weeb Central'),
              bookmarks: null,
              onSeeAll: () => seeAllTaps++,
              onRetry: () {},
            ),
          ),
        ),
      );
      await tester.pump();

      final titleFinder = find.text('Weeb Central');
      expect(titleFinder, findsOneWidget);
      final titleWidget = tester.widget<Text>(titleFinder);
      expect(titleWidget.style?.fontSize, KomaText.sizeTitle);

      // Tapping the source title itself triggers onSeeAll (no small-button hunting).
      await tester.tap(titleFinder);
      await tester.pump();
      expect(seeAllTaps, 1);
    });

    testWidgets(
        'HomeSourceSwitcherPill exposes Home feeds inside unified sheet when onManageFeeds is provided',
        (tester) async {
      var manageFeedsTapped = false;
      final source = _FakeFeedSource(id: 's1', name: 'Weeb Central');
      final catalog = CatalogProvider(chapterSources: [source]);

      await tester.pumpWidget(
        ChangeNotifierProvider<CatalogProvider>.value(
          value: catalog,
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: Scaffold(
              body: Padding(
                padding: const EdgeInsets.all(20),
                child: HomeSourceSwitcherPill(
                  pinnedFeedCount: 2,
                  onManageFeeds: () => manageFeedsTapped = true,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('· 2 feeds'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('home_source_switcher_pill')));
      await tester.pumpAndSettle();

      expect(find.text('Sources & feeds'), findsOneWidget);
      final tileFinder =
          find.byKey(const ValueKey('source_sheet_manage_feeds_tile'));
      expect(tileFinder, findsOneWidget);
      await tester.tap(tileFinder);
      await tester.pumpAndSettle();
      expect(manageFeedsTapped, isTrue);
    });

    testWidgets('Download preferences live in SettingsScreen, not DownloadQueueScreen',
        (tester) async {
      final prefs = await SharedPreferences.getInstance();
      final downloadStore = DownloadStore(prefs: prefs);
      final downloads = DownloadService(
        store: downloadStore,
        root: Directory.systemTemp,
      );
      addTearDown(downloads.dispose);

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<DownloadService>.value(value: downloads),
            ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
            ChangeNotifierProvider<CatalogProvider>(
              create: (_) => CatalogProvider(),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: const DownloadQueueScreen(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.byKey(const ValueKey('download_wifi_only_toggle')), findsNothing);
      expect(find.byKey(const ValueKey('download_auto_ahead_slider')), findsNothing);
      expect(find.byKey(const ValueKey('download_grace_slots_slider')), findsNothing);
      expect(find.byKey(const ValueKey('download_queue_settings_button')), findsOneWidget);

      // Storage tab: no broom icon and empty state is vertically centered.
      await tester.tap(find.text('Storage'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.cleaning_services_rounded), findsNothing);
      expect(find.text('No downloaded chapters'), findsOneWidget);
      final tabViewBox = tester.getRect(find.byType(TabBarView));
      final emptyCenter = tester.getCenter(find.text('No downloaded chapters'));
      expect((emptyCenter.dy - tabViewBox.center.dy).abs(), lessThan(80));

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<DownloadService>.value(value: downloads),
            ChangeNotifierProvider<ThemeProvider>(create: (_) => ThemeProvider()),
            ChangeNotifierProvider<CatalogProvider>(
              create: (_) => CatalogProvider(),
            ),
            ChangeNotifierProvider<UpdatesProvider>(
              create: (_) => UpdatesProvider(),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('download_grace_slots_slider')),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.byKey(const ValueKey('download_wifi_only_toggle')), findsOneWidget);
      expect(find.byKey(const ValueKey('download_auto_ahead_slider')), findsOneWidget);
      expect(find.byKey(const ValueKey('download_grace_slots_slider')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('MassMigrationQueueScreen renders matched comparison row',
        (tester) async {
      final store = BookmarkStore.inMemory();
      final bmProvider = BookmarkProvider(store: store);
      final target = _FakeFeedSource(id: 'src_new', name: 'New Target');
      final bookmark = Bookmark(
        key: 'old:1',
        title: 'Chainsaw Man',
        sourceId: 'mihon_77',
        sourceKey: '/csm',
        chapterCount: 100,
      );
      final engine = MassMigrationEngine(
        bookmarks: [bookmark],
        originSourcesById: const {},
        orderedTargetSources: [target],
        searchFn: (entry, t) async => MigrationSearchResult(
          candidates: [
            MigrationCandidate(
              entry: SourceEntry(
                sourceId: t.id,
                key: '/new-csm',
                title: 'Chainsaw Man',
                coverUrl: '',
              ),
              tier: MatchTier.exactTitle,
              score: 1.0,
            ),
          ],
        ),
        chaptersFn: (_, _) async => [
          Chapter(id: 'c1', number: 1, title: 'Ch 1', pageCount: 20),
        ],
      );
      await engine.startSearch();

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<BookmarkProvider>.value(value: bmProvider),
            ChangeNotifierProvider<CatalogProvider>.value(
              value: CatalogProvider(),
            ),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: MassMigrationQueueScreen(
              bookmarks: [bookmark],
              orderedTargetSources: [target],
              engineOverride: engine,
            ),
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 200));

      expect(find.text('Exact match'), findsOneWidget);
      expect(find.text('Migrate matched (1)'), findsOneWidget);
      expect(tester.takeException(), isNull);
      engine.dispose();
    });
  });
}
