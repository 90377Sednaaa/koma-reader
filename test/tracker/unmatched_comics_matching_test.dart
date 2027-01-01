import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:koma/models/bookmark.dart';
import 'package:koma/models/chapter.dart';
import 'package:koma/models/manga.dart';
import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/providers/bookmark_provider.dart';
import 'package:koma/providers/catalog_provider.dart';
import 'package:koma/providers/tracker_provider.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/screens/search/global_search_controller.dart';
import 'package:koma/services/bookmark_store.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/local_progress_store.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:koma/tracker/anilist/anilist_api.dart';
import 'package:koma/tracker/anilist/anilist_models.dart';
import 'package:koma/tracker/kitsu/kitsu_tracker_api.dart';
import 'package:koma/tracker/mal/mal_tracker_api.dart';
import 'package:koma/tracker/mangaupdates/mangaupdates_tracker_api.dart';
import 'package:koma/tracker/matching/import_runner.dart';
import 'package:koma/tracker/matching/match_engine.dart';
import 'package:koma/tracker/matching/title_matcher.dart';
import 'package:koma/tracker/tracker_models.dart';
import 'package:koma/tracker/tracker_repository.dart';
import 'package:koma/tracker/tracker_service_id.dart';
import 'package:koma/tracker/tracker_settings_store.dart';
import 'package:koma/tracker/tracker_token_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

// Live-verified AniList records for the 3 user-reported unmatched comics.

const _sorcererMedia = AniListMedia(
  id: 209932,
  malId: null,
  totalChapters: null,
  totalVolumes: null,
  titleRomaji:
      'Sekigan, Sekiwan, Sekkyaku no Majutsushi @Comic: Mori no Koya ni '
      'Komotteitara Haya 2000-Nen. Kizukeba Majin to Yobareteita. Boku wa '
      'Tada Majutsu no Tankyuu wo Shitai Dake nanoni',
  titleEnglish: 'The One-Eyed, One-Armed, One-Legged Sorcerer',
  titleNative:
      '隻眼・隻腕・隻脚の魔術師@COMIC～森の小屋に籠っていたら早2000年。気づけば魔神と呼ばれていた。僕はただ魔術の探求をしたいだけなのに～',
  titleUserPreferred: 'The One-Eyed, One-Armed, One-Legged Sorcerer',
  synonyms: [],
  coverUrl: '',
);

const _osananajimiMedia = AniListMedia(
  id: 208851,
  malId: 191645,
  totalChapters: null,
  totalVolumes: null,
  titleRomaji: 'Osananajimi wo Miru Me ga Kawatte Shimatta',
  titleEnglish: '',
  titleNative: '幼なじみを見る目が変わってしまった',
  titleUserPreferred: 'Osananajimi wo Miru Me ga Kawatte Shimatta',
  synonyms: [
    'The Way I Look at My Childhood Friend Has Changed',
    '幼馴染を見る目が変わってしまった',
  ],
  coverUrl: '',
);

const _nakamaMedia = AniListMedia(
  id: 211463,
  malId: 191654,
  totalChapters: null,
  totalVolumes: null,
  titleRomaji:
      'Nakama wo Mamotte Shindara Nijuunen-go no Onaji Sekai ni Umarekawatta '
      'Ken\u2026\u2026 demo Ore, Tensei Nikame Nandakedo?',
  titleEnglish: '',
  titleNative: '仲間を守って死んだら二十年後の同じ世界に生まれ変わった件……でも俺、転生二回目なんだけど？',
  titleUserPreferred:
      'Nakama wo Mamotte Shindara Nijuunen-go no Onaji Sekai ni Umarekawatta '
      'Ken\u2026\u2026 demo Ore, Tensei Nikame Nandakedo?',
  synonyms: [
    'I Died Protecting My Comrades and Was Reborn Twenty Years Later in the '
        'Same World\u2026 But This Is My Second Reincarnation?',
    'Tenika',
  ],
  coverUrl: '',
);

class _FakeBookmarkStore extends BookmarkStore {
  @override
  Stream<List<Bookmark>> streamBookmarks() => const Stream.empty();
  @override
  Future<void> upsertBookmark(Bookmark bookmark) async {}
}

class _MemRepo implements TrackerRepository {
  final accounts = <String, TrackerAccount>{};
  final mappings = <String, TrackerMangaMapping>{};

  @override
  Future<TrackerAccount?> loadAccount(String uid, String trackerId) async =>
      accounts['$uid/$trackerId'];
  @override
  Stream<TrackerAccount?> watchAccount(String uid, String trackerId) =>
      const Stream.empty();
  @override
  Future<void> saveAccount(String uid, TrackerAccount account) async =>
      accounts['$uid/${account.trackerId}'] = account;
  @override
  Future<void> deleteAccount(String uid, String trackerId) async =>
      accounts.remove('$uid/$trackerId');
  @override
  Stream<List<TrackerMangaMapping>> watchMappings(
          String uid, String trackerId) =>
      const Stream.empty();
  @override
  Future<List<TrackerMangaMapping>> fetchMappings(
          String uid, String trackerId) async =>
      [...mappings.values.where((m) => m.tracker == trackerId)];
  @override
  Future<void> saveMapping(String uid, TrackerMangaMapping mapping) async =>
      mappings[mapping.documentId] = mapping;
  @override
  Future<void> deleteMapping(
          String uid, String trackerId, int trackerMangaId) async =>
      mappings.remove('$trackerId:$trackerMangaId');
}

class _ScriptedSearchSource extends ChapterSource {
  _ScriptedSearchSource(this.id, this.handler);

  @override
  final String id;
  final List<SourceEntry> Function(String query) handler;
  final List<String> queries = [];

  @override
  String get name => id;
  @override
  String get keyPrefix => id.substring(0, 2);
  @override
  Map<String, String> get imageHeaders => const {};
  @override
  List<String> get knownGenres => const [];

  @override
  Future<List<SourceEntry>> search(
    String query, {
    Map<String, dynamic> extraParams = const {},
  }) async {
    queries.add(query);
    return handler(query);
  }

  @override
  Future<SourceFeedPage> searchPage(
    String query, {
    Map<String, dynamic> extraParams = const {},
    int page = 1,
  }) async {
    queries.add(query);
    return SourceFeedPage(entries: handler(query), hasMore: false);
  }

  @override
  Future<SourceFeedPage> discover({
    int page = 1,
    SourceFeed feed = SourceFeed.latest,
    Map<String, dynamic> extraParams = const {},
  }) async =>
      const SourceFeedPage.empty();

  @override
  Future<List<Chapter>> chapters(SourceEntry entry) async => const [];
  @override
  Future<List<String>> pages(Chapter chapter) async => const [];
  @override
  Future<SourceEntry> details(SourceEntry entry) async => entry;
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    MangaMetadataService.resetInstanceForTesting();
  });

  group('TitleCluster & normalization for the 3 real-world unmatched comics', () {
    test('foldTypographicPunctuation folds Unicode ellipses and fullwidth marks',
        () {
      expect(
        foldTypographicPunctuation(
          'Ken\u2026\u2026 demo\u3000Ore\uff1aTest\uff5eSub\uff5e',
        ),
        'Ken...... demo Ore:Test~Sub~',
      );
    });

    test('stripEditionTags removes @Comic/@COMIC imprint tags cleanly', () {
      expect(
        stripEditionTags(
          'Sekigan, Sekiwan, Sekkyaku no Majutsushi @Comic: Mori no Koya',
        ),
        'Sekigan, Sekiwan, Sekkyaku no Majutsushi: Mori no Koya',
      );
    });

    test('subtitlePrefixOf handles tilde and ellipsis without mid-word hyphen splits',
        () {
      expect(
        subtitlePrefixOf('The One-Eyed, One-Armed, One-Legged Sorcerer'),
        isNull,
      );
      expect(
        subtitlePrefixOf(
          'Sekigan, Sekiwan, Sekkyaku no Majutsushi @Comic: Mori no Koya ni Komotteitara',
        ),
        'Sekigan, Sekiwan, Sekkyaku no Majutsushi',
      );
      expect(
        subtitlePrefixOf(
          'Sekigan, Sekiwan, Sekkyaku no Majutsushi ~Mori no Koya ni Komotteitara~',
        ),
        'Sekigan, Sekiwan, Sekkyaku no Majutsushi',
      );
      expect(
        subtitlePrefixOf(
          'Nakama wo Mamotte Shindara Nijuunen-go no Onaji Sekai ni Umarekawatta '
          'Ken\u2026\u2026 demo Ore, Tensei Nikame Nandakedo?',
        ),
        'Nakama wo Mamotte Shindara Nijuunen-go no Onaji Sekai ni Umarekawatta Ken',
      );
    });

    test('Title 1: matches @Comic + nanoni vs ~subtitle~ + na no ni + wo/o', () {
      final aniList = TitleCluster(_sorcererMedia.searchableTitles);
      final mangadex = TitleCluster(const [
        'Sekigan, Sekiwan, Sekkyaku no Majutsushi ~Mori no Koya ni '
            'Komotteitara Haya 2000-nen. Kizukeba Majin to Yobareteita. Boku '
            'wa Tada Majutsu no Tankyuu wo Shitai Dake na no ni~',
      ]);
      final mangaUpdatesEn = TitleCluster(const [
        'The One-Eyed, One-Armed, One-Legged Sorcerer Two Thousand Years '
            'Passed While I Was Holed up in a Forest Cabin. Before I Knew It, '
            'I Was Being Called a Demon God, Even Though I Only Wanted to '
            'Explore Sorcery~',
      ]);

      expect(aniList.normalizedMatches(mangadex), isTrue);
      expect(aniList.fuzzyScoreAgainst(mangaUpdatesEn),
          greaterThanOrEqualTo(0.85));
    });

    test('Title 2: matches Miru Me vs Mirume and wo vs o exactly', () {
      final aniList = TitleCluster(_osananajimiMedia.searchableTitles);
      final malAndMd = TitleCluster(const [
        'Osananajimi wo Mirume ga Kawatte Shimatta',
      ]);
      final hepburnMd = TitleCluster(const [
        'Osananajimi o Mirume ga Kawatte Shimatta',
      ]);

      expect(aniList.normalizedMatches(malAndMd), isTrue);
      expect(aniList.normalizedMatches(hepburnMd), isTrue);
    });

    test('Title 3: matches Nijuunen-go/Nikame/Nandakedo vs 20-nengo/2-kaime/Nanda kedo and MangaUpdates Nikaime',
        () {
      final aniList = TitleCluster(_nakamaMedia.searchableTitles);
      final malMdKitsu = TitleCluster(const [
        'Nakama wo Mamotte Shindara 20-nengo no Onaji Sekai ni Umarekawatta '
            'Ken...... demo Ore, Tensei 2-kaime Nanda kedo?',
      ]);
      final mangaUpdates = TitleCluster(const [
        'Nakama o Mamotte Shindara Nijuunen-go no Onaji Sekai ni Umarekawatta '
            'Ken\u2026\u2026 demo Ore, Tensei Nikaime nandakedo?',
      ]);

      expect(aniList.fuzzyScoreAgainst(malMdKitsu), greaterThanOrEqualTo(0.90));
      expect(aniList.fuzzyScoreAgainst(mangaUpdates), greaterThanOrEqualTo(0.90));
    });

    test('safety guards: sequels and distinct noun swaps stay strictly rejected',
        () {
      expect(
        TitleCluster(const ['That Time I Got Reincarnated as a Slime'])
            .fuzzyScoreAgainst(
          TitleCluster(const ['That Time I Got Reincarnated as a Sword']),
        ),
        lessThan(0.75),
      );
      expect(
        TitleCluster(const ['Solo Leveling']).fuzzyScoreAgainst(
          TitleCluster(const ['Solo Leveling: Ragnarok']),
        ),
        lessThanOrEqualTo(0.70),
      );
      expect(
        TitleCluster(const ['The Rising of the Shield Hero']).fuzzyScoreAgainst(
          TitleCluster(const ['The Rising of the Shield Zero']),
        ),
        lessThan(0.75),
      );
      expect(
        TitleCluster(const ['Chainsaw Man']).fuzzyScoreAgainst(
          TitleCluster(const ['Chainsaw Man Part 2']),
        ),
        lessThanOrEqualTo(0.70),
      );
    });
  });

  group('matchOnSource finds all 3 comics across strict & noisy extensions', () {
    test('Title 1: finds Romaji entry even when English query fails or returns unrelated sorcerers',
        () async {
      // Strict site that rejects @Comic and long subtitles, only returning
      // the series when queried with the clean main Romaji title.
      final strictZeroSource = _ScriptedSearchSource('strict_ext', (q) {
        if (q == 'Sekigan, Sekiwan, Sekkyaku no Majutsushi') {
          return const [
            SourceEntry(
              sourceId: 'strict_ext',
              key: '/manga/sekigan',
              title:
                  'Sekigan, Sekiwan, Sekkyaku no Majutsushi ~Mori no Koya ni '
                  'Komotteitara Haya 2000-nen. Kizukeba Majin to Yobareteita. '
                  'Boku wa Tada Majutsu no Tankyuu wo Shitai Dake na no ni~',
              coverUrl: '',
            ),
          ];
        }
        return const [];
      });

      final matchZero = await matchOnSource(
        media: _sorcererMedia,
        source: strictZeroSource,
      );
      expect(matchZero, isNotNull);
      expect(matchZero!.entry!.key, '/manga/sekigan');
      expect(strictZeroSource.queries, isNot(contains('The One')));

      // Noisy site returning unrelated sorcerer titles on English query.
      final noisySource = _ScriptedSearchSource('noisy_ext', (q) {
        if (q == 'The One-Eyed, One-Armed, One-Legged Sorcerer') {
          return const [
            SourceEntry(
              sourceId: 'noisy_ext',
              key: '/manga/other',
              title: 'I Am the Sorcerer King',
              coverUrl: '',
            ),
          ];
        }
        if (q == 'Sekigan, Sekiwan, Sekkyaku no Majutsushi') {
          return const [
            SourceEntry(
              sourceId: 'noisy_ext',
              key: '/manga/sekigan',
              title:
                  'Sekigan, Sekiwan, Sekkyaku no Majutsushi ~Mori no Koya ni '
                  'Komotteitara Haya 2000-nen. Kizukeba Majin to Yobareteita. '
                  'Boku wa Tada Majutsu no Tankyuu wo Shitai Dake na no ni~',
              coverUrl: '',
            ),
          ];
        }
        return const [];
      });

      final matchNoisy = await matchOnSource(
        media: _sorcererMedia,
        source: noisySource,
      );
      expect(matchNoisy, isNotNull);
      expect(matchNoisy!.entry!.key, '/manga/sekigan');
    });

    test('Title 2: matches MangaDex Mirume hit directly and distinguishes it from Pre-Serialization',
        () async {
      final mdSource = _ScriptedSearchSource('md_ext', (q) {
        if (q == 'Osananajimi wo Miru Me ga Kawatte Shimatta') {
          return const [
            SourceEntry(
              sourceId: 'md_ext',
              key: '/manga/osananajimi',
              title: 'Osananajimi wo Mirume ga Kawatte Shimatta',
              coverUrl: '',
            ),
            SourceEntry(
              sourceId: 'md_ext',
              key: '/manga/osananajimi-pre',
              title:
                  'Osananajimi o Mirume ga Kawatte Shimatta (Pre-Serialization)',
              coverUrl: '',
            ),
          ];
        }
        return const [];
      });

      final match = await matchOnSource(
        media: _osananajimiMedia,
        source: mdSource,
      );
      expect(match, isNotNull);
      expect(match!.tier, MatchTier.exactTitle);
      expect(match.entry!.key, '/manga/osananajimi');
    });

    test('Title 3: finds 20-nengo / 2-kaime entry via leading prefix or English synonym when full query misses',
        () async {
      // Mirrors live MangaDex behavior: full AniList query returns 0 hits,
      // "Nakama" returns unrelated top-5 hits on larger sites, while the
      // 4-word leading prefix or English synonym finds the exact entry.
      final mdLikeSource = _ScriptedSearchSource('md_ext', (q) {
        if (q == 'Nakama') {
          return const [
            SourceEntry(
              sourceId: 'md_ext',
              key: '/manga/unrelated-1',
              title: 'Yuusha no Moto Nakama Fuufu wa Inaka de Nonbiri',
              coverUrl: '',
            ),
          ];
        }
        if (q == 'Nakama wo Mamotte Shindara' ||
            q.startsWith('I Died Protecting My Comrades')) {
          return const [
            SourceEntry(
              sourceId: 'md_ext',
              key: '/manga/nakama-20',
              title:
                  'Nakama wo Mamotte Shindara 20-nengo no Onaji Sekai ni '
                  'Umarekawatta Ken...... demo Ore, Tensei 2-kaime Nanda kedo?',
              coverUrl: '',
            ),
          ];
        }
        return const [];
      });

      final match = await matchOnSource(
        media: _nakamaMedia,
        source: mdLikeSource,
      );
      expect(match, isNotNull);
      expect(match!.entry!.key, '/manga/nakama-20');
      expect(
        mdLikeSource.queries.any((q) => q.contains('\u2026')),
        isFalse,
        reason: 'Raw Unicode ellipses must be folded before hitting extensions',
      );
    });
  });

  group('TrackerProvider & cross-tracker search / auto-link', () {
    test('AniList search & title bridge prefer serialized MANGA over ONE_SHOT for Title 2',
        () async {
      final aniListMock = MockClient((req) async {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final query = body['query'] as String? ?? '';
        if (query.contains('Viewer')) {
          return http.Response(
            jsonEncode({
              'data': {
                'Viewer': {
                  'id': 1,
                  'name': 'Reader',
                  'avatar': {'large': ''},
                },
              },
            }),
            200,
          );
        }
        if (query.contains('MediaListCollection')) {
          return http.Response(
            jsonEncode({'data': {'MediaListCollection': {'lists': []}}}),
            200,
          );
        }
        if (query.contains('Page')) {
          // Exact live AniList order: ONE_SHOT (208011) appears BEFORE MANGA (208851).
          return http.Response(
            jsonEncode({
              'data': {
                'Page': {
                  'media': [
                    {
                      'id': 208011,
                      'idMal': 189443,
                      'format': 'ONE_SHOT',
                      'title': {
                        'romaji': 'Osananajimi wo Miru Me ga Kawatte Shimatta',
                        'english': null,
                        'native': '幼馴染を見る目が変わってしまった',
                        'userPreferred':
                            'Osananajimi wo Miru Me ga Kawatte Shimatta',
                      },
                      'synonyms': [
                        'The Way I Look at My Childhood Friend Has Changed',
                      ],
                      'coverImage': {'large': ''},
                    },
                    {
                      'id': 208851,
                      'idMal': 191645,
                      'format': 'MANGA',
                      'title': {
                        'romaji': 'Osananajimi wo Miru Me ga Kawatte Shimatta',
                        'english': null,
                        'native': '幼なじみを見る目が変わってしまった',
                        'userPreferred':
                            'Osananajimi wo Miru Me ga Kawatte Shimatta',
                      },
                      'synonyms': [
                        'The Way I Look at My Childhood Friend Has Changed',
                      ],
                      'coverImage': {'large': ''},
                    },
                  ],
                },
              },
            }),
            200,
            headers: const {'content-type': 'application/json; charset=utf-8'},
          );
        }
        if (query.contains('SaveMediaListEntry')) {
          return http.Response(
            jsonEncode({
              'data': {
                'SaveMediaListEntry': {
                  'id': 99,
                  'mediaId': body['variables']?['mediaId'],
                  'status': 'PLANNING',
                  'progress': 0,
                },
              },
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'data': {}}), 200);
      });

      final repo = _MemRepo();
      final tokens = <String, String>{};
      final settings = TrackerSettingsStore();
      await settings.load();
      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _FakeBookmarkStore(),
        localProgress: LocalProgressStore(),
      );
      addTearDown(bookmarks.dispose);
      final catalog = CatalogProvider(
        chapterSources: [_ScriptedSearchSource('ext', (_) => const [])],
      );
      addTearDown(catalog.dispose);

      await bookmarks.ensureLocalProgressLoaded();
      // Bookmark uses MangaDex's "Mirume" spelling (saved before connecting so
      // syncLibraryToTracker exercises the full bulk search & disambiguation path).
      await bookmarks.toggleEntry(
        key: 'ext:osa',
        sourceId: 'ext',
        sourceKey: 'osa',
        title: 'Osananajimi wo Mirume ga Kawatte Shimatta',
        coverUrl: '',
      );

      final provider = TrackerProvider(
        uid: 'u',
        catalog: catalog,
        bookmarks: bookmarks,
        api: AniListApiClient(client: aniListMock, minInterval: Duration.zero),
        repository: repo,
        tokenStore: TrackerTokenStore(
          read: (k) async => tokens[k],
          write: (k, v) async => v == null ? tokens.remove(k) : tokens[k] = v,
          delete: (k) async => tokens.remove(k),
        ),
        settings: settings,
      );
      addTearDown(provider.dispose);

      expect(
        await provider.completeConnect('al_tok', isImplicitToken: true),
        isTrue,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final result =
          await provider.syncLibraryToTracker(TrackerServiceId.anilist);
      expect(result.linked, 1);
      expect(
        provider
            .mappingForTracker('ext:osa', TrackerServiceId.anilist)
            ?.trackerMangaId,
        208851,
        reason: 'Must pick serialized MANGA (208851), not ONE_SHOT (208011)',
      );
    });

    test('MAL search bridges Title 1 when AniList idMal is null and Romaji contains @Comic:',
        () async {
      final malQueries = <String>[];
      final aniListMock = MockClient((req) async {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        final query = body['query'] as String? ?? '';
        if (query.contains('Page')) {
          return http.Response(
            jsonEncode({
              'data': {
                'Page': {
                  'media': [
                    {
                      'id': 209932,
                      'idMal': null,
                      'format': 'MANGA',
                      'title': {
                        'english':
                            'The One-Eyed, One-Armed, One-Legged Sorcerer',
                        'romaji': _sorcererMedia.titleRomaji,
                        'userPreferred': _sorcererMedia.titleRomaji,
                      },
                      'synonyms': <String>[],
                      'coverImage': {'large': ''},
                    },
                  ],
                },
              },
            }),
            200,
          );
        }
        return http.Response(jsonEncode({'data': {}}), 200);
      });

      final malMock = MockClient((req) async {
        if (req.url.path == '/v1/oauth2/token') {
          return http.Response(
            jsonEncode({'access_token': 'mal_tok', 'refresh_token': 'mal_ref'}),
            200,
          );
        }
        if (req.url.path == '/v2/users/@me') {
          return http.Response(jsonEncode({'id': 2, 'name': 'MalUser'}), 200);
        }
        if (req.url.path == '/v2/users/@me/mangalist') {
          return http.Response(jsonEncode({'data': []}), 200);
        }
        if (req.url.path == '/v2/manga') {
          final q = req.url.queryParameters['q'] ?? '';
          malQueries.add(q);
          if (q == 'Sekigan, Sekiwan, Sekkyaku no Majutsushi') {
            return http.Response(
              jsonEncode({
                'data': [
                  {
                    'node': {
                      'id': 165708,
                      'title':
                          'Sekigan Sekiwan Sekkyaku no Majutsushi @comic: Mori '
                          'no Koya ni Komotteitara Haya 2000-nen. Kizukeba '
                          'Majin to Yobareteita. Boku wa Tada Majutsu no '
                          'Tankyuu wo Shitai dake nanoni',
                      'alternative_titles': {
                        'en': 'The One-Eyed, One-Armed, One-Legged Sorcerer',
                      },
                      'media_type': 'manga',
                    },
                  },
                ],
              }),
              200,
            );
          }
          return http.Response(jsonEncode({'data': []}), 200);
        }
        return http.Response('{}', 200);
      });

      final tokens = <String, String>{};
      final settings = TrackerSettingsStore();
      await settings.load();
      final provider = TrackerProvider(
        uid: 'u',
        api: AniListApiClient(client: aniListMock, minInterval: Duration.zero),
        malApi: MalTrackerApiClient(client: malMock),
        kitsuApi: KitsuTrackerApiClient(client: MockClient((_) async => http.Response('{}', 200))),
        mangaUpdatesApi: MangaUpdatesTrackerApiClient(client: MockClient((_) async => http.Response('{}', 200))),
        repository: _MemRepo(),
        tokenStore: TrackerTokenStore(
          read: (k) async => tokens[k],
          write: (k, v) async => v == null ? tokens.remove(k) : tokens[k] = v,
          delete: (k) async => tokens.remove(k),
        ),
        settings: settings,
      );
      addTearDown(provider.dispose);

      expect(
        await provider.connectMal(
          code: 'c',
          codeVerifier: 'v',
          clientId: 'id',
        ),
        isTrue,
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      final hits = await provider.searchTrackerManga(
        TrackerServiceId.mal,
        'The One-Eyed, One-Armed, One-Legged Sorcerer',
      );
      expect(hits, isNotEmpty);
      expect(hits.first.remoteId, 165708);
      expect(
        malQueries,
        contains('Sekigan, Sekiwan, Sekkyaku no Majutsushi'),
      );
    });
  });

  group('GlobalSearchController, ImportRunner & Suggestions matching', () {
    test('GlobalSearchController folds Unicode ellipsis and retries punctuation-cleaned query',
        () async {
      final src = _ScriptedSearchSource('ext', (q) {
        if (q.contains('\u2026')) return const [];
        if (!q.contains('...')) {
          return const [
            SourceEntry(
              sourceId: 'ext',
              key: 'k3',
              title: 'Nakama wo Mamotte Shindara 20-nengo',
              coverUrl: '',
            ),
          ];
        }
        return const [];
      });
      final controller = GlobalSearchController();
      addTearDown(controller.dispose);

      await controller.search(_nakamaMedia.titleRomaji, [src]);
      expect(controller.resultFor('ext').status, GlobalRailStatus.success);
      expect(src.queries.any((q) => q.contains('\u2026')), isFalse);
    });

    test('ImportRunner recognizes already-in-library titles under alternate Romaji / spacing variants',
        () async {
      final bookmarks = BookmarkProvider(
        uid: 'u',
        store: _FakeBookmarkStore(),
        localProgress: LocalProgressStore(),
      );
      addTearDown(bookmarks.dispose);
      await bookmarks.ensureLocalProgressLoaded();
      await bookmarks.toggleEntry(
        key: 'ex:osa',
        sourceId: 'ext',
        sourceKey: 'osa',
        title: 'Osananajimi wo Mirume ga Kawatte Shimatta',
        coverUrl: '',
      );

      final src = _ScriptedSearchSource('ext', (_) => const []);
      final catalog = CatalogProvider(chapterSources: [src]);
      addTearDown(catalog.dispose);
      final tracker = TrackerProvider(
        uid: 'u',
        bookmarks: bookmarks,
        catalog: catalog,
        repository: _MemRepo(),
        tokenStore: TrackerTokenStore(
          read: (_) async => 'tok',
          write: (_, _) async {},
          delete: (_) async {},
        ),
      );
      addTearDown(tracker.dispose);

      final runner = ImportRunner(
        targets: [
          AniListMediaListEntry(
            id: 1,
            media: _osananajimiMedia,
            statusRaw: 'CURRENT',
            progress: 5,
            progressVolumes: 0,
            score100: 80,
            notes: '',
            startedAt: null,
            completedAt: null,
            remoteUpdatedAt: DateTime(2026, 1, 1),
          ),
        ],
        tracker: tracker,
        bookmarks: bookmarks,
        catalog: catalog,
        politenessDelay: Duration.zero,
      );

      final result = await runner.run();
      expect(result.alreadyInLibraryCount, 1);
      expect(result.notFoundCount, 0);
    });

    test('matchSuggestionSearchHit matches all 3 comics across variant spellings',
        () {
      expect(
        matchSuggestionSearchHit(
          const [
            SourceEntry(
              sourceId: 's',
              key: 'k1',
              title:
                  'Sekigan, Sekiwan, Sekkyaku no Majutsushi ~Mori no Koya ni '
                  'Komotteitara Haya 2000-nen. Kizukeba Majin to Yobareteita. '
                  'Boku wa Tada Majutsu no Tankyuu wo Shitai Dake na no ni~',
              coverUrl: '',
            ),
          ],
          manga: const Manga(
            id: 209932,
            title: 'The One-Eyed, One-Armed, One-Legged Sorcerer',
            coverUrl: '',
          ),
          metadata: UnifiedMangaMetadata(
            id: 209932,
            titleEnglish: _sorcererMedia.titleEnglish,
            titleRomaji: _sorcererMedia.titleRomaji,
            titleUserPreferred: _sorcererMedia.titleUserPreferred,
            coverUrl: '',
          ),
        )?.key,
        'k1',
      );

      expect(
        matchSuggestionSearchHit(
          const [
            SourceEntry(
              sourceId: 's',
              key: 'k2',
              title: 'Osananajimi o Mirume ga Kawatte Shimatta',
              coverUrl: '',
            ),
          ],
          manga: const Manga(
            id: 208851,
            title: 'Osananajimi wo Miru Me ga Kawatte Shimatta',
            coverUrl: '',
          ),
        )?.key,
        'k2',
      );

      expect(
        matchSuggestionSearchHit(
          const [
            SourceEntry(
              sourceId: 's',
              key: 'k3',
              title:
                  'Nakama wo Mamotte Shindara 20-nengo no Onaji Sekai ni '
                  'Umarekawatta Ken...... demo Ore, Tensei 2-kaime Nanda kedo?',
              coverUrl: '',
            ),
          ],
          manga: Manga(
            id: 211463,
            title: _nakamaMedia.titleRomaji,
            coverUrl: '',
          ),
        )?.key,
        'k3',
      );
    });
  });
}
