import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:koma/tracker/mal/mal_jikan_client.dart';

void main() {
  test('resolveMangaId excludes Light Novel/Novel and picks matching manga', () async {
    final requestedUris = <Uri>[];
    final mock = MockClient((request) async {
      requestedUris.add(request.url);
      return http.Response(
        jsonEncode({
          'data': [
            {
              'mal_id': 99999,
              'type': 'Light Novel',
              'title': 'Solo Leveling',
              'title_english': 'Solo Leveling',
            },
            {
              'mal_id': 121496,
              'type': 'Manhwa',
              'title': 'Solo Leveling',
              'title_english': 'Solo Leveling',
            },
          ],
        }),
        200,
      );
    });

    final client = MalJikanClient(
      client: mock,
      minInterval: Duration.zero,
    );

    final id = await client.resolveMangaId(title: 'Solo Leveling');
    expect(id, 121496);
    expect(requestedUris.single.queryParameters.containsKey('sfw'), isTrue);
  });

  test('fetchSuggestions sorts recommendations by votes, filters anime relations, and tolerates partial failure', () async {
    final mock = MockClient((request) async {
      if (request.url.path.endsWith('/recommendations')) {
        return http.Response(
          jsonEncode({
            'data': [
              {
                'entry': {
                  'mal_id': 1,
                  'title': 'Lower Votes',
                  'images': {
                    'jpg': {'image_url': 'https://img.test/low.jpg'},
                  },
                },
                'votes': 3,
              },
              {
                'entry': {
                  'mal_id': 2,
                  'title': 'Top Votes',
                  'images': {
                    'webp': {'large_image_url': 'https://img.test/top.webp'},
                    'jpg': {'large_image_url': 'https://img.test/top.jpg'},
                  },
                },
                'votes': 19,
              },
              {
                'entry': {
                  'mal_id': 2, // duplicate
                  'title': 'Top Votes',
                },
                'votes': 5,
              },
              {
                'entry': {
                  'mal_id': 121496, // self
                  'title': 'Self',
                },
                'votes': 99,
              },
            ],
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/relations')) {
        return http.Response(
          jsonEncode({
            'data': [
              {
                'relation': 'Adaptation',
                'entry': [
                  {'mal_id': 52299, 'type': 'anime', 'name': 'Anime Adaptation'},
                ],
              },
              {
                'relation': 'Sequel',
                'entry': [
                  {'mal_id': 168827, 'type': 'manga', 'name': 'Solo Leveling: Ragnarok'},
                ],
              },
              {
                'relation': 'Spin-off',
                'entry': [
                  {'mal_id': 170000, 'type': 'manga', 'name': 'Side Story'},
                ],
              },
            ],
          }),
          200,
        );
      }
      return http.Response('Not found', 404);
    });

    final client = MalJikanClient(client: mock, minInterval: Duration.zero);
    final result = await client.fetchSuggestions(121496);

    expect(result.recommended.map((e) => e.title), ['Top Votes', 'Lower Votes']);
    expect(result.recommended.first.coverUrl, 'https://img.test/top.webp');
    expect(result.recommended.first.votes, 19);
    expect(result.related.map((e) => e.title), ['Solo Leveling: Ragnarok', 'Side Story']);
    expect(result.related.map((e) => e.relationLabel), ['Sequel', 'Spin-off']);
    expect(result.recommendedFailed, isFalse);
    expect(result.relatedFailed, isFalse);
  });

  test('fetchSuggestions keeps successful half when the other sub-endpoint fails', () async {
    final mock = MockClient((request) async {
      if (request.url.path.endsWith('/recommendations')) {
        return http.Response(
          jsonEncode({
            'data': [
              {
                'entry': {'mal_id': 13, 'title': 'One Punch Man'},
                'votes': 10,
              },
            ],
          }),
          200,
        );
      }
      return http.Response('Server error', 500);
    });

    final client = MalJikanClient(client: mock, minInterval: Duration.zero);
    final result = await client.fetchSuggestions(2);

    expect(result.recommended, hasLength(1));
    expect(result.related, isEmpty);
    expect(result.recommendedFailed, isFalse);
    expect(result.relatedFailed, isTrue);
  });

  test('handles HTTP 429 with rate limit exception and cooldown', () async {
    final slept = <Duration>[];
    var now = DateTime(2026, 1, 1);
    final mock = MockClient((_) async {
      return http.Response(
        'Too many requests',
        429,
        headers: {'retry-after': '4'},
      );
    });

    final client = MalJikanClient(
      client: mock,
      now: () => now,
      sleep: (d) async {
        slept.add(d);
        now = now.add(d);
      },
      minInterval: Duration.zero,
    );

    await expectLater(
      client.fetchSuggestions(10),
      throwsA(isA<MalJikanRateLimitException>()),
    );
    expect(slept, contains(const Duration(seconds: 4)));
  });

  test('throws MalJikanException on timeout', () async {
    final mock = MockClient((_) async {
      await Completer<void>().future;
      return http.Response('', 200);
    });
    final client = MalJikanClient(
      client: mock,
      minInterval: Duration.zero,
      requestTimeout: const Duration(milliseconds: 20),
    );
    await expectLater(
      client.resolveMangaId(title: 'Berserk'),
      throwsA(isA<MalJikanException>()),
    );
  });
}
