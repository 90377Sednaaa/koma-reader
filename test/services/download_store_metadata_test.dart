import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/download_store.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('recordTitleMetadata persists full metadata and chapter catalog across reload',
      () async {
    final store = DownloadStore();
    await store.recordTitle(
      'wc123',
      sourceId: 'source_alpha',
      title: 'Frieren',
      coverUrl: 'https://cdn.test/cover.jpg',
      sourceKey: '123',
    );
    await store.recordChapter(
      'wc123',
      'ch-2',
      label: 'Chapter 2',
      number: 2,
      pages: const ['https://cdn.test/p0.jpg'],
      bytes: 1024,
    );

    final meta = const UnifiedMangaMetadata(
      id: 118586,
      titleEnglish: 'Frieren: Beyond Journey\'s End',
      coverUrl: 'https://cdn.test/cover.jpg',
      description: 'An elf mage journeys after defeating the Demon King.',
      genres: ['Adventure', 'Drama', 'Fantasy'],
      authors: ['Kanehito Yamada', 'Tsukasa Abe'],
      status: 'Ongoing',
      format: 'Manga',
      averageScore: 89,
    );
    final allChapters = [
      Chapter(
        id: 'ch-1',
        number: 1,
        title: 'The Journey\'s End',
        publishedAt: DateTime.utc(2020, 4, 28),
      ),
      Chapter(
        id: 'ch-2',
        number: 2,
        title: 'It Didn\'t Have to Be Magic',
        publishedAt: DateTime.utc(2020, 5, 5),
      ),
      Chapter(
        id: 'ch-3',
        number: 3,
        title: 'Killing Magic',
        publishedAt: DateTime.utc(2020, 5, 12),
      ),
    ];

    await store.recordTitleMetadata(
      'wc123',
      metadata: meta,
      entry: const SourceEntry(
        sourceId: 'source_alpha',
        key: '123',
        title: 'Frieren',
        coverUrl: 'https://cdn.test/cover.jpg',
        description: 'An elf mage journeys after defeating the Demon King.',
        authors: ['Kanehito Yamada', 'Tsukasa Abe'],
        genres: ['Adventure', 'Drama', 'Fantasy'],
        status: 'Ongoing',
      ),
      allChapters: allChapters,
    );

    // Reload from SharedPreferences to verify durability.
    final reloaded = DownloadStore();
    await reloaded.load();

    final restoredMeta = reloaded.metadataFor('wc123');
    expect(restoredMeta, isNotNull);
    expect(restoredMeta!.genres, ['Adventure', 'Drama', 'Fantasy']);
    expect(restoredMeta.authors, ['Kanehito Yamada', 'Tsukasa Abe']);
    expect(restoredMeta.status, 'Ongoing');
    expect(restoredMeta.averageScore, 89);

    final restoredEntry = reloaded.sourceEntryFor('wc123');
    expect(restoredEntry, isNotNull);
    expect(restoredEntry!.genres, ['Adventure', 'Drama', 'Fantasy']);
    expect(restoredEntry.authors, ['Kanehito Yamada', 'Tsukasa Abe']);
    expect(restoredEntry.description, contains('Demon King'));

    // Full catalog has all 3 chapters with true publish dates, while only ch-2 is downloaded.
    final catalog = reloaded.catalogChaptersFor('wc123');
    expect(catalog.map((c) => c.id), ['ch-1', 'ch-2', 'ch-3']);
    expect(catalog.last.publishedAt?.toUtc(), DateTime.utc(2020, 5, 12));
    expect(reloaded.isDownloaded('wc123', 'ch-2'), isTrue);
    expect(reloaded.isDownloaded('wc123', 'ch-1'), isFalse);
  });

  test('recordTitle preserves previously cached metadata and chapter catalog',
      () async {
    final store = DownloadStore();
    await store.recordTitle(
      'wc1',
      sourceId: 'source_alpha',
      title: 'Test',
      coverUrl: '',
    );
    await store.recordTitleMetadata(
      'wc1',
      allChapters: [Chapter(id: 'c1', number: 1, title: 'Ch 1')],
    );
    await store.recordTitle(
      'wc1',
      sourceId: 'source_alpha',
      title: 'Test Updated',
      coverUrl: 'https://cdn.test/new.jpg',
    );
    expect(store.catalogChaptersFor('wc1').map((c) => c.id), ['c1']);
  });
}
