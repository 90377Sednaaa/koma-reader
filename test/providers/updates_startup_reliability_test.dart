import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/screens/updates/updates_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/muted_updates_store.dart';
import 'package:koma/services/notification_read_store.dart';
import 'package:koma/services/update_known_store.dart';
import 'package:koma/services/update_settings_store.dart';
import 'package:koma/services/update_sweep_cursor.dart';
import 'package:koma/services/updates_store.dart';
import 'package:koma/theme/app_theme.dart';

class _FakeFirestore extends BookmarkStore {
  _FakeFirestore(this.seeded);
  final List<Bookmark> seeded;

  @override
  Stream<List<Bookmark>> streamBookmarks() => Stream.value(seeded);
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _GatedSource extends ChapterSource {
  _GatedSource(this.id, this.gate);

  @override
  final String id;
  final Completer<void> gate;

  @override
  String get name => 'Gated $id';
  @override
  String get keyPrefix => 'gt';

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    await gate.future;
    return const [
      Chapter(id: 'c1', number: 1, title: 'Ch 1'),
      Chapter(id: 'c2', number: 2, title: 'Ch 2'),
    ];
  }

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
  @override
  Future<List<SourceEntry>> search(
    String q, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];
}

class _StubSource extends ChapterSource {
  _StubSource(this.id, this.chapterCounts);

  @override
  final String id;

  final Map<String, int> chapterCounts;

  @override
  String get name => 'Stub $id';

  @override
  String get keyPrefix => 'st';

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    final n = chapterCounts[entry.key] ?? 0;
    return [
      for (var i = 1; i <= n; i++)
        Chapter(id: '${entry.key}_c$i', number: i.toDouble(), title: 'Ch $i'),
    ];
  }

  @override
  Future<List<String>> pages(Chapter chapter) async => const [];

  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;

  @override
  Future<List<SourceEntry>> search(
    String q, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];
}

class _SlowReadStore extends NotificationReadStore {
  _SlowReadStore(this.gate);

  final Completer<void> gate;

  @override
  Future<void> load() => gate.future;
}

class _SeededUpdatesStore extends UpdatesStore {
  _SeededUpdatesStore({
    required this.seededUpdates,
    required this.seededLastCheck,
  });

  final Map<String, TitleUpdate> seededUpdates;
  final DateTime seededLastCheck;

  @override
  Map<String, TitleUpdate> get all => Map.unmodifiable(seededUpdates);

  @override
  DateTime? get lastCheck => seededLastCheck;

  @override
  Future<void> load() async {}

  @override
  Future<void> save(
    Map<String, TitleUpdate> updates, {
    DateTime? lastCheck,
  }) async {}
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'concurrent loadPersisted waits until _lastCheck and _updates are hydrated',
    () async {
      final gate = Completer<void>();
      final expectedCheck = DateTime(2026, 11, 28, 12, 0);
      final seededUpdate = TitleUpdate(
        key: 'stA',
        title: 'Alpha',
        coverUrl: '',
        malId: 0,
        sourceId: 'stub',
        sourceKey: 'A',
        newCount: 2,
        started: true,
        latestLabel: 'Ch. 10',
        latestIndex: 9,
        checkedAt: expectedCheck,
      );

      final provider = UpdatesProvider(
        readStore: _SlowReadStore(gate),
        knownStore: UpdateKnownStore(),
        sweepCursor: UpdateSweepCursor(),
        mutedStore: MutedUpdatesStore(),
        updatesStore: _SeededUpdatesStore(
          seededUpdates: {'stA': seededUpdate},
          seededLastCheck: expectedCheck,
        ),
      );

      // Start first loadPersisted; _updatesStore.load() finishes immediately
      // while _SlowReadStore is still pending in Future.wait.
      final first = provider.loadPersisted();
      await Future<void>.delayed(Duration.zero);

      // A second concurrent caller must NOT return early with lastCheck == null.
      var secondFinished = false;
      final second = provider.loadPersisted().then((_) {
        secondFinished = true;
      });
      await Future<void>.delayed(Duration.zero);

      expect(
        secondFinished,
        isFalse,
        reason: 'second loadPersisted returned before hydration completed',
      );

      gate.complete();
      await Future.wait([first, second]);

      expect(provider.lastCheck, expectedCheck);
      expect(provider.updates['stA']?.newCount, 2);
    },
  );

  test(
    'refresh does NOT stamp lastCheck when all bookmarks are skipped by Smart Update rules',
    () async {
      final settings = UpdateSettingsStore(
        interval: AutoUpdateInterval.every12Hours,
        skipNotStarted: true,
      );
      await settings.load();

      final provider = UpdatesProvider(
        knownStore: UpdateKnownStore(),
        updatesStore: InMemoryUpdatesStore(),
        sweepCursor: UpdateSweepCursor(),
        mutedStore: MutedUpdatesStore(),
        readStore: NotificationReadStore(),
        settingsStore: settings,
      );

      final notStartedBookmark = Bookmark(
        key: 'stA',
        title: 'Unread Series',
        sourceId: 'stub',
        sourceKey: 'A',
      );

      await provider.refresh(
        [notStartedBookmark],
        sources: [_StubSource('stub', {'A': 10})],
      );

      expect(
        provider.lastCheck,
        isNull,
        reason: 'skipping every title must not lock out future auto-checks',
      );
    },
  );

  test(
    'refresh does NOT stamp lastCheck when bookmarks belong to unwarmed mihon sources, and DOES stamp once live',
    () async {
      final settings = UpdateSettingsStore(
        interval: AutoUpdateInterval.every12Hours,
        skipNotStarted: false,
        skipWithUnread: false,
      );
      await settings.load();

      final provider = UpdatesProvider(
        knownStore: UpdateKnownStore(),
        updatesStore: InMemoryUpdatesStore(),
        sweepCursor: UpdateSweepCursor(),
        mutedStore: MutedUpdatesStore(),
        readStore: NotificationReadStore(),
        settingsStore: settings,
      );

      final extBookmark = Bookmark(
        key: 'mhn1A',
        title: 'Extension Manga',
        sourceId: 'mihon_12345',
        sourceKey: '/manga/1',
        lastChapterId: 'c1',
      );

      // Extension not yet registered in sources -> stale group returns []
      await provider.refresh(
        [extBookmark],
        sources: [_StubSource('source_alpha', const {})],
      );
      expect(
        provider.lastCheck,
        isNull,
        reason: 'unwarmed extension sources must not stamp lastCheck',
      );

      // Once extension registers and returns chapters, lastCheck IS stamped.
      await provider.refresh(
        [extBookmark],
        sources: [_StubSource('mihon_12345', {'/manga/1': 5})],
      );
      expect(provider.lastCheck, isNotNull);
      expect(provider.updateFor('mhn1A')?.latestIndex, 4);
    },
  );

  testWidgets(
    'UpdatesScreen triggers a due automatic check on open and displays Checking loading view',
    (tester) async {
      final gate = Completer<void>();
      final settings = UpdateSettingsStore();
      await settings.load();
      await settings.setInterval(AutoUpdateInterval.onLaunch);
      await settings.setSkipNotStarted(false);
      await settings.setSkipWithUnread(false);

      final updates = UpdatesProvider(
        knownStore: UpdateKnownStore(),
        updatesStore: InMemoryUpdatesStore(),
        sweepCursor: UpdateSweepCursor(),
        mutedStore: MutedUpdatesStore(),
        readStore: NotificationReadStore(),
        settingsStore: settings,
      );
      addTearDown(updates.dispose);

      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _FakeFirestore([
          Bookmark(
            key: 'gtA',
            title: 'Active Series',
            sourceId: 'gated',
            sourceKey: 'A',
            lastChapterId: 'c1',
          ),
        ]),
        localProgress: LocalProgressStore(),
      );
      bookmarks.startListening();
      addTearDown(bookmarks.dispose);

      final catalog = CatalogProvider(
        chapterSources: [_GatedSource('gated', gate)],
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: bookmarks),
            ChangeNotifierProvider.value(value: catalog),
            ChangeNotifierProvider.value(value: settings),
            ChangeNotifierProvider.value(value: updates),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: const UpdatesScreen(),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(updates.checking, isTrue);
      expect(find.text('Checking for updates'), findsOneWidget);

      gate.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(updates.checking, isFalse);
    },
  );

  testWidgets(
    'UpdatesScreen shows skipped-by-Smart-Update hint when empty sweep skipped titles',
    (tester) async {
      final settings = UpdateSettingsStore(
        interval: AutoUpdateInterval.never,
        skipNotStarted: true,
      );
      await settings.load();

      final updates = UpdatesProvider(
        knownStore: UpdateKnownStore(),
        updatesStore: InMemoryUpdatesStore(),
        sweepCursor: UpdateSweepCursor(),
        mutedStore: MutedUpdatesStore(),
        readStore: NotificationReadStore(),
        settingsStore: settings,
      );
      addTearDown(updates.dispose);

      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _FakeFirestore([
          Bookmark(
            key: 'stA',
            title: 'Unstarted Series',
            sourceId: 'stub',
            sourceKey: 'A',
          ),
        ]),
        localProgress: LocalProgressStore(),
      );
      bookmarks.startListening();
      addTearDown(bookmarks.dispose);

      final catalog = CatalogProvider(
        chapterSources: [_StubSource('stub', {'A': 5})],
      );

      // Simulate an automatic check where every title was skipped.
      await updates.refresh(
        [
          Bookmark(
            key: 'stA',
            title: 'Unstarted Series',
            sourceId: 'stub',
            sourceKey: 'A',
          ),
        ],
        sources: catalog.orderedSources,
      );

      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: bookmarks),
            ChangeNotifierProvider.value(value: catalog),
            ChangeNotifierProvider.value(value: settings),
            ChangeNotifierProvider.value(value: updates),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: const UpdatesScreen(),
          ),
        ),
      );
      await tester.pump();

      expect(
        find.textContaining('skipped by Smart Update rules'),
        findsOneWidget,
      );
    },
  );

  testWidgets(
    'UpdatesScreen does not re-trigger onLaunch sweep on subsequent opens in the same session',
    (tester) async {
      final gate = Completer<void>();
      final settings = UpdateSettingsStore();
      await settings.load();
      await settings.setInterval(AutoUpdateInterval.onLaunch);
      await settings.setSkipNotStarted(false);
      await settings.setSkipWithUnread(false);

      final updates = UpdatesProvider(
        knownStore: UpdateKnownStore(),
        updatesStore: InMemoryUpdatesStore(),
        sweepCursor: UpdateSweepCursor(),
        mutedStore: MutedUpdatesStore(),
        readStore: NotificationReadStore(),
        settingsStore: settings,
      );
      addTearDown(updates.dispose);

      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _FakeFirestore([
          Bookmark(
            key: 'gtA',
            title: 'Active Series',
            sourceId: 'gated',
            sourceKey: 'A',
            lastChapterId: 'c1',
          ),
        ]),
        localProgress: LocalProgressStore(),
      );
      bookmarks.startListening();
      addTearDown(bookmarks.dispose);

      final catalog = CatalogProvider(
        chapterSources: [_GatedSource('gated', gate)],
      );

      Widget buildApp(Widget home) => MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: bookmarks),
              ChangeNotifierProvider.value(value: catalog),
              ChangeNotifierProvider.value(value: settings),
              ChangeNotifierProvider.value(value: updates),
            ],
            child: MaterialApp(
              theme: AppTheme.pureDark,
              home: home,
            ),
          );

      // First open triggers the once-per-launch sweep.
      expect(updates.hasRunLaunchCheck, isFalse);
      await tester.pumpWidget(buildApp(const UpdatesScreen()));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(updates.checking, isTrue);

      gate.complete();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      expect(updates.checking, isFalse);
      expect(updates.hasRunLaunchCheck, isTrue);

      // Leave and re-open UpdatesScreen in the same session: should NOT sweep again.
      final gate2 = Completer<void>();
      final catalog2 = CatalogProvider(
        chapterSources: [_GatedSource('gated', gate2)],
      );
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: bookmarks),
            ChangeNotifierProvider.value(value: catalog2),
            ChangeNotifierProvider.value(value: settings),
            ChangeNotifierProvider.value(value: updates),
          ],
          child: MaterialApp(
            theme: AppTheme.pureDark,
            home: const UpdatesScreen(key: ValueKey('reopened')),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(updates.checking, isFalse);
    },
  );
}
