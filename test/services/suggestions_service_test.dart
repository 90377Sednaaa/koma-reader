import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/models/manga.dart';
import 'package:koma/models/unified_manga_metadata.dart';
import 'package:koma/screens/detail/detail_screen.dart';
import 'package:koma/services/chapter_source.dart';
import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:koma/services/metadata/suggestions_service.dart';
import 'package:koma/services/title_normalizer.dart';
import 'package:koma/tracker/anilist/anilist_api.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('parseMediaSuggestions filters novels/anime, formats relations, and deduplicates',
      () {
    final bundle = SuggestionsService.parseMediaSuggestions(100, {
      'id': 100,
      'recommendations': {
        'nodes': [
          {
            'rating': 42,
            'mediaRecommendation': {
              'id': 200,
              'type': 'MANGA',
              'format': 'MANGA',
              'title': {'english': 'Chainsaw Man', 'romaji': 'Chainsaw Man'},
              'coverImage': {'large': 'https://img.test/csm.jpg'},
            },
          },
          {
            'rating': 15,
            'mediaRecommendation': {
              'id': 200, // duplicate
              'type': 'MANGA',
              'format': 'MANGA',
              'title': {'english': 'Chainsaw Man'},
            },
          },
          {
            'rating': 99,
            'mediaRecommendation': {
              'id': 201,
              'type': 'MANGA',
              'format': 'NOVEL', // filtered out
              'title': {'english': 'Some Light Novel'},
            },
          },
          {
            'rating': 55,
            'mediaRecommendation': {
              'id': 202,
              'type': 'ANIME', // filtered out
              'format': 'TV',
              'title': {'english': 'Some Anime'},
            },
          },
        ],
      },
      'relations': {
        'edges': [
          {
            'relationType': 'SEQUEL',
            'node': {
              'id': 300,
              'type': 'MANGA',
              'format': 'MANGA',
              'title': {'english': 'Solo Leveling: Ragnarok'},
              'coverImage': {'large': 'https://img.test/rag.jpg'},
            },
          },
          {
            'relationType': 'ADAPTATION',
            'node': {
              'id': 301,
              'type': 'ANIME', // filtered out
              'format': 'TV',
              'title': {'english': 'Anime Adaptation'},
            },
          },
        ],
      },
    });

    expect(bundle.anilistId, 100);
    expect(bundle.recommended, hasLength(1));
    expect(bundle.recommended.first.title, 'Chainsaw Man');
    expect(bundle.recommended.first.badgeLabel, '+42');

    expect(bundle.related, hasLength(1));
    expect(bundle.related.first.title, 'Solo Leveling: Ragnarok');
    expect(bundle.related.first.relationLabel, 'Sequel');
    expect(bundle.related.first.badgeLabel, 'Sequel');
    expect(bundle.allMerged, hasLength(2));
  });

  test('loadSuggestions resolves ID from entry title, queries once, and caches',
      () async {
    var suggestionCalls = 0;
    final mockClient = MockClient((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final query = body['query'] as String;
      if (query.contains('recommendations')) {
        suggestionCalls++;
        return http.Response(
          jsonEncode({
            'data': {
              'Media': {
                'id': 105398,
                'relations': {'edges': []},
                'recommendations': {
                  'nodes': [
                    {
                      'rating': 88,
                      'mediaRecommendation': {
                        'id': 105778,
                        'type': 'MANGA',
                        'format': 'MANGA',
                        'title': {'english': 'Omniscient Reader'},
                        'coverImage': {'large': 'https://img.test/orv.jpg'},
                      },
                    },
                  ],
                },
              },
            },
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'data': {
            'Page': {
              'media': [
                {
                  'id': 105398,
                  'format': 'MANGA',
                  'countryOfOrigin': 'KR',
                  'title': {'english': 'Solo Leveling', 'romaji': 'Na Honjaman Level Up'},
                  'coverImage': {'large': 'https://img.test/sl.jpg'},
                },
              ],
            },
          },
        }),
        200,
      );
    });

    final api = AniListApiClient(
      client: mockClient,
      minInterval: Duration.zero,
    );
    final metadata = MangaMetadataService(apiClient: api);
    final service = SuggestionsService(metadataService: metadata, apiClient: api);

    const entry = SourceEntry(
      sourceId: 'mihon_123',
      key: '/manga/solo-leveling',
      title: 'Solo Leveling',
      coverUrl: '',
    );

    final first = await service.loadSuggestions(
      title: 'Solo Leveling',
      entry: entry,
    );
    final second = await service.loadSuggestions(
      title: 'Solo Leveling',
      entry: entry,
    );

    expect(first.recommended, hasLength(1));
    expect(first.recommended.first.title, 'Omniscient Reader');
    expect(second.recommended, hasLength(1));
    expect(suggestionCalls, 1);
  });

  test('loadSuggestions degrades gracefully on network error', () async {
    final failingClient = MockClient(
      (_) async => throw const SocketException('Offline'),
    );
    final api = AniListApiClient(
      client: failingClient,
      minInterval: Duration.zero,
    );
    final metadata = MangaMetadataService(apiClient: api);
    final service = SuggestionsService(metadataService: metadata, apiClient: api);

    final result = await service.loadSuggestions(
      title: 'Solo Leveling',
      anilistId: 105398,
    );

    expect(result.isEmpty, isTrue);
    expect(result.hasError, isTrue);
  });

  test('parseMediaSuggestions excludes isAdult when allowAdult is false and drops negative ratings',
      () {
    final payload = {
      'id': 100,
      'recommendations': {
        'nodes': [
          {
            'rating': 12,
            'mediaRecommendation': {
              'id': 201,
              'type': 'MANGA',
              'format': 'MANGA',
              'isAdult': true,
              'title': {'english': 'Adult Rec'},
            },
          },
          {
            'rating': -3,
            'mediaRecommendation': {
              'id': 202,
              'type': 'MANGA',
              'format': 'MANGA',
              'isAdult': false,
              'title': {'english': 'Downvoted Rec'},
            },
          },
          {
            'rating': 0,
            'mediaRecommendation': {
              'id': 203,
              'type': 'MANGA',
              'format': 'MANGA',
              'isAdult': false,
              'title': {'english': 'Neutral Rec'},
            },
          },
        ],
      },
      'relations': {
        'edges': [
          {
            'relationType': 'SPIN_OFF',
            'node': {
              'id': 301,
              'type': 'MANGA',
              'format': 'MANGA',
              'isAdult': true,
              'title': {'english': 'Adult Spin-off'},
            },
          },
        ],
      },
    };

    final sfw = SuggestionsService.parseMediaSuggestions(
      100,
      payload,
      allowAdult: false,
    );
    expect(sfw.recommended.map((e) => e.title), ['Neutral Rec']);
    expect(sfw.related, isEmpty);

    final nsfw = SuggestionsService.parseMediaSuggestions(
      100,
      payload,
      allowAdult: true,
    );
    expect(
      nsfw.recommended.map((e) => e.title),
      ['Adult Rec', 'Neutral Rec'],
    );
    expect(nsfw.related.map((e) => e.title), ['Adult Spin-off']);
  });

  test('loadSuggestions isolates cache between SFW and NSFW modes', () async {
    var allowAdult = false;
    var calls = 0;
    final mockClient = MockClient((request) async {
      calls++;
      return http.Response(
        jsonEncode({
          'data': {
            'Media': {
              'id': 500,
              'relations': {'edges': []},
              'recommendations': {
                'nodes': [
                  {
                    'rating': 10,
                    'mediaRecommendation': {
                      'id': 501,
                      'type': 'MANGA',
                      'format': 'MANGA',
                      'isAdult': true,
                      'title': {'english': 'Late Night Series'},
                    },
                  },
                ],
              },
            },
          },
        }),
        200,
      );
    });

    final api = AniListApiClient(client: mockClient, minInterval: Duration.zero);
    final metadata = MangaMetadataService(apiClient: api);
    final service = SuggestionsService(
      metadataService: metadata,
      apiClient: api,
      allowAdultProvider: () => allowAdult,
    );

    final sfw = await service.loadSuggestions(title: 'Test', anilistId: 500);
    expect(sfw.recommended, isEmpty);
    expect(calls, 1);

    allowAdult = true;
    final nsfw = await service.loadSuggestions(title: 'Test', anilistId: 500);
    expect(nsfw.recommended.map((e) => e.title), ['Late Night Series']);
    expect(calls, 2);
  });

  test('matchSuggestionSearchHit matches Romaji, synonyms, and scanlator tags',
      () {
    const manga = Manga(
      id: 1,
      title: 'Sousou no Frieren',
      titleEnglish: "Frieren: Beyond Journey's End",
      coverUrl: '',
    );
    const meta = UnifiedMangaMetadata(
      id: 1,
      titleRomaji: 'Sousou no Frieren',
      titleEnglish: "Frieren: Beyond Journey's End",
      synonyms: ['Frieren at the Funeral'],
      coverUrl: '',
    );

    final hits = [
      const SourceEntry(
        sourceId: 'ext',
        key: '/other',
        title: 'Unrelated Manga',
        coverUrl: '',
      ),
      const SourceEntry(
        sourceId: 'ext',
        key: '/frieren-tag',
        title: 'Frieren at the Funeral (Official) [Manhwa]',
        coverUrl: '',
      ),
    ];

    final match = matchSuggestionSearchHit(
      hits,
      manga: manga,
      metadata: meta,
    );
    expect(match?.key, '/frieren-tag');
  });

  test('loadSuggestions reports hasError on metadata lookup network failure without duplicate queries',
      () async {
    var apiCalls = 0;
    final failingClient = MockClient((_) async {
      apiCalls++;
      throw const SocketException('Offline');
    });
    final api = AniListApiClient(
      client: failingClient,
      minInterval: Duration.zero,
    );
    final metadata = MangaMetadataService(apiClient: api);
    final service = SuggestionsService(metadataService: metadata, apiClient: api);

    const entry = SourceEntry(
      sourceId: 'mihon_1',
      key: '/solo',
      title: 'Solo Leveling',
      coverUrl: '',
    );

    final result = await service.loadSuggestions(
      title: 'Solo Leveling',
      entry: entry,
    );

    expect(result.isEmpty, isTrue);
    expect(result.hasError, isTrue);
    expect(
      apiCalls,
      1,
      reason: 'must not repeat identical title search when entry.title matches',
    );
  });

  test('parseMediaSuggestions sorts related entries by narrative relation priority',
      () {
    final bundle = SuggestionsService.parseMediaSuggestions(100, {
      'id': 100,
      'recommendations': {'nodes': []},
      'relations': {
        'edges': [
          {
            'relationType': 'OTHER',
            'node': {
              'id': 201,
              'type': 'MANGA',
              'format': 'MANGA',
              'title': {'english': 'Other Story'},
            },
          },
          {
            'relationType': 'SPIN_OFF',
            'node': {
              'id': 202,
              'type': 'MANGA',
              'format': 'MANGA',
              'title': {'english': 'Spin-off Story'},
            },
          },
          {
            'relationType': 'PREQUEL',
            'node': {
              'id': 203,
              'type': 'MANGA',
              'format': 'MANGA',
              'title': {'english': 'Prequel Story'},
            },
          },
          {
            'relationType': 'SEQUEL',
            'node': {
              'id': 204,
              'type': 'MANGA',
              'format': 'MANGA',
              'title': {'english': 'Sequel Story'},
            },
          },
        ],
      },
    });

    expect(
      bundle.related.map((e) => e.relationLabel).toList(),
      ['Sequel', 'Prequel', 'Spin-off', 'Related'],
    );
  });

  test('normalizeTitleForMatch preserves non-Latin scripts for cross-source matching',
      () {
    expect(normalizeTitleForMatch('葬送のフリーレン'), '葬送のフリーレン');
    expect(normalizeTitleForMatch('전지적 독자 시점!'), '전지적 독자 시점');

    const manga = Manga(id: 1, title: '葬送のフリーレン', coverUrl: '');
    final hit = matchSuggestionSearchHit(
      const [
        SourceEntry(
          sourceId: 'ext',
          key: '/jp-frieren',
          title: '葬送のフリーレン',
          coverUrl: '',
        ),
      ],
      manga: manga,
    );
    expect(hit?.key, '/jp-frieren');
  });

  test(
    'loadSuggestions remains active when Use AniList metadata is disabled without leaking display metadata',
    () async {
      var suggestionCalls = 0;
      final mockClient = MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        final query = body['query'] as String? ?? '';
        if (query.contains('recommendations(')) {
          suggestionCalls++;
          return http.Response(
            jsonEncode({
              'data': {
                'Media': {
                  'id': 105398,
                  'relations': {'edges': []},
                  'recommendations': {
                    'nodes': [
                      {
                        'rating': 42,
                        'mediaRecommendation': {
                          'id': 119257,
                          'type': 'MANGA',
                          'format': 'MANGA',
                          'title': {'english': 'Omniscient Reader'},
                          'coverImage': {'large': 'https://img/orv.jpg'},
                        },
                      },
                    ],
                  },
                },
              },
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'data': {
              'Page': {
                'media': [
                  {
                    'id': 105398,
                    'format': 'MANGA',
                    'countryOfOrigin': 'KR',
                    'title': {
                      'english': 'Solo Leveling',
                      'userPreferred': 'Solo Leveling',
                    },
                    'description': 'AniList synopsis that must not leak',
                    'coverImage': {'large': 'https://img.test/sl.jpg'},
                  },
                ],
              },
            },
          }),
          200,
        );
      });
      final api = AniListApiClient(
        client: mockClient,
        minInterval: Duration.zero,
      );
      final metadata = MangaMetadataService(apiClient: api);
      await metadata.setUseAniListMetadata(false);

      var metadataNotifications = 0;
      metadata.addListener(() => metadataNotifications++);

      final service = SuggestionsService(
        metadataService: metadata,
        apiClient: api,
      );
      const entry = SourceEntry(
        sourceId: 'ext_src',
        key: 'solo-leveling',
        title: 'Solo Leveling',
        coverUrl: '',
      );

      final bundle = await service.loadSuggestions(
        title: 'Solo Leveling',
        entry: entry,
      );

      expect(bundle.recommended, hasLength(1));
      expect(bundle.recommended.first.title, 'Omniscient Reader');
      expect(suggestionCalls, 1);

      // Metadata enrichment stays strictly off: no L1 cache leak, no fallback
      // override, and no listener notifications triggered by Suggestions.
      expect(metadata.getCachedForEntry(entry), isNull);
      final resolved = await metadata.resolveMetadata(entry);
      expect(resolved.id, lessThanOrEqualTo(0));
      expect(metadataNotifications, 0);
    },
  );
}
