import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/local_source.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:koma/services/mihon/mihon_source_adapter.dart';
import 'package:koma/services/muted_updates_store.dart';
import 'package:koma/services/notification_read_store.dart';
import 'package:koma/services/update_known_store.dart';
import 'package:koma/services/update_settings_store.dart';
import 'package:koma/services/update_sweep_cursor.dart';
import 'package:koma/services/updates_store.dart';

import 'package:shared_preferences/shared_preferences.dart';

class _FakeSource extends ChapterSource {
  _FakeSource(this.id);
  @override
  final String id;
  @override
  String get name => id;
  @override
  String get keyPrefix => '$id:';

  int chaptersCallCount = 0;
  final List<String> checkedKeys = [];

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    chaptersCallCount++;
    checkedKeys.add(entry.key);
    return [
      Chapter(id: 'ch-1', number: 1, title: 'Ch. 1'),
      Chapter(id: 'ch-2', number: 2, title: 'Ch. 2'),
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
      const SourceFeedPage(entries: [], hasMore: false);
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const [];
}

class _CountingUpdatesStore extends InMemoryUpdatesStore {
  int saveCount = 0;
  @override
  Future<void> save(Map<String, TitleUpdate> updates, {DateTime? lastCheck}) async {
    saveCount++;
    return super.save(updates, lastCheck: lastCheck);
  }
}

class _SlowReadStore extends NotificationReadStore {
  @override
  Future<void> load() async {
    await Future<void>.delayed(const Duration(milliseconds: 60));
  }
}

class _SlowKnownStore extends UpdateKnownStore {
  @override
  Future<void> load() async {
    await Future<void>.delayed(const Duration(milliseconds: 60));
  }
}

class _SlowMutedStore extends MutedUpdatesStore {
  @override
  Future<void> load() async {
    await Future<void>.delayed(const Duration(milliseconds: 60));
  }
}

class _SlowCursor extends UpdateSweepCursor {
  @override
  Future<void> load() async {
    await Future<void>.delayed(const Duration(milliseconds: 60));
  }
}

class _SlowUpdatesStore extends InMemoryUpdatesStore {
  @override
  Future<void> load() async {
    await Future<void>.delayed(const Duration(milliseconds: 60));
  }
}

class _CountingKnownStore extends UpdateKnownStore {
  int putCalls = 0;
  int putAllCalls = 0;

  @override
  Future<void> put(String bookmarkKey, int latestIndex) {
    putCalls++;
    return super.put(bookmarkKey, latestIndex);
  }

  @override
  Future<void> putAll(Map<String, int> values) {
    putAllCalls++;
    return super.putAll(values);
  }
}

class _HungSource extends _FakeSource {
  _HungSource(super.id);

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) {
    chaptersCallCount++;
    return Completer<List<Chapter>>().future;
  }
}

class _ConcurrencyProbeSource extends _FakeSource {
  _ConcurrencyProbeSource(super.id, {this.concurrency = 1});

  final int concurrency;
  int inFlight = 0;
  int maxInFlight = 0;

  @override
  int get updateConcurrency => concurrency;

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    inFlight++;
    if (inFlight > maxInFlight) maxInFlight = inFlight;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    inFlight--;
    return super.chapters(entry);
  }
}

class _FailingSource extends _FakeSource {
  _FailingSource() : super('source_alpha');

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    throw Exception('network down');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });
  test('isEligibleForUpdate filters out completed and dropped titles', () {
    final provider = UpdatesProvider(
      readStore: NotificationReadStore(),
      knownStore: UpdateKnownStore(),
      sweepCursor: UpdateSweepCursor(),
      updatesStore: InMemoryUpdatesStore(),
    );

    final activeBookmark = Bookmark(
      key: 'wc:active',
      title: 'Active Title',
      sourceId: 'source_alpha',
      sourceKey: 'active',
      status: 'reading',
    );
    final completedBookmark = Bookmark(
      key: 'wc:completed',
      title: 'Completed Title',
      sourceId: 'source_alpha',
      sourceKey: 'completed',
      status: 'completed',
    );
    final droppedBookmark = Bookmark(
      key: 'wc:dropped',
      title: 'Dropped Title',
      sourceId: 'source_alpha',
      sourceKey: 'dropped',
      status: 'dropped',
    );

    expect(provider.isEligibleForUpdate(activeBookmark), isTrue);
    expect(provider.isEligibleForUpdate(completedBookmark), isFalse);
    expect(provider.isEligibleForUpdate(droppedBookmark), isFalse);
  });

  test('isEligibleForUpdate filters out titles with finished metadata status', () async {
    final provider = UpdatesProvider(
      readStore: NotificationReadStore(),
      knownStore: UpdateKnownStore(),
      sweepCursor: UpdateSweepCursor(),
      updatesStore: InMemoryUpdatesStore(),
    );

    // Seed metadata in MangaMetadataService cache
    await MangaMetadataService.instance.updateCached(
      const SourceEntry(
        sourceId: 'source_alpha',
        key: 'finished-series',
        title: 'Finished Series',
        status: 'Finished',
        authors: ['Author'],
        coverUrl: '',
      ),
    );

    final finishedBookmark = Bookmark(
      key: 'wc:finished-series',
      title: 'Finished Series',
      sourceId: 'source_alpha',
      sourceKey: 'finished-series',
      status: '',
    );

    expect(provider.isEligibleForUpdate(finishedBookmark), isFalse);
  });

  test('scrapers stay serial, local source allows parallel checks', () {
    expect(_FakeSource('source_a').updateConcurrency, 1);
    expect(_FakeSource('source_b').updateConcurrency, 1);
    expect(LocalSource().updateConcurrency, 4);
  });

  test('automatic refresh bounds batch to 12 active + 25 tail items and saves disk once', () async {
    final countingStore = _CountingUpdatesStore();
    final cursor = UpdateSweepCursor();
    final source = _FakeSource('source_alpha');

    final provider = UpdatesProvider(
      readStore: NotificationReadStore(),
      knownStore: UpdateKnownStore(),
      sweepCursor: cursor,
      updatesStore: countingStore,
    );
    await provider.loadPersisted();

    // Create 100 bookmarks
    final bookmarks = List.generate(100, (i) => Bookmark(
      key: 'wc:title-$i',
      title: 'Title $i',
      sourceId: 'source_alpha',
      sourceKey: 'title-$i',
    ));

    // Automatic sweep (force: false): bounded to 12 active + 25 tail = 37
    await provider.refresh(bookmarks, sources: [source], force: false);

    expect(source.chaptersCallCount, 37);
    expect(provider.checkedCount, 37);
    expect(provider.totalBatchCount, 37);

    // Cursor should have advanced by 25 tail items
    expect(cursor.offset, 25);

    // Disk save should be batched (not 37 times)
    expect(countingStore.saveCount, lessThanOrEqualTo(2));
  });

  test('manual forced refresh checks all eligible titles instead of capping at 37', () async {
    final cursor = UpdateSweepCursor();
    final source = _FakeSource('source_alpha');

    final provider = UpdatesProvider(
      readStore: NotificationReadStore(),
      knownStore: UpdateKnownStore(),
      sweepCursor: cursor,
      updatesStore: InMemoryUpdatesStore(),
    );
    await provider.loadPersisted();

    final bookmarks = List.generate(53, (i) => Bookmark(
      key: 'wc:title-$i',
      title: 'Title $i',
      sourceId: 'source_alpha',
      sourceKey: 'title-$i',
    ));

    await provider.refresh(bookmarks, sources: [source], force: true);

    expect(source.chaptersCallCount, 53);
    expect(provider.checkedCount, 53);
    expect(provider.totalBatchCount, 53);
  });

  test('consecutive automatic refreshes rotate the tail cursor correctly', () async {
    final cursor = UpdateSweepCursor();
    final source = _FakeSource('source_alpha');

    final provider = UpdatesProvider(
      readStore: NotificationReadStore(),
      knownStore: UpdateKnownStore(),
      sweepCursor: cursor,
      updatesStore: InMemoryUpdatesStore(),
    );
    await provider.loadPersisted();

    // 50 bookmarks: 12 active, 38 tail
    final bookmarks = List.generate(50, (i) => Bookmark(
      key: 'wc:manga-$i',
      title: 'Manga $i',
      sourceId: 'source_alpha',
      sourceKey: 'manga-$i',
    ));

    // First automatic refresh: active (0..11) + tail batch 25 (12..36)
    await provider.refresh(bookmarks, sources: [source], force: false);
    expect(cursor.offset, 25);

    source.checkedKeys.clear();

    // Second automatic refresh: active (0..11) + next 25 tail items (wrap around 38 items: (25 + 25) % 38 = 12)
    await provider.refresh(bookmarks, sources: [source], force: false);
    expect(cursor.offset, (25 + 25) % 38);
    // Should have checked remaining tail items (37..49) and wrapped around to (12..)
    expect(source.checkedKeys.contains('manga-37'), isTrue);
  });

  test('loadPersisted reads every store in parallel', () async {
    final provider = UpdatesProvider(
      readStore: _SlowReadStore(),
      knownStore: _SlowKnownStore(),
      mutedStore: _SlowMutedStore(),
      sweepCursor: _SlowCursor(),
      updatesStore: _SlowUpdatesStore(),
    );

    final watch = Stopwatch()..start();
    await provider.loadPersisted();
    watch.stop();

    // Five sequential 60 ms loads take 300 ms; the parallel load pays
    // one round trip.
    expect(watch.elapsedMilliseconds, lessThan(200));
  });

  test('first-sight baselines flush once per sweep', () async {
    final known = _CountingKnownStore();
    final provider = UpdatesProvider(
      readStore: NotificationReadStore(),
      knownStore: known,
      sweepCursor: UpdateSweepCursor(),
      updatesStore: InMemoryUpdatesStore(),
    );
    await provider.loadPersisted();

    final bookmarks = List.generate(
      12,
      (i) => Bookmark(
        key: 'wc:title-$i',
        title: 'Title $i',
        sourceId: 'source_alpha',
        sourceKey: 'title-$i',
      ),
    );

    await provider.refresh(
      bookmarks,
      sources: [_FakeSource('source_alpha')],
      force: true,
    );

    expect(known.putCalls, 0);
    expect(known.putAllCalls, 1);
    expect(known.get('wc:title-0'), 1);
  });

  test('a hung title times out without stalling the sweep', () async {
    final provider = UpdatesProvider(
      readStore: NotificationReadStore(),
      knownStore: UpdateKnownStore(),
      sweepCursor: UpdateSweepCursor(),
      updatesStore: InMemoryUpdatesStore(),
      titleTimeout: const Duration(milliseconds: 20),
    );
    await provider.loadPersisted();

    final bookmarks = [
      Bookmark(
        key: 'wc:a',
        title: 'A',
        sourceId: 'source_alpha',
        sourceKey: 'a',
      ),
      Bookmark(
        key: 'wc:b',
        title: 'B',
        sourceId: 'source_alpha',
        sourceKey: 'b',
      ),
    ];

    await provider.refresh(
      bookmarks,
      sources: [_HungSource('source_alpha')],
      force: true,
    );

    expect(provider.checkedCount, 2);
    expect(provider.checking, isFalse);
  });

  test('refresh drops update rows for titles no longer saved', () async {
    final orphan = TitleUpdate(
      key: 'wc:gone',
      title: 'Gone',
      coverUrl: '',
      malId: 0,
      sourceId: 'source_alpha',
      sourceKey: 'gone',
      newCount: 3,
      started: true,
      latestLabel: 'Ch. 9',
      latestIndex: 8,
      checkedAt: DateTime.now(),
    );
    final provider = UpdatesProvider(
      readStore: NotificationReadStore(),
      knownStore: UpdateKnownStore(),
      sweepCursor: UpdateSweepCursor(),
      updatesStore: InMemoryUpdatesStore({'wc:gone': orphan}),
    );
    await provider.loadPersisted();

    expect(provider.all.map((u) => u.key), contains('wc:gone'));

    await provider.refresh(
      [
        Bookmark(
          key: 'wc:kept',
          title: 'Kept',
          sourceId: 'source_alpha',
          sourceKey: 'kept',
        ),
      ],
      sources: [_FakeSource('source_alpha')],
      force: true,
    );

    expect(provider.all.map((u) => u.key), isNot(contains('wc:gone')));
  });

  test('a source with updateConcurrency 3 checks three titles at once',
      () async {
    final source = _ConcurrencyProbeSource('source_beta', concurrency: 3);
    final provider = UpdatesProvider(
      readStore: NotificationReadStore(),
      knownStore: UpdateKnownStore(),
      sweepCursor: UpdateSweepCursor(),
      updatesStore: InMemoryUpdatesStore(),
    );
    await provider.loadPersisted();

    final bookmarks = List.generate(
      12,
      (i) => Bookmark(
        key: 'md:$i',
        title: 'M $i',
        sourceId: 'source_beta',
        sourceKey: '$i',
      ),
    );

    await provider.refresh(bookmarks, sources: [source], force: true);

    expect(source.chaptersCallCount, 12);
    expect(source.maxInFlight, 3);
    expect(provider.checkedCount, 12);
  });

  test('a serial source never overlaps its own checks', () async {
    final source = _ConcurrencyProbeSource('source_alpha');
    final provider = UpdatesProvider(
      readStore: NotificationReadStore(),
      knownStore: UpdateKnownStore(),
      sweepCursor: UpdateSweepCursor(),
      updatesStore: InMemoryUpdatesStore(),
    );
    await provider.loadPersisted();

    final bookmarks = List.generate(
      12,
      (i) => Bookmark(
        key: 'wc:$i',
        title: 'W $i',
        sourceId: 'source_alpha',
        sourceKey: '$i',
      ),
    );

    await provider.refresh(bookmarks, sources: [source], force: true);

    expect(source.chaptersCallCount, 12);
    expect(source.maxInFlight, 1);
  });

  test('derived update views keep their identity between changes', () {
    final provider = UpdatesProvider(
      readStore: NotificationReadStore(),
      knownStore: UpdateKnownStore(),
      sweepCursor: UpdateSweepCursor(),
      updatesStore: InMemoryUpdatesStore(),
    );

    final first = provider.all;
    expect(identical(provider.all, first), isTrue);
    expect(provider.totalNew, provider.totalNew);
  });

  test('a failed chapter check is surfaced and cleared on recovery', () async {
    SharedPreferences.setMockInitialValues({});
    final failing = _FailingSource();
    final working = _FakeSource('source_alpha');
    final provider = UpdatesProvider(
      readStore: NotificationReadStore(),
      knownStore: UpdateKnownStore(),
      sweepCursor: UpdateSweepCursor(),
      updatesStore: InMemoryUpdatesStore(),
    );
    await provider.loadPersisted();
    final bookmarks = [
      Bookmark(
        key: 'wc:title',
        title: 'Title',
        sourceId: 'source_alpha',
        sourceKey: 'title',
      ),
    ];

    await provider.refresh(bookmarks, sources: [failing], force: true);
    expect(provider.errorFor('wc:title'), isNotNull);

    await provider.refresh(bookmarks, sources: [working], force: true);
    expect(provider.errorFor('wc:title'), isNull);
  });

  test('community extensions stay serial (updateConcurrency == 1)', () {
    final ext = MihonSourceAdapter(
      sourceId: '999',
      sourceName: 'Ext',
      baseUrl: 'https://example.com',
    );
    expect(ext.updateConcurrency, 1);
  });

  test('Smart Update rules filter onHold, unstarted, unread backlog, excluded categories, and release cadence', () async {
    final settings = UpdateSettingsStore(
      interval: AutoUpdateInterval.daily,
      skipCompletedOrDropped: true,
      skipOnHold: true,
      skipWithUnread: true,
      skipNotStarted: true,
      useReleaseCadence: true,
      excludedCategories: const {'On Hold'},
    );
    final now = DateTime(2026, 11, 28, 12, 0);
    await settings.recordNextDueBatch({
      'wc:cooling': now.add(const Duration(hours: 4)),
    });

    final provider = UpdatesProvider(
      readStore: NotificationReadStore(),
      knownStore: UpdateKnownStore(),
      sweepCursor: UpdateSweepCursor(),
      updatesStore: InMemoryUpdatesStore(),
      settingsStore: settings,
    );

    final eligibleStartedCaughtUp = Bookmark(
      key: 'wc:reading',
      title: 'Caught Up',
      sourceId: 'source_alpha',
      sourceKey: 'reading',
      status: 'reading',
      lastChapterId: 'c10',
      chapterCount: 10,
      completedChapterIds: List.generate(10, (i) => 'c${i + 1}'),
    );
    final onHold = Bookmark(
      key: 'wc:onhold',
      title: 'On Hold',
      sourceId: 'source_alpha',
      sourceKey: 'onhold',
      status: 'onHold',
      lastChapterId: 'c1',
    );
    final unstarted = Bookmark(
      key: 'wc:unstarted',
      title: 'Unstarted',
      sourceId: 'source_alpha',
      sourceKey: 'unstarted',
      status: 'planToRead',
    );
    final hasUnread = Bookmark(
      key: 'wc:unread',
      title: 'Unread Backlog',
      sourceId: 'source_alpha',
      sourceKey: 'unread',
      status: 'reading',
      lastChapterId: 'c1',
      chapterCount: 10,
      completedChapterIds: const ['c1'],
    );
    final excludedCategory = Bookmark(
      key: 'wc:excat',
      title: 'Excluded Category',
      sourceId: 'source_alpha',
      sourceKey: 'excat',
      status: 'reading',
      lastChapterId: 'c1',
      categories: const ['On Hold'],
    );
    final coolingDown = Bookmark(
      key: 'wc:cooling',
      title: 'Cooling Down',
      sourceId: 'source_alpha',
      sourceKey: 'cooling',
      status: 'reading',
      lastChapterId: 'c1',
    );

    expect(provider.isEligibleForUpdate(eligibleStartedCaughtUp, now: now), isTrue);
    expect(provider.isEligibleForUpdate(onHold, now: now), isFalse);
    expect(provider.isEligibleForUpdate(unstarted, now: now), isFalse);
    expect(provider.isEligibleForUpdate(hasUnread, now: now), isFalse);
    expect(provider.isEligibleForUpdate(excludedCategory, now: now), isFalse);
    expect(provider.isEligibleForUpdate(coolingDown, now: now), isFalse);

    // Explicit category refresh bypasses global category exclusions
    expect(
      provider.isEligibleForUpdate(
        excludedCategory,
        respectCategories: false,
        now: now,
      ),
      isTrue,
    );

    // Turning Smart Update toggles off makes them eligible again
    await settings.setSkipOnHold(false);
    await settings.setSkipNotStarted(false);
    await settings.setSkipWithUnread(false);
    await settings.setUseReleaseCadence(false);
    expect(provider.isEligibleForUpdate(onHold, now: now), isTrue);
    expect(provider.isEligibleForUpdate(unstarted, now: now), isTrue);
    expect(provider.isEligibleForUpdate(hasUnread, now: now), isTrue);
    expect(provider.isEligibleForUpdate(coolingDown, now: now), isTrue);
  });

  test('refresh prioritizes sources with the largest entry counts first', () async {
    final checkLog = <String>[];
    final smallSource = _OrderLoggingSource('small_src', checkLog);
    final bigSource = _OrderLoggingSource('big_src', checkLog);

    final provider = UpdatesProvider(
      readStore: NotificationReadStore(),
      knownStore: UpdateKnownStore(),
      sweepCursor: UpdateSweepCursor(),
      updatesStore: InMemoryUpdatesStore(),
    );
    await provider.loadPersisted();

    final bookmarks = [
      Bookmark(
        key: 'sm:1',
        title: 'Small 1',
        sourceId: 'small_src',
        sourceKey: 's1',
      ),
      for (var i = 0; i < 4; i++)
        Bookmark(
          key: 'bg:$i',
          title: 'Big $i',
          sourceId: 'big_src',
          sourceKey: 'b$i',
        ),
    ];

    await provider.refresh(
      bookmarks,
      sources: [smallSource, bigSource],
      force: true,
    );

    expect(checkLog.first, 'big_src');
  });

  test('recordSeriesChaptersCheck syncs new chapter delta bypassing smart rules', () async {
    final settings = UpdateSettingsStore(
      skipOnHold: true,
      skipNotStarted: true,
    );
    final known = UpdateKnownStore();
    await known.load();
    await known.putAll({'wc:onhold': 1});

    final provider = UpdatesProvider(
      readStore: NotificationReadStore(),
      knownStore: known,
      sweepCursor: UpdateSweepCursor(),
      updatesStore: InMemoryUpdatesStore(),
      settingsStore: settings,
    );
    await provider.loadPersisted();

    final onHoldBookmark = Bookmark(
      key: 'wc:onhold',
      title: 'On Hold Title',
      sourceId: 'source_alpha',
      sourceKey: 'onhold',
      status: 'onHold',
    );
    expect(provider.isEligibleForUpdate(onHoldBookmark), isFalse);

    await provider.recordSeriesChaptersCheck(
      bookmark: onHoldBookmark,
      chapters: const [
        Chapter(id: 'c1', number: 1, title: 'Ch. 1'),
        Chapter(id: 'c2', number: 2, title: 'Ch. 2'),
        Chapter(id: 'c3', number: 3, title: 'Ch. 3'),
        Chapter(id: 'c4', number: 4, title: 'Ch. 4'),
      ],
    );

    expect(provider.newCountFor('wc:onhold'), 2);
    expect(provider.totalNew, 2);
  });
}

class _OrderLoggingSource extends _FakeSource {
  _OrderLoggingSource(super.id, this.log);
  final List<String> log;

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    log.add(id);
    return super.chapters(entry);
  }
}
