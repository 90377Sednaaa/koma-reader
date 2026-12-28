import 'dart:convert';
import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:koma/screens/integrations/mal_login_webview.dart';
import 'package:koma/tracker/mal/mal_oauth.dart';
import 'package:koma/tracker/mal/mal_tracker_api.dart';
import 'package:koma/tracker/tracker_status.dart';

void main() {
  test('MAL PKCE OAuth uses plain challenge, raw redirect URI, and no secret', () {
    final verifier = generateMalPkceVerifier(Random(42));
    expect(verifier.length, 64);
    expect(RegExp(r'^[A-Za-z0-9._~-]+$').hasMatch(verifier), isTrue);

    final url = buildMalAuthorizeUrl(
      codeVerifier: verifier,
      clientId: 'mal-pub-id',
    );
    expect(url.queryParameters['response_type'], 'code');
    expect(url.queryParameters['client_id'], 'mal-pub-id');
    expect(url.queryParameters['code_challenge'], verifier);
    expect(url.queryParameters['code_challenge_method'], 'plain');
    expect(url.queryParameters.containsKey('client_secret'), isFalse);
    expect(url.toString(), contains('redirect_uri=koma://mal'));

    expect(
      extractMalAuthorizationCode('koma://mal?code=abc123'),
      'abc123',
    );
    expect(isMalAuthHost(Uri.parse('https://myanimelist.net/v1/oauth2/authorize')), isTrue);
    expect(isMalAuthHost(Uri.parse('http://myanimelist.net/login')), isFalse);
    expect(isMalOAuthRedirect(Uri.parse('koma://mal?code=x')), isTrue);
    expect(isMalOAuthRedirect(Uri.parse('koma://anilist?code=x')), isFalse);
    expect(malClientId, '5f263c8457c7e7fbb12fc1eab878b59f');
    expect(isMalConfigured, isTrue);
  });

  test('MAL login navigation routes Google/social SSO to browser and blocks untrusted hosts', () {
    expect(
      decideMalLoginNavigation(Uri.parse('https://myanimelist.net/v1/oauth2/authorize?client_id=x')),
      MalLoginRedirectDecision.allow,
    );
    expect(
      decideMalLoginNavigation(Uri.parse('https://myanimelist.net/login.php')),
      MalLoginRedirectDecision.allow,
    );
    expect(
      decideMalLoginNavigation(Uri.parse('https://myanimelist.net/sns/login/google')),
      MalLoginRedirectDecision.openInBrowser,
    );
    expect(
      decideMalLoginNavigation(Uri.parse('https://accounts.google.com/o/oauth2/v2/auth?client_id=1')),
      MalLoginRedirectDecision.openInBrowser,
    );
    expect(
      decideMalLoginNavigation(Uri.parse('https://appleid.apple.com/auth/authorize')),
      MalLoginRedirectDecision.openInBrowser,
    );
    expect(
      decideMalLoginNavigation(Uri.parse('http://accounts.google.com/o/oauth2/v2/auth')),
      MalLoginRedirectDecision.block,
    );
    expect(
      decideMalLoginNavigation(Uri.parse('https://evil.example/phish')),
      MalLoginRedirectDecision.block,
    );
    expect(
      decideMalLoginNavigation(Uri.parse('koma://mal?code=abc123')),
      MalLoginRedirectDecision.complete,
    );
  });

  test('MalTrackerApiClient exchanges PKCE code without secret, searches manga, updates status, and throws on 401', () async {
    String? lastTokenBody;
    String? lastPatchBody;
    final mock = MockClient((request) async {
      if (request.url.path.endsWith('/oauth2/token')) {
        lastTokenBody = request.body;
        return http.Response(
          jsonEncode({
            'access_token': 'mal_access',
            'refresh_token': 'mal_refresh',
            'expires_in': 2678400,
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/users/@me')) {
        return http.Response(
          jsonEncode({
            'id': 55,
            'name': 'MalUser',
            'picture': 'https://img.test/mal.png',
          }),
          200,
        );
      }
      if (request.url.path == '/v2/manga') {
        return http.Response(
          jsonEncode({
            'data': [
              {
                'node': {
                  'id': 1,
                  'title': 'Some Novel',
                  'media_type': 'light_novel',
                },
              },
              {
                'node': {
                  'id': 121496,
                  'title': 'Solo Leveling',
                  'media_type': 'manhwa',
                  'num_chapters': 200,
                  'main_picture': {'large': 'https://img.test/sl.jpg'},
                },
              },
            ],
          }),
          200,
        );
      }
      if (request.url.path.endsWith('/my_list_status') &&
          request.method == 'PATCH') {
        lastPatchBody = request.body;
        return http.Response('{}', 200);
      }
      return http.Response('unauthorized', 401);
    });

    final client = MalTrackerApiClient(client: mock);
    final bundle = await client.exchangeCode(
      code: 'c1',
      codeVerifier: 'v1',
      clientId: 'pub_id',
    );
    expect(bundle.accessToken, 'mal_access');
    expect(bundle.refreshToken, 'mal_refresh');
    expect(lastTokenBody, contains('code_verifier=v1'));
    expect(lastTokenBody, isNot(contains('client_secret')));

    final viewer = await client.fetchViewer(bundle.accessToken);
    expect(viewer.username, 'MalUser');
    expect(viewer.id, 55);

    final hits = await client.searchManga(
      accessToken: bundle.accessToken,
      query: 'Solo Leveling',
    );
    expect(hits, hasLength(1));
    expect(hits.single.remoteId, 121496);

    await client.updateMangaListStatus(
      accessToken: bundle.accessToken,
      mangaId: 121496,
      status: TrackerStatus.reading,
      numChaptersRead: 12,
      score100: 90,
    );
    expect(lastPatchBody, contains('status=reading'));
    expect(lastPatchBody, contains('num_chapters_read=12'));
    expect(lastPatchBody, contains('score=9'));

    await expectLater(
      client.fetchMangaEntry(accessToken: 'bad', mangaId: 121496),
      throwsA(isA<MalTrackerAuthException>()),
    );
  });

  test('fetchPublicAvatar resolves Jikan v4 user webp/jpg avatar best-effort',
      () async {
    final mock = MockClient((request) async {
      if (request.url.host == 'api.jikan.moe' &&
          request.url.path == '/v4/users/Lelean2004') {
        return http.Response(
          jsonEncode({
            'data': {
              'username': 'Lelean2004',
              'images': {
                'jpg': {'image_url': 'https://cdn.myanimelist.net/u.jpg'},
                'webp': {'image_url': 'https://cdn.myanimelist.net/u.webp'},
              },
            },
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final client = MalTrackerApiClient(client: mock);
    expect(
      await client.fetchPublicAvatar('Lelean2004'),
      'https://cdn.myanimelist.net/u.webp',
    );
    expect(await client.fetchPublicAvatar('MissingUser'), '');
  });

  test('sanitizeSearchQuery caps MAL queries at 64 chars on word boundary', () {
    const longTitle =
        'Reborn as the Seventh Prince so I Can Take My Time Perfecting My Magical Ability';
    final sanitized = MalTrackerApiClient.sanitizeSearchQuery(longTitle);
    expect(sanitized.length, lessThanOrEqualTo(64));
    expect(sanitized, 'Reborn as the Seventh Prince so I Can Take My Time Perfecting My');
  });

  test('searchManga passes nsfw=true and fetchMangaById returns full Romaji + English titles', () async {
    Uri? lastSearchUri;
    final mock = MockClient((request) async {
      if (request.url.path == '/v2/manga') {
        lastSearchUri = request.url;
        return http.Response(jsonEncode({'data': []}), 200);
      }
      if (request.url.path == '/v2/manga/144267') {
        return http.Response(
          jsonEncode({
            'id': 144267,
            'title': 'Kaoru Hana wa Rin to Saku',
            'alternative_titles': {
              'en': 'The Fragrant Flower Blooms with Dignity',
              'ja': '薫る花は凛と咲く',
              'synonyms': ['Kaoru Hana'],
            },
            'main_picture': {'large': 'https://img.test/kaoru.jpg'},
            'num_chapters': 140,
            'media_type': 'manga',
          }),
          200,
          headers: const {'content-type': 'application/json; charset=utf-8'},
        );
      }
      if (request.url.path == '/v2/manga/999') {
        return http.Response(
          jsonEncode({
            'id': 999,
            'title': 'Some Light Novel',
            'media_type': 'light_novel',
          }),
          200,
        );
      }
      return http.Response('', 404);
    });

    final client = MalTrackerApiClient(client: mock);
    await client.searchManga(accessToken: 'tok', query: 'Berserk');
    expect(lastSearchUri?.queryParameters['nsfw'], 'true');

    final fetched = await client.fetchMangaById(
      accessToken: 'tok',
      mangaId: 144267,
    );
    expect(fetched, isNotNull);
    expect(fetched!.title, 'Kaoru Hana wa Rin to Saku');
    expect(
      fetched.altTitles,
      containsAll(['The Fragrant Flower Blooms with Dignity', 'Kaoru Hana']),
    );
    expect(
      await client.fetchMangaById(accessToken: 'tok', mangaId: 999),
      isNull,
    );
  });
}
