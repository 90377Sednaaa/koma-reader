import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';

class _FakeFirestoreService extends BookmarkStore {
  final Map<String, Bookmark> store = {};
  final StreamController<List<Bookmark>> _controller =
      StreamController<List<Bookmark>>.broadcast();

  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {
    store[bookmark.key] = bookmark;
    _controller.add(store.values.toList());
  }

  @override
  Future<void> deleteBookmark(String key) async {
    store.remove(key);
    _controller.add(store.values.toList());
  }

  @override
  Stream<List<Bookmark>> streamBookmarks() => _controller.stream;
}

class _FakeLocalProgressStore implements LocalProgressStore {
  final Map<String, Bookmark> backing = {};

  @override
  Future<void> load() async {}

  @override
  Bookmark? get(String key) => backing[key];

  @override
  List<Bookmark> entries() => backing.values.toList();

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
}

void main() {
  group('BookmarkProvider.migrateBookmark', () {
    test('writes new bookmark and removes old bookmark when removeOriginal is true', () async {
      final service = _FakeFirestoreService();
      final local = _FakeLocalProgressStore();
      final provider = BookmarkProvider(
        uid: 'user_1',
        store: service,
        localProgress: local,
      );

      final oldBookmark = Bookmark(
        key: 'mkold',
        title: 'Old Title',
        sourceId: 'source_gamma',
        sourceKey: 'old',
      );
      final newBookmark = Bookmark(
        key: 'wcnew',
        title: 'New Title',
        sourceId: 'source_alpha',
        sourceKey: 'new',
      );

      // Seed old bookmark in provider
      await provider.toggleEntry(
        key: oldBookmark.key,
        sourceId: oldBookmark.sourceId,
        sourceKey: oldBookmark.sourceKey,
        title: oldBookmark.title,
        coverUrl: '',
      );
      expect(provider.isBookmarkedKey('mkold'), isTrue);

      await provider.migrateBookmark(
        oldBookmark: oldBookmark,
        newBookmark: newBookmark,
        removeOriginal: true,
      );

      expect(provider.isBookmarkedKey('wcnew'), isTrue);
      expect(provider.isBookmarkedKey('mkold'), isFalse);
    });

    test('retains old bookmark when removeOriginal is false', () async {
      final service = _FakeFirestoreService();
      final local = _FakeLocalProgressStore();
      final provider = BookmarkProvider(
        uid: 'user_1',
        store: service,
        localProgress: local,
      );

      final oldBookmark = Bookmark(
        key: 'mkold',
        title: 'Old Title',
        sourceId: 'source_gamma',
        sourceKey: 'old',
      );
      final newBookmark = Bookmark(
        key: 'wcnew',
        title: 'New Title',
        sourceId: 'source_alpha',
        sourceKey: 'new',
      );

      await provider.toggleEntry(
        key: oldBookmark.key,
        sourceId: oldBookmark.sourceId,
        sourceKey: oldBookmark.sourceKey,
        title: oldBookmark.title,
        coverUrl: '',
      );

      await provider.migrateBookmark(
        oldBookmark: oldBookmark,
        newBookmark: newBookmark,
        removeOriginal: false,
      );

      expect(provider.isBookmarkedKey('wcnew'), isTrue);
      expect(provider.isBookmarkedKey('mkold'), isTrue);
    });
  });
}
