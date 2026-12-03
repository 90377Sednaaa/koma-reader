// Test double: the broadcast controller lives for the whole file.
// ignore_for_file: close_sinks

import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _CapturingFirestore extends BookmarkStore {
  final controller = StreamController<List<Bookmark>>.broadcast();
  final upserts = <Bookmark>[];
  @override
  Stream<List<Bookmark>> streamBookmarks() => controller.stream;
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {
    upserts.add(bookmark);
  }
  @override
  Future<void> deleteBookmark(String key) async {}
}

Bookmark _b(String key, String title, {List<String> categories = const []}) =>
    Bookmark(key: key, title: title, categories: categories);

void main() {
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
    final firestore = _CapturingFirestore();
    final bookmarks = BookmarkProvider(
        uid: 'u', store: firestore, localProgress: LocalProgressStore());
    addTearDown(bookmarks.dispose);
    bookmarks.startListening();
    firestore.controller.add([_b('mdA', 'Berserk'), _b('mdB', 'Catcher')]);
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
    final firestore = _CapturingFirestore();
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
    final firestore = _CapturingFirestore();
    final bookmarks = BookmarkProvider(
        uid: 'u', store: firestore, localProgress: LocalProgressStore());
    addTearDown(bookmarks.dispose);
    bookmarks.startListening();
    firestore.controller.add([
      _b('mdA', 'Berserk', categories: ['zeta', 'Alpha']),
      _b('mdB', 'Catcher', categories: ['Beta']),
    ]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(bookmarks.categoryNames, ['Alpha', 'Beta', 'zeta']);
  });
}
