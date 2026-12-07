import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Firestore fake whose writes block until released, so tests can observe
/// provider state while a write is still in flight. Each upsert gets its own
/// gate so overlapping writes can settle independently.
class _BlockingFakeService extends BookmarkStore {
  final _upsertGates = <Completer<void>>[];
  final deleteGate = Completer<void>();
  final written = <Bookmark>[];
  final deletedKeys = <String>[];

  final _snapshots = StreamController<List<dynamic>>.broadcast();

  /// Gate blocking the [index]th upsert (0-based).
  Completer<void> gateFor(int index) => _upsertGates[index];

  void emitSnapshot(List<Bookmark> bookmarks) {
    _snapshots.add(bookmarks);
  }

  @override
  Future<void> upsertBookmark(Bookmark bookmark) {
    final gate = Completer<void>();
    _upsertGates.add(gate);
    written.add(bookmark);
    return gate.future;
  }

  @override
  Future<void> deleteBookmark(String key) async {
    deletedKeys.add(key);
    await deleteGate.future;
  }

  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      _snapshots.stream.cast<List<Bookmark>>();
}

/// In-memory stand-in so provider tests never touch real prefs.
class _FakeLocalStore implements LocalProgressStore {
  final Map<String, Bookmark> backing = {};
  int upserts = 0;
  int removes = 0;

  void seed(Bookmark bookmark) => backing[bookmark.key] = bookmark;

  @override
  Future<void> load() async {}

  @override
  Bookmark? get(String key) => backing[key];

  @override
  Future<void> upsert(Bookmark bookmark) async {
    upserts++;
    backing[bookmark.key] = bookmark;
  }

  @override
  Future<void> remove(String key) async {
    removes++;
    backing.remove(key);
  }

  @override
  Future<void> clear() async {
    backing.clear();
  }

  @override
  List<Bookmark> entries() => backing.values.toList();
}

Bookmark _savedAt(String key,
        {required String chapterId, DateTime? updatedAt}) =>
    Bookmark(
      key: key,
      title: key,
      sourceId: 'source_alpha',
      sourceKey: '1',
      lastChapterId: chapterId,
      updatedAt: updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
    );

void main() {
  const manga = Manga(id: 42, title: 'Series', coverUrl: '');

  group('optimistic progress writes', () {
    test('saveProgress shows chapter/page/completion before Firestore answers',
        () async {
      final fake = _BlockingFakeService();
      final provider = BookmarkProvider(uid: 'u1', store: fake);
      addTearDown(provider.dispose);
      provider.startListening();
      fake.emitSnapshot([_savedAt('mdseries', chapterId: 'chapter-1')]);
      await pumpEventQueue();

      final pending = provider.saveProgress(
        manga: manga,
        chapterId: 'chapter-2',
        chapterLabel: 'Ch. 2',
        chapterIndex: 1,
        page: 4,
        totalPages: 18,
        keyOverride: 'mdseries',
        chapterCompleted: true,
      );

      final local = provider.forKey('mdseries');
      expect(local, isNotNull);
      expect(local!.lastChapterId, 'chapter-2');
      expect(local.page, 4);
      expect(local.isChapterCompleted('chapter-2'), isTrue);

      // Release the blocked write and prove it still completes.
      fake.gateFor(0).complete();
      await pending;
      expect(fake.written.single.lastChapterId, 'chapter-2');
      expect(fake.written.single.completedChapterIds, contains('chapter-2'));
    });

    test('a snapshot arriving mid-write cannot erase optimistic progress',
        () async {
      final fake = _BlockingFakeService();
      final provider = BookmarkProvider(uid: 'u1', store: fake);
      addTearDown(provider.dispose);
      provider.startListening();
      fake.emitSnapshot([_savedAt('mdseries', chapterId: 'chapter-1')]);
      await pumpEventQueue();

      final pending = provider.saveProgress(
        manga: manga,
        chapterId: 'chapter-3',
        chapterLabel: 'Ch. 3',
        chapterIndex: 2,
        page: 0,
        totalPages: 18,
        keyOverride: 'mdseries',
        chapterCompleted: true,
      );

      // Server has not seen the doc yet: a stale snapshot arrives.
      fake.emitSnapshot([_savedAt('mdseries', chapterId: 'chapter-1')]);
      await pumpEventQueue();
      expect(provider.forKey('mdseries'), isNotNull);
      expect(provider.forKey('mdseries')!.lastChapterId, 'chapter-3');
      expect(provider.forKey('mdseries')!.isChapterCompleted('chapter-3'),
          isTrue);

      fake.gateFor(0).complete();
      await pending;
      // Optimistic state survives locally until the next real snapshot.
      expect(provider.forKey('mdseries'), isNotNull);
    });

    test('toggle reflects its result locally without waiting for Firestore',
        () async {
      final fake = _BlockingFakeService();
      final provider = BookmarkProvider(uid: 'u1', store: fake);
      addTearDown(provider.dispose);

      final added = provider.toggle(manga, mdMangaId: 'abc');
      expect(provider.isBookmarked(malId: 42, mdMangaId: 'abc'), isTrue);

      fake.gateFor(0).complete();
      await added;

      final removed = provider.toggle(manga, mdMangaId: 'abc');
      expect(provider.isBookmarked(malId: 42, mdMangaId: 'abc'), isFalse);

      fake.deleteGate.complete();
      await removed;
      expect(fake.deletedKeys.single, 'mdabc');
    });

    test(
        'an older write finishing cannot erase a newer overlapping write',
        () async {
      final fake = _BlockingFakeService();
      final provider = BookmarkProvider(uid: 'u1', store: fake);
      addTearDown(provider.dispose);
      provider.startListening();
      fake.emitSnapshot([_savedAt('mdseries', chapterId: 'chapter-1')]);
      await pumpEventQueue();

      // Two saves race on the same key; the second carries newer progress.
      final first = provider.saveProgress(
        manga: manga,
        chapterId: 'chapter-2',
        chapterLabel: 'Ch. 2',
        chapterIndex: 1,
        page: 4,
        totalPages: 18,
        keyOverride: 'mdseries',
        chapterCompleted: true,
      );
      final second = provider.saveProgress(
        manga: manga,
        chapterId: 'chapter-3',
        chapterLabel: 'Ch. 3',
        chapterIndex: 2,
        page: 9,
        totalPages: 18,
        keyOverride: 'mdseries',
        chapterCompleted: true,
      );
      expect(fake.written.length, 2);

      // The FIRST write settles while the second is still in flight.
      fake.gateFor(0).complete();
      await first;
      expect(fake.written.length, 2, reason: 'second write still blocked');

      // Server snapshot captured mid-window only knows the first write.
      fake.emitSnapshot([fake.written.first]);
      await pumpEventQueue();

      // Second write's optimistic state must survive until it settles.
      final local = provider.forKey('mdseries');
      expect(local, isNotNull);
      expect(local!.lastChapterId, 'chapter-3');
      expect(local.page, 9);
      expect(local.isChapterCompleted('chapter-3'), isTrue);

      fake.gateFor(1).complete();
      await second;
    });
  });

  group('local-first progress tier', () {
    test('saveProgress without a saved bookmark writes only the local store',
        () async {
      final fake = _BlockingFakeService();
      final localStore = _FakeLocalStore();
      final provider =
          BookmarkProvider(uid: 'u1', store: fake, localProgress: localStore);
      addTearDown(provider.dispose);

      await provider.saveProgress(
        manga: manga,
        chapterId: 'chapter-5',
        chapterLabel: 'Ch. 5',
        chapterIndex: 4,
        page: 6,
        totalPages: 20,
        keyOverride: 'wc9',
        sourceId: 'source_alpha',
        sourceKey: '9',
        chapterCompleted: true,
      );

      // No auto-save: Firestore was never touched.
      expect(fake.written, isEmpty);
      expect(localStore.upserts, 1);

      final row = localStore.backing['wc9'];
      expect(row, isNotNull);
      expect(row!.title, 'Series');
      expect(row.sourceId, 'source_alpha');
      expect(row.sourceKey, '9');
      expect(row.lastChapterId, 'chapter-5');
      expect(row.lastChapterIndex, 4);
      expect(row.page, 6);
      expect(row.totalPages, 20);
      expect(row.completedChapterIds, contains('chapter-5'));

      expect(provider.progressFor('wc9')!.lastChapterId, 'chapter-5');
      // A second read merges onto the stored local row instead of losing it.
      await provider.saveProgress(
        manga: manga,
        chapterId: 'chapter-6',
        chapterLabel: 'Ch. 6',
        chapterIndex: 5,
        page: 0,
        totalPages: 20,
        keyOverride: 'wc9',
        sourceId: 'source_alpha',
        sourceKey: '9',
      );
      expect(localStore.upserts, 2);
      final merged = localStore.backing['wc9']!;
      expect(merged.lastChapterId, 'chapter-6');
      expect(merged.isChapterCompleted('chapter-5'), isTrue);
      expect(merged.isChapterCompleted('chapter-6'), isFalse);
    });

    test('saveProgress can stay silent while still persisting', () async {
      // The reader flushes position every few turns. Every one of those
      // writes used to notify, which marks Library/Detail/HomeShell dirty
      // while they sit behind the reader and rebuilds them off-screen.
      final fake = _BlockingFakeService();
      final localStore = _FakeLocalStore();
      final provider =
          BookmarkProvider(uid: 'u1', store: fake, localProgress: localStore);
      addTearDown(provider.dispose);

      // Warm the local tier first: its one-time lazy load notifies, which is
      // session startup, not a page turn.
      await provider.ensureLocalProgressLoaded();

      var notifications = 0;
      provider.addListener(() => notifications++);

      await provider.saveProgress(
        manga: manga,
        chapterId: 'chapter-1',
        chapterLabel: 'Ch. 1',
        chapterIndex: 0,
        page: 1,
        totalPages: 20,
        keyOverride: 'wc9',
        notify: false,
      );

      expect(notifications, 0, reason: 'silent save must not notify');
      // Silence is about listeners only - memory and disk both stay current.
      expect(provider.progressFor('wc9')!.page, 1);
      expect(localStore.backing['wc9']!.page, 1);

      // The default stays notify:true, so an exit flush still refreshes
      // everything watching.
      await provider.saveProgress(
        manga: manga,
        chapterId: 'chapter-1',
        chapterLabel: 'Ch. 1',
        chapterIndex: 0,
        page: 2,
        totalPages: 20,
        keyOverride: 'wc9',
      );
      expect(notifications, 1);
      expect(localStore.backing['wc9']!.page, 2);
    });

    test('saveProgress with a saved bookmark uses Firestore, not the store',
        () async {
      final fake = _BlockingFakeService();
      final localStore = _FakeLocalStore();
      final provider =
          BookmarkProvider(uid: 'u1', store: fake, localProgress: localStore);
      addTearDown(provider.dispose);
      provider.startListening();
      fake.emitSnapshot([_savedAt('wc9', chapterId: 'chapter-1')]);
      await pumpEventQueue();

      final pending = provider.saveProgress(
        manga: manga,
        chapterId: 'chapter-2',
        chapterLabel: 'Ch. 2',
        chapterIndex: 1,
        page: 3,
        totalPages: 18,
        keyOverride: 'wc9',
        sourceId: 'source_alpha',
        sourceKey: '9',
      );

      expect(fake.written.single.lastChapterId, 'chapter-2');
      expect(fake.written.single.page, 3);
      expect(localStore.upserts, 0);
      expect(localStore.backing, isEmpty);

      fake.gateFor(0).complete();
      await pending;
    });

    test('toggleEntry absorbs local progress into the created bookmark',
        () async {
      final fake = _BlockingFakeService();
      final localStore = _FakeLocalStore();
      final provider =
          BookmarkProvider(uid: 'u1', store: fake, localProgress: localStore);
      addTearDown(provider.dispose);
      localStore.seed(Bookmark(
        key: 'wc7',
        title: 'Local Title',
        sourceId: 'source_alpha',
        sourceKey: '7',
        lastChapterId: 'chapter-3',
        lastChapterLabel: 'Ch. 3',
        lastChapterIndex: 2,
        page: 4,
        totalPages: 16,
        completedChapterIds: ['chapter-1', 'chapter-2'],
        pinnedChapterId: 'chapter-3',
        pinnedChapterIndex: 2,
      ));

      final pending = provider.toggleEntry(
        key: 'wc7',
        sourceId: 'source_alpha',
        sourceKey: '7',
        title: 'Saved Title',
        coverUrl: 'https://example.test/c.jpg',
      );
      await pumpEventQueue();

      // Optimistic: visible immediately, local row retired right away.
      expect(provider.isBookmarkedKey('wc7'), isTrue);
      final optimistic = provider.forKey('wc7')!;
      expect(optimistic.title, 'Saved Title');
      expect(optimistic.sourceId, 'source_alpha');
      expect(optimistic.sourceKey, '7');
      expect(optimistic.lastChapterId, 'chapter-3');
      expect(optimistic.page, 4);
      expect(optimistic.pinnedChapterId, 'chapter-3');
      expect(optimistic.isChapterCompleted('chapter-2'), isTrue);
      expect(localStore.backing.containsKey('wc7'), isFalse);
      expect(localStore.removes, 1);

      fake.gateFor(0).complete();
      await pending;

      final written = fake.written.single;
      expect(written.key, 'wc7');
      expect(written.title, 'Saved Title');
      expect(written.sourceId, 'source_alpha');
      expect(written.sourceKey, '7');
      expect(written.lastChapterId, 'chapter-3');
      expect(written.lastChapterIndex, 2);
      expect(written.page, 4);
      expect(written.totalPages, 16);
      expect(written.completedChapterIds, ['chapter-1', 'chapter-2']);
      expect(written.pinnedChapterId, 'chapter-3');
      expect(written.pinnedChapterIndex, 2);
      expect(provider.progressFor('wc7')!.pinnedChapterId, 'chapter-3');
    });

    test('continueEntries merges both tiers without duplicates or ghosts',
        () async {
      final fake = _BlockingFakeService();
      final localStore = _FakeLocalStore();
      final provider =
          BookmarkProvider(uid: 'u1', store: fake, localProgress: localStore);
      addTearDown(provider.dispose);
      // Persisted rows predate the session, so they exist before listening.
      localStore.seed(_savedAt('mdA', chapterId: 'c4',
          updatedAt: DateTime.fromMillisecondsSinceEpoch(100)));
      localStore.seed(_savedAt('wcB', chapterId: 'c2',
          updatedAt: DateTime.fromMillisecondsSinceEpoch(150)));
      localStore.seed(Bookmark(
        key: 'wcIdle',
        title: 'Idle',
        sourceId: 'source_alpha',
        sourceKey: 'idle',
      ));
      provider.startListening();
      fake.emitSnapshot([
        _savedAt('mdA', chapterId: 'c10',
            updatedAt: DateTime.fromMillisecondsSinceEpoch(200)),
      ]);
      await pumpEventQueue();

      final entries = provider.continueEntries;

      expect(entries.map((e) => e.key), ['mdA', 'wcB']);
      expect(entries.map((e) => e.key).toSet().length, entries.length);
      // The saved copy wins for a key present in both tiers.
      expect(provider.progressFor('mdA')!.lastChapterId, 'c10');
    });

    test('startListening eagerly surfaces persisted local progress', () async {
      SharedPreferences.setMockInitialValues({
        LocalProgressStore.storageKey: jsonEncode({
          'wcPersist': {
            'title': 'Persisted',
            'sourceId': 'source_alpha',
            'sourceKey': '77',
            'lastChapterId': 'chapter-9',
            'lastChapterLabel': 'Ch. 9',
            'lastChapterIndex': 8,
            'page': 5,
            'totalPages': 22,
            'updatedAt': DateTime.now().toIso8601String(),
          },
        }),
      });
      final fake = _BlockingFakeService();
      final provider = BookmarkProvider(
        uid: 'u1',
        store: fake,
        localProgress: LocalProgressStore(),
      );
      addTearDown(provider.dispose);

      // Session start alone must load the device-local tier - no explicit
      // ensureLocalProgressLoaded() and no reader session first.
      provider.startListening();
      await pumpEventQueue();

      final row = provider.progressFor('wcPersist');
      expect(row, isNotNull);
      expect(row!.lastChapterId, 'chapter-9');
      expect(row.page, 5);
      expect(provider.continueEntries.map((e) => e.key), contains('wcPersist'));
    });

    test('isBookmarkedKey mirrors the saved set only', () async {
      final fake = _BlockingFakeService();
      final localStore = _FakeLocalStore();
      final provider =
          BookmarkProvider(uid: 'u1', store: fake, localProgress: localStore);
      addTearDown(provider.dispose);
      localStore.seed(_savedAt('wcOnlyLocal', chapterId: 'c1'));

      expect(provider.isBookmarkedKey('wcOnlyLocal'), isFalse);

      final pending = provider.toggleEntry(
        key: 'wcOnlyLocal',
        sourceId: 'source_alpha',
        sourceKey: 'onlyLocal',
        title: 'T',
        coverUrl: '',
      );
      await pumpEventQueue();
      expect(provider.isBookmarkedKey('wcOnlyLocal'), isTrue);
      fake.gateFor(0).complete();
      await pending;

      expect(provider.isBookmarkedKey('wcMissing'), isFalse);
    });
  });

  group('pin and read-state actions', () {
    test('setPinnedChapter writes optimistically to a saved bookmark',
        () async {
      final fake = _BlockingFakeService();
      final provider = BookmarkProvider(uid: 'u1', store: fake);
      addTearDown(provider.dispose);
      provider.startListening();
      fake.emitSnapshot([_savedAt('mdseries', chapterId: 'chapter-4')]);
      await pumpEventQueue();

      final pending = provider.setPinnedChapter(
        key: 'mdseries',
        chapterId: 'chapter-2',
        chapterIndex: 1,
      );

      // Optimistic: the pin is visible before Firestore answers.
      final pinned = provider.forKey('mdseries');
      expect(pinned, isNotNull);
      expect(pinned!.pinnedChapterId, 'chapter-2');
      expect(pinned.pinnedChapterIndex, 1);

      fake.gateFor(0).complete();
      await pending;
      expect(fake.written.single.pinnedChapterId, 'chapter-2');
      expect(fake.written.single.pinnedChapterIndex, 1);
    });

    test('clearPin removes a saved bookmark pin through Firestore',
        () async {
      final fake = _BlockingFakeService();
      final provider = BookmarkProvider(uid: 'u1', store: fake);
      addTearDown(provider.dispose);
      provider.startListening();
      fake.emitSnapshot([
        Bookmark(
          key: 'mdseries',
          title: 'mdseries',
          sourceId: 'source_alpha',
          sourceKey: '1',
          lastChapterId: 'chapter-4',
          pinnedChapterId: 'chapter-2',
          pinnedChapterIndex: 1,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
        ),
      ]);
      await pumpEventQueue();

      final pending = provider.clearPin(key: 'mdseries');

      expect(provider.forKey('mdseries')!.pinnedChapterId, isEmpty);
      fake.gateFor(0).complete();
      await pending;
      expect(fake.written.single.pinnedChapterId, isEmpty);
      expect(fake.written.single.pinnedChapterIndex, 0);
    });

    test('setChaptersRead adds and removes ids without duplicates',
        () async {
      final fake = _BlockingFakeService();
      final provider = BookmarkProvider(uid: 'u1', store: fake);
      addTearDown(provider.dispose);
      provider.startListening();
      fake.emitSnapshot([
        Bookmark(
          key: 'mdseries',
          title: 'mdseries',
          sourceId: 'source_alpha',
          sourceKey: '1',
          lastChapterId: 'chapter-3',
          completedChapterIds: const ['c1'],
          updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
        ),
      ]);
      await pumpEventQueue();

      // Adding re-listed ids must not duplicate them.
      final add = provider.setChaptersRead(
        key: 'mdseries',
        chapterIds: const ['c2', 'c1', 'c2'],
        read: true,
      );
      final optimistic = provider.forKey('mdseries')!;
      expect(optimistic.completedChapterIds.where((id) => id == 'c2'),
          hasLength(1));
      fake.gateFor(0).complete();
      await add;
      expect(fake.written.last.completedChapterIds, containsAll(['c1', 'c2']));
      expect(fake.written.last.completedChapterIds, hasLength(2));

      // Removing only touches the listed ids.
      final remove =
          provider.setChaptersRead(key: 'mdseries', chapterIds: const ['c1'], read: false);
      final afterRemove = provider.forKey('mdseries')!;
      expect(afterRemove.isChapterCompleted('c1'), isFalse);
      expect(afterRemove.isChapterCompleted('c2'), isTrue);
      fake.gateFor(1).complete();
      await remove;
      expect(fake.written.last.completedChapterIds, ['c2']);
    });

    test('actions route to the local tier for unsaved titles', () async {
      final fake = _BlockingFakeService();
      final localStore = _FakeLocalStore();
      final provider = BookmarkProvider(uid: 'u1', store: fake,
          localProgress: localStore);
      addTearDown(provider.dispose);
      localStore.seed(_savedAt('wc9', chapterId: 'chapter-5'));

      await provider.setPinnedChapter(
          key: 'wc9', chapterId: 'chapter-3', chapterIndex: 2);
      expect(fake.written, isEmpty, reason: 'never auto-saves');
      var row = provider.progressFor('wc9')!;
      expect(row.pinnedChapterId, 'chapter-3');

      await provider.setChaptersRead(key: 'wc9', chapterIds: const ['chapter-4'], read: true);
      row = provider.progressFor('wc9')!;
      expect(row.isChapterCompleted('chapter-4'), isTrue);

      await provider.clearPin(key: 'wc9');
      row = provider.progressFor('wc9')!;
      expect(row.pinnedChapterId, isEmpty);
      expect(localStore.upserts, 3);
    });

    test('unknown keys get a device-local row for pin and mark-read', () async {
      final fake = _BlockingFakeService();
      final localStore = _FakeLocalStore();
      final provider = BookmarkProvider(uid: 'u1', store: fake,
          localProgress: localStore);
      addTearDown(provider.dispose);

      await provider.setPinnedChapter(
          key: 'wcGhost', chapterId: 'c1', chapterIndex: 0);
      expect(fake.written, isEmpty, reason: 'never auto-saves');
      var row = provider.progressFor('wcGhost')!;
      expect(row.pinnedChapterId, 'c1');

      await provider.setChaptersRead(
          key: 'wcGhost', chapterIds: const ['c2'], read: true);
      row = provider.progressFor('wcGhost')!;
      expect(row.isChapterCompleted('c2'), isTrue);
      expect(localStore.upserts, 2);

      // Un-marking read or clearing a pin never conjures a row from nothing.
      await provider.setChaptersRead(
          key: 'wcGhost2', chapterIds: const ['c1'], read: false);
      await provider.clearPin(key: 'wcGhost2');
      expect(localStore.backing.containsKey('wcGhost2'), isFalse);
      expect(provider.progressFor('wcGhost2'), isNull);
    });
  });

  group('completion clears the pin', () {
    test('finishing the pinned chapter clears it on the Firestore tier',
        () async {
      final fake = _BlockingFakeService();
      final provider = BookmarkProvider(uid: 'u1', store: fake);
      addTearDown(provider.dispose);
      provider.startListening();
      fake.emitSnapshot([
        Bookmark(
          key: 'mdseries',
          title: 'mdseries',
          sourceId: 'source_alpha',
          sourceKey: '1',
          lastChapterId: 'chapter-1',
          pinnedChapterId: 'chapter-2',
          pinnedChapterIndex: 1,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
        ),
      ]);
      await pumpEventQueue();

      final pending = provider.saveProgress(
        manga: manga,
        chapterId: 'chapter-2',
        chapterLabel: 'Ch. 2',
        chapterIndex: 1,
        page: 17,
        totalPages: 18,
        keyOverride: 'mdseries',
        chapterCompleted: true,
      );

      final live = provider.forKey('mdseries')!;
      expect(live.isChapterCompleted('chapter-2'), isTrue);
      expect(live.pinnedChapterId, isEmpty);

      fake.gateFor(0).complete();
      await pending;
      expect(fake.written.single.lastChapterId, 'chapter-2');
      expect(fake.written.single.completedChapterIds, contains('chapter-2'));
      expect(fake.written.single.pinnedChapterId, isEmpty);
    });

    test('finishing another chapter keeps the pin in both tiers', () async {
      final fake = _BlockingFakeService();
      final localStore = _FakeLocalStore();
      final provider = BookmarkProvider(uid: 'u1', store: fake,
          localProgress: localStore);
      addTearDown(provider.dispose);
      // Persisted rows predate the session, so they exist before listening.
      localStore.seed(Bookmark(
        key: 'wc9',
        title: 'Local',
        sourceId: 'source_alpha',
        sourceKey: '9',
        lastChapterId: 'chapter-1',
        pinnedChapterId: 'chapter-2',
        pinnedChapterIndex: 1,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
      ));
      provider.startListening();
      fake.emitSnapshot([
        Bookmark(
          key: 'mdseries',
          title: 'mdseries',
          sourceId: 'source_alpha',
          sourceKey: '1',
          lastChapterId: 'chapter-1',
          pinnedChapterId: 'chapter-2',
          pinnedChapterIndex: 1,
          updatedAt: DateTime.fromMillisecondsSinceEpoch(0),
        ),
      ]);
      await pumpEventQueue();

      final saved = provider.saveProgress(
        manga: manga,
        chapterId: 'chapter-3',
        chapterLabel: 'Ch. 3',
        chapterIndex: 2,
        page: 0,
        totalPages: 18,
        keyOverride: 'mdseries',
        chapterCompleted: true,
      );
      fake.gateFor(0).complete();
      await saved;
      expect(provider.forKey('mdseries')!.pinnedChapterId, 'chapter-2');
      expect(fake.written.single.pinnedChapterId, 'chapter-2');

      await provider.saveProgress(
        manga: manga,
        chapterId: 'chapter-3',
        chapterLabel: 'Ch. 3',
        chapterIndex: 2,
        page: 0,
        totalPages: 18,
        keyOverride: 'wc9',
        chapterCompleted: true,
      );
      expect(provider.progressFor('wc9')!.pinnedChapterId, 'chapter-2');
    });
  });

  group('resolveResumeIndex precedence', () {
    const ids = ['c10', 'c11', 'c12'];

    test('a pin beats the last-read chapter when both resolve', () {
      expect(
        resolveResumeIndex(
          chapterIds: ids,
          pinnedChapterId: 'c10',
          pinnedChapterIndex: 0,
          lastChapterId: 'c12',
          lastChapterIndex: 2,
        ),
        0,
      );
    });

    test('a missing pin id falls back to its remembered index', () {
      expect(
        resolveResumeIndex(
          chapterIds: ids,
          pinnedChapterId: 'gone',
          pinnedChapterIndex: 2,
          lastChapterId: 'c10',
          lastChapterIndex: 0,
        ),
        2,
      );
    });

    test('an unresolvable pin falls through to the last-read chapter', () {
      expect(
        resolveResumeIndex(
          chapterIds: ids,
          pinnedChapterId: 'gone',
          pinnedChapterIndex: 404,
          lastChapterId: 'c11',
          lastChapterIndex: 1,
        ),
        1,
      );
    });

    test('without a pin the last-read rules are preserved', () {
      expect(
        resolveResumeIndex(
            chapterIds: ids,
            pinnedChapterId: '',
            lastChapterId: 'c12',
            lastChapterIndex: 99),
        2,
        reason: 'id match wins over a stale index hint',
      );
      expect(
        resolveResumeIndex(
            chapterIds: ids,
            pinnedChapterId: '',
            lastChapterId: 'zzz',
            lastChapterIndex: 1),
        1,
        reason: 'unknown id uses its index hint',
      );
      expect(
        resolveResumeIndex(
            chapterIds: ids,
            pinnedChapterId: '',
            lastChapterId: 'zzz',
            lastChapterIndex: 404),
        0,
        reason: 'nothing resolvable lands on the fallback',
      );
      expect(
        resolveResumeIndex(chapterIds: ids, pinnedChapterId: '', lastChapterId: ''),
        0,
      );
    });
  });

  group('un-save demotes progress to the local tier', () {
    test('removing a saved title keeps its read-state device-local',
        () async {
      final fake = _BlockingFakeService();
      final local = _FakeLocalStore();
      final provider =
          BookmarkProvider(uid: 'u1', store: fake, localProgress: local);
      addTearDown(provider.dispose);
      provider.startListening();
      fake.emitSnapshot([
        _savedAt('wc100', chapterId: 'chapter-100')
            .copyWith(completedChapterIds: ['chapter-100']),
      ]);
      await pumpEventQueue();

      final pending = provider.toggleEntry(
        key: 'wc100',
        sourceId: 'source_alpha',
        sourceKey: '1',
        title: 'Series',
        coverUrl: '',
      );
      await pumpEventQueue();

      expect(provider.isBookmarkedKey('wc100'), isFalse);
      expect(fake.deletedKeys, contains('wc100'));
      expect(local.backing['wc100'], isNotNull);
      expect(local.backing['wc100']!.isChapterCompleted('chapter-100'), isTrue);
      expect(
        provider.progressFor('wc100')!.isChapterCompleted('chapter-100'),
        isTrue,
      );

      fake.deleteGate.complete();
      await pending;
    });

    test('re-saving after un-save absorbs the demoted row', () async {
      final fake = _BlockingFakeService();
      final local = _FakeLocalStore();
      final provider =
          BookmarkProvider(uid: 'u1', store: fake, localProgress: local);
      addTearDown(provider.dispose);
      provider.startListening();
      fake.emitSnapshot([
        _savedAt('wc100', chapterId: 'chapter-100')
            .copyWith(completedChapterIds: ['chapter-100']),
      ]);
      await pumpEventQueue();

      final removal = provider.toggleEntry(
        key: 'wc100',
        sourceId: 'source_alpha',
        sourceKey: '1',
        title: 'Series',
        coverUrl: '',
      );
      await pumpEventQueue();
      fake.deleteGate.complete();
      await removal;

      final reSave = provider.toggleEntry(
        key: 'wc100',
        sourceId: 'source_alpha',
        sourceKey: '1',
        title: 'Series',
        coverUrl: '',
      );
      await pumpEventQueue();
      final gateIndex = fake.written.length - 1;
      expect(
        fake.written.last.completedChapterIds,
        contains('chapter-100'),
      );
      expect(local.backing['wc100'], isNull);
      expect(provider.isBookmarkedKey('wc100'), isTrue);

      fake.gateFor(gateIndex).complete();
      await reSave;
    });

    test('library remove keeps read-state device-local', () async {
      final fake = _BlockingFakeService();
      final local = _FakeLocalStore();
      final provider =
          BookmarkProvider(uid: 'u1', store: fake, localProgress: local);
      addTearDown(provider.dispose);
      provider.startListening();
      fake.emitSnapshot([
        _savedAt('wc100', chapterId: 'chapter-100')
            .copyWith(completedChapterIds: ['chapter-100']),
      ]);
      await pumpEventQueue();

      final pending = provider.remove('wc100');
      await pumpEventQueue();

      expect(local.backing['wc100'], isNotNull);
      expect(
        provider.progressFor('wc100')!.isChapterCompleted('chapter-100'),
        isTrue,
      );

      fake.deleteGate.complete();
      await pending;
    });
  });

  group('manual actions on never-saved titles', () {
    test('mark-as-read creates a device-local row', () async {
      final fake = _BlockingFakeService();
      final local = _FakeLocalStore();
      final provider =
          BookmarkProvider(uid: 'u1', store: fake, localProgress: local);
      addTearDown(provider.dispose);

      await provider.setChaptersRead(
        key: 'mknew',
        chapterIds: ['c1', 'c2'],
        read: true,
      );

      expect(fake.written, isEmpty);
      expect(local.backing['mknew'], isNotNull);
      expect(local.backing['mknew']!.completedChapterIds, ['c1', 'c2']);
      expect(provider.progressFor('mknew')!.isChapterCompleted('c2'), isTrue);
    });

    test('un-marking an unknown title stays a no-op', () async {
      final fake = _BlockingFakeService();
      final local = _FakeLocalStore();
      final provider =
          BookmarkProvider(uid: 'u1', store: fake, localProgress: local);
      addTearDown(provider.dispose);

      await provider.setChaptersRead(
        key: 'mknew',
        chapterIds: ['c1'],
        read: false,
      );

      expect(fake.written, isEmpty);
      expect(local.backing, isEmpty);
      expect(provider.progressFor('mknew'), isNull);
    });

    test('pinning creates a device-local row', () async {
      final fake = _BlockingFakeService();
      final local = _FakeLocalStore();
      final provider =
          BookmarkProvider(uid: 'u1', store: fake, localProgress: local);
      addTearDown(provider.dispose);

      await provider.setPinnedChapter(
        key: 'mknew',
        chapterId: 'c50',
        chapterIndex: 49,
      );

      expect(fake.written, isEmpty);
      expect(local.backing['mknew']!.pinnedChapterId, 'c50');
      expect(provider.progressFor('mknew')!.pinnedChapterId, 'c50');
    });
  });

  group('library dismiss paths', () {
    test('remove is optimistic: the title leaves all() at once', () async {
      final fake = _BlockingFakeService();
      final local = _FakeLocalStore();
      final provider =
          BookmarkProvider(uid: 'u1', store: fake, localProgress: local);
      addTearDown(provider.dispose);
      provider.startListening();
      fake.emitSnapshot([
        _savedAt('wc100', chapterId: 'chapter-100')
            .copyWith(completedChapterIds: ['chapter-100']),
      ]);
      await pumpEventQueue();
      expect(provider.all, isNotEmpty);

      final pending = provider.remove('wc100');
      await pumpEventQueue();

      // The dismissed card must be gone from the tree's data source the
      // moment the dismiss handler runs - before Firestore answers.
      expect(provider.all, isEmpty);
      expect(provider.isBookmarkedKey('wc100'), isFalse);
      // Progress was demoted, not destroyed.
      expect(local.backing['wc100'], isNotNull);

      fake.deleteGate.complete();
      await pending;
    });

    test('clearContinuePosition keeps the save and read-state, drops position',
        () async {
      final fake = _BlockingFakeService();
      final local = _FakeLocalStore();
      final provider =
          BookmarkProvider(uid: 'u1', store: fake, localProgress: local);
      addTearDown(provider.dispose);
      provider.startListening();
      fake.emitSnapshot([
        _savedAt('wc100', chapterId: 'chapter-100')
            .copyWith(completedChapterIds: ['chapter-100']),
      ]);
      await pumpEventQueue();
      final gateIndex = fake.written.length;

      final pending = provider.clearContinuePosition('wc100');
      await pumpEventQueue();

      expect(provider.isBookmarkedKey('wc100'), isTrue,
          reason: 'the save itself survives');
      final row = provider.progressFor('wc100')!;
      expect(row.hasProgress, isFalse,
          reason: 'the card must leave Continue Reading');
      expect(row.isChapterCompleted('chapter-100'), isTrue,
          reason: 'read-state survives');
      expect(fake.written.length, gateIndex + 1);
      expect(fake.written.last.lastChapterId, isEmpty);

      fake.gateFor(gateIndex).complete();
      await pending;
    });

    test('clearContinuePosition on a local-only row keeps its read-state',
        () async {
      final fake = _BlockingFakeService();
      final local = _FakeLocalStore();
      final provider =
          BookmarkProvider(uid: 'u1', store: fake, localProgress: local);
      addTearDown(provider.dispose);
      await local.upsert(_savedAt('wc9', chapterId: 'chapter-9')
          .copyWith(completedChapterIds: ['chapter-9']));
      provider.startListening();
      await pumpEventQueue();
      expect(provider.continueEntries.map((b) => b.key), contains('wc9'));

      await provider.clearContinuePosition('wc9');

      expect(provider.continueEntries.map((b) => b.key), isNot(contains('wc9')));
      expect(local.backing['wc9']!.isChapterCompleted('chapter-9'), isTrue);
    });
  });

  group('identity backfill on existing rows', () {
    // A title the user set a status on before reading anything lands as a
    // row with no title/cover (setStatus creates Bookmark(key, title: '')).
    const manga = Manga(
        id: 42,
        title: 'Loved by the Protagonist-sama\u2019s Little Sister',
        coverUrl: 'https://example.test/yandere.jpg');

    test('saveProgress backfills identity onto a status-created empty row',
        () async {
      final fake = _BlockingFakeService();
      final localStore = _FakeLocalStore();
      final provider = BookmarkProvider(
          uid: 'u1', store: fake, localProgress: localStore);
      addTearDown(provider.dispose);

      await provider.setStatus(key: 'wc9', status: 'onHold');
      expect(provider.progressFor('wc9')!.title, isEmpty,
          reason: 'the status-created row is identity-less');

      await provider.saveProgress(
        manga: manga,
        chapterId: 'chapter-5',
        chapterLabel: 'Ch. 5',
        chapterIndex: 4,
        page: 6,
        totalPages: 20,
        keyOverride: 'wc9',
        sourceId: 'source_alpha',
        sourceKey: '9',
        chapterCompleted: true,
      );

      final row = provider.progressFor('wc9')!;
      expect(row.title, manga.title,
          reason: 'the read must heal the blank card');
      expect(row.coverUrl, manga.coverUrl);
      expect(row.sourceId, 'source_alpha');
      expect(row.sourceKey, '9');
      expect(row.status, 'onHold', reason: 'the earlier status survives');
    });

    test('saveProgress backfills identity on a saved bookmark with empty '
        'title/cover', () async {
      final fake = _BlockingFakeService();
      final localStore = _FakeLocalStore();
      final provider = BookmarkProvider(
          uid: 'u1', store: fake, localProgress: localStore);
      addTearDown(provider.dispose);
      provider.startListening();
      fake.emitSnapshot([
        Bookmark(
            key: 'wc9',
            title: '',
            coverUrl: '',
            sourceId: 'source_alpha',
            sourceKey: '9'),
      ]);
      await pumpEventQueue();

      final pending = provider.saveProgress(
        manga: manga,
        chapterId: 'chapter-1',
        chapterLabel: 'Ch. 1',
        chapterIndex: 0,
        page: 0,
        totalPages: 10,
        keyOverride: 'wc9',
        sourceId: 'source_alpha',
        sourceKey: '9',
      );

      expect(fake.written.single.title, manga.title);
      expect(fake.written.single.coverUrl, manga.coverUrl);
      fake.gateFor(0).complete();
      await pending;
    });
  });
}
