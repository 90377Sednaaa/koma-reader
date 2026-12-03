import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/services/download_store.dart';

const _pages = [
  'https://img.example.com/wc/p0.jpg',
  'https://img.example.com/wc/p1.png?token=abc',
  'https://img.example.com/wc/p2',
];

void main() {
  late Map<String, Object> backing;

  setUp(() {
    backing = {};
    SharedPreferences.setMockInitialValues(backing);
  });

  Future<DownloadStore> fresh() async {
    final store = DownloadStore();
    await store.load();
    return store;
  }

  test('recordTitle + recordChapter make a chapter readable back', () async {
    final store = await fresh();
    await store.recordTitle('wcS1',
        sourceId: 'source_alpha', title: 'Soloist', coverUrl: 'c.jpg');
    await store.recordChapter('wcS1', 'ch1',
        label: 'Ch. 1', number: 1, pages: _pages, bytes: 3000);

    expect(store.isDownloaded('wcS1', 'ch1'), isTrue);
    expect(store.pagesFor('wcS1', 'ch1'), _pages);
    expect(store.chapterCount('wcS1'), 1);
    expect(store.bytesFor('wcS1'), 3000);
    expect(store.totalChapterCount, 1);
    expect(store.totalBytes, 3000);
  });

  test('records persist across store instances', () async {
    final store = await fresh();
    await store.recordTitle('mdA',
        sourceId: 'source_beta', title: 'Berserk', coverUrl: '');
    await store.recordChapter('mdA', 'c9',
        label: 'Ch. 9', number: 9, pages: _pages, bytes: 100);

    // A new instance over the same prefs (same backing map) sees it.
    final second = DownloadStore();
    await second.load();
    expect(second.isDownloaded('mdA', 'c9'), isTrue);
    expect(second.titleOf('mdA')?['title'], 'Berserk');
  });

  test('pageGroupsFor returns the recorded page groups', () async {
    final store = await fresh();
    await store.recordTitle('mkakS1',
        sourceId: 'source_delta', title: 'Split', coverUrl: '');
    await store.recordChapter('mkakS1', 'ch1',
        label: 'Ch. 1',
        number: 1,
        pages: _pages,
        groups: [
          [_pages[0], _pages[1]],
          [_pages[2]],
        ],
        bytes: 3000);

    expect(store.pageGroupsFor('mkakS1', 'ch1'), [
      [_pages[0], _pages[1]],
      [_pages[2]],
    ]);
    // The flat list still drives the file index.
    expect(store.pathForUrl(_pages[1]), 'mkakS1/ch1/1.png');
  });

  test('pageGroupsFor falls back to one url per page for legacy rows',
      () async {
    final store = await fresh();
    await store.recordTitle('wcS1',
        sourceId: 'source_alpha', title: 'Soloist', coverUrl: '');
    await store.recordChapter('wcS1', 'ch1',
        label: 'Ch. 1', number: 1, pages: _pages, bytes: 3000);

    expect(store.pageGroupsFor('wcS1', 'ch1'), [
      [_pages[0]],
      [_pages[1]],
      [_pages[2]],
    ]);
    expect(store.pageGroupsFor('wcS1', 'missing'), isNull);
  });

  test('re-recording a chapter replaces it and refreshes the url index',
      () async {
    final store = await fresh();
    await store.recordTitle('wcS1',
        sourceId: 'source_alpha', title: 'Soloist', coverUrl: '');
    await store.recordChapter('wcS1', 'ch1',
        label: 'Ch. 1', number: 1, pages: _pages, bytes: 3000);
    final updated = _pages.sublist(0, 2);
    await store.recordChapter('wcS1', 'ch1',
        label: 'Ch. 1', number: 1, pages: updated, bytes: 2000);

    expect(store.pagesFor('wcS1', 'ch1'), updated);
    expect(store.totalBytes, 2000);
    // The dropped url no longer resolves; remaining ones do.
    expect(store.pathForUrl(_pages[2]), isNull);
    expect(store.pathForUrl(_pages[0]), 'wcS1/ch1/0.jpg');
  });

  test('pathForUrl strips queries and honors extensions', () async {
    final store = await fresh();
    await store.recordTitle('wcS1',
        sourceId: 'source_alpha', title: 'Soloist', coverUrl: '');
    await store.recordChapter('wcS1', 'ch1',
        label: 'Ch. 1', number: 1, pages: _pages, bytes: 3000);

    expect(store.pathForUrl(_pages[0]), 'wcS1/ch1/0.jpg');
    expect(store.pathForUrl(_pages[1]), 'wcS1/ch1/1.png');
    expect(store.pathForUrl(_pages[2]), 'wcS1/ch1/2.jpg');
    expect(store.pathForUrl('https://other.example.com/x.jpg'), isNull);
  });

  test('removeChapter drops one chapter and its url entries', () async {
    final store = await fresh();
    await store.recordTitle('wcS1',
        sourceId: 'source_alpha', title: 'Soloist', coverUrl: '');
    await store.recordChapter('wcS1', 'ch1',
        label: 'Ch. 1', number: 1, pages: _pages, bytes: 1000);
    await store.recordChapter('wcS1', 'ch2',
        label: 'Ch. 2', number: 2, pages: _pages, bytes: 2000);

    await store.removeChapter('wcS1', 'ch1');

    expect(store.isDownloaded('wcS1', 'ch1'), isFalse);
    expect(store.isDownloaded('wcS1', 'ch2'), isTrue);
    expect(store.totalBytes, 2000);
    expect(store.pathForUrl(_pages[0]), 'wcS1/ch2/0.jpg');
  });

  test('removeTitle and clearAll empty the registry', () async {
    final store = await fresh();
    await store.recordTitle('wcS1',
        sourceId: 'source_alpha', title: 'Soloist', coverUrl: '');
    await store.recordChapter('wcS1', 'ch1',
        label: 'Ch. 1', number: 1, pages: _pages, bytes: 1000);
    await store.recordTitle('mdA',
        sourceId: 'source_beta', title: 'Berserk', coverUrl: '');
    await store.recordChapter('mdA', 'c1',
        label: 'Ch. 1', number: 1, pages: _pages, bytes: 500);

    await store.removeTitle('wcS1');
    expect(store.totalChapterCount, 1);
    expect(store.pathForUrl(_pages[0]), 'mdA/c1/0.jpg');

    await store.clearAll();
    expect(store.totalChapterCount, 0);
    expect(store.totalBytes, 0);
    expect(store.pathForUrl(_pages[0]), isNull);
  });

  test('pathForUrl sanitizes key and chapterId containing colons or slashes', () async {
    final store = await fresh();
    await store.recordTitle('wc:01J23',
        sourceId: 'source_alpha', title: 'Soloist', coverUrl: 'cover.jpg');
    await store.recordChapter('wc:01J23', '/chapters/ch:1',
        label: 'Ch. 1', number: 1, pages: _pages, bytes: 3000);

    expect(store.pathForUrl(_pages[0]), 'wc_01J23/_chapters_ch_1/0.jpg');
  });

  test('chaptersFor reconstructs Chapter models in ascending chapter order', () async {
    final store = await fresh();
    await store.recordTitle('wc:01J23',
        sourceId: 'source_alpha', title: 'Soloist', coverUrl: 'cover.jpg');
    await store.recordChapter('wc:01J23', 'ch2',
        label: 'Ch. 2', number: 2.0, pages: ['p1.jpg', 'p2.jpg'], bytes: 2000);
    await store.recordChapter('wc:01J23', 'ch1',
        label: 'Ch. 1', number: 1.0, pages: ['p0.jpg'], bytes: 1000);

    final chapters = store.chaptersFor('wc:01J23');
    expect(chapters.length, 2);
    expect(chapters[0].id, 'ch1');
    expect(chapters[0].number, 1.0);
    expect(chapters[0].pageCount, 1);
    expect(chapters[1].id, 'ch2');
    expect(chapters[1].number, 2.0);
    expect(chapters[1].pageCount, 2);
  });

  test('sourceEntryFor reconstructs SourceEntry from stored title data', () async {
    final store = await fresh();
    await store.recordTitle('wc:01J23',
        sourceId: 'source_alpha', title: 'Soloist', coverUrl: 'https://example.com/cover.jpg');

    final entry = store.sourceEntryFor('wc:01J23');
    expect(entry, isNotNull);
    expect(entry!.sourceId, 'source_alpha');
    expect(entry.key, '01J23');
    expect(entry.title, 'Soloist');
    expect(entry.coverUrl, 'https://example.com/cover.jpg');
  });

  test('findKeyByTitle finds key by matching title', () async {
    final store = await fresh();
    await store.recordTitle('wc:01J23',
        sourceId: 'source_alpha', title: 'Solo Leveling', coverUrl: 'cover.jpg');

    expect(store.findKeyByTitle('Solo Leveling'), 'wc:01J23');
    expect(store.findKeyByTitle('solo leveling'), 'wc:01J23');
    expect(store.findKeyByTitle('Unknown'), isNull);
  });
}
