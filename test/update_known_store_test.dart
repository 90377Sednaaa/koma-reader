import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/providers/updates_provider.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/notification_read_store.dart';
import 'package:koma/services/update_known_store.dart';
import 'package:koma/services/update_sweep_cursor.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// In-memory read-state stand-in so provider tests stay in-memory.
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

/// In-memory baseline stand-in capturing what refresh persists.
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
  ChaptersFakeSource(this.chaptersByEntry);

  final Map<String, List<Chapter>> chaptersByEntry;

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
  Future<List<Chapter>> chapters(SourceEntry e) async =>
      chaptersByEntry[e.key] ?? const [];

  @override
  Future<List<String>> pages(Chapter c) async => const [];

  @override
  Future<SourceEntry> details(SourceEntry e) async => e;
}

Bookmark _bookmark({
  required String key,
  required String sourceKey,
  String lastChapterId = '',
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

  group('UpdateKnownStore', () {
    test('get returns null for a title never seen', () async {
      SharedPreferences.setMockInitialValues({});
      final store = UpdateKnownStore();
      await store.load();

      expect(store.get('wcabc'), isNull);
    });

    test('put stores the baseline and round-trips through prefs',
        () async {
      SharedPreferences.setMockInitialValues({});
      final store = UpdateKnownStore();
      await store.load();
      await store.put('wcabc', 7);
      await store.put('mdxyz', 2);

      expect(store.get('wcabc'), 7);
      expect(store.get('mdxyz'), 2);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(UpdateKnownStore.storageKey),
          '{"wcabc":7,"mdxyz":2}');
    });

    test('a reloaded instance sees persisted baselines', () async {
      SharedPreferences.setMockInitialValues({});
      final store = UpdateKnownStore();
      await store.load();
      await store.put('wcabc', 7);

      final reloaded = UpdateKnownStore();
      await reloaded.load();
      expect(reloaded.get('wcabc'), 7);
      expect(reloaded.get('other'), isNull);
    });

    test('load seeds entries persisted by an earlier session', () async {
      SharedPreferences.setMockInitialValues({
        UpdateKnownStore.storageKey: '{"mdA":9,"wcB":4}',
      });
      final store = UpdateKnownStore();
      await store.load();

      expect(store.get('mdA'), 9);
      expect(store.get('wcB'), 4);
    });

    test('put overwrites with the newer latest index', () async {
      SharedPreferences.setMockInitialValues({});
      final store = UpdateKnownStore();
      await store.load();
      await store.put('wcabc', 7);
      await store.put('wcabc', 11);

      expect(store.get('wcabc'), 11);
    });
  });

  group('UpdateSweepCursor', () {
    test('starts at zero for a fresh install', () async {
      SharedPreferences.setMockInitialValues({});
      final store = UpdateSweepCursor();
      await store.load();

      expect(store.offset, 0);
    });

    test('put persists and survives a new store instance', () async {
      SharedPreferences.setMockInitialValues({});
      final store = UpdateSweepCursor();
      await store.load();
      await store.put(5);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getInt(UpdateSweepCursor.storageKey), 5);

      final reloaded = UpdateSweepCursor();
      await reloaded.load();
      expect(reloaded.offset, 5);
    });
  });

  group('UpdatesProvider publish-based notifications', () {
    test('first refresh is a silent baseline with zero notifications',
        () async {
      // Reader saved mid-series (c3 of 8) - backlog must not notify.
      final fake = ChaptersFakeSource({
        'series-a': _chapters(8),
      });
      final known = FakeKnownStore();
      final provider = UpdatesProvider(
        readStore: FakeReadStore(),
        knownStore: known,
      );

      await provider.refresh([
        _bookmark(key: 'wcAAA', sourceKey: 'series-a', lastChapterId: 'c3'),
        _bookmark(key: 'wcBBB', sourceKey: 'series-a'),
      ], sources: [fake]);

      expect(provider.all, isEmpty);
      expect(provider.totalNew, 0);
      expect(provider.updates['wcAAA']!.newCount, 0);
      expect(provider.updates['wcBBB']!.newCount, 0);
      expect(known.get('wcAAA'), 7); // silent baseline persisted
      expect(known.get('wcBBB'), 7);
    });

    test('a newly published chapter notifies exactly the delta',
        () async {
      final fake = ChaptersFakeSource({
        'series-a': _chapters(8),
      });
      final known = FakeKnownStore();
      final provider = UpdatesProvider(
        readStore: FakeReadStore(),
        knownStore: known,
      );
      final bm =
          _bookmark(key: 'wcAAA', sourceKey: 'series-a', lastChapterId: 'c3');

      await provider.refresh([bm], sources: [fake]);
      expect(provider.totalNew, 0);

      // Two chapters land; only the delta over the baseline counts.
      fake.publish('series-a', _chapters(10));
      await provider.refresh([bm], sources: [fake]);
      expect(provider.all.map((u) => u.key), ['wcAAA']);
      expect(provider.updates['wcAAA']!.newCount, 2);
      expect(provider.totalNew, 2);
      // The baseline does NOT move at detection - the unread notification
      // must survive re-checks until the user acknowledges it.
      expect(known.get('wcAAA'), 7);

      // One more lands; the unread delta accumulates over the baseline
      // until the swipe raises it.
      fake.publish('series-a', _chapters(11));
      await provider.refresh([bm], sources: [fake]);
      expect(provider.totalNew, 3);
    });

    test('reading position behind latest never inflates counts',
        () async {
      // Deep backlog: reader stopped at c0 while 12 chapters exist.
      final fake = ChaptersFakeSource({
        'series-a': _chapters(12),
      });
      final known = FakeKnownStore({'wcAAA': 11}); // already seen latest
      final provider = UpdatesProvider(
        readStore: FakeReadStore(),
        knownStore: known,
      );

      await provider.refresh([
        _bookmark(key: 'wcAAA', sourceKey: 'series-a', lastChapterId: 'c0'),
      ], sources: [fake]);

      expect(provider.all, isEmpty);
      expect(provider.totalNew, 0);
    });

    test('swiping raises the stored baseline to that latestIndex',
        () async {
      final fake = ChaptersFakeSource({
        'series-a': _chapters(8),
      });
      final known = FakeKnownStore();
      final provider = UpdatesProvider(
        readStore: FakeReadStore(),
        knownStore: known,
      );
      final bm =
          _bookmark(key: 'wcAAA', sourceKey: 'series-a', lastChapterId: 'c3');

      await provider.refresh([bm], sources: [fake]);
      fake.publish('series-a', _chapters(10));
      await provider.refresh([bm], sources: [fake]);
      expect(provider.totalNew, 2);

      await provider.markRead(provider.updates['wcAAA']!);
      expect(provider.all, isEmpty);
      expect(provider.totalNew, 0);
      expect(known.get('wcAAA'), 9); // swiped wave acknowledged

      // Re-checking without new releases stays quiet.
      await provider.refresh([bm], sources: [fake]);
      expect(provider.totalNew, 0);
    });
  });
}
