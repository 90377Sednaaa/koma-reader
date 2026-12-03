import 'dart:async';

import 'package:flutter_test/flutter_test.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';

/// Firestore fake whose stream the test drives by hand.
class _FakeService extends BookmarkStore {
  final _snapshots = StreamController<List<Bookmark>>.broadcast();

  void emit(List<Bookmark> bookmarks) => _snapshots.add(bookmarks);

  @override
  Stream<List<Bookmark>> streamBookmarks() => _snapshots.stream;

  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}

  @override
  Future<void> deleteBookmark(String key) async {}
}

/// In-memory stand-in so the provider never touches real prefs.
class _FakeLocalStore implements LocalProgressStore {
  final Map<String, Bookmark> backing = {};

  void seed(Bookmark bookmark) => backing[bookmark.key] = bookmark;

  @override
  Future<void> load() async {}

  @override
  Bookmark? get(String key) => backing[key];

  @override
  Future<void> upsert(Bookmark bookmark) async {
    backing[bookmark.key] = bookmark;
  }

  @override
  Future<void> remove(String key) async {
    backing.remove(key);
  }

  @override
  Future<void> clear() async {
    backing.clear();
  }

  @override
  List<Bookmark> entries() => backing.values.toList();
}

Bookmark _bookmark(
  String key, {
  String chapterId = 'chapter-1',
  DateTime? updatedAt,
  List<String> categories = const [],
}) =>
    Bookmark(
      key: key,
      title: key,
      sourceId: 'source_alpha',
      sourceKey: '1',
      lastChapterId: chapterId,
      categories: categories,
      updatedAt: updatedAt ?? DateTime.fromMillisecondsSinceEpoch(0),
    );

void main() {
  group('BookmarkProvider memoized views', () {
    late _FakeService service;
    late BookmarkProvider provider;

    setUp(() {
      service = _FakeService();
      provider = BookmarkProvider(
        uid: 'u1',
        store: service,
        localProgress: _FakeLocalStore(),
      );
      addTearDown(provider.dispose);
      provider.startListening();
    });

    test('the derived list keeps its identity while nothing changed',
        () async {
      service.emit([_bookmark('a'), _bookmark('b')]);
      await pumpEventQueue();

      final first = provider.all;
      expect(identical(provider.all, first), isTrue,
          reason: 'an unchanged library must not be rebuilt');
      expect(identical(provider.continueEntries, provider.continueEntries),
          isTrue);
      expect(identical(provider.categoryNames, provider.categoryNames), isTrue);
    });

    test('a new snapshot refreshes the derived list', () async {
      service.emit([_bookmark('a')]);
      await pumpEventQueue();
      expect(provider.all.length, 1);

      service.emit([_bookmark('a'), _bookmark('b')]);
      await pumpEventQueue();
      expect(provider.all.length, 2);
      expect(provider.bookmarkCount, 2);
    });

    test('a mutated bookmark refreshes the derived list', () async {
      service.emit([_bookmark('a', chapterId: 'chapter-1')]);
      await pumpEventQueue();
      expect(provider.continueEntries.length, 1);

      await provider.saveProgress(
        manga: const Manga(id: 1, title: 'Series', coverUrl: ''),
        keyOverride: 'a',
        chapterId: 'chapter-2',
        chapterLabel: 'Ch. 2',
        chapterIndex: 1,
        page: 3,
        totalPages: 10,
      );
      await pumpEventQueue();

      expect(
        provider.continueEntries
            .firstWhere((b) => b.key == 'a')
            .lastChapterId,
        'chapter-2',
      );
      expect(identical(provider.all, provider.all), isTrue,
          reason: 'the list is rebuilt once per change, not per read');
    });

    test('category names follow the assignments', () async {
      service.emit([
        _bookmark('a', categories: ['Reading']),
        _bookmark('b', categories: ['Reading', 'Seinen']),
      ]);
      await pumpEventQueue();

      expect(provider.categoryNames, ['Reading', 'Seinen']);
    });

    test('the local tier feeds the stats views', () async {
      final local = _FakeLocalStore();
      final localProvider = BookmarkProvider(
        uid: 'u2',
        store: _FakeService(),
        localProgress: local,
      );
      addTearDown(localProvider.dispose);
      local.seed(_bookmark('local-only'));
      await localProvider.ensureLocalProgressLoaded();
      await pumpEventQueue();

      expect(localProvider.localEntriesForStats.length, 1);
      expect(localProvider.continueEntries.length, 1);
      expect(localProvider.continueEntries.first.key, 'local-only');
    });
  });
}
