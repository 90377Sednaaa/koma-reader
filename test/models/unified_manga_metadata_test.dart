import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/services/chapter_source.dart';

void main() {
  test('UnifiedMangaMetadata creates from SourceEntry fallback correctly', () {
    const entry = SourceEntry(
      sourceId: 'source_alpha',
      key: 'wc-123',
      title: 'Frieren: Beyond Journey\'s End',
      coverUrl: 'https://example.com/cover.jpg',
      description: 'Elf mage adventure',
      authors: ['Yamada Kanehito'],
      genres: ['Fantasy', 'Adventure'],
      status: 'Ongoing',
      format: 'manga',
    );

    final meta = UnifiedMangaMetadata.fromSourceEntry(entry);

    expect(meta.displayTitle(), 'Frieren: Beyond Journey\'s End');
    expect(meta.coverUrl, 'https://example.com/cover.jpg');
    expect(meta.description, 'Elf mage adventure');
    expect(meta.authors, ['Yamada Kanehito']);
    expect(meta.genres, ['Fantasy', 'Adventure']);
    expect(meta.status, 'Ongoing');
    expect(meta.format, 'Manga');
  });

  test('UnifiedMangaMetadata prefers English or Romaji title according to preference', () {
    const meta = UnifiedMangaMetadata(
      id: 108635,
      titleEnglish: 'Frieren: Beyond Journey\'s End',
      titleRomaji: 'Sousou no Frieren',
      titleNative: '葬送のフリーレン',
      titleUserPreferred: 'Sousou no Frieren',
      coverUrl: 'https://s4.anilist.co/cover.jpg',
      description: 'Clean synopsis',
      genres: ['Fantasy'],
      authors: ['Yamada Kanehito'],
      status: 'Releasing',
      format: 'Manga',
    );

    expect(meta.displayTitle(preferEnglish: true), 'Frieren: Beyond Journey\'s End');
    expect(meta.displayTitle(preferEnglish: false), 'Sousou no Frieren');
  });

  test('UnifiedMangaMetadata serializes and deserializes lossless JSON', () {
    const original = UnifiedMangaMetadata(
      id: 108635,
      titleEnglish: 'Frieren: Beyond Journey\'s End',
      titleRomaji: 'Sousou no Frieren',
      titleNative: '葬送のフリーレン',
      titleUserPreferred: 'Sousou no Frieren',
      coverUrl: 'https://s4.anilist.co/cover.jpg',
      bannerUrl: 'https://s4.anilist.co/banner.jpg',
      description: 'Clean synopsis',
      genres: ['Fantasy', 'Drama'],
      authors: ['Yamada Kanehito'],
      status: 'Releasing',
      format: 'Manga',
      averageScore: 91,
      totalChapters: 140,
    );

    final json = original.toJson();
    final restored = UnifiedMangaMetadata.fromJson(json);

    expect(restored.id, original.id);
    expect(restored.titleEnglish, original.titleEnglish);
    expect(restored.titleRomaji, original.titleRomaji);
    expect(restored.bannerUrl, original.bannerUrl);
    expect(restored.averageScore, 91);
    expect(restored.totalChapters, 140);
  });

  test('UnifiedMangaMetadata.fromSourceEntry leaves format empty when unknown and infers from genres when present', () {
    const unknownEntry = SourceEntry(
      sourceId: 'mihon_1',
      key: 'k1',
      title: 'Mystery Title',
      coverUrl: '',
    );
    expect(UnifiedMangaMetadata.fromSourceEntry(unknownEntry).format, '');

    const manhwaFromGenre = SourceEntry(
      sourceId: 'mihon_1',
      key: 'k2',
      title: 'Tower Title',
      coverUrl: '',
      genres: ['Action', 'Manhwa'],
    );
    expect(UnifiedMangaMetadata.fromSourceEntry(manhwaFromGenre).format, 'Manhwa');
  });

  test('fromAniListJson classifies Korean and Chinese NOVEL entries as Novel, not Manhwa/Manhua', () {
    final krNovel = UnifiedMangaMetadata.fromAniListJson({
      'id': 105398,
      'format': 'NOVEL',
      'countryOfOrigin': 'KR',
      'title': {'english': 'Solo Leveling'},
      'coverImage': {'large': 'https://s4.anilist.co/ln.jpg'},
    });
    expect(krNovel.format, 'Novel');

    final cnNovel = UnifiedMangaMetadata.fromAniListJson({
      'id': 200001,
      'format': 'NOVEL',
      'countryOfOrigin': 'CN',
      'title': {'english': 'Lord of the Mysteries'},
      'coverImage': {'large': 'https://s4.anilist.co/cn.jpg'},
    });
    expect(cnNovel.format, 'Novel');

    final krManhwa = UnifiedMangaMetadata.fromAniListJson({
      'id': 105399,
      'format': 'MANGA',
      'countryOfOrigin': 'KR',
      'title': {'english': 'Solo Leveling'},
      'coverImage': {'large': 'https://s4.anilist.co/manhwa.jpg'},
    });
    expect(krManhwa.format, 'Manhwa');
  });
}
