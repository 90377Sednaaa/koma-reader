import 'package:flutter_test/flutter_test.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

SourceEntry _hit(String title, {String key = 'k1'}) => SourceEntry(
      sourceId: 'mihon_1',
      key: key,
      title: title,
      coverUrl: '',
    );

void main() {
  group('Part A: matchSuggestionSearchHit', () {
    test('matches Tier 1 exact titles with trailing scanlation tags', () {
      const manga = Manga(id: 1, title: 'Omniscient Reader', coverUrl: '');
      final match = matchSuggestionSearchHit(
        [
          _hit('Something Else', key: 'a'),
          _hit('Omniscient Reader (Official)', key: 'b'),
        ],
        manga: manga,
      );
      expect(match?.key, 'b');
    });

    test('matches Tier 2 subtitle-stripped titles', () {
      const manga = Manga(
        id: 2,
        title: "Frieren: Beyond Journey's End",
        coverUrl: '',
      );
      final match = matchSuggestionSearchHit(
        [_hit('Frieren', key: 'frieren')],
        manga: manga,
      );
      expect(match?.key, 'frieren');
    });

    test('matches Tier 2 high-confidence fuzzy variation', () {
      const manga = Manga(
        id: 3,
        title: 'The Greatest Estate Developer',
        coverUrl: '',
      );
      final closeMatch = matchSuggestionSearchHit(
        [_hit('The Greatest Estate Developers', key: 'ged2')],
        manga: manga,
      );
      expect(closeMatch?.key, 'ged2');
    });

    test('rejects sequels and spin-offs so base title never false-matches them', () {
      const soloLeveling = Manga(id: 10, title: 'Solo Leveling', coverUrl: '');
      expect(
        matchSuggestionSearchHit(
          [_hit('Solo Leveling: Ragnarok', key: 'rag')],
          manga: soloLeveling,
        ),
        isNull,
      );

      const chainsaw = Manga(id: 11, title: 'Chainsaw Man', coverUrl: '');
      expect(
        matchSuggestionSearchHit(
          [_hit('Chainsaw Man Part 2', key: 'p2')],
          manga: chainsaw,
        ),
        isNull,
      );

      const hero = Manga(id: 12, title: 'My Hero Academia', coverUrl: '');
      expect(
        matchSuggestionSearchHit(
          [_hit('My Hero Academia: Side Story', key: 'side')],
          manga: hero,
        ),
        isNull,
      );

      expect(
        matchSuggestionSearchHit(
          [_hit('Solo Leveling: Arise', key: 'arise')],
          manga: soloLeveling,
        ),
        isNull,
      );

      expect(
        matchSuggestionSearchHit(
          [_hit('Solo Leveling Max', key: 'max')],
          manga: soloLeveling,
        ),
        isNull,
      );

      const ragnarok = Manga(
        id: 13,
        title: 'Solo Leveling: Ragnarok',
        coverUrl: '',
      );
      expect(
        matchSuggestionSearchHit(
          [_hit('Solo Leveling', key: 'base')],
          manga: ragnarok,
        ),
        isNull,
      );

      const fgo = Manga(id: 14, title: 'Fate: Grand Order', coverUrl: '');
      expect(
        matchSuggestionSearchHit(
          [_hit('Fate: Stay Night', key: 'fsn')],
          manga: fgo,
        ),
        isNull,
      );
    });

    test('MangaMetadataService does not collide two id <= 0 suggestions on mal:0',
        () {
      SharedPreferences.setMockInitialValues({});
      final service = MangaMetadataService();
      service.seedMetadata(
        const UnifiedMangaMetadata(
          id: 0,
          titleEnglish: 'Series Alpha',
          titleUserPreferred: 'Series Alpha',
          coverUrl: 'https://img/a.jpg',
          description: 'Alpha description',
        ),
      );
      service.seedMetadata(
        const UnifiedMangaMetadata(
          id: 0,
          titleEnglish: 'Series Beta',
          titleUserPreferred: 'Series Beta',
          coverUrl: 'https://img/b.jpg',
          description: 'Beta description',
        ),
      );
      expect(service.getCached('mal', '0'), isNull);
      expect(service.getCached('al', '0'), isNull);
      expect(
        service
            .getCachedForEntry(
              const SourceEntry(
                sourceId: 's',
                key: 'k1',
                title: 'Series Alpha',
                coverUrl: '',
              ),
            )
            ?.description,
        'Alpha description',
      );
      expect(
        service
            .getCachedForEntry(
              const SourceEntry(
                sourceId: 's',
                key: 'k2',
                title: 'Series Beta',
                coverUrl: '',
              ),
            )
            ?.description,
        'Beta description',
      );
    });

    test('uses metadata synonyms when primary title differs on extension', () {
      const manga = Manga(id: 20, title: 'Sousou no Frieren', coverUrl: '');
      const meta = UnifiedMangaMetadata(
        id: 118586,
        coverUrl: '',
        titleEnglish: "Frieren: Beyond Journey's End",
        titleRomaji: 'Sousou no Frieren',
        titleUserPreferred: 'Sousou no Frieren',
        synonyms: ['Frieren at the Funeral'],
      );
      final match = matchSuggestionSearchHit(
        [_hit('Frieren at the Funeral', key: 'syn')],
        manga: manga,
        metadata: meta,
      );
      expect(match?.key, 'syn');
    });
  });

  group('Part A: selectSuggestionFallbackSynonyms', () {
    test('prioritizes Latin synonyms, skips short acronyms, and caps at 2', () {
      final picked = selectSuggestionFallbackSynonyms(
        const [
          'JJK',
          '呪術廻戦',
          'Sorcery Fight',
          'AOT',
          'Magic Battle',
          'Third Latin Title',
        ],
        alreadySearchedNorms: const {'jujutsukaisen'},
        maxSynonyms: 2,
      );
      expect(picked, ['Sorcery Fight', 'Magic Battle']);
    });

    test('falls back to non-Latin synonyms when fewer than maxSynonyms Latin entries exist', () {
      final picked = selectSuggestionFallbackSynonyms(
        const ['呪術廻戦', 'Sorcery Fight'],
        alreadySearchedNorms: const {},
        maxSynonyms: 2,
      );
      expect(picked, ['Sorcery Fight', '呪術廻戦']);
    });
  });

  group('Part B: hardened Romaji/English matching and query planning', () {
    test('matches Romaji phonetic spelling variants (ou/o, uu/u, wo/o)', () {
      const manga = Manga(id: 30, title: 'Sousou no Frieren', coverUrl: '');
      final match = matchSuggestionSearchHit(
        [_hit('Soso no Frieren', key: 'soso')],
        manga: manga,
      );
      expect(match?.key, 'soso');
    });

    test('buildSuggestionSearchQueries includes English, Romaji, cleaned, and synonyms', () {
      const manga = Manga(
        id: 31,
        title: 'Sousou no Frieren',
        titleEnglish: "Frieren: Beyond Journey's End",
        coverUrl: '',
      );
      const meta = UnifiedMangaMetadata(
        id: 118586,
        coverUrl: '',
        titleEnglish: "Frieren: Beyond Journey's End",
        titleRomaji: 'Sousou no Frieren',
        titleUserPreferred: 'Sousou no Frieren',
        synonyms: ['Frieren at the Funeral'],
      );
      final queries = buildSuggestionSearchQueries(
        manga: manga,
        metadata: meta,
      );
      expect(queries, contains("Frieren: Beyond Journey's End"));
      expect(queries, contains('Sousou no Frieren'));
      expect(queries, contains('Frieren at the Funeral'));
    });

    test(
      'resolveTitleAliases resolves Romaji <-> English aliases even when AniList metadata is disabled without populating display cache',
      () async {
        SharedPreferences.setMockInitialValues({});
        final service = MangaMetadataService(
          resolveRemote: (query) async {
            if (query == 'Sousou no Frieren' ||
                query == "Frieren: Beyond Journey's End") {
              return const [
                UnifiedMangaMetadata(
                  id: 118586,
                  coverUrl: 'https://img/frieren.jpg',
                  titleEnglish: "Frieren: Beyond Journey's End",
                  titleRomaji: 'Sousou no Frieren',
                  titleUserPreferred: 'Sousou no Frieren',
                  synonyms: ['Frieren at the Funeral'],
                ),
              ];
            }
            return const [];
          },
        );
        await service.setUseAniListMetadata(false);

        // Romaji -> English
        final fromRomaji =
            await service.resolveTitleAliases('Sousou no Frieren');
        expect(fromRomaji, isNotNull);
        expect(fromRomaji!.titleEnglish, "Frieren: Beyond Journey's End");
        expect(fromRomaji.titleRomaji, 'Sousou no Frieren');
        expect(fromRomaji.synonyms, contains('Frieren at the Funeral'));

        // English -> Romaji
        final fromEnglish =
            await service.resolveTitleAliases("Frieren: Beyond Journey's End");
        expect(fromEnglish, isNotNull);
        expect(fromEnglish!.titleRomaji, 'Sousou no Frieren');
        expect(fromEnglish.titleEnglish, "Frieren: Beyond Journey's End");

        // Display metadata cache remains untouched while AniList metadata is off.
        expect(service.getCached('al', '118586'), isNull);
        expect(
          service.getCachedForEntry(
            const SourceEntry(
              sourceId: 's',
              key: 'k',
              title: 'Sousou no Frieren',
              coverUrl: '',
            ),
          ),
          isNull,
        );
      },
    );
  });
}
