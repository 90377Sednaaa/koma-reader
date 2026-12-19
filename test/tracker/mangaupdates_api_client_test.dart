import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:koma/tracker/mangaupdates/mangaupdates_api_client.dart';

void main() {
  test('resolveSeriesId posts search query with User-Agent, skips non-manga types, and respects allowAdult', () async {
    http.Request? captured;
    final mock = MockClient((request) async {
      captured = request;
      return http.Response(
        jsonEncode({
          'results': [
            {
              'hit_title': 'Solo Leveling',
              'record': {
                'series_id': 11111,
                'type': 'Novel',
                'title': 'Solo Leveling',
              },
            },
            {
              'hit_title': 'Solo Leveling',
              'record': {
                'series_id': 22222,
                'type': 'Light Novel',
                'title': 'Solo Leveling',
              },
            },
            {
              'hit_title': 'Na Honjaman Level Up',
              'record': {
                'series_id': 50741911589,
                'type': 'Manhwa',
                'title': 'Na Honjaman Level Up',
                'associated': [
                  {'title': 'Solo Leveling'},
                ],
              },
            },
          ],
        }),
        200,
      );
    });

    final client = MangaUpdatesApiClient(
      client: mock,
      minInterval: Duration.zero,
    );

    final id = await client.resolveSeriesId(title: 'Solo Leveling');
    expect(id, 50741911589);
    expect(captured?.method, 'POST');
    expect(captured?.url.path, '/v1/series/search');
    expect(captured?.headers['User-Agent'], contains('KomaMangaReader'));
    final body = jsonDecode(captured!.body) as Map<String, dynamic>;
    expect(body['search'], 'Solo Leveling');
    expect(body['exclude_genre'], isNotEmpty);

    await client.resolveSeriesId(title: 'Solo Leveling', allowAdult: true);
    final adultBody = jsonDecode(captured!.body) as Map<String, dynamic>;
    expect(adultBody.containsKey('exclude_genre'), isFalse);
  });

  test('fetchSuggestions parses user recs before category recs, deduplicates, skips self, and parses relations', () async {
    final mock = MockClient((request) async {
      expect(request.url.path, '/v1/series/50741911589');
      return http.Response(
        jsonEncode({
          'series_id': 50741911589,
          'recommendations': [
            {
              'series_id': 50741911589, // self
              'series_name': 'Solo Leveling',
              'weight': 99,
            },
            {
              'series_id': 1001,
              'series_name': 'Lower User Rec',
              'weight': 2,
              'series_image': {
                'url': {'thumb': 'https://mu.test/low_thumb.jpg'},
              },
            },
            {
              'series_id': 1002,
              'series_name': 'Top User Rec',
              'weight': 8,
              'series_image': {
                'url': {
                  'original': 'https://mu.test/top.jpg',
                  'thumb': 'https://mu.test/top_thumb.jpg',
                },
              },
            },
          ],
          'category_recommendations': [
            {
              'series_id': 1002, // duplicate of user rec
              'series_name': 'Top User Rec',
              'weight': 50,
            },
            {
              'series_id': 2001,
              'series_name': 'Category Rec',
              'weight': 15,
              'image': {
                'url': {'original': 'https://mu.test/cat.jpg'},
              },
            },
          ],
          'related_series': [
            {
              'related_series_id': 50741911589, // self
              'related_series_name': 'Solo Leveling',
              'relation_type': 'Other',
            },
            {
              'related_series_id': 3001,
              'related_series_name': 'Solo Leveling: Ragnarok',
              'relation_type': 'Sequel',
            },
            {
              'related_series_id': 3002,
              'related_series_name': 'Solo Leveling Side Stories',
              'relation_type': 'Side Story',
            },
            {
              'related_series_id': 3002, // duplicate
              'related_series_name': 'Solo Leveling Side Stories',
              'relation_type': 'Side Story',
            },
          ],
        }),
        200,
      );
    });

    final client = MangaUpdatesApiClient(
      client: mock,
      minInterval: Duration.zero,
    );
    final result = await client.fetchSuggestions(50741911589);

    expect(
      result.recommended.map((e) => e.title),
      ['Top User Rec', 'Lower User Rec', 'Category Rec'],
    );
    expect(result.recommended.first.coverUrl, 'https://mu.test/top.jpg');
    expect(result.recommended.first.fromCategory, isFalse);
    expect(result.recommended[1].coverUrl, 'https://mu.test/low_thumb.jpg');
    expect(result.recommended.last.coverUrl, 'https://mu.test/cat.jpg');
    expect(result.recommended.last.fromCategory, isTrue);

    expect(
      result.related.map((e) => e.title),
      ['Solo Leveling: Ragnarok', 'Solo Leveling Side Stories'],
    );
    expect(
      result.related.map((e) => e.relationLabel),
      ['Sequel', 'Side story'],
    );
  });

  test('handles HTTP 429 cooldown and timeout errors', () async {
    final slept = <Duration>[];
    var now = DateTime(2026, 1, 1);
    final rateLimited = MockClient(
      (_) async => http.Response('slow down', 429, headers: {'retry-after': '5'}),
    );
    final client429 = MangaUpdatesApiClient(
      client: rateLimited,
      now: () => now,
      sleep: (d) async {
        slept.add(d);
        now = now.add(d);
      },
      minInterval: Duration.zero,
    );
    await expectLater(
      client429.fetchSuggestions(1),
      throwsA(isA<MangaUpdatesRateLimitException>()),
    );
    // Second request observes the 5s cooldown recorded by the preceding 429.
    await expectLater(
      client429.fetchSuggestions(1),
      throwsA(isA<MangaUpdatesRateLimitException>()),
    );
    expect(slept, contains(const Duration(seconds: 5)));

    final hanging = MockClient((_) async {
      await Completer<void>().future;
      return http.Response('{}', 200);
    });
    final clientTimeout = MangaUpdatesApiClient(
      client: hanging,
      minInterval: Duration.zero,
      requestTimeout: const Duration(milliseconds: 20),
    );
    await expectLater(
      clientTimeout.fetchSuggestions(1),
      throwsA(isA<MangaUpdatesApiException>()),
    );
  });
}
