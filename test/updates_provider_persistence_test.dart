import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/notification_read_store.dart';
import 'package:koma/services/update_error_store.dart';
import 'package:koma/services/update_known_store.dart';
import 'package:koma/services/update_settings_store.dart';
import 'package:koma/services/updates_store.dart';

class _FakeSource extends ChapterSource {
  _FakeSource(this.id);
  @override
  final String id;
  @override
  String get name => id;
  @override
  String get keyPrefix => '$id:';

  int chaptersCallCount = 0;

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    chaptersCallCount++;
    return [
      Chapter(id: 'ch-1', number: 1, title: 'Ch. 1'),
      Chapter(id: 'ch-2', number: 2, title: 'Ch. 2'),
      Chapter(id: 'ch-3', number: 3, title: 'Ch. 3'),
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

TitleUpdate _persistedUpdate({
  String key = 'wc:black-clover',
  String title = 'Black Clover',
  int newCount = 2,
  int latestIndex = 10,
}) {
  return TitleUpdate(
    key: key,
    title: title,
    coverUrl: 'https://example.com/cover.jpg',
    malId: 0,
    sourceId: 'source_alpha',
    sourceKey: 'black-clover',
    newCount: newCount,
    started: true,
    latestLabel: 'Ch. $latestIndex',
    latestIndex: latestIndex,
    checkedAt: DateTime.now().subtract(const Duration(minutes: 5)),
  );
}

Bookmark _bookmark({
  String key = 'wc:black-clover',
  String title = 'Black Clover',
}) {
  return Bookmark(
    key: key,
    title: title,
    coverUrl: 'https://example.com/cover.jpg',
    sourceId: 'source_alpha',
    sourceKey: 'black-clover',
  );
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('loadPersisted immediately restores updates without network calls', () async {
    final store = UpdatesStore();
    final sample = _persistedUpdate();
    await store.save({'wc:black-clover': sample});

    final provider = UpdatesProvider(updatesStore: store);
    expect(provider.all, isEmpty);
    expect(provider.totalNew, 0);

    await provider.loadPersisted();

    expect(provider.all.length, 1);
    expect(provider.all.first.title, 'Black Clover');
    expect(provider.totalNew, 2);
  });

  test('refresh respects 15-minute cooldown unless force is true', () async {
    final store = UpdatesStore();
    final sample = _persistedUpdate();
    final recentCheck = DateTime.now().subtract(const Duration(minutes: 5));
    await store.save({'wc:black-clover': sample}, lastCheck: recentCheck);

    final fakeSource = _FakeSource('source_alpha');
    final provider = UpdatesProvider(updatesStore: store);
    await provider.loadPersisted();

    final bookmarks = [_bookmark()];

    // First call without force: within 5 minutes of recentCheck -> throttled
    await provider.refresh(bookmarks,
        sources: [fakeSource],
        cooldown: const Duration(minutes: 15),
        force: false);
    expect(fakeSource.chaptersCallCount, 0,
        reason: 'Should not query chapters when within cooldown');

    // Second call with force: true -> bypasses cooldown
    await provider.refresh(bookmarks,
        sources: [fakeSource],
        cooldown: const Duration(minutes: 15),
        force: true);
    expect(fakeSource.chaptersCallCount, 1,
        reason: 'Force refresh must query chapters');
  });

  test('markRead dismisses notification and updates persisted state', () async {
    final store = UpdatesStore();
    final sample = _persistedUpdate();
    await store.save({'wc:black-clover': sample});

    final provider = UpdatesProvider(updatesStore: store);
    await provider.loadPersisted();
    expect(provider.totalNew, 2);

    await provider.markRead(provider.all.first);
    expect(provider.totalNew, 0);
    expect(provider.all, isEmpty);

    // Another provider reading from the stores will see it as read
    final secondProvider = UpdatesProvider(updatesStore: store);
    await secondProvider.loadPersisted();
    expect(secondProvider.totalNew, 0);
    expect(secondProvider.all, isEmpty);
  });

  test('completed or dismissed newly published chapters do not resurrect phantom newCount',
      () async {
    final fakeSource = _FakeSource('source_alpha');
    final known = UpdateKnownStore();
    await known.load();
    await known.put('wc:black-clover', 0); // baseline at ch-1; ch-2 & ch-3 are new

    final provider = UpdatesProvider(
      knownStore: known,
      readStore: NotificationReadStore(),
      updatesStore: InMemoryUpdatesStore(),
    );

    final completedBookmark = Bookmark(
      key: 'wc:black-clover',
      title: 'Black Clover',
      coverUrl: '',
      sourceId: 'source_alpha',
      sourceKey: 'black-clover',
      completedChapterIds: const ['ch-1', 'ch-2', 'ch-3'],
    );

    await provider.refresh([completedBookmark], sources: [fakeSource], force: true);

    expect(provider.newCountFor('wc:black-clover'), 0);
    expect(provider.totalNew, 0);
    expect(provider.chapterItems, isEmpty);
    expect(provider.updateFor('wc:black-clover')?.newCount, 0);
  });

  test('reloadFromDisk hydrates read store so dismissed updates stay dismissed',
      () async {
    final store = UpdatesStore();
    final sample = _persistedUpdate();
    await store.save({'wc:black-clover': sample});

    final first = UpdatesProvider(updatesStore: store);
    await first.loadPersisted();
    await first.markRead(first.all.first);

    // Simulate startup calling reloadFromDisk() before loadPersisted() runs.
    final second = UpdatesProvider(updatesStore: store);
    await second.reloadFromDisk();
    expect(second.all, isEmpty);
    expect(second.totalNew, 0);
  });

  test('removeByKey and refresh pruning clear persistentErrors', () async {
    final errorStore = UpdateErrorStore.inMemory();
    final failingSource = _FailingOnceSource('source_alpha');
    final provider = UpdatesProvider(
      readStore: NotificationReadStore(),
      knownStore: UpdateKnownStore(),
      updatesStore: InMemoryUpdatesStore(),
      errorStore: errorStore,
    );
    final b1 = _bookmark(key: 'wc:1', title: 'One');
    final b2 = _bookmark(key: 'wc:2', title: 'Two');

    await provider.refresh([b1, b2], sources: [failingSource], force: true);
    expect(provider.persistentErrors.length, 2);

    await provider.removeByKey('wc:1');
    expect(provider.persistentErrors.map((e) => e.bookmarkKey), ['wc:2']);
    expect((await errorStore.loadAll()).map((e) => e.bookmarkKey), ['wc:2']);

    // Pruning via refresh with empty library drops remaining stale error.
    await provider.refresh(const [], sources: [failingSource], force: true);
    expect(provider.persistentErrors, isEmpty);
    expect(await errorStore.loadAll(), isEmpty);
  });

  test('retryError bypasses Smart Update eligibility and flushes pending baseline',
      () async {
    final settings = UpdateSettingsStore(
      skipNotStarted: true,
      skipWithUnread: true,
    );
    await settings.load();

    final known = UpdateKnownStore();
    final source = _FakeSource('source_alpha');
    final provider = UpdatesProvider(
      readStore: NotificationReadStore(),
      knownStore: known,
      updatesStore: InMemoryUpdatesStore(),
      errorStore: UpdateErrorStore.inMemory(),
      settingsStore: settings,
    );
    final unstarted = _bookmark();

    final ok = await provider.retryError(unstarted, [source]);
    expect(ok, isTrue);
    expect(source.chaptersCallCount, 1);
    expect(known.get(unstarted.key), 2);
  });

  test('markAllReadWithUndo restores only chapters dismissed by markAllRead',
      () async {
    final now = DateTime.now();
    final update = TitleUpdate(
      key: 'wc:black-clover',
      title: 'Black Clover',
      coverUrl: '',
      malId: 0,
      sourceId: 'source_alpha',
      sourceKey: 'black-clover',
      newCount: 2,
      started: true,
      latestLabel: 'Ch. 3',
      latestIndex: 2,
      checkedAt: now,
      chapters: [
        ChapterUpdateEntry(
          chapterId: 'ch-3',
          label: 'Chapter 3',
          chapterNumber: 3,
          chapterIndex: 2,
          detectedAt: now,
        ),
        ChapterUpdateEntry(
          chapterId: 'ch-2',
          label: 'Chapter 2',
          chapterNumber: 2,
          chapterIndex: 1,
          detectedAt: now.subtract(const Duration(minutes: 1)),
        ),
      ],
    );
    final store = InMemoryUpdatesStore({'wc:black-clover': update});
    final provider = UpdatesProvider(
      readStore: NotificationReadStore(),
      knownStore: UpdateKnownStore(),
      updatesStore: store,
    );
    await provider.loadPersisted();

    // Dismiss ch-2 individually first.
    final ch2Item = provider.chapterItems.firstWhere((i) => i.chapterId == 'ch-2');
    await provider.dismissChapterUpdate(ch2Item);
    expect(provider.chapterItems.map((i) => i.chapterId), ['ch-3']);

    // Mark all remaining as read, then undo -> only ch-3 should come back, NOT ch-2.
    final snapshot = await provider.markAllReadWithUndo();
    expect(provider.chapterItems, isEmpty);

    await provider.restoreMarkAllRead(snapshot);
    expect(provider.chapterItems.map((i) => i.chapterId), ['ch-3']);
  });
}

class _FailingOnceSource extends _FakeSource {
  _FailingOnceSource(super.id);

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async {
    throw Exception('Network timeout');
  }
}
