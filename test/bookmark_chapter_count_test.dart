import 'package:flutter_test/flutter_test.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';

class _FakeFirestore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      const Stream<List<Bookmark>>.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
  @override
  Future<void> deleteBookmark(String key) async {}
}

Bookmark _row(Map<String, dynamic> map) => Bookmark.fromMap('k', map);

void main() {
  test('chapterCount round-trips through the codec (legacy docs decode 0)',
      () {
    final legacy = _row({'title': 'Old'});
    expect(legacy.chapterCount, 0);
    expect(legacy.unreadCount, 0);

    final fresh = _row({
      'title': 'New',
      'chapterCount': 12,
      'completedChapterIds': ['c1', 'c2']
    });
    expect(fresh.chapterCount, 12);
    expect(fresh.unreadCount, 10);

    final over =
        _row({'chapterCount': 3, 'completedChapterIds': ['a', 'b', 'c', 'd']});
    // A delete or list glitch must never render a negative badge.
    expect(over.unreadCount, 0);
  });

  test('saveProgress persists the chapter total the reader hands it',
      () async {
    final provider = BookmarkProvider(
        uid: 'u', store: _FakeFirestore(), localProgress: LocalProgressStore());
    await provider.saveProgress(
      manga: const Manga(id: 0, title: 'Soloist', coverUrl: ''),
      keyOverride: 'mdS1',
      chapterId: 'c1',
      chapterLabel: 'Chapter 1',
      chapterIndex: 0,
      page: 0,
      totalPages: 18,
      totalChapters: 140,
    );
    expect(provider.progressFor('mdS1')!.chapterCount, 140);

    // Reading on WITHOUT the count (older call sites) keeps the stored value,
    // and completing a chapter moves the unread needle down by one.
    await provider.saveProgress(
      manga: const Manga(id: 0, title: 'Soloist', coverUrl: ''),
      keyOverride: 'mdS1',
      chapterId: 'c2',
      chapterLabel: 'Chapter 2',
      chapterIndex: 1,
      page: 0,
      totalPages: 18,
      chapterCompleted: true,
    );
    expect(provider.progressFor('mdS1')!.chapterCount, 140);
    expect(provider.progressFor('mdS1')!.unreadCount, 139);
  });
}
