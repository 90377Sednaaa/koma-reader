import 'package:flutter_test/flutter_test.dart';
import 'package:koma/tracker/anilist/anilist_oauth.dart';

void main() {
  group('buildAuthorizeUrl', () {
    test('uses zero-secret Implicit Grant without redirect_uri or secret', () {
      final url = buildAuthorizeUrl(clientId: '12345');
      expect(
        url.toString(),
        'https://anilist.co/api/v2/oauth/authorize?client_id=12345&response_type=token',
      );
      expect(url.queryParameters['response_type'], 'token');
      expect(url.queryParameters.containsKey('redirect_uri'), isFalse);
      expect(url.queryParameters.containsKey('client_secret'), isFalse);
    });
  });

  group('isAniListHost', () {
    test('accepts HTTPS AniList pages', () {
      expect(
        isAniListHost(Uri.parse('https://anilist.co/api/v2/oauth/authorize')),
        isTrue,
      );
    });

    test('rejects cleartext, lookalike and subdomain hosts', () {
      expect(isAniListHost(Uri.parse('http://anilist.co/login')), isFalse);
      expect(
        isAniListHost(Uri.parse('https://anilist.co.evil.com/login')),
        isFalse,
      );
      expect(
        isAniListHost(Uri.parse('https://evil.anilist.co/login')),
        isFalse,
      );
      expect(
        isAniListHost(Uri.parse('https://example.com/anilist.co')),
        isFalse,
      );
    });
  });

  group('extractAccessToken', () {
    test('reads access_token from URL fragment', () {
      expect(
        extractAccessToken(
          'koma://anilist#access_token=TOK123&token_type=Bearer&expires_in=31536000',
        ),
        'TOK123',
      );
    });

    test('reads access_token from query fallback and bare fragment', () {
      expect(
        extractAccessToken('koma://anilist?access_token=QTOK456'),
        'QTOK456',
      );
      expect(
        extractAccessToken('access_token=BARE789&token_type=Bearer'),
        'BARE789',
      );
    });

    test('returns null without access_token', () {
      expect(extractAccessToken('koma://anilist?state=xyz'), isNull);
      expect(extractAccessToken('koma://anilist#error=access_denied'), isNull);
      expect(extractAccessToken(''), isNull);
    });
  });

  group('extractAuthorizationCode (legacy)', () {
    test('reads the code from a full redirect URL query or bare string', () {
      expect(
        extractAuthorizationCode('koma://anilist?code=ABC123&state=xyz'),
        'ABC123',
      );
      expect(extractAuthorizationCode('code=XYZ789'), 'XYZ789');
      expect(extractAuthorizationCode('koma://anilist?state=xyz'), isNull);
    });
  });

  test('host guards allow anilist pages and flag the redirect', () {
    expect(isAniListHost(Uri.parse('https://anilist.co/login')), isTrue);
    expect(isAniListHost(Uri.parse('https://evil.example.com')), isFalse);
    expect(isOAuthRedirect(Uri.parse('koma://anilist#access_token=x')), isTrue);
    expect(isOAuthRedirect(Uri.parse('koma://other#access_token=x')), isFalse);
  });

  test('public client ID defaults to Koma app ID and legacy secret defaults to empty', () {
    expect(anilistClientId, '58854');
    expect(isAniListConfigured, isTrue);
    expect(isAniListSecretConfigured, isFalse);
    expect(anilistClientSecret, isEmpty);
  });
}
