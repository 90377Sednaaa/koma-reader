import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';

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
}
