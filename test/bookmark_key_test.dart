import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StrictKeyBookmarkStore extends BookmarkStore {
  final Map<String, Bookmark> saved = {};

  static void _assertValidDocId(String key) {
    if (key.contains('/')) {
      throw ArgumentError.value(key, 'key', 'Document id must not contain "/"');
    }
  }

  @override
  Stream<List<Bookmark>> streamBookmarks() =>
      Stream.value(saved.values.toList());

  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {
    _assertValidDocId(bookmark.key);
    saved[bookmark.key] = bookmark;
  }

  @override
  Future<void> deleteBookmark(String key) async {
    _assertValidDocId(key);
    saved.remove(key);
  }
}

void main() {
  group('Bookmark.keyFor', () {
    test('keys stay stable per source prefix', () {
      expect(Bookmark.keyFor(prefix: 'loc', key: 'uuid-1'), 'locuuid-1');
      expect(Bookmark.keyFor(prefix: 'mhn1', key: 's01'), 'mhn1s01');
    });

    test('legacy numeric forms are unchanged', () {
      expect(Bookmark.keyFor(malId: 42), 'mal42');
      expect(
        Bookmark.keyFor(malId: 42, mdMangaId: 'abc'),
        'mdabc',
      );
    });

    test('community source URL keys escape slashes into valid single-segment IDs', () {
      final pathKey = Bookmark.keyFor(
        prefix: 'mhn1abc',
        key: '/manga/sample-series.1234',
      );
      expect(pathKey, 'mhn1abc%2Fmanga%2Fsample-series.1234');
      expect(pathKey.contains('/'), isFalse);

      final urlKey = Bookmark.keyFor(
        prefix: 'mhn1abc',
        key: 'https://example.org/manga/foo',
      );
      expect(urlKey.contains('/'), isFalse);

      // Escaping '%' first keeps keys injective (no collision with literal %2F).
      expect(
        Bookmark.keyFor(prefix: 'mhn1abc', key: '%2Fa'),
        isNot(Bookmark.keyFor(prefix: 'mhn1abc', key: '/a')),
      );
    });
  });

  group('Community source bookmark persistence', () {
    test('toggleEntry persists community source key locally', () async {
      SharedPreferences.setMockInitialValues({});
      final store = _StrictKeyBookmarkStore();
      final provider = BookmarkProvider(
        store: store,
        localProgress: LocalProgressStore(),
      );
      addTearDown(provider.dispose);

      const sourceKey = '/manga/sample-series.1234';
      final key = Bookmark.keyFor(prefix: 'mhn1abc', key: sourceKey);
      await provider.toggleEntry(
        key: key,
        sourceId: 'mihon_12345',
        sourceKey: sourceKey,
        title: 'Sample Series',
        coverUrl: 'https://example.com/cover.jpg',
      );

      expect(store.saved.containsKey(key), isTrue);
      expect(store.saved[key]!.sourceKey, sourceKey);
    });
  });

  group('Bookmark source identity round-trip', () {
    test('toMap/fromMap preserve sourceId & sourceKey', () {
      final b = Bookmark(
        key: 'mhn1s01',
        title: 'Sample Title',
        coverUrl: 'https://example.com/c.jpg',
        sourceId: 'mihon_12345',
        sourceKey: 's01',
        lastChapterId: '/chapters/z',
        lastChapterLabel: 'Chapter 326',
        lastChapterIndex: 5,
        page: 3,
        totalPages: 18,
        updatedAt: DateTime.fromMillisecondsSinceEpoch(1700000000000),
      );
      final restored = Bookmark.fromMap(b.key, b.toMap());
      expect(restored.sourceId, 'mihon_12345');
      expect(restored.sourceKey, 's01');
      expect(restored.lastChapterIndex, 5);
      expect(restored.page, 3);
    });

    test('legacy docs without source fields still load', () {
      final restored = Bookmark.fromMap('mal42', {
        'title': 'Old bookmark',
        'coverUrl': '',
        'malId': 42,
        'lastPage': 0,
        'totalPages': 0,
      });
      expect(restored.sourceId, isEmpty);
      expect(restored.sourceKey, isEmpty);
      expect(restored.title, 'Old bookmark');
    });
  });

  group('Bookmark completion round-trip', () {
    test('completed chapter ids survive map round-trip', () {
      final bookmark = Bookmark(
        key: 'loc1',
        title: 'Series',
        completedChapterIds: const ['chapter-1', 'chapter-2'],
      );
      final restored = Bookmark.fromMap(bookmark.key, bookmark.toMap());
      expect(restored.completedChapterIds, ['chapter-1', 'chapter-2']);
      expect(restored.isChapterCompleted('chapter-2'), isTrue);
    });

    test('old bookmark maps default to no completed chapters', () {
      final restored = Bookmark.fromMap('mal42', const {'title': 'Old'});
      expect(restored.completedChapterIds, isEmpty);
    });
  });
}
