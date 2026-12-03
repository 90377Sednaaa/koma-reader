import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';

class _FakeFirestoreService extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() => const Stream.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

class _FakeLocalProgressStore implements LocalProgressStore {
  final Map<String, Bookmark> _map = {};
  @override Future<void> load() async {}
  @override Bookmark? get(String key) => _map[key];
  @override List<Bookmark> entries() => _map.values.toList();
  @override Future<void> upsert(Bookmark bookmark) async => _map[bookmark.key] = bookmark;
  @override Future<void> remove(String key) async => _map.remove(key);
  @override Future<void> clear() async => _map.clear();
}

void main() {
  test('toggleEntry saves canonical title and permanent cover URL into bookmark', () async {
    final provider = BookmarkProvider(
      uid: 'test_user',
      store: _FakeFirestoreService(),
      localProgress: _FakeLocalProgressStore(),
    );
    await provider.ensureLocalProgressLoaded();

    await provider.toggleEntry(
      key: 'wc123',
      sourceId: 'source_alpha',
      sourceKey: '123',
      title: 'Frieren: Beyond Journey\'s End',
      coverUrl: 'https://s4.anilist.co/cover_hd.jpg',
    );

    final bookmark = provider.progressFor('wc123');
    expect(bookmark, isNotNull);
    expect(bookmark!.title, 'Frieren: Beyond Journey\'s End');
    expect(bookmark.coverUrl, 'https://s4.anilist.co/cover_hd.jpg');
    expect(bookmark.sourceId, 'source_alpha');
    expect(bookmark.sourceKey, '123');
  });
}
