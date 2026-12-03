import 'package:koma/models/bookmark.dart';
import 'package:koma/screens/library/library_pipeline.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Bookmark b(String key, String title,
        {DateTime? at, int index = 0, String status = ''}) =>
    Bookmark(
      key: key,
      title: title,
      status: status,
      updatedAt: at ?? DateTime(2026, 1, 1),
      lastChapterIndex: index,
    );

void main() {
  final items = [
    b('a', 'Berserk', at: DateTime(2026, 3, 1), index: 4),
    b('b', 'anime chronicles', at: DateTime(2026, 2, 1), index: 9),
    b('c', 'One Piece', at: DateTime(2026, 1, 15), index: 1,
        status: 'reading'),
  ];

  test('search filters case-insensitively on title', () {
    final out = applyLibraryPipeline(
        items, const LibraryQuery(search: 'piece'));
    expect(out.map((x) => x.key), ['c']);
  });

  test('sorts: recentlyUpdated default, title, progress', () {
    expect(applyLibraryPipeline(items, const LibraryQuery())
        .map((x) => x.key), ['a', 'b', 'c']);
    expect(
        applyLibraryPipeline(items,
                const LibraryQuery(sort: LibrarySort.title))
            .map((x) => x.key),
        ['b', 'a', 'c']);
    expect(
        applyLibraryPipeline(items,
                const LibraryQuery(sort: LibrarySort.progress))
            .map((x) => x.key),
        ['b', 'a', 'c']);
  });

  test('status filter keeps only matching; empty shows all', () {
    expect(
        applyLibraryPipeline(items,
                const LibraryQuery(statusFilters: {'reading'}))
            .map((x) => x.key),
        ['c']);
    expect(applyLibraryPipeline(items,
        const LibraryQuery(statusFilters: {})), hasLength(3));
  });

  test('pipeline composes search + status + sort', () {
    final out = applyLibraryPipeline(
      items,
      const LibraryQuery(
          search: 'e', sort: LibrarySort.title, statusFilters: {}),
    );
    expect(out.map((x) => x.key), ['b', 'a', 'c']);
  });

  test('sort direction flips ascending and descending cleanly', () {
    expect(
      applyLibraryPipeline(
        items,
        const LibraryQuery(sort: LibrarySort.title, ascending: false),
      ).map((x) => x.key),
      ['c', 'a', 'b'],
    );
    expect(
      applyLibraryPipeline(
        items,
        const LibraryQuery(
            sort: LibrarySort.recentlyUpdated, ascending: true),
      ).map((x) => x.key),
      ['c', 'b', 'a'],
    );
  });

  test('totalChapters sort and quick filters work together', () {
    final rich = [
      Bookmark(
        key: 'x',
        title: 'Alpha',
        chapterCount: 100,
        lastChapterId: 'c1',
        completedChapterIds: const ['c1'],
      ),
      Bookmark(
        key: 'y',
        title: 'Beta',
        chapterCount: 25,
      ),
      Bookmark(
        key: 'z',
        title: 'Gamma',
        chapterCount: 50,
        lastChapterId: 'c1',
        completedChapterIds: const ['c1', 'c2'],
      ),
    ];

    expect(
      applyLibraryPipeline(
        rich,
        const LibraryQuery(sort: LibrarySort.totalChapters),
      ).map((x) => x.key),
      ['x', 'z', 'y'],
    );
    expect(
      applyLibraryPipeline(
        rich,
        const LibraryQuery(startedOnly: true, unreadOnly: true),
      ).map((x) => x.key),
      ['x', 'z'],
    );
    expect(
      applyLibraryPipeline(
        rich,
        const LibraryQuery(downloadedOnly: true, trackedOnly: true),
        isDownloaded: (b) => b.key != 'y',
        isTracked: (b) => b.key == 'z',
      ).map((x) => x.key),
      ['z'],
    );
  });

  test('LibraryDisplayPrefs persists and reloads from SharedPreferences', () async {
    SharedPreferences.setMockInitialValues({});
    const saved = LibraryDisplayPrefs(
      displayMode: LibraryDisplayMode.compactGrid,
      itemsPerRow: 3,
      showDownloadedBadge: false,
      showUnreadBadge: true,
      showTrackerBadge: false,
      showCategoryTabs: false,
      showItemCount: false,
    );
    await saved.save();

    final loaded = await LibraryDisplayPrefs.load();
    expect(loaded.displayMode, LibraryDisplayMode.compactGrid);
    expect(loaded.itemsPerRow, 3);
    expect(loaded.showDownloadedBadge, isFalse);
    expect(loaded.showUnreadBadge, isTrue);
    expect(loaded.showTrackerBadge, isFalse);
    expect(loaded.showCategoryTabs, isFalse);
    expect(loaded.showItemCount, isFalse);
  });
}
