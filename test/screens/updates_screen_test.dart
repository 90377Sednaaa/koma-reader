import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/detail_args.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/theme_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/screens/profile/update_settings_screen.dart';
import 'package:koma/screens/updates/updates_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/notification_read_store.dart';
import 'package:koma/services/update_known_store.dart';
import 'package:koma/services/update_settings_store.dart';
import 'package:koma/services/update_sweep_cursor.dart';
import 'package:koma/widgets/koma_expressive_progress.dart';
import 'package:koma/services/updates_store.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:koma/widgets/glass/glass.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _MemRepo implements TrackerRepository {
  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async => null;
  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      const Stream.empty();
  @override
  Future<void> saveAccount(String uid, TrackerAccount account) async {}
  @override
  Future<void> deleteAccount(String uid, String trackerId) async {}
  @override
  Stream<List<TrackerMangaMapping>> watchMappings(String uid, String trackerId) =>
      const Stream.empty();
  @override
  Future<List<TrackerMangaMapping>> fetchMappings(String uid, String trackerId) async => [];
  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async {}
  @override
  Future<void> deleteMapping(String uid, String trackerId, int trackerMangaId) async {}
}

class _FakeSource extends ChapterSource {
  @override
  String get id => 'source_alpha';
  @override
  String get name => 'SourceAlpha';
  @override
  String get keyPrefix => 'wc';
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];
  @override
  Future<List<SourceEntry>> search(String query, {Map<String, dynamic> extraParams = const {}}) async => [];
  @override
  Future<SourceFeedPage> discover({int page = 1, SourceFeed feed = SourceFeed.latest, Map<String, dynamic> extraParams = const {}}) async =>
      const SourceFeedPage.empty();
  @override
  Future<List<Chapter>> chapters(SourceEntry e) async => [
        Chapter(id: 'c1', number: 1, title: 'Ch. 1'),
        Chapter(id: 'c2', number: 2, title: 'Ch. 2'),
      ];
  @override
  Future<List<String>> pages(Chapter c) async => ['https://example.com/p1.jpg'];
  @override
  Future<SourceEntry> details(SourceEntry e) async => e;
}

class _BlockingSource extends _FakeSource {
  final completer = Completer<List<Chapter>>();
  @override
  Future<List<Chapter>> chapters(SourceEntry e) => completer.future;
}

class FakeReadStore implements NotificationReadStore {
  FakeReadStore([Iterable<String>? seeded]) : keys = {...?seeded};
  final Set<String> keys;
  @override
  Future<void> load() async {}
  @override
  bool contains(String readKey) => keys.contains(readKey);
  @override
  bool isRead(String bookmarkKey, int latestIndex) =>
      contains(NotificationReadStore.key(bookmarkKey, latestIndex));
  @override
  Future<void> markRead(String readKey) async => keys.add(readKey);
  @override
  Future<void> unmarkRead(String readKey) async => keys.remove(readKey);
  @override
  Future<void> markAllRead(Iterable<String> readKeys) async => keys.addAll(readKeys);
}

class FakeKnownStore implements UpdateKnownStore {
  FakeKnownStore([Map<String, int>? seeded]) : map = {...?seeded};
  final Map<String, int> map;
  @override
  Future<void> load() async {}
  @override
  int? get(String bookmarkKey) => map[bookmarkKey];
  @override
  Future<void> put(String bookmarkKey, int latestIndex) async => map[bookmarkKey] = latestIndex;
  @override
  Future<void> putAll(Map<String, int> values) async => map.addAll(values);
  @override
  Future<void> rekey(Map<String, String> keyMap) async {
    for (final entry in keyMap.entries) {
      final value = map.remove(entry.key);
      if (value != null) map.putIfAbsent(entry.value, () => value);
    }
  }
}

Widget _wrap(Widget child, {
  required UpdatesProvider updates,
  required BookmarkProvider bookmarks,
  required CatalogProvider catalog,
  required TrackerProvider tracker,
}) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: updates),
      ChangeNotifierProvider.value(value: bookmarks),
      ChangeNotifierProvider.value(value: catalog),
      ChangeNotifierProvider.value(value: tracker),
    ],
    child: MaterialApp(
      routes: {
        '/detail': (context) => const Scaffold(body: Text('Detail Mock')),
      },
      home: child,
    ),
  );
}

void main() {
  Future<void> settleFrames(WidgetTester tester) async {
    for (var i = 0; i < 10; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
  }

  testWidgets('UpdatesScreen renders date-grouped Mihon rows, last-updated header, and mark-all-read with undo', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    final catalog = CatalogProvider(chapterSources: [_FakeSource()]);
    final tracker = TrackerProvider(
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(),
      uid: 'u',
    );

    final readStore = FakeReadStore();
    final knownStore = FakeKnownStore();
    final updatesStore = InMemoryUpdatesStore();

    final now = DateTime.now();
    final update = TitleUpdate(
      key: 'wc1',
      title: 'Solo Leveling',
      coverUrl: '',
      malId: 0,
      sourceId: 'source_alpha',
      sourceKey: 'solo-leveling',
      newCount: 2,
      started: false,
      latestLabel: 'Ch. 100',
      latestIndex: 99,
      checkedAt: now.subtract(const Duration(minutes: 15)),
      chapters: [
        ChapterUpdateEntry(
          chapterId: 'ch-100',
          label: 'Chapter 100',
          chapterNumber: 100,
          chapterIndex: 99,
          detectedAt: now.subtract(const Duration(minutes: 15)),
        ),
        ChapterUpdateEntry(
          chapterId: 'ch-99',
          label: 'Chapter 99',
          chapterNumber: 99,
          chapterIndex: 98,
          detectedAt: now.subtract(const Duration(days: 1)),
        ),
      ],
    );
    await updatesStore.save(
      {'wc1': update},
      lastCheck: now.subtract(const Duration(minutes: 15)),
    );

    final updates = UpdatesProvider(
      readStore: readStore,
      knownStore: knownStore,
      sweepCursor: UpdateSweepCursor(),
      updatesStore: updatesStore,
    );
    await updates.loadPersisted();

    await tester.pumpWidget(_wrap(
      const UpdatesScreen(),
      updates: updates,
      bookmarks: bookmarks,
      catalog: catalog,
      tracker: tracker,
    ));
    await settleFrames(tester);

    // Top bar actions and Mihon-style last-updated + date headers
    final markAllBtn = find.byIcon(Icons.done_all_rounded);
    expect(markAllBtn, findsOneWidget);
    expect(find.byKey(const ValueKey('updates_last_updated_label')), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.text('Chapter 100'), findsOneWidget);
    expect(find.text('Chapter 99'), findsOneWidget);

    // No rounded ClipRRect box around Dismissible (prevents swipe black corners)
    expect(
      find.ancestor(
        of: find.byType(Dismissible).first,
        matching: find.byType(ClipRRect),
      ),
      findsNothing,
    );

    // Tapping mark all read button dismisses all and shows SnackBar
    await tester.tap(markAllBtn);
    await settleFrames(tester);

    expect(find.text('Marked all as read'), findsOneWidget);
    expect(find.text('Undo'), findsOneWidget);
    expect(updates.all.isEmpty, isTrue);

    final undoFinder = find.text('Undo');
    expect(undoFinder, findsOneWidget);

    // Tapping Undo restores both chapter rows and dismisses the SnackBar immediately
    await tester.tap(find.text('Undo'));
    await tester.pump(const Duration(milliseconds: 350));
    await settleFrames(tester);

    expect(find.text('Marked as read'), findsNothing);
    expect(find.text('Chapter 100'), findsOneWidget);
    expect(find.text('Chapter 99'), findsOneWidget);
    expect(updates.all.isNotEmpty, isTrue);
  });

  testWidgets('tapping an update row opens without clearing the update; only swipe or completion clears it',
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
    final catalog = CatalogProvider(chapterSources: [_FakeSource()]);
    final tracker = TrackerProvider(
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(),
      uid: 'u',
    );

    final readStore = FakeReadStore();
    final knownStore = FakeKnownStore();
    final updatesStore = InMemoryUpdatesStore();

    final now = DateTime.now();
    final update = TitleUpdate(
      key: 'wc1',
      title: 'Solo Leveling',
      coverUrl: '',
      malId: 0,
      sourceId: 'source_alpha',
      sourceKey: 'solo-leveling',
      newCount: 2,
      started: true,
      latestLabel: 'Ch. 100',
      latestIndex: 99,
      checkedAt: now.subtract(const Duration(minutes: 15)),
      chapters: [
        ChapterUpdateEntry(
          chapterId: 'c2',
          label: 'Chapter 100',
          chapterNumber: 100,
          chapterIndex: 99,
          detectedAt: now.subtract(const Duration(minutes: 15)),
        ),
        ChapterUpdateEntry(
          chapterId: 'c1',
          label: 'Chapter 99',
          chapterNumber: 99,
          chapterIndex: 98,
          detectedAt: now.subtract(const Duration(minutes: 16)),
        ),
      ],
    );
    await updatesStore.save({'wc1': update});

    final updates = UpdatesProvider(
      readStore: readStore,
      knownStore: knownStore,
      sweepCursor: UpdateSweepCursor(),
      updatesStore: updatesStore,
    );
    await updates.loadPersisted();

    await tester.pumpWidget(_wrap(
      const UpdatesScreen(),
      updates: updates,
      bookmarks: bookmarks,
      catalog: catalog,
      tracker: tracker,
    ));
    await settleFrames(tester);

    // Opening the Updates screen immediately clears the tab badge while keeping rows intact.
    expect(updates.unseenBadgeCount, 0);
    expect(updates.chapterItems.length, 2);

    // Tapping cover opens detail route WITHOUT clearing the update.
    await tester.tap(
      find.byKey(ValueKey('update_cover_${updates.chapterItems.first.dismissKey}')),
    );
    await settleFrames(tester);
    expect(find.text('Detail Mock'), findsOneWidget);
    expect(updates.isRead(update), isFalse);
    expect(updates.chapterItems.length, 2);

    // Return to Updates screen.
    tester.state<NavigatorState>(find.byType(Navigator)).pop();
    await settleFrames(tester);

    // Swiping a single chapter clears only that chapter, leaving the sibling visible.
    await tester.drag(find.text('Chapter 100'), const Offset(-600, 0));
    await tester.pump(const Duration(milliseconds: 350));
    await settleFrames(tester);
    expect(updates.chapterItems.length, 1);
    expect(updates.chapterItems.first.chapterId, 'c1');
    expect(find.text('Chapter 99'), findsOneWidget);

    // Finishing the remaining chapter from start to finish auto-clears it too.
    await updates.clearCompletedChapter('wc1', 'c1');
    await settleFrames(tester);
    expect(updates.chapterItems, isEmpty);
    expect(updates.totalNew, 0);
    expect(knownStore.get('wc1'), 99);
  });

  testWidgets('Dismissing an update card displays SnackBar with visible action and vanishes on undo', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    final catalog = CatalogProvider(chapterSources: [_FakeSource()]);
    final tracker = TrackerProvider(
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(),
      uid: 'u',
    );

    final readStore = FakeReadStore();
    final knownStore = FakeKnownStore();
    final updatesStore = InMemoryUpdatesStore();

    final update = TitleUpdate(
      key: 'wc1',
      title: 'Solo Leveling',
      coverUrl: '',
      malId: 0,
      sourceId: 'source_alpha',
      sourceKey: 'solo-leveling',
      newCount: 2,
      started: false,
      latestLabel: 'Ch. 100',
      latestIndex: 99,
      checkedAt: DateTime.now().subtract(const Duration(minutes: 15)),
    );
    await updatesStore.save({'wc1': update});

    final updates = UpdatesProvider(
      readStore: readStore,
      knownStore: knownStore,
      sweepCursor: UpdateSweepCursor(),
      updatesStore: updatesStore,
    );
    await updates.loadPersisted();

    await tester.pumpWidget(_wrap(
      const UpdatesScreen(),
      updates: updates,
      bookmarks: bookmarks,
      catalog: catalog,
      tracker: tracker,
    ));
    await settleFrames(tester);

    // Swipe card to dismiss
    await tester.drag(find.text('Solo Leveling'), const Offset(-600, 0));
    await tester.pump(const Duration(milliseconds: 350));
    await settleFrames(tester);

    expect(find.text('Marked as read'), findsOneWidget);
    // The affected title is named on the muted subtitle line (the card itself
    // is already gone), not baked into the headline.
    expect(find.text('Solo Leveling'), findsOneWidget);
    final undoFinder = find.text('Undo');
    expect(undoFinder, findsOneWidget);
    expect(updates.all.isEmpty, isTrue);

    // Tapping Undo restores it and dismisses the SnackBar
    await tester.tap(undoFinder);
    await tester.pump(const Duration(milliseconds: 350));
    await settleFrames(tester);

    expect(find.text('Marked as read'), findsNothing);
    expect(find.textContaining('Solo Leveling'), findsOneWidget);
    expect(updates.all.isNotEmpty, isTrue);
  });

  testWidgets('Rapid multiple dismissals clear previous SnackBar without stacking', (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    SharedPreferences.setMockInitialValues({});
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    final catalog = CatalogProvider(chapterSources: [_FakeSource()]);
    final tracker = TrackerProvider(
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(),
      uid: 'u',
    );

    final readStore = FakeReadStore();
    final knownStore = FakeKnownStore();
    final updatesStore = InMemoryUpdatesStore();

    final update1 = TitleUpdate(
      key: 'wc1',
      title: 'Solo Leveling',
      coverUrl: '',
      malId: 0,
      sourceId: 'source_alpha',
      sourceKey: 'solo-leveling',
      newCount: 2,
      started: false,
      latestLabel: 'Ch. 100',
      latestIndex: 99,
      checkedAt: DateTime.now().subtract(const Duration(minutes: 15)),
    );
    final update2 = TitleUpdate(
      key: 'wc2',
      title: 'Omniscient Reader',
      coverUrl: '',
      malId: 0,
      sourceId: 'source_alpha',
      sourceKey: 'omniscient-reader',
      newCount: 1,
      started: false,
      latestLabel: 'Ch. 200',
      latestIndex: 199,
      checkedAt: DateTime.now().subtract(const Duration(minutes: 10)),
    );
    await updatesStore.save({'wc1': update1, 'wc2': update2});

    final updates = UpdatesProvider(
      readStore: readStore,
      knownStore: knownStore,
      sweepCursor: UpdateSweepCursor(),
      updatesStore: updatesStore,
    );
    await updates.loadPersisted();

    await tester.pumpWidget(_wrap(
      const UpdatesScreen(),
      updates: updates,
      bookmarks: bookmarks,
      catalog: catalog,
      tracker: tracker,
    ));
    await settleFrames(tester);

    // Dismiss first update
    await tester.drag(find.text('Solo Leveling'), const Offset(-600, 0));
    await tester.pump(const Duration(milliseconds: 350));
    await settleFrames(tester);
    expect(find.text('Marked as read'), findsOneWidget);
    expect(find.text('Solo Leveling'), findsOneWidget);

    // Dismiss second update immediately
    await tester.drag(find.text('Omniscient Reader'), const Offset(-600, 0));
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }

    expect(find.text('Marked as read'), findsOneWidget);
    expect(find.text('Omniscient Reader'), findsOneWidget);
    expect(find.text('Solo Leveling'), findsNothing);
  });

  testWidgets('Pull to refresh on empty state triggers refresh without error', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    final catalog = CatalogProvider(chapterSources: [_FakeSource()]);
    final tracker = TrackerProvider(
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(),
      uid: 'u',
    );

    final readStore = NotificationReadStore();
    final knownStore = UpdateKnownStore();
    final updatesStore = InMemoryUpdatesStore();

    final updates = UpdatesProvider(
      readStore: readStore,
      knownStore: knownStore,
      sweepCursor: UpdateSweepCursor(),
      updatesStore: updatesStore,
    );
    await updates.loadPersisted();

    await tester.pumpWidget(_wrap(
      const UpdatesScreen(),
      updates: updates,
      bookmarks: bookmarks,
      catalog: catalog,
      tracker: tracker,
    ));
    await settleFrames(tester);

    expect(find.text('No tracked titles yet'), findsOneWidget);

    // Pull down to trigger RefreshIndicator on the empty state
    await tester.fling(find.text('No tracked titles yet'), const Offset(0, 300), 1000);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await settleFrames(tester);

    expect(find.byType(RefreshIndicator), findsOneWidget);
  });

  testWidgets('UpdatesScreen renders the mascot and a determinate progress bar during a check', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    final catalog = CatalogProvider(chapterSources: [_FakeSource()]);
    final tracker = TrackerProvider(
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(),
      uid: 'u',
    );

    final readStore = NotificationReadStore();
    final knownStore = UpdateKnownStore();
    final updatesStore = InMemoryUpdatesStore();

    final updates = UpdatesProvider(
      readStore: readStore,
      knownStore: knownStore,
      sweepCursor: UpdateSweepCursor(),
      updatesStore: updatesStore,
    );
    await updates.loadPersisted();

    final blocker = _BlockingSource();

    // Trigger an async check that blocks until we complete it
    unawaited(updates.refresh([
      Bookmark(key: 'wc:1', title: 'T1', sourceId: 'source_alpha', sourceKey: '1'),
    ], sources: [blocker], force: true));

    await tester.pumpWidget(_wrap(
      const UpdatesScreen(),
      updates: updates,
      bookmarks: bookmarks,
      catalog: catalog,
      tracker: tracker,
    ));
    await tester.pump();

    // Mascot, headline, live count, and a determinate bar once the batch
    // size is known.
    expect(find.byKey(const Key('updates_checking_mascot')), findsOneWidget);
    expect(find.text('Checking for updates'), findsOneWidget);
    expect(find.text('0 of 1 titles'), findsOneWidget);
    final bar = tester.widget<KomaLinearProgressIndicator>(
      find.byKey(const Key('updates_progress_bar')),
    );
    expect(bar.value, 0.0);

    // The slim banner is for screens that already have rows.
    expect(find.byKey(const Key('updates_progress_banner')), findsNothing);

    // Verify top pill is NOT present (no KomaGlassCard)
    expect(find.byType(KomaGlassCard), findsNothing);

    // Complete the blocked chapters call
    blocker.completer.complete([]);
    await settleFrames(tester);
  });

  testWidgets('shows a slim progress banner while checking over existing rows',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    final catalog = CatalogProvider(chapterSources: [_FakeSource()]);
    final tracker = TrackerProvider(
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(),
      uid: 'u',
    );

    final updatesStore = InMemoryUpdatesStore({
      'wc1': TitleUpdate(
        key: 'wc1',
        title: 'Solo Leveling',
        coverUrl: '',
        malId: 0,
        sourceId: 'source_alpha',
        sourceKey: 'solo-leveling',
        newCount: 2,
        started: true,
        latestLabel: 'Ch. 100',
        latestIndex: 99,
        checkedAt: DateTime.now(),
      ),
    });
    final updates = UpdatesProvider(
      readStore: NotificationReadStore(),
      knownStore: UpdateKnownStore(),
      sweepCursor: UpdateSweepCursor(),
      updatesStore: updatesStore,
    );
    await updates.loadPersisted();

    final blocker = _BlockingSource();
    unawaited(updates.refresh([
      Bookmark(
        key: 'wc1',
        title: 'Solo Leveling',
        sourceId: 'source_alpha',
        sourceKey: 'solo-leveling',
      ),
    ], sources: [blocker], force: true));

    await tester.pumpWidget(_wrap(
      const UpdatesScreen(),
      updates: updates,
      bookmarks: bookmarks,
      catalog: catalog,
      tracker: tracker,
    ));
    await tester.pump();

    expect(find.text('Solo Leveling'), findsOneWidget);
    expect(find.byKey(const Key('updates_progress_banner')), findsOneWidget);
    expect(find.text('Checking 0 of 1 titles'), findsOneWidget);
    expect(find.byKey(const Key('updates_checking_mascot')), findsNothing);

    blocker.completer.complete([]);
    await settleFrames(tester);

    expect(find.byKey(const Key('updates_progress_banner')), findsNothing);
  });

  testWidgets(
      'UpdateSettingsScreen updates interval, Smart Update toggles, and category exclusions',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final store = UpdateSettingsStore();
    await store.load();

    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await bookmarks.toggleEntry(
      key: 'wc1',
      sourceId: 'source_alpha',
      sourceKey: 'solo',
      title: 'Solo',
      coverUrl: '',
    );
    await bookmarks.setCategories(key: 'wc1', categories: ['Reading', 'On Hold']);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: store),
        ],
        child: MaterialApp(
          home: UpdateSettingsScreen(settingsStore: store),
        ),
      ),
    );
    await settleFrames(tester);

    expect(find.text('Manual refresh only (Never)'), findsOneWidget);
    expect(find.text('Skip titles with unread chapters'), findsOneWidget);

    await tester.tap(find.text('Automatic updates'));
    await settleFrames(tester);
    await tester.tap(find.text('Every 12 hours'));
    await settleFrames(tester);
    expect(store.interval, AutoUpdateInterval.every12Hours);

    await tester.ensureVisible(find.text('Skip titles with unread chapters'));
    await settleFrames(tester);
    await tester.tap(find.text('Skip titles with unread chapters'));
    await settleFrames(tester);
    expect(store.skipWithUnread, isFalse);

    await tester.drag(find.byType(ListView), const Offset(0, -350));
    await settleFrames(tester);
    expect(find.text('On Hold'), findsOneWidget);
    await tester.tap(find.text('On Hold'));
    await settleFrames(tester);
    expect(store.excludedCategories, contains('On Hold'));
  });

  testWidgets(
      'DetailScreen pull-to-refresh force-checks chapters and updates UpdatesProvider even when On Hold',
      (tester) async {
    tester.view.physicalSize = const Size(800, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    SharedPreferences.setMockInitialValues({});

    var chapterCount = 2;
    final dynamicSource = _DynamicChapterSource(() => chapterCount);
    final catalog = CatalogProvider(chapterSources: [dynamicSource]);
    final bookmarks = BookmarkProvider(
      uid: 'u',
      store: _FakeFirestore(),
      localProgress: LocalProgressStore(),
    );
    await bookmarks.ensureLocalProgressLoaded();
    final bookmarkKey = Bookmark.keyFor(
      prefix: dynamicSource.keyPrefix,
      key: 'solo',
    );
    await bookmarks.toggleEntry(
      key: bookmarkKey,
      sourceId: 'source_alpha',
      sourceKey: 'solo',
      title: 'Solo',
      coverUrl: '',
    );
    await bookmarks.setStatus(key: bookmarkKey, status: 'onHold');

    final known = FakeKnownStore({bookmarkKey: 1});
    final settings = UpdateSettingsStore(skipOnHold: true);
    final updates = UpdatesProvider(
      readStore: NotificationReadStore(),
      knownStore: known,
      sweepCursor: UpdateSweepCursor(),
      updatesStore: InMemoryUpdatesStore(),
      settingsStore: settings,
    );
    await updates.loadPersisted();

    final tracker = TrackerProvider(
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(),
      uid: 'u',
    );

    const entry = SourceEntry(
      sourceId: 'source_alpha',
      key: 'solo',
      title: 'Solo',
      coverUrl: '',
    );

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider.value(value: updates),
          ChangeNotifierProvider.value(value: bookmarks),
          ChangeNotifierProvider.value(value: catalog),
          ChangeNotifierProvider.value(value: tracker),
          ChangeNotifierProvider(create: (_) => ThemeProvider()),
        ],
        child: MaterialApp(
          home: Navigator(
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              settings: const RouteSettings(
                name: '/detail',
                arguments: DetailArgs(entry: entry),
              ),
              builder: (_) => const MangaDetailScreen(),
            ),
          ),
        ),
      ),
    );
    await settleFrames(tester);
    expect(dynamicSource.calls, 1);
    expect(updates.newCountFor(bookmarkKey), 0);

    // Publish 2 new chapters and pull down to force-refresh despite On Hold.
    chapterCount = 4;
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 500));
    await settleFrames(tester);

    expect(dynamicSource.calls, 2);
    expect(updates.newCountFor(bookmarkKey), 2);
  });

  testWidgets(
      'UpdatesScreen hides mark-all-read when only muted titles remain and preserves muted rows on mark-all-read',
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
    final catalog = CatalogProvider(chapterSources: [_FakeSource()]);
    final tracker = TrackerProvider(
      repository: _MemRepo(),
      tokenStore: TrackerTokenStore(),
      uid: 'u',
    );

    final updatesStore = InMemoryUpdatesStore({
      'wc1': TitleUpdate(
        key: 'wc1',
        title: 'Muted Title',
        coverUrl: '',
        malId: 0,
        sourceId: 'source_alpha',
        sourceKey: 'muted-title',
        newCount: 1,
        started: true,
        latestLabel: 'Ch. 10',
        latestIndex: 9,
        checkedAt: DateTime.now(),
      ),
      'wc2': TitleUpdate(
        key: 'wc2',
        title: 'Active Title',
        coverUrl: '',
        malId: 0,
        sourceId: 'source_alpha',
        sourceKey: 'active-title',
        newCount: 2,
        started: true,
        latestLabel: 'Ch. 20',
        latestIndex: 19,
        checkedAt: DateTime.now(),
      ),
    });

    final updates = UpdatesProvider(
      readStore: FakeReadStore(),
      knownStore: FakeKnownStore(),
      sweepCursor: UpdateSweepCursor(),
      updatesStore: updatesStore,
    );
    await updates.loadPersisted();
    updates.setMuted('wc1', true);

    await tester.pumpWidget(_wrap(
      const UpdatesScreen(),
      updates: updates,
      bookmarks: bookmarks,
      catalog: catalog,
      tracker: tracker,
    ));
    await settleFrames(tester);

    // Calendar (Upcoming releases) appears before Update settings in the header.
    final calendarBtn = find.byKey(const ValueKey('updates_upcoming_button'));
    final settingsBtn = find.byKey(const ValueKey('updates_settings_button'));
    expect(calendarBtn, findsOneWidget);
    expect(settingsBtn, findsOneWidget);
    expect(
      tester.getTopLeft(calendarBtn).dx,
      lessThan(tester.getTopLeft(settingsBtn).dx),
    );

    // One unmuted unread title exists -> mark-all-read button is visible.
    final markAllBtn = find.byIcon(Icons.done_all_rounded);
    expect(markAllBtn, findsOneWidget);

    await tester.tap(markAllBtn);
    await settleFrames(tester);

    // Unmuted title is cleared, muted title remains visible so it can be
    // unmuted, and the mark-all-read action disappears.
    expect(find.text('Active Title'), findsNothing);
    expect(find.text('Muted Title'), findsOneWidget);
    expect(find.byIcon(Icons.done_all_rounded), findsNothing);
  });
}

class _DynamicChapterSource extends ChapterSource {
  _DynamicChapterSource(this._countFn);
  final int Function() _countFn;
  int calls = 0;

  @override
  String get id => 'source_alpha';
  @override
  String get name => 'SourceAlpha';
  @override
  String get keyPrefix => 'wc';

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    calls++;
    final n = _countFn();
    return [
      for (var i = 1; i <= n; i++)
        Chapter(id: 'c$i', number: i.toDouble(), title: 'Ch. $i'),
    ];
  }

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.trending,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];
}
