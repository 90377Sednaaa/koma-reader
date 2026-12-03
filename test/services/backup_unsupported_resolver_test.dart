import 'package:flutter_test/flutter_test.dart';

import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/services/backup/backup_model.dart';
import 'package:koma/services/backup/backup_unsupported_resolver.dart';
import 'package:koma/services/chapter_source.dart';

class _FakeTestSearchSource extends ChapterSource {
  _FakeTestSearchSource(this.id, this.entries);
  @override final String id;
  final List<SourceEntry> entries;
  @override String get name => id;
  @override
  String get keyPrefix => switch (id) {
        'source_alpha' => 'wc',
        'source_gamma' => 'mk',
        _ => id.substring(0, 2),
      };
  @override Map<String, String> get imageHeaders => const {};
  @override List<String> get knownGenres => const [];

  @override
  Future<List<SourceEntry>> search(String q,
      {Map<String, dynamic> extraParams = const {}}) async {
    return entries
        .where((e) => e.title.toLowerCase().contains(q.toLowerCase()))
        .toList();
  }

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();

  @override
  Future<List<Chapter>> chapters(SourceEntry e) async => const [];

  @override
  Future<List<String>> pages(Chapter c) async => const [];
}

void main() {
  final wcSource = _FakeTestSearchSource('source_alpha', [
    const SourceEntry(
      sourceId: 'source_alpha',
      key: 'solo-leveling',
      title: 'Solo Leveling',
      coverUrl: 'https://example.com/sl.jpg',
    ),
    const SourceEntry(
      sourceId: 'source_alpha',
      key: 'tower-of-god',
      title: 'Tower of God',
      coverUrl: 'https://example.com/tog.jpg',
    ),
  ]);

  final mkSource = _FakeTestSearchSource('source_gamma', [
    const SourceEntry(
      sourceId: 'source_gamma',
      key: 'omniscient-reader',
      title: 'Omniscient Reader',
      coverUrl: 'https://example.com/orv.jpg',
    ),
  ]);

  final parentBackup = MihonBackup(
    manga: [],
    categories: ['Action', 'Manhwa', 'Favorites'],
  );

  test('matchOnSources finds matching entry across available sources', () async {
    final resolver = BackupUnsupportedResolver(sources: [wcSource, mkSource]);

    final match1 = await resolver.matchOnSources('Solo Leveling');
    expect(match1?.key, 'solo-leveling');
    expect(match1?.sourceId, 'source_alpha');

    final match2 = await resolver.matchOnSources('Omniscient Reader');
    expect(match2?.key, 'omniscient-reader');
    expect(match2?.sourceId, 'source_gamma');

    final match3 = await resolver.matchOnSources('Unknown Title');
    expect(match3, isNull);
  });

  test('resolveToBookmark preserves categories and reading progress', () {
    final resolver = BackupUnsupportedResolver(sources: [wcSource]);

    final unsupportedManga = MihonBackupManga(
      source: 999999999, // Unknown Mihon source ID
      url: '/manga/solo-leveling',
      title: 'Solo Leveling',
      thumbnailUrl: 'https://example.com/old.jpg',
      viewer: 0,
      chapters: [
        MihonBackupChapter(url: '/ch/1', name: 'Ch. 1', read: true),
        MihonBackupChapter(url: '/ch/2', name: 'Ch. 2', read: true),
        MihonBackupChapter(url: '/ch/3', name: 'Ch. 3', read: false),
      ],
      categories: [1, 2], // 'Manhwa', 'Favorites'
      historyUrl: '/ch/2',
      historyLastReadMs: 1690000000000,
    );

    final bookmark = resolver.resolveToBookmark(
      manga: unsupportedManga,
      parent: parentBackup,
      matchedEntry: wcSource.entries.first,
      matchedSource: wcSource,
    );

    expect(bookmark.key, 'wcsolo-leveling');
    expect(bookmark.sourceId, 'source_alpha');
    expect(bookmark.sourceKey, 'solo-leveling');
    expect(bookmark.lastChapterIndex, 2);
    expect(bookmark.chapterCount, 3);
    expect(bookmark.categories, ['Manhwa', 'Favorites']);
    expect(bookmark.updatedAt.millisecondsSinceEpoch, 1690000000000);
  });

  test('resolveToBookmark merges monotonically with existing library title (strict deduplication)', () {
    final existingBookmark = Bookmark(
      key: 'mksolo-leveling', // Already in library on SourceGamma
      title: 'Solo Leveling',
      sourceId: 'source_gamma',
      sourceKey: 'solo-leveling',
      status: 'READING',
      pinnedChapterId: 'ch-pin',
      pinnedChapterIndex: 1,
      categories: ['Action'],
      updatedAt: DateTime.fromMillisecondsSinceEpoch(1600000000000),
    );

    final resolver = BackupUnsupportedResolver(
      sources: [wcSource],
      existingBookmarks: {existingBookmark.key: existingBookmark},
    );

    final unsupportedManga = MihonBackupManga(
      source: 88888888,
      url: '/manga/solo-leveling',
      title: 'Solo Leveling',
      thumbnailUrl: '',
      viewer: 0,
      chapters: [
        MihonBackupChapter(url: '/ch/1', name: 'Ch. 1', read: true),
        MihonBackupChapter(url: '/ch/2', name: 'Ch. 2', read: true),
      ],
      categories: [0, 1], // 'Action', 'Manhwa'
      historyUrl: '/ch/2',
      historyLastReadMs: 1700000000000,
    );

    final merged = resolver.resolveToBookmark(
      manga: unsupportedManga,
      parent: parentBackup,
      matchedEntry: wcSource.entries.first,
      matchedSource: wcSource,
    );

    // Monotonic merge: preserves existing key, pins, status, and unions categories!
    expect(merged.key, 'mksolo-leveling');
    expect(merged.status, 'READING');
    expect(merged.pinnedChapterId, 'ch-pin');
    expect(merged.categories, containsAll(['Action', 'Manhwa']));
    expect(merged.updatedAt.millisecondsSinceEpoch, 1700000000000);
  });

  test('autoResolveAll divides unsupported manga into resolved and unresolved lists', () async {
    final resolver = BackupUnsupportedResolver(sources: [wcSource, mkSource]);

    final mangaList = [
      MihonBackupManga(
        source: 111,
        url: '/manga/solo',
        title: 'Solo Leveling',
        thumbnailUrl: '',
        viewer: 0,
        chapters: const [],
        categories: const [],
        historyUrl: '',
        historyLastReadMs: 0,
      ),
      MihonBackupManga(
        source: 222,
        url: '/manga/nonexistent',
        title: 'Completely Nonexistent Series 12345',
        thumbnailUrl: '',
        viewer: 0,
        chapters: const [],
        categories: const [],
        historyUrl: '',
        historyLastReadMs: 0,
      ),
    ];

    final result = await resolver.autoResolveAll(
      unsupportedManga: mangaList,
      parent: parentBackup,
    );

    expect(result.resolvedCount, 1);
    expect(result.resolvedBookmarks.first.title, 'Solo Leveling');
    expect(result.unresolvedCount, 1);
    expect(result.unresolvedManga.first.title, 'Completely Nonexistent Series 12345');
  });
}
