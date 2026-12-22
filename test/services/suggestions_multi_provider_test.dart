import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:koma/services/metadata/manga_metadata_service.dart';
import 'package:koma/services/metadata/suggestions_preferences.dart';
import 'package:koma/services/metadata/suggestions_service.dart';
import 'package:koma/tracker/anilist/anilist_api.dart';
import 'package:koma/tracker/kitsu/kitsu_api_client.dart';
import 'package:koma/tracker/mal/mal_jikan_client.dart';
import 'package:koma/tracker/mangaupdates/mangaupdates_api_client.dart';
import 'package:koma/tracker/tracker_service_id.dart';
import 'package:koma/tracker/tracker_status.dart';
import 'package:koma/tracker/tracker_token_store.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('TrackerServiceId, MAL/Kitsu/MU status mappings, and generic token store work cleanly', () async {
    expect(TrackerServiceId.tryParse('al'), TrackerServiceId.anilist);
    expect(TrackerServiceId.tryParse('MyAnimeList'), TrackerServiceId.mal);
    expect(TrackerServiceId.tryParse('kitsu'), TrackerServiceId.kitsu);
    expect(TrackerServiceId.tryParse('mu'), TrackerServiceId.mangaupdates);
    expect(TrackerServiceId.tryParse('baka-updates'), TrackerServiceId.mangaupdates);
    expect(TrackerServiceId.anilist.supportsSync, isTrue);
    expect(TrackerServiceId.mal.supportsSync, isTrue);
    expect(TrackerServiceId.kitsu.supportsSync, isTrue);
    expect(TrackerServiceId.mangaupdates.supportsSync, isTrue);

    for (final status in TrackerStatus.values) {
      if (status == TrackerStatus.repeating) {
        expect(malStatusFor(status), 'reading');
        expect(kitsuStatusFor(status), 'current');
        expect(mangaUpdatesListIdFor(status), 0);
        continue;
      }
      expect(trackerStatusFromMal(malStatusFor(status)), status);
      expect(trackerStatusFromKitsu(kitsuStatusFor(status)), status);
      expect(
        trackerStatusFromMangaUpdatesListId(mangaUpdatesListIdFor(status)),
        status,
      );
    }

    final backing = <String, String>{};
    final store = TrackerTokenStore(
      read: (k) async => backing[k],
      write: (k, v) async => v == null ? backing.remove(k) : backing[k] = v,
      delete: (k) async => backing.remove(k),
    );
    await store.writeAniListToken('al_tok');
    await store.writeToken('mal', 'mal_tok');
    await store.writeToken('kitsu', 'kitsu_tok');

    expect(backing['tracker_token_anilist'], 'al_tok');
    expect(await store.readAniListToken(), 'al_tok');
    expect(await store.readToken('mal'), 'mal_tok');
    expect(await store.readToken('kitsu'), 'kitsu_tok');

    await store.deleteToken('mal');
    expect(await store.readToken('mal'), isNull);
  });

  test('SuggestionsPreferences defaults to all 4, persists, and blocks disabling last provider', () async {
    final prefs = SuggestionsPreferences();
    await prefs.load();

    expect(prefs.orderedEnabledProviders, TrackerServiceId.values);
    expect(prefs.summaryLabel, 'AniList · MAL · Kitsu · MU');

    expect(await prefs.setEnabled(TrackerServiceId.mangaupdates, false), isTrue);
    expect(await prefs.setEnabled(TrackerServiceId.kitsu, false), isTrue);
    expect(await prefs.setEnabled(TrackerServiceId.mal, false), isTrue);
    expect(prefs.summaryLabel, 'AniList only');

    // Cannot disable the final remaining provider.
    expect(await prefs.setEnabled(TrackerServiceId.anilist, false), isFalse);
    expect(prefs.orderedEnabledProviders, [TrackerServiceId.anilist]);

    // Roundtrip from SharedPreferences.
    final reloaded = SuggestionsPreferences();
    await reloaded.load();
    expect(reloaded.orderedEnabledProviders, [TrackerServiceId.anilist]);
    expect(reloaded.cacheSignature, 'anilist');
  });

  test('SuggestionsService merges AniList, MAL, and Kitsu with cross-ID handoff and consensus ranking', () async {
    var malSearchedByTitle = false;
    var kitsuMappingChecked = false;

    final aniListMock = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'data': {
            'Media': {
              'id': 105398,
              'idMal': 121496,
              'recommendations': {
                'nodes': [
                  {
                    'rating': 100,
                    'mediaRecommendation': {
                      'id': 119257,
                      'idMal': 132214,
                      'type': 'MANGA',
                      'format': 'MANGA',
                      'title': {'english': 'Omniscient Reader'},
                      'coverImage': {'large': 'https://al.test/orv.jpg'},
                    },
                  },
                  {
                    'rating': 50,
                    'mediaRecommendation': {
                      'id': 120001,
                      'idMal': 200001,
                      'type': 'MANGA',
                      'format': 'MANGA',
                      'title': {'english': 'AniList Exclusive'},
                      'coverImage': {'large': 'https://al.test/al_only.jpg'},
                    },
                  },
                ],
              },
              'relations': {
                'edges': [
                  {
                    'relationType': 'SEQUEL',
                    'node': {
                      'id': 160000,
                      'idMal': 168827,
                      'type': 'MANGA',
                      'format': 'MANGA',
                      'title': {'english': 'Solo Leveling: Ragnarok'},
                      'coverImage': {'large': 'https://al.test/rag.jpg'},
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

    final malMock = MockClient((request) async {
      if (request.url.queryParameters.containsKey('q')) {
        malSearchedByTitle = true;
      }
      if (request.url.path.endsWith('/121496/recommendations')) {
        return http.Response(
          jsonEncode({
            'data': [
              {
                'entry': {
                  'mal_id': 132214,
                  'title': 'Jeonjijeok Dokja Sijeom',
                  'images': {'jpg': {'image_url': 'https://mal.test/orv.jpg'}},
                },
                'votes': 77,
              },
              {
                'entry': {
                  'mal_id': 300001,
                  'title': 'MAL Exclusive',
                  'images': {'jpg': {'image_url': 'https://mal.test/mal_only.jpg'}},
                },
                'votes': 25,
              },
            ],
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/121496/relations')) {
        return http.Response(
          jsonEncode({
            'data': [
              {
                'relation': 'Sequel',
                'entry': [
                  {'mal_id': 168827, 'type': 'manga', 'name': 'Solo Leveling: Ragnarok'},
                ],
              },
            ],
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final kitsuMock = MockClient((request) async {
      if (request.url.path.endsWith('/mappings')) {
        kitsuMappingChecked = true;
        return http.Response(
          jsonEncode({
            'data': [{'type': 'mappings', 'id': '1'}],
            'included': [
              {
                'type': 'manga',
                'id': '40870',
                'attributes': {'canonicalTitle': 'Solo Leveling', 'subtype': 'manhwa'},
              },
            ],
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/manga/40870')) {
        return http.Response(
          jsonEncode({
            'data': {'type': 'manga', 'id': '40870', 'attributes': {'subtype': 'manhwa'}},
            'included': [
              {
                'type': 'categories',
                'id': 'c1',
                'attributes': {'slug': 'hunters', 'totalMediaCount': 80, 'nsfw': false},
              },
            ],
          }),
          200,
        );
      }
      if (request.url.queryParameters['filter[categories]'] == 'hunters') {
        return http.Response(
          jsonEncode({
            'data': [
              {
                'type': 'manga',
                'id': '43969',
                'attributes': {
                  'canonicalTitle': 'Omniscient Reader',
                  'titles': {'en': 'Omniscient Reader'},
                  'subtype': 'manhwa',
                  'posterImage': {'large': 'https://kitsu.test/orv.jpg'},
                },
              },
              {
                'type': 'manga',
                'id': '55555',
                'attributes': {
                  'canonicalTitle': 'Kitsu Exclusive',
                  'subtype': 'manhwa',
                  'posterImage': {'large': 'https://kitsu.test/kitsu_only.jpg'},
                },
              },
            ],
          }),
          200,
        );
      }
      return http.Response('{"data":[]}', 200);
    });

    final muMock = MockClient((request) async {
      if (request.url.path.endsWith('/series/search')) {
        return http.Response(
          jsonEncode({
            'results': [
              {
                'hit_title': 'Solo Leveling',
                'record': {
                  'series_id': 50741911589,
                  'type': 'Manhwa',
                  'title': 'Solo Leveling',
                },
              },
            ],
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/series/50741911589')) {
        return http.Response(
          jsonEncode({
            'series_id': 50741911589,
            'recommendations': [
              {
                'series_id': 90001,
                'series_name': 'Omniscient Reader',
                'weight': 42,
                'series_image': {
                  'url': {'original': 'https://mu.test/orv.jpg'},
                },
              },
              {
                'series_id': 90002,
                'series_name': 'MU Exclusive',
                'weight': 10,
                'series_image': {
                  'url': {'original': 'https://mu.test/mu_only.jpg'},
                },
              },
            ],
            'related_series': [
              {
                'related_series_id': 90003,
                'related_series_name': 'Solo Leveling: Ragnarok',
                'relation_type': 'Sequel',
              },
            ],
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final aniListApi = AniListApiClient(client: aniListMock, minInterval: Duration.zero);
    final malApi = MalJikanClient(client: malMock, minInterval: Duration.zero);
    final kitsuApi = KitsuApiClient(client: kitsuMock, minInterval: Duration.zero);
    final muApi = MangaUpdatesApiClient(client: muMock, minInterval: Duration.zero);
    final prefs = SuggestionsPreferences();
    await prefs.load();

    final service = SuggestionsService(
      metadataService: MangaMetadataService(apiClient: aniListApi),
      apiClient: aniListApi,
      malClient: malApi,
      kitsuClient: kitsuApi,
      mangaUpdatesClient: muApi,
      preferences: prefs,
    );

    final bundle = await service.loadSuggestions(
      title: 'Solo Leveling',
      anilistId: 105398,
    );

    expect(malSearchedByTitle, isFalse, reason: 'idMal from AniList should avoid Jikan search');
    expect(kitsuMappingChecked, isTrue, reason: 'anilistId should map directly on Kitsu');
    expect(bundle.hasError, isFalse);
    expect(bundle.malId, 121496);
    expect(bundle.kitsuId, '40870');
    expect(bundle.mangaUpdatesId, 50741911589);
    expect(
      bundle.queriedProviders,
      {
        TrackerServiceId.anilist,
        TrackerServiceId.mal,
        TrackerServiceId.kitsu,
        TrackerServiceId.mangaupdates,
      },
    );

    // Consensus item recommended by all 4 databases appears first and deduplicates.
    expect(bundle.recommended.first.title, 'Omniscient Reader');
    expect(
      bundle.recommended.first.sources,
      {
        TrackerServiceId.anilist,
        TrackerServiceId.mal,
        TrackerServiceId.kitsu,
        TrackerServiceId.mangaupdates,
      },
    );
    expect(
      bundle.recommended.first.sourceAttributionLabel,
      'AniList · MAL · Kitsu · MU',
    );
    expect(bundle.recommended.first.id, 119257);

    // Non-AniList entries must keep metadata.id == 0.
    final malOnly = bundle.recommended.firstWhere((s) => s.title == 'MAL Exclusive');
    expect(malOnly.id, 0);
    expect(malOnly.malId, 300001);

    final kitsuOnly = bundle.recommended.firstWhere((s) => s.title == 'Kitsu Exclusive');
    expect(kitsuOnly.id, 0);
    expect(kitsuOnly.kitsuId, '55555');

    final muOnly = bundle.recommended.firstWhere((s) => s.title == 'MU Exclusive');
    expect(muOnly.id, 0);
    expect(muOnly.mangaUpdatesId, 90002);

    // Per-provider filters return each database's own list.
    expect(bundle.recommendedFor(TrackerServiceId.anilist), hasLength(2));
    expect(bundle.recommendedFor(TrackerServiceId.mal), hasLength(2));
    expect(bundle.recommendedFor(TrackerServiceId.kitsu), hasLength(2));
    expect(bundle.recommendedFor(TrackerServiceId.mangaupdates), hasLength(2));

    // Sequel deduplicates across AniList + MAL + MangaUpdates.
    expect(bundle.related, hasLength(1));
    expect(
      bundle.related.first.sources,
      {
        TrackerServiceId.anilist,
        TrackerServiceId.mal,
        TrackerServiceId.mangaupdates,
      },
    );
  });

  test('SuggestionsService stays successful on partial failure and errors only when all fail', () async {
    final aniListOk = MockClient((_) async {
      return http.Response(
        jsonEncode({
          'data': {
            'Media': {
              'id': 1,
              'idMal': 2,
              'recommendations': {
                'nodes': [
                  {
                    'rating': 10,
                    'mediaRecommendation': {
                      'id': 99,
                      'type': 'MANGA',
                      'format': 'MANGA',
                      'title': {'english': 'Surviving Rec'},
                    },
                  },
                ],
              },
              'relations': {'edges': []},
            },
          },
        }),
        200,
      );
    });
    final malFail = MockClient((_) async => http.Response('error', 500));
    final kitsuFail = MockClient((_) async => throw const SocketException('offline'));

    final prefs = SuggestionsPreferences();
    await prefs.load();
    final partialService = SuggestionsService(
      metadataService: MangaMetadataService(
        apiClient: AniListApiClient(client: aniListOk, minInterval: Duration.zero),
      ),
      apiClient: AniListApiClient(client: aniListOk, minInterval: Duration.zero),
      malClient: MalJikanClient(client: malFail, minInterval: Duration.zero),
      kitsuClient: KitsuApiClient(client: kitsuFail, minInterval: Duration.zero),
      preferences: prefs,
    );

    final partial = await partialService.loadSuggestions(title: 'Test', anilistId: 1);
    expect(partial.hasError, isFalse);
    expect(partial.failedProviders, {TrackerServiceId.mal, TrackerServiceId.kitsu});
    expect(partial.recommended.map((e) => e.title), ['Surviving Rec']);

    final allFailService = SuggestionsService(
      metadataService: MangaMetadataService(
        apiClient: AniListApiClient(client: malFail, minInterval: Duration.zero),
      ),
      apiClient: AniListApiClient(client: malFail, minInterval: Duration.zero),
      malClient: MalJikanClient(client: malFail, minInterval: Duration.zero),
      kitsuClient: KitsuApiClient(client: kitsuFail, minInterval: Duration.zero),
      preferences: prefs,
    );
    final failed = await allFailService.loadSuggestions(title: 'Test', anilistId: 1);
    expect(failed.hasError, isTrue);
    expect(failed.isEmpty, isTrue);
  });

  test('loadSuggestions emits onPartial after AniList before slow secondary provider finishes',
      () async {
    final malGate = Completer<void>();

    final aniListOk = MockClient((_) async {
      return http.Response(
        jsonEncode({
          'data': {
            'Media': {
              'id': 1,
              'idMal': 10,
              'recommendations': {
                'nodes': [
                  {
                    'rating': 15,
                    'mediaRecommendation': {
                      'id': 2,
                      'type': 'MANGA',
                      'format': 'MANGA',
                      'title': {'english': 'Fast AniList Rec'},
                    },
                  },
                ],
              },
              'relations': {'edges': []},
            },
          },
        }),
        200,
      );
    });

    final slowMal = MockClient((request) async {
      await malGate.future;
      if (request.url.path.endsWith('/recommendations')) {
        return http.Response(
          jsonEncode({
            'data': [
              {
                'votes': 5,
                'entry': {
                  'mal_id': 99,
                  'title': 'Slow MAL Rec',
                  'images': {
                    'jpg': {'large_image_url': 'https://mal.test/99.jpg'},
                  },
                },
              },
            ],
          }),
          200,
        );
      }
      return http.Response('{"data":[]}', 200);
    });

    final emptyKitsu = MockClient((_) async => http.Response('{"data":[]}', 200));

    final prefs = SuggestionsPreferences();
    await prefs.load();
    await prefs.setEnabled(TrackerServiceId.kitsu, false);
    await prefs.setEnabled(TrackerServiceId.mangaupdates, false);

    final service = SuggestionsService(
      metadataService: MangaMetadataService(
        apiClient: AniListApiClient(client: aniListOk, minInterval: Duration.zero),
      ),
      apiClient: AniListApiClient(client: aniListOk, minInterval: Duration.zero),
      malClient: MalJikanClient(client: slowMal, minInterval: Duration.zero),
      kitsuClient: KitsuApiClient(client: emptyKitsu, minInterval: Duration.zero),
      preferences: prefs,
    );

    final partials = <MangaSuggestionsBundle>[];
    final future = service.loadSuggestions(
      title: 'Test',
      anilistId: 1,
      onPartial: (bundle) => partials.add(bundle),
    );

    // Wait briefly without releasing malGate: AniList partial must already be emitted.
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(partials, isNotEmpty);
    expect(partials.first.recommended.map((e) => e.title), ['Fast AniList Rec']);

    malGate.complete();
    final finalBundle = await future;
    expect(
      finalBundle.recommended.map((e) => e.title),
      containsAll(['Fast AniList Rec', 'Slow MAL Rec']),
    );
  });
}
