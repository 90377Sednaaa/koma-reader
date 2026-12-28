import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/manga_preferences.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

SourceEntry entry({
  String? format,
  List<String> genres = const [],
  String title = 'T',
}) =>
    SourceEntry(
        sourceId: 's', key: 'k', title: title, coverUrl: '',
        format: format, genres: genres);

void main() {
  group('isEntryVisible', () {
    test('visible by default', () {
      expect(
          isEntryVisible(entry(format: 'manga', genres: ['Action']),
              hiddenTypes: {}, hiddenGenres: {}),
          isTrue);
    });

    test('hidden by type', () {
      expect(
          isEntryVisible(entry(format: 'manhwa'),
              hiddenTypes: {'manhwa'}, hiddenGenres: {}),
          isFalse);
    });

    test('unknown format is never type-hidden', () {
      expect(isEntryVisible(entry(), hiddenTypes: {'manga'},
          hiddenGenres: {}), isTrue);
    });

    test('hides manhwa when format is null but genres contain Manhwa or Webtoon', () {
      expect(
        isEntryVisible(
          entry(format: null, genres: ['Action', 'Manhwa']),
          hiddenTypes: {'manhwa'},
          hiddenGenres: {},
        ),
        isFalse,
      );
      expect(
        isEntryVisible(
          entry(format: null, genres: ['Action', 'Webtoon']),
          hiddenTypes: {'manhwa'},
          hiddenGenres: {},
        ),
        isFalse,
      );
    });

    test('hides manhua when format is null but genres contain Manhua', () {
      expect(
        isEntryVisible(
          entry(format: null, genres: ['Martial Arts', 'Manhua']),
          hiddenTypes: {'manhua'},
          hiddenGenres: {},
        ),
        isFalse,
      );
    });

    test('hides entry based on AniList metadata canonical format', () {
      final e = SourceEntry(
        sourceId: 'source_gamma',
        key: 'nano-machine',
        title: 'Nano Machine',
        coverUrl: '',
        genres: const [],
        format: null,
      );
      final meta = const UnifiedMangaMetadata(
        id: 116233,
        titleEnglish: 'Nano Machine',
        titleRomaji: 'Nano Machine',
        titleNative: '',
        titleUserPreferred: 'Nano Machine',
        coverUrl: '',
        format: 'Manhwa',
      );
      expect(
        isEntryVisible(
          e,
          hiddenTypes: {'manhwa'},
          hiddenGenres: {},
          metadata: meta,
        ),
        isFalse,
      );
    });

    test('direct format check is case-insensitive', () {
      expect(
        isEntryVisible(
          entry(format: 'MANHWA'),
          hiddenTypes: {'manhwa'},
          hiddenGenres: {},
        ),
        isFalse,
      );
      expect(
        isEntryVisible(
          entry(format: 'Manhua'),
          hiddenTypes: {'manhua'},
          hiddenGenres: {},
        ),
        isFalse,
      );
    });

    test('hidden by genre, case-insensitive', () {
      expect(
          isEntryVisible(entry(genres: ['Comedy', 'Action']),
              hiddenTypes: {}, hiddenGenres: {'action'}),
          isFalse);
    });

    test('genre matching ignores punctuation and spacing', () {
      // Sources spell the same genre differently ('Sci-Fi' vs 'Sci Fi').
      // Both sides normalize to [a-z0-9] before comparing.
      expect(
          isEntryVisible(entry(genres: ['Sci Fi']),
              hiddenTypes: {}, hiddenGenres: {'sci-fi'}),
          isFalse);
      expect(
          isEntryVisible(entry(genres: ['Sci-Fi']),
              hiddenTypes: {}, hiddenGenres: {'scifi'}),
          isFalse);
      expect(
          isEntryVisible(entry(genres: ['Slice of Life']),
              hiddenTypes: {}, hiddenGenres: {'sliceoflife'}),
          isFalse);
    });

    test('genre-hidden entries without format still hide', () {
      expect(isEntryVisible(entry(genres: ['Horror']),
          hiddenTypes: {'manga'}, hiddenGenres: {'horror'}), isFalse);
    });

    test('blob-shaped tags are split before judging format', () {
      // Community extensions commonly stuff a whole list into one genre
      // string. A hidden format must still match inside it.
      for (final tag in [
        'Action, Manhwa',
        'Webtoon (Korean)',
        'Manhwa - Full Color',
        'Web Comic',
        'Korean Webtoon',
      ]) {
        expect(
          isEntryVisible(entry(genres: [tag]),
              hiddenTypes: {'manhwa'}, hiddenGenres: {}),
          isFalse,
          reason: '"$tag" carries a manhwa hint',
        );
      }
      for (final tag in ['Martial Arts, Manhua', 'Chinese Comic']) {
        expect(
          isEntryVisible(entry(genres: [tag]),
              hiddenTypes: {'manhua'}, hiddenGenres: {}),
          isFalse,
          reason: '"$tag" carries a manhua hint',
        );
      }
      expect(
        isEntryVisible(entry(genres: ['Action, Manga']),
            hiddenTypes: {'manga'}, hiddenGenres: {}),
        isFalse,
      );
    });

    test('format words only match whole tokens', () {
      // 'Mangaka' merely contains 'manga'; a badge like that is not a
      // format claim, so the title must stay visible.
      expect(
        isEntryVisible(entry(genres: ['Mangaka']),
            hiddenTypes: {'manga'}, hiddenGenres: {}),
        isTrue,
      );
      // A bare 'Comic' is ambiguous between the three formats.
      expect(
        isEntryVisible(entry(genres: ['Comic']),
            hiddenTypes: {'manhwa'}, hiddenGenres: {}),
        isTrue,
      );
    });

    test('untagged titles are never hidden on a guess', () {
      // The whole point of "filter only where tags exist": a source that
      // publishes no format hint cannot be filtered, and hiding it would
      // silently remove every title from that extension.
      expect(
        isEntryVisible(entry(title: 'Solo Leveling'),
            hiddenTypes: {'manhwa', 'manhua', 'manga'}, hiddenGenres: {}),
        isTrue,
      );
    });

    test('bracketed title markers imply a format', () {
      expect(
        isEntryVisible(entry(title: 'Solo Leveling (Manhwa)'),
            hiddenTypes: {'manhwa'}, hiddenGenres: {}),
        isFalse,
      );
      expect(
        isEntryVisible(entry(title: 'Solo Leveling [Webtoon]'),
            hiddenTypes: {'manhwa'}, hiddenGenres: {}),
        isFalse,
      );
      expect(
        isEntryVisible(entry(title: 'Martial Peak (Manhua)'),
            hiddenTypes: {'manhua'}, hiddenGenres: {}),
        isFalse,
      );
      // The bare word is not a marker.
      expect(
        isEntryVisible(entry(title: 'How to Read a Manhwa'),
            hiddenTypes: {'manhwa'}, hiddenGenres: {}),
        isTrue,
      );
    });

    test('genre blobs match hidden genres', () {
      expect(
        isEntryVisible(entry(genres: ['[Action, Drama]']),
            hiddenTypes: {}, hiddenGenres: {'drama'}),
        isFalse,
      );
      expect(
        isEntryVisible(entry(genres: ['Action | Romance']),
            hiddenTypes: {}, hiddenGenres: {'romance'}),
        isFalse,
      );
      expect(
        isEntryVisible(entry(genres: ['Slice of Life, Comedy']),
            hiddenTypes: {}, hiddenGenres: {'sliceoflife'}),
        isFalse,
      );
    });

    test('prioritizes Manhua over Webtoon or Long Strip when both tags appear', () {
      expect(
        inferEntryFormat(entry(genres: ['Webtoon', 'Long Strip', 'Manhua'])),
        'manhua',
      );
      expect(
        isEntryVisible(
          entry(genres: ['Webtoon', 'Manhua']),
          hiddenTypes: {'manhwa'},
          hiddenGenres: {},
        ),
        isTrue,
      );
      expect(
        isEntryVisible(
          entry(genres: ['Webtoon', 'Manhua']),
          hiddenTypes: {'manhua'},
          hiddenGenres: {},
        ),
        isFalse,
      );
    });

    test('infers format from altTitles, Hangul script, URL key slugs, and wuxia/xianxia/murim tags', () {
      expect(
        isEntryVisible(
          const SourceEntry(
            sourceId: 'mihon_1',
            key: '/series/100',
            title: 'Solo Leveling',
            coverUrl: '',
            altTitles: ['나 혼자만 레벨업'],
          ),
          hiddenTypes: {'manhwa'},
          hiddenGenres: {},
        ),
        isFalse,
      );
      expect(
        isEntryVisible(
          const SourceEntry(
            sourceId: 'mihon_1',
            key: 'https://example.com/manhwa/omniscient-reader',
            title: 'Omniscient Reader',
            coverUrl: '',
          ),
          hiddenTypes: {'manhwa'},
          hiddenGenres: {},
        ),
        isFalse,
      );
      expect(
        isEntryVisible(
          const SourceEntry(
            sourceId: 'mihon_1',
            key: '/comic/apotheosis-manhua',
            title: 'Apotheosis',
            coverUrl: '',
          ),
          hiddenTypes: {'manhua'},
          hiddenGenres: {},
        ),
        isFalse,
      );
      expect(
        isEntryVisible(
          entry(genres: ['Action', 'Murim']),
          hiddenTypes: {'manhwa'},
          hiddenGenres: {},
        ),
        isFalse,
      );
      expect(
        isEntryVisible(
          entry(genres: ['Action', 'Xianxia']),
          hiddenTypes: {'manhua'},
          hiddenGenres: {},
        ),
        isFalse,
      );
    });

    test('hides entry when hidden genre is present on cached AniList metadata even if entry.genres is empty', () {
      const bareEntry = SourceEntry(
        sourceId: 'mihon_1',
        key: '/manga/1',
        title: 'Some Horror Title',
        coverUrl: '',
      );
      const meta = UnifiedMangaMetadata(
        id: 555,
        titleEnglish: 'Some Horror Title',
        coverUrl: '',
        format: 'Manga',
        genres: ['Horror', 'Supernatural'],
      );
      expect(
        isEntryVisible(
          bareEntry,
          hiddenTypes: {'manhwa', 'manhua'},
          hiddenGenres: {'horror'},
          metadata: meta,
        ),
        isFalse,
      );
    });

    test('isEntryVisible hides untagged community extension entry when another source cached its AniList metadata', () async {
      SharedPreferences.setMockInitialValues({});
      const remoteMeta = UnifiedMangaMetadata(
        id: 777,
        titleEnglish: 'Nano Machine',
        titleRomaji: 'Nano Machine',
        coverUrl: '',
        format: 'Manhwa',
        genres: ['Action', 'Martial Arts'],
      );
      final service = MangaMetadataService(
        resolveRemote: (_) async => [remoteMeta],
        resolveRemoteById: (_) async => remoteMeta,
      );
      MangaMetadataService.instanceForTesting = service;
      addTearDown(MangaMetadataService.resetInstanceForTesting);

      await service.resolveMetadata(
        const SourceEntry(
          sourceId: 'source_alpha',
          key: 'wc-nano',
          title: 'Nano Machine',
          coverUrl: '',
        ),
      );

      const communityCard = SourceEntry(
        sourceId: 'mihon_asura',
        key: '/series/nano-machine-99',
        title: 'Nano Machine',
        coverUrl: '',
      );
      expect(
        isEntryVisible(
          communityCard,
          hiddenTypes: {'manhwa'},
          hiddenGenres: {},
        ),
        isFalse,
      );
    });

    test('multi-format tag lists starting with Manga still hide when Manhwa, Manhua, Webtoon, or Murim is present', () {
      for (final tags in const [
        ['Manga', 'Manhwa'],
        ['Manga', 'Manhua'],
        ['Manga', 'Webtoon'],
        ['Manga', 'Murim'],
      ]) {
        expect(
          isEntryVisible(
            entry(genres: tags),
            hiddenTypes: {'manhwa', 'manhua'},
            hiddenGenres: {},
          ),
          isFalse,
          reason: '$tags should be hidden when Only Manga is active',
        );
      }
    });

    test('explicit marker in altTitles takes precedence over Hangul in an earlier altTitle', () {
      const e = SourceEntry(
        sourceId: 'mihon_1',
        key: '/series/1',
        title: 'Some Title',
        coverUrl: '',
        altTitles: ['한국어 제목', 'Some Title (Manhua)'],
      );
      expect(inferEntryFormat(e), 'manhua');
    });

    test('hiding Boys Love / Girls Love also hides common BL/GL aliases across sources', () {
      for (final tag in const ['Boys\' Love', 'BL', 'Yaoi', 'Shounen Ai', 'Shonen Ai']) {
        expect(
          isEntryVisible(
            entry(genres: ['Romance', tag]),
            hiddenTypes: const {},
            hiddenGenres: {'boyslove'},
          ),
          isFalse,
          reason: '$tag should be hidden when Boys\' Love is disabled',
        );
      }
      for (final tag in const ['Girls\' Love', 'GL', 'Yuri', 'Shoujo Ai', 'Shojo Ai']) {
        expect(
          isEntryVisible(
            entry(genres: ['Romance', tag]),
            hiddenTypes: const {},
            hiddenGenres: {'girlslove'},
          ),
          isFalse,
          reason: '$tag should be hidden when Girls\' Love is disabled',
        );
      }
    });

    test('isEntryVisible filters untagged browse cards via AniList tags and harem/gender aliases', () {
      final meta = UnifiedMangaMetadata.fromAniListJson({
        'id': 888,
        'title': {'english': 'Regression Knight', 'romaji': 'Regression Knight'},
        'coverImage': {'large': ''},
        'format': 'MANGA',
        'countryOfOrigin': 'KR',
        'genres': ['Action', 'Fantasy'],
        'tags': [
          {'name': 'Isekai', 'rank': 90, 'isMediaSpoiler': false},
          {'name': 'Martial Arts', 'rank': 75, 'isMediaSpoiler': false},
          {'name': 'Female Harem', 'rank': 65, 'isMediaSpoiler': false},
          {'name': 'Gender Bending', 'rank': 55, 'isMediaSpoiler': false},
          {'name': 'Spoiler Twist', 'rank': 95, 'isMediaSpoiler': true},
          {'name': 'Low Rank Tag', 'rank': 20, 'isMediaSpoiler': false},
        ],
      });
      expect(meta.tagsFetched, isTrue);
      expect(meta.tags, containsAll(['Isekai', 'Martial Arts', 'Female Harem', 'Gender Bending']));
      expect(meta.tags, isNot(contains('Spoiler Twist')));
      expect(meta.tags, isNot(contains('Low Rank Tag')));

      final untaggedCard = entry(genres: const []);
      expect(
        isEntryVisible(untaggedCard, hiddenTypes: const {}, hiddenGenres: {'isekai'}, metadata: meta),
        isFalse,
      );
      expect(
        isEntryVisible(untaggedCard, hiddenTypes: const {}, hiddenGenres: {'martialarts'}, metadata: meta),
        isFalse,
      );
      expect(
        isEntryVisible(untaggedCard, hiddenTypes: const {}, hiddenGenres: {'harem'}, metadata: meta),
        isFalse,
      );
      expect(
        isEntryVisible(untaggedCard, hiddenTypes: const {}, hiddenGenres: {'genderswap'}, metadata: meta),
        isFalse,
      );
      expect(
        isEntryVisible(untaggedCard, hiddenTypes: const {}, hiddenGenres: {'horror'}, metadata: meta),
        isTrue,
      );
    });

    test('normalizeGenreKey preserves Unicode scripts and folds Latin accents', () {
      expect(MangaPreferencesStore.normalizeGenreKey('Sci-Fi'), 'scifi');
      expect(MangaPreferencesStore.normalizeGenreKey('Shōnen'), 'shonen');
      expect(MangaPreferencesStore.normalizeGenreKey('Acción'), 'accion');
      expect(MangaPreferencesStore.normalizeGenreKey('アクション'), 'アクション');
      expect(MangaPreferencesStore.normalizeGenreKey('판타지'), '판타지');

      expect(
        isEntryVisible(
          entry(genres: const ['アクション', '冒険']),
          hiddenTypes: const {},
          hiddenGenres: {MangaPreferencesStore.normalizeGenreKey('アクション')},
        ),
        isFalse,
      );
    });

    test('MangaMetadataService.updateCached merges source-native genres onto existing AniList entry', () async {
      SharedPreferences.setMockInitialValues({});
      const remoteMeta = UnifiedMangaMetadata(
        id: 901,
        titleEnglish: 'Murim Login',
        titleRomaji: 'Murim Login',
        coverUrl: '',
        format: 'Manhwa',
        genres: ['Action', 'Fantasy'],
      );
      final service = MangaMetadataService(
        resolveRemote: (_) async => [remoteMeta],
        resolveRemoteById: (_) async => remoteMeta,
      );
      MangaMetadataService.instanceForTesting = service;
      addTearDown(MangaMetadataService.resetInstanceForTesting);

      const card = SourceEntry(
        sourceId: 'mihon_asura',
        key: '/series/murim-login',
        title: 'Murim Login',
        coverUrl: '',
      );
      await service.resolveMetadata(card);

      // Source details later discovers source-specific tags ("Murim", "System").
      await service.updateCached(
        card.copyWith(genres: const ['Action', 'Murim', 'System']),
      );

      expect(
        isEntryVisible(
          card,
          hiddenTypes: const {},
          hiddenGenres: {'murim'},
        ),
        isFalse,
      );
    });
  });

  group('splitGenreTags', () {
    test('splits every separator extensions actually use', () {
      expect(splitGenreTags('Action, Drama'), ['Action', 'Drama']);
      expect(splitGenreTags('Action | Drama; Romance'), ['Action', 'Drama', 'Romance']);
      expect(splitGenreTags('Action/Drama'), ['Action', 'Drama']);
      expect(splitGenreTags('Action \u2022 Drama'), ['Action', 'Drama']);
    });

    test('unwraps JSON-ish payloads and trims', () {
      expect(splitGenreTags('[Action, Drama]'), ['Action', 'Drama']);
      expect(splitGenreTags('{Drama}'), ['Drama']);
      expect(splitGenreTags(' "Action" '), ['Action']);
    });

    test('keeps single decorated tags intact', () {
      expect(splitGenreTags('Webtoon (Korean)'), ['Webtoon (Korean)']);
      expect(splitGenreTags(''), isEmpty);
      expect(splitGenreTags('   '), isEmpty);
    });
  });

  group('MangaPreferencesStore', () {
    test('defaults are empty and isDefault true', () async {
      SharedPreferences.setMockInitialValues({});
      final store = MangaPreferencesStore();
      await store.load();
      expect(store.hiddenTypes, isEmpty);
      expect(store.hiddenGenres, isEmpty);
      expect(store.isDefault, isTrue);
    });

    test('setters persist and roundtrip across instances', () async {
      SharedPreferences.setMockInitialValues({});
      final store = MangaPreferencesStore();
      await store.load();
      await store.setTypeHidden('manhwa', hidden: true);
      await store.setGenreHidden('Action', hidden: true);

      final reloaded = MangaPreferencesStore();
      await reloaded.load();
      expect(reloaded.hiddenTypes, {'manhwa'});
      expect(reloaded.hiddenGenres, {'action'});
      expect(reloaded.isDefault, isFalse);
    });

    test('un-hiding removes from the set; reset clears both', () async {
      SharedPreferences.setMockInitialValues({});
      final store = MangaPreferencesStore();
      await store.load();
      await store.setTypeHidden('manga', hidden: true);
      await store.setGenreHidden('action', hidden: true);
      await store.setTypeHidden('manga', hidden: false);
      expect(store.hiddenTypes, isEmpty);
      await store.reset();
      expect(store.hiddenGenres, isEmpty);
    });

    test('genre keys canonicalize on write and load migrates legacy values',
        () async {
      // Legacy payloads stored raw lowercase labels; new writes store
      // normalized keys. load() migrates the old shape in place.
      SharedPreferences.setMockInitialValues({
        MangaPreferencesStore.storageKey:
            '{"types":["manhwa"],"genres":["Slice of Life","sci-fi"]}',
      });
      final store = MangaPreferencesStore();
      await store.load();
      expect(store.hiddenGenres, {'sliceoflife', 'scifi'});
      await store.setGenreHidden('Shounen Ai', hidden: true);
      expect(store.hiddenGenres, contains('shounenai'));
    });
  });
}
