import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:koma/tracker/mangaupdates/mangaupdates_tracker_api.dart';
import 'package:koma/tracker/tracker_status.dart';

void main() {
  test('MangaUpdatesTrackerApiClient logs in with PUT, sends User-Agent, upserts entry + rating, and throws on 401', () async {
    final calls = <String>[];
    String? userAgent;
    String? ratingBody;
    final mock = MockClient((request) async {
      userAgent = request.headers['User-Agent'];
      calls.add('${request.method} ${request.url.path}');
      if (request.url.path == '/v1/account/login' && request.method == 'PUT') {
        return http.Response(
          jsonEncode({
            'context': {'session_token': 'mu_tok', 'uid': 77},
          }),
          200,
        );
      }
      if (request.url.path == '/v1/account/profile') {
        return http.Response(
          jsonEncode({'user_id': 77, 'username': 'MuReader'}),
          200,
        );
      }
      if (request.url.path == '/v1/series/search') {
        return http.Response(
          jsonEncode({
            'results': [
              {
                'hit_title': 'Novel',
                'record': {'series_id': 1, 'title': 'Novel', 'type': 'Novel'},
              },
              {
                'hit_title': 'Solo Leveling',
                'record': {
                  'series_id': 50741911589,
                  'title': 'Solo Leveling',
                  'type': 'Manhwa',
                },
              },
            ],
          }),
          200,
        );
      }
      if (request.url.path == '/v1/lists/series' ||
          request.url.path == '/v1/lists/series/update') {
        return http.Response('{}', 200);
      }
      if (request.url.path == '/v1/series/50741911589/rating') {
        ratingBody = request.body;
        return http.Response('{}', 200);
      }
      return http.Response('unauthorized', 401);
    });

    final client = MangaUpdatesTrackerApiClient(client: mock);
    final session = await client.login(username: 'MuReader', password: 'pw');
    expect(session.sessionToken, 'mu_tok');
    expect(session.uid, 77);
    expect(userAgent, contains('KomaMangaReader'));

    final profile = await client.fetchProfile(session.sessionToken);
    expect(profile.username, 'MuReader');

    final hits = await client.searchManga(query: 'Solo Leveling');
    expect(hits, hasLength(1));
    expect(hits.single.remoteId, 50741911589);

    await client.upsertSeriesListEntry(
      sessionToken: session.sessionToken,
      seriesId: 50741911589,
      existsOnList: false,
      status: TrackerStatus.completed,
      progress: 200,
      score100: 95,
    );
    expect(calls, contains('POST /v1/lists/series'));
    expect(calls, contains('PUT /v1/series/50741911589/rating'));
    expect(jsonDecode(ratingBody!)['rating'], 9.5);

    await client.upsertSeriesListEntry(
      sessionToken: session.sessionToken,
      seriesId: 50741911589,
      existsOnList: true,
      status: TrackerStatus.reading,
      progress: 50,
    );
    expect(calls, contains('POST /v1/lists/series/update'));

    await client.upsertSeriesListEntry(
      sessionToken: session.sessionToken,
      seriesId: 50741911589,
      existsOnList: true,
      status: TrackerStatus.reading,
      progress: 50,
      score100: 0,
    );
    expect(calls, contains('DELETE /v1/series/50741911589/rating'));

    await expectLater(
      client.fetchSeriesListEntry(sessionToken: 'bad', seriesId: 123),
      throwsA(isA<MangaUpdatesTrackerAuthException>()),
    );
  });
}
