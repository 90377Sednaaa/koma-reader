import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:koma/tracker/kitsu/kitsu_tracker_api.dart';
import 'package:koma/tracker/tracker_status.dart';

void main() {
  test('KitsuTrackerApiClient logs in via password grant, creates/updates library entry, and handles 401', () async {
    final calls = <String>[];
    String? lastUpsertBody;
    final mock = MockClient((request) async {
      calls.add('${request.method} ${request.url.path}');
      if (request.url.path == '/api/oauth/token') {
        return http.Response(
          jsonEncode({
            'access_token': 'kitsu_acc',
            'refresh_token': 'kitsu_ref',
            'expires_in': 2592000,
          }),
          200,
        );
      }
      if (request.url.path == '/api/edge/users') {
        return http.Response(
          jsonEncode({
            'data': [
              {
                'id': '999',
                'attributes': {
                  'name': 'KitsuReader',
                  'avatar': {'medium': 'https://img.test/k.png'},
                },
              },
            ],
          }),
          200,
        );
      }
      if (request.url.path == '/api/edge/manga') {
        return http.Response(
          jsonEncode({
            'data': [
              {
                'id': '10',
                'attributes': {
                  'canonicalTitle': 'A Novel',
                  'subtype': 'novel',
                },
              },
              {
                'id': '40870',
                'attributes': {
                  'canonicalTitle': 'Solo Leveling',
                  'subtype': 'manhwa',
                  'chapterCount': 200,
                  'posterImage': {'large': 'https://img.test/sl.jpg'},
                },
              },
            ],
          }),
          200,
        );
      }
      if (request.url.path == '/api/edge/library-entries' &&
          request.method == 'POST') {
        lastUpsertBody = request.body;
        return http.Response(jsonEncode({'data': {'id': 'le_1'}}), 201);
      }
      if (request.url.path == '/api/edge/library-entries/le_1' &&
          request.method == 'PATCH') {
        lastUpsertBody = request.body;
        return http.Response(jsonEncode({'data': {'id': 'le_1'}}), 200);
      }
      return http.Response('unauthorized', 401);
    });

    final client = KitsuTrackerApiClient(client: mock);
    final tokens = await client.login(username: 'u@example.com', password: 'pw');
    expect(tokens.accessToken, 'kitsu_acc');
    expect(tokens.refreshToken, 'kitsu_ref');

    final viewer = await client.fetchViewer(tokens.accessToken);
    expect(viewer.id, '999');
    expect(viewer.username, 'KitsuReader');

    final hits = await client.searchManga(query: 'Solo Leveling');
    expect(hits, hasLength(1));
    expect(hits.single.remoteId, 40870);

    final entryId = await client.upsertLibraryEntry(
      accessToken: tokens.accessToken,
      userId: '999',
      mangaId: 40870,
      status: TrackerStatus.reading,
      progress: 14,
      score100: 85,
    );
    expect(entryId, 'le_1');
    final created = jsonDecode(lastUpsertBody!) as Map<String, dynamic>;
    expect(created['data']['attributes']['status'], 'current');
    expect(created['data']['attributes']['progress'], 14);
    expect(created['data']['attributes']['ratingTwenty'], 17);

    await client.upsertLibraryEntry(
      accessToken: tokens.accessToken,
      userId: '999',
      mangaId: 40870,
      entryId: 'le_1',
      progress: 15,
    );
    expect(calls, contains('PATCH /api/edge/library-entries/le_1'));

    await expectLater(
      client.fetchLibraryEntry(
        accessToken: 'bad',
        userId: '999',
        mangaId: 40870,
      ),
      throwsA(isA<KitsuTrackerAuthException>()),
    );
  });
}
