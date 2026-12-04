import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/notification_read_store.dart';
import 'package:koma/services/update_known_store.dart';
import 'package:koma/services/update_sweep_cursor.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// In-memory stand-in so provider tests never touch real prefs.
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
  Future<void> markRead(String readKey) async {
    keys.add(readKey);
  }

  @override
  Future<void> unmarkRead(String readKey) async {
    keys.remove(readKey);
  }

  @override
  Future<void> markAllRead(Iterable<String> readKeys) async {
    keys.addAll(readKeys);
  }
}

/// In-memory baseline stand-in for provider tests.
class FakeKnownStore implements UpdateKnownStore {
  FakeKnownStore([Map<String, int>? seeded]) : map = {...?seeded};

  final Map<String, int> map;

  @override
  Future<void> load() async {}

  @override
  int? get(String bookmarkKey) => map[bookmarkKey];

  @override
  Future<void> put(String bookmarkKey, int latestIndex) async {
    map[bookmarkKey] = latestIndex;
  }

  @override
  Future<void> putAll(Map<String, int> values) async {
    map.addAll(values);
  }

  @override
  Future<void> rekey(Map<String, String> keyMap) async {
    for (final entry in keyMap.entries) {
      final value = map.remove(entry.key);
      if (value != null) map.putIfAbsent(entry.value, () => value);
    }
  }
}

/// Source fake whose chapter lists can grow between refreshes.
class ChaptersFakeSource extends ChapterSource {
  final Map<String, List<Chapter>> chaptersByEntry;

  ChaptersFakeSource(this.chaptersByEntry);

  /// Entry keys in the order chapters were fetched - the sweep order.
  final calls = <String>[];

  void publish(String entryKey, List<Chapter> chapters) =>
      chaptersByEntry[entryKey] = chapters;

  @override
  String get id => 'fake';
  @override
  String get name => 'Fake';
  @override
  String get keyPrefix => 'fk';
  @override
  Map<String, String> get imageHeaders => const {};

  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<SourceEntry>> search(String query,
      {Map<String, dynamic> extraParams = const {}}) async =>
      const [];

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();

  @override
  Future<List<Chapter>> chapters(SourceEntry e) async {
    calls.add(e.key);
    return chaptersByEntry[e.key] ?? const [];
  }

  @override
  Future<List<String>> pages(Chapter c) async => const [];

  @override
  Future<SourceEntry> details(SourceEntry e) async => e;
}

/// In-memory rotation cursor for provider tests.
class FakeSweepCursor implements UpdateSweepCursor {
  FakeSweepCursor([this.start = 0]);

  final int start;
  int current = 0;
  int puts = 0;

  @override
  Future<void> load() async => current = start;

  @override
  int get offset => current;

  @override
  Future<void> put(int offset) async {
    current = offset;
    puts++;
  }
}

Bookmark _bookmark({
  required String key,
  required String sourceKey,
  required String lastChapterId,
}) {
  return Bookmark(
    key: key,
    title: key,
    sourceId: 'fake',
    sourceKey: sourceKey,
    lastChapterId: lastChapterId,
    lastChapterIndex: 0,
  );
}

List<Chapter> _chapters(int count) => List.generate(
    count, (i) => Chapter(id: 'c$i', number: (i + 1).toDouble()));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('NotificationReadStore', () {
    test('key joins bookmark key and latest index', () {
      expect(NotificationReadStore.key('wcabc', 7), 'wcabc:7');
    });

    test('unmarked notifications are unread', () async {
      SharedPreferences.setMockInitialValues({});
      final store = NotificationReadStore();
      await store.load();

      expect(store.contains('wcabc:7'), isFalse);
      expect(store.isRead('wcabc', 7), isFalse);
    });

    test('seeds from previously persisted reads', () async {
      SharedPreferences.setMockInitialValues({
        NotificationReadStore.storageKey: ['mdA:9'],
      });
      final store = NotificationReadStore();
      await store.load();

      expect(store.isRead('mdA', 9), isTrue);
      expect(store.contains('mdA:8'), isFalse);
    });

    test('markRead persists and survives a new store instance',
        () async {
      SharedPreferences.setMockInitialValues({});
      final store = NotificationReadStore();
      await store.load();
      await store.markRead(NotificationReadStore.key('wc1', 4));

      expect(store.contains('wc1:4'), isTrue);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList(NotificationReadStore.storageKey),
          ['wc1:4']);

      final reloaded = NotificationReadStore();
      await reloaded.load();
      expect(reloaded.isRead('wc1', 4), isTrue);
    });

    test('markRead is idempotent per key', () async {
      SharedPreferences.setMockInitialValues({});
      final store = NotificationReadStore();
      await store.load();
      await store.markRead('k:1');
      await store.markRead('k:1');

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getStringList(NotificationReadStore.storageKey),
          ['k:1']);
    });

    test('prunes oldest entries beyond the cap on write', () async {
      final seeded = List.generate(505, (i) => 'k$i');
      SharedPreferences.setMockInitialValues({
        NotificationReadStore.storageKey: seeded,
      });
      final store = NotificationReadStore();
      await store.load();
      await store.markRead('brand-new');

      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getStringList(NotificationReadStore.storageKey)!;
      expect(stored.length, NotificationReadStore.maxEntries);
      // The 6 oldest seeded entries were dropped, newest kept last.
      expect(store.contains('k0'), isFalse);
      expect(store.contains('k5'), isFalse);
      expect(store.contains('k6'), isTrue);
      expect(store.contains('k504'), isTrue);
      expect(store.contains('brand-new'), isTrue);
      expect(stored.last, 'brand-new');
    });

    test('unmarkRead removes the key and restores unread state', () async {
      SharedPreferences.setMockInitialValues({
        'read_notifications': ['wc1:10'],
      });
      final store = NotificationReadStore();
      await store.load();
      expect(store.contains('wc1:10'), isTrue);

      await store.unmarkRead('wc1:10');
      expect(store.contains('wc1:10'), isFalse);
    });

    test('markAllRead marks every provided key as read', () async {
      SharedPreferences.setMockInitialValues({});
      final store = NotificationReadStore();
      await store.load();

      await store.markAllRead(['wc1:10', 'mk2:5']);
      expect(store.contains('wc1:10'), isTrue);
      expect(store.contains('mk2:5'), isTrue);
    });
  });

  group('UpdatesProvider read-state filtering', () {
    test('dismissed updates vanish from all and totalNew', () async {
      final fake = ChaptersFakeSource({
        'series-a': _chapters(8),
        'series-b': _chapters(3),
      });
      final store = FakeReadStore();
      final provider = UpdatesProvider(
        readStore: store,
        knownStore: FakeKnownStore(),
      );
      final bmA = _bookmark(
          key: 'wcAAA', sourceKey: 'series-a', lastChapterId: 'c3');
      final bmB = _bookmark(
          key: 'wcBBB', sourceKey: 'series-b', lastChapterId: 'c0');

      // First sight is a silent baseline for both titles.
      await provider.refresh([bmA, bmB], sources: [fake]);
      expect(provider.all, isEmpty);

      // New releases surface; series-b gets dismissed by swipe.
      fake.publish('series-a', _chapters(10)); // +2 over baseline
      fake.publish('series-b', _chapters(4)); // +1 over baseline
      await provider.refresh([bmA, bmB], sources: [fake]);

      expect(provider.updates.length, 2); // raw map keeps everything
      expect(provider.all.map((u) => u.key), ['wcAAA', 'wcBBB']);
      expect(provider.totalNew, 3);

      await provider.markRead(provider.updates['wcBBB']!);
      expect(provider.all.map((u) => u.key), ['wcAAA']);
      expect(provider.totalNew, 2);
      expect(provider.isRead(provider.updates['wcBBB']!), isTrue);
      expect(provider.isRead(provider.updates['wcAAA']!), isFalse);
    });

    test('markRead filters immediately and reaches the store', () async {
      final fake = ChaptersFakeSource({
        'series-a': _chapters(8),
      });
      final store = FakeReadStore();
      final provider = UpdatesProvider(
        readStore: store,
        knownStore: FakeKnownStore(),
      );
      final bm = _bookmark(
          key: 'wcAAA', sourceKey: 'series-a', lastChapterId: 'c3');

      await provider.refresh([bm], sources: [fake]);
      expect(provider.totalNew, 0);

      fake.publish('series-a', _chapters(10));
      await provider.refresh([bm], sources: [fake]);
      expect(provider.totalNew, 2);

      await provider.markRead(provider.updates['wcAAA']!);

      expect(provider.all, isEmpty);
      expect(provider.totalNew, 0);
      expect(
        store.keys,
        contains(NotificationReadStore.key('wcAAA', 9)),
      );
    });

    test('a new chapter after dismissal resurfaces the title', () async {
      final fake = ChaptersFakeSource({
        'series-a': _chapters(8),
      });
      final known = FakeKnownStore();
      final store = FakeReadStore();
      final provider = UpdatesProvider(readStore: store, knownStore: known);
      final bm = _bookmark(
          key: 'wcAAA', sourceKey: 'series-a', lastChapterId: 'c3');

      await provider.refresh([bm], sources: [fake]);
      fake.publish('series-a', _chapters(9)); // latest index becomes 8
      await provider.refresh([bm], sources: [fake]);
      expect(provider.totalNew, 1);

      await provider.markRead(provider.updates['wcAAA']!);
      expect(provider.all, isEmpty);
      expect(known.get('wcAAA'), 8); // swipe raised the baseline

      // The next published chapter resurfaces past the swiped wave.
      fake.publish('series-a', _chapters(10)); // latest index 9
      await provider.refresh([bm], sources: [fake]);

      expect(provider.all.map((u) => u.key), ['wcAAA']);
      expect(provider.totalNew, 1); // exactly the new delta
    });

    test('an unread update survives a re-check', () async {
      final fake = ChaptersFakeSource({
        'series-a': _chapters(8),
      });
      final provider = UpdatesProvider(
        readStore: FakeReadStore(),
        knownStore: FakeKnownStore(),
      );
      final bm = _bookmark(
          key: 'wcAAA', sourceKey: 'series-a', lastChapterId: 'c3');

      await provider.refresh([bm], sources: [fake]); // silent baseline
      fake.publish('series-a', _chapters(10)); // +2
      await provider.refresh([bm], sources: [fake]);
      expect(provider.totalNew, 2);

      // Nothing new published, nothing swiped: the next check (app open,
      // pull-refresh) must NOT erase the unread notification.
      await provider.refresh([bm], sources: [fake]);

      expect(provider.all.map((u) => u.key), ['wcAAA'],
          reason: 'the unread update was erased by a re-check');
      expect(provider.totalNew, 2);
    });

    test('every saved title is checked, not just the first dozen', () async {
      final fake = ChaptersFakeSource({
        for (var i = 0; i < 20; i++) 's$i': _chapters(3),
      });
      final provider = UpdatesProvider(
        readStore: FakeReadStore(),
        knownStore: FakeKnownStore(),
        sweepCursor: FakeSweepCursor(),
      );
      final bookmarks = [
        for (var i = 0; i < 20; i++)
          _bookmark(key: 'wcK$i', sourceKey: 's$i', lastChapterId: ''),
      ];

      await provider.refresh(bookmarks, sources: [fake]);

      expect(fake.calls, hasLength(20),
          reason: 'titles beyond the old 12-cap were never checked');
      expect(fake.calls.toSet(), hasLength(20));
    });

    test('the tail sweep resumes from the persisted rotation cursor',
        () async {
      final fake = ChaptersFakeSource({
        for (var i = 0; i < 20; i++) 's$i': _chapters(3),
      });
      final provider = UpdatesProvider(
        readStore: FakeReadStore(),
        knownStore: FakeKnownStore(),
        sweepCursor: FakeSweepCursor(3),
      );
      final bookmarks = [
        for (var i = 0; i < 20; i++)
          _bookmark(key: 'wcK$i', sourceKey: 's$i', lastChapterId: ''),
      ];

      await provider.refresh(bookmarks, sources: [fake]);

      // Phase 1: the first dozen in list order; phase 2: the eight-title
      // tail rotated to start at offset 3 (s15 first, wrapping to s12).
      expect(fake.calls.sublist(0, 12),
          [for (var i = 0; i < 12; i++) 's$i']);
      expect(fake.calls.sublist(12),
          ['s15', 's16', 's17', 's18', 's19', 's12', 's13', 's14']);
    });

    test('UpdatesProvider markAllRead marks all unread updates as read', () async {
      final fake = ChaptersFakeSource({
        's1': _chapters(5),
        's2': _chapters(8),
      });
      final readStore = FakeReadStore();
      final knownStore = FakeKnownStore();
      final provider = UpdatesProvider(
        readStore: readStore,
        knownStore: knownStore,
        sweepCursor: FakeSweepCursor(),
      );
      final bookmarks = [
        _bookmark(key: 'wc1', sourceKey: 's1', lastChapterId: ''),
        _bookmark(key: 'wc2', sourceKey: 's2', lastChapterId: ''),
      ];

      await provider.refresh(bookmarks, sources: [fake]); // silent baseline
      fake.publish('s1', _chapters(7)); // +2
      fake.publish('s2', _chapters(10)); // +2
      await provider.refresh(bookmarks, sources: [fake]);
      expect(provider.totalNew, 4);

      await provider.markAllRead();
      expect(provider.totalNew, 0);
      expect(provider.all.isEmpty, isTrue);
    });

    test('UpdatesProvider unmarkRead restores unread update and previous baseline', () async {
      final fake = ChaptersFakeSource({
        's1': _chapters(5),
      });
      final readStore = FakeReadStore();
      final knownStore = FakeKnownStore();
      final provider = UpdatesProvider(
        readStore: readStore,
        knownStore: knownStore,
        sweepCursor: FakeSweepCursor(),
      );
      final bm = _bookmark(key: 'wc1', sourceKey: 's1', lastChapterId: '');

      await provider.refresh([bm], sources: [fake]); // silent baseline: index 4
      fake.publish('s1', _chapters(7)); // +2 (latestIndex 6)
      await provider.refresh([bm], sources: [fake]);
      expect(provider.totalNew, 2);

      final update = provider.all.first;
      await provider.markRead(update);
      expect(provider.totalNew, 0);

      await provider.unmarkRead(update);
      expect(provider.totalNew, 2);
      expect(provider.all.isNotEmpty, isTrue);
    });
  });
}
