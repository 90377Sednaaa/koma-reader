import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:koma/tracker/kitsu/kitsu_api_client.dart';

void main() {
  test('resolveMangaId prefers AniList mapping then MAL mapping then text search', () async {
    final requestedUrls = <String>[];
    final mock = MockClient((request) async {
      requestedUrls.add(request.url.toString());
      if (request.url.path.endsWith('/mappings') &&
          request.url.queryParameters['filter[externalSite]'] == 'anilist/manga') {
        return http.Response(
          jsonEncode({
            'data': [
              {'type': 'mappings', 'id': '1'},
            ],
            'included': [
              {
                'type': 'manga',
                'id': '40870',
                'attributes': {
                  'canonicalTitle': 'Solo Leveling',
                  'subtype': 'manhwa',
                },
              },
            ],
          }),
          200,
        );
      }
      return http.Response(jsonEncode({'data': [], 'included': []}), 200);
    });

    final client = KitsuApiClient(client: mock, minInterval: Duration.zero);
    final kitsuId = await client.resolveMangaId(
      anilistId: 105398,
      malId: 121496,
      title: 'Solo Leveling',
    );
    expect(kitsuId, '40870');
    expect(requestedUrls, hasLength(1));
  });

  test('resolveMangaId falls back to title search and skips novel subtypes', () async {
    final mock = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'data': [
            {
              'type': 'manga',
              'id': '100',
              'attributes': {
                'canonicalTitle': 'Omniscient Reader',
                'subtype': 'novel',
              },
            },
            {
              'type': 'manga',
              'id': '43969',
              'attributes': {
                'canonicalTitle': "Omniscient Reader's Viewpoint",
                'titles': {'en': 'Omniscient Reader'},
                'subtype': 'manhwa',
              },
            },
          ],
        }),
        200,
      );
    });

    final client = KitsuApiClient(client: mock, minInterval: Duration.zero);
    final id = await client.resolveMangaId(title: 'Omniscient Reader');
    expect(id, '43969');
  });

  test('fetchSuggestions extracts manga relations and falls back to 1 category slug when 2 return empty', () async {
    final categoryQueries = <String>[];
    final mock = MockClient((request) async {
      if (request.url.path.endsWith('/manga/40870')) {
        return http.Response(
          jsonEncode({
            'data': {
              'type': 'manga',
              'id': '40870',
              'attributes': {'canonicalTitle': 'Solo Leveling', 'subtype': 'manhwa'},
            },
            'included': [
              {
                'type': 'categories',
                'id': 'c1',
                'attributes': {'slug': 'manga', 'totalMediaCount': 90000, 'nsfw': false},
              },
              {
                'type': 'categories',
                'id': 'c2',
                'attributes': {'slug': 'dungeon-crawler', 'totalMediaCount': 120, 'nsfw': false},
              },
              {
                'type': 'categories',
                'id': 'c3',
                'attributes': {'slug': 'overpowered-mc', 'totalMediaCount': 340, 'nsfw': false},
              },
              {
                'type': 'categories',
                'id': 'c4',
                'attributes': {'slug': 'adult-tag', 'totalMediaCount': 50, 'nsfw': true},
              },
              {
                'type': 'mediaRelationships',
                'id': 'mr1',
                'attributes': {'role': 'sequel'},
                'relationships': {
                  'destination': {'data': {'type': 'manga', 'id': '50001'}},
                },
              },
              {
                'type': 'mediaRelationships',
                'id': 'mr2',
                'attributes': {'role': 'adaptation'},
                'relationships': {
                  'destination': {'data': {'type': 'anime', 'id': '60001'}},
                },
              },
              {
                'type': 'manga',
                'id': '50001',
                'attributes': {
                  'canonicalTitle': 'Solo Leveling: Ragnarok',
                  'subtype': 'manhwa',
                  'status': 'current',
                  'posterImage': {'large': 'https://kitsu.test/rag.jpg'},
                },
              },
            ],
          }),
          200,
        );
      }

      final cat = request.url.queryParameters['filter[categories]'] ?? '';
      categoryQueries.add(cat);
      if (cat.contains(',')) {
        return http.Response(jsonEncode({'data': []}), 200);
      }
      return http.Response(
        jsonEncode({
          'data': [
            {
              'type': 'manga',
              'id': '40870', // self, filtered
              'attributes': {'canonicalTitle': 'Solo Leveling', 'subtype': 'manhwa'},
            },
            {
              'type': 'manga',
              'id': '50001', // already in related, filtered
              'attributes': {'canonicalTitle': 'Solo Leveling: Ragnarok', 'subtype': 'manhwa'},
            },
            {
              'type': 'manga',
              'id': '70001',
              'attributes': {
                'canonicalTitle': 'Tomb Raider King',
                'titles': {'en': 'Tomb Raider King'},
                'subtype': 'manhwa',
                'status': 'finished',
                'averageRating': '82.4',
                'posterImage': {'large': 'https://kitsu.test/trk.jpg'},
              },
            },
            {
              'type': 'manga',
              'id': '70002', // novel, filtered
              'attributes': {'canonicalTitle': 'Some Novel', 'subtype': 'novel'},
            },
          ],
        }),
        200,
      );
    });

    final client = KitsuApiClient(client: mock, minInterval: Duration.zero);
    final result = await client.fetchSuggestions('40870');

    expect(categoryQueries, ['dungeon-crawler,overpowered-mc', 'dungeon-crawler']);
    expect(result.related.map((e) => e.manga.displayTitle), ['Solo Leveling: Ragnarok']);
    expect(result.related.first.relationLabel, 'Sequel');
    expect(result.recommended.map((e) => e.displayTitle), ['Tomb Raider King']);

    final meta = result.recommended.first.toMetadata();
    expect(meta.id, 0, reason: 'Kitsu ID must never pollute AniList UnifiedMangaMetadata.id');
    expect(meta.format, 'Manhwa');
    expect(meta.status, 'Completed');
    expect(meta.averageScore, 82);
  });

  test('resolveMangaId falls back to title search when /mappings returns 500', () async {
    final mock = MockClient((request) async {
      if (request.url.path.endsWith('/mappings')) {
        return http.Response('upstream error', 500);
      }
      return http.Response(
        jsonEncode({
          'data': [
            {
              'type': 'manga',
              'id': '40870',
              'attributes': {
                'canonicalTitle': 'Solo Leveling',
                'titles': {'en': 'Solo Leveling'},
                'subtype': 'manhwa',
              },
            },
          ],
        }),
        200,
      );
    });

    final client = KitsuApiClient(client: mock, minInterval: Duration.zero);
    final id = await client.resolveMangaId(
      anilistId: 105398,
      malId: 121496,
      title: 'Solo Leveling',
    );
    expect(id, '40870');
  });

  test('throws KitsuApiException on HTTP error', () async {
    final mock = MockClient((_) async => http.Response('error', 503));
    final client = KitsuApiClient(client: mock, minInterval: Duration.zero);
    await expectLater(
      client.fetchSuggestions('999'),
      throwsA(isA<KitsuApiException>()),
    );
  });
}
