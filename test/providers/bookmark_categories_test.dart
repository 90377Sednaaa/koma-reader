import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _CapturingFirestore extends BookmarkStore {
  _CapturingFirestore(this._stream);
  final Stream<List<Bookmark>> _stream;
  final upserts = <Bookmark>[];
  @override
  Stream<List<Bookmark>> streamBookmarks() => _stream;
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {
    upserts.add(bookmark);
  }
  @override
  Future<void> deleteBookmark(String key) async {}
}

Bookmark _b(String key, String title, {List<String> categories = const []}) =>
    Bookmark(key: key, title: title, categories: categories);

class _FakeFirestore extends BookmarkStore {
  final Map<String, Bookmark> store = {};
  @override
  Stream<List<Bookmark>> streamBookmarks() => Stream.value(store.values.toList());
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async => store[bookmark.key] = bookmark;
  @override
  Future<void> upsertBookmarks(List<Bookmark> bookmarks) async {
    for (final b in bookmarks) {
      store[b.key] = b;
    }
  }
  @override
  Future<void> deleteBookmark(String key) async => store.remove(key);
}

void main() {
  test('BookmarkProvider renameCategory renames category across all bookmarks', () async {
    final fs = _FakeFirestore();
    final provider = BookmarkProvider(uid: 'u1', store: fs, localProgress: LocalProgressStore());
    await provider.toggleEntry(key: 'b1', sourceId: 'wc', sourceKey: '1', title: 'Manga 1', coverUrl: '');
    await provider.toggleEntry(key: 'b2', sourceId: 'wc', sourceKey: '2', title: 'Manga 2', coverUrl: '');

    await provider.setCategories(key: 'b1', categories: ['Action', 'Fantasy']);
    await provider.setCategories(key: 'b2', categories: ['Action', 'Sci-Fi']);

    expect(provider.categoryNames, contains('Action'));

    await provider.renameCategory('Action', 'Adventure');

    expect(provider.categoryNames, isNot(contains('Action')));
    expect(provider.categoryNames, contains('Adventure'));
    expect(provider.forKey('b1')?.categories, contains('Adventure'));
    expect(provider.forKey('b2')?.categories, contains('Adventure'));
  });

  test('BookmarkProvider deleteCategory removes category from all bookmarks', () async {
    final fs = _FakeFirestore();
    final provider = BookmarkProvider(uid: 'u1', store: fs, localProgress: LocalProgressStore());
    await provider.toggleEntry(key: 'b1', sourceId: 'wc', sourceKey: '1', title: 'Manga 1', coverUrl: '');
    await provider.setCategories(key: 'b1', categories: ['Action', 'Fantasy']);

    await provider.deleteCategory('Action');

    expect(provider.categoryNames, isNot(contains('Action')));
    expect(provider.forKey('b1')?.categories, equals(['Fantasy']));
  });

  test('categories roundtrip through toMap/fromMap', () {
    final b =
        Bookmark(key: 'md1', title: 'T', categories: ['Reading', 'Queued']);
    expect(Bookmark.fromMap('md1', b.toMap()).categories,
        ['Reading', 'Queued']);
  });

  test('legacy docs without categories decode to empty', () {
    expect(Bookmark.fromMap('md1', {'title': 'T'}).categories, isEmpty);
  });

  test('copyWith preserves and updates categories', () {
    final b = Bookmark(key: 'k', title: 'T', categories: ['A']);
    expect(b.copyWith(title: 'X').categories, ['A']);
    expect(b.copyWith(categories: ['B']).categories, ['B']);
    // An explicit empty list CLEARS the membership (never falls back).
    expect(b.copyWith(categories: const []).categories, isEmpty);
  });

  test('pending-write merge preserves categories', () {
    final pending = Bookmark(key: 'k', title: 'T', categories: ['A']);
    final incoming = Bookmark(key: 'k', title: 'T2');
    expect(
      BookmarkProvider.mergePendingOverForTest(pending, incoming).categories,
      ['A'],
    );
  });

  testWidgets('setCategories updates the saved bookmark optimistically '
      'and persists through Firestore', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = StreamController<List<Bookmark>>.broadcast();
    addTearDown(controller.close);
    final firestore = _CapturingFirestore(controller.stream);
    final bookmarks = BookmarkProvider(
        uid: 'u', store: firestore, localProgress: LocalProgressStore());
    addTearDown(bookmarks.dispose);
    bookmarks.startListening();
    controller.add([_b('mdA', 'Berserk'), _b('mdB', 'Catcher')]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    await bookmarks.setCategories(key: 'mdA', categories: ['Reading', 'Queued']);
    expect(bookmarks.forKey('mdA')!.categories, ['Reading', 'Queued']);
    expect(firestore.upserts.last.categories, ['Reading', 'Queued']);

    // An empty list is a real write too - it clears the membership.
    await bookmarks.setCategories(key: 'mdA', categories: const []);
    expect(bookmarks.forKey('mdA')!.categories, isEmpty);
    expect(firestore.upserts.last.categories, isEmpty);
  });

  testWidgets('setCategories never creates rows for unsaved titles',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = StreamController<List<Bookmark>>.broadcast();
    addTearDown(controller.close);
    final firestore = _CapturingFirestore(controller.stream);
    final bookmarks = BookmarkProvider(
        uid: 'u', store: firestore, localProgress: LocalProgressStore());
    addTearDown(bookmarks.dispose);
    bookmarks.startListening();
    await tester.pump();

    await bookmarks.setCategories(key: 'ghost', categories: ['X']);
    expect(bookmarks.forKey('ghost'), isNull);
    // Categories live on the saved tier only - no device-local fallback.
    expect(bookmarks.progressFor('ghost'), isNull);
    expect(firestore.upserts, isEmpty);
  });

  testWidgets('categoryNames is the case-insensitively sorted union',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = StreamController<List<Bookmark>>.broadcast();
    addTearDown(controller.close);
    final firestore = _CapturingFirestore(controller.stream);
    final bookmarks = BookmarkProvider(
        uid: 'u', store: firestore, localProgress: LocalProgressStore());
    addTearDown(bookmarks.dispose);
    bookmarks.startListening();
    controller.add([
      _b('mdA', 'Berserk', categories: ['zeta', 'Alpha']),
      _b('mdB', 'Catcher', categories: ['Beta']),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(bookmarks.categoryNames, ['Alpha', 'Beta', 'zeta']);
  });
}
