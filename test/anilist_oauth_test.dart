import 'package:koma/tracker/anilist/anilist_oauth.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('buildAuthorizeUrl', () {
    test('uses the authorization-CODE grant with registered constants', () {
      final url = buildAuthorizeUrl();
      expect(url.toString(),
          startsWith('https://anilist.co/api/v2/oauth/authorize'));
      expect(url.queryParameters['client_id'], anilistClientId);
      expect(url.queryParameters['redirect_uri'], anilistRedirectUri);
      // AniList rejects implicit grants (response_type=token) for
      // confidential clients with unsupported_grant_type.
      expect(url.queryParameters['response_type'], 'code');
    });

    test('sends the redirect_uri RAW on the wire (AniList compares '
        'redirects without decoding)', () {
      final wire = buildAuthorizeUrl().toString();
      expect(wire, contains('redirect_uri=koma://anilist'));
      expect(wire, isNot(contains('%3A')));
      expect(wire, isNot(contains('%2F')));
    });
  });

  group('isAniListHost', () {
    test('accepts HTTPS AniList pages', () {
      expect(isAniListHost(Uri.parse('https://anilist.co/api/v2/oauth/authorize')),
          isTrue);
    });

    test('rejects cleartext, lookalike and subdomain hosts', () {
      expect(isAniListHost(Uri.parse('http://anilist.co/login')), isFalse);
      expect(isAniListHost(Uri.parse('https://anilist.co.evil.com/login')),
          isFalse);
      expect(isAniListHost(Uri.parse('https://evil.anilist.co/login')), isFalse);
      expect(isAniListHost(Uri.parse('https://example.com/anilist.co')), isFalse);
    });
  });

  group('extractAuthorizationCode', () {
    test('reads the code from a full redirect URL query', () {
      expect(
        extractAuthorizationCode(
            'koma://anilist?code=ABC123&state=xyz'),
        'ABC123',
      );
    });

    test('reads a bare query string', () {
      expect(extractAuthorizationCode('code=XYZ789'), 'XYZ789');
    });

    test('returns null without a code parameter', () {
      expect(extractAuthorizationCode('koma://anilist?state=xyz'), isNull);
      expect(extractAuthorizationCode('koma://anilist'), isNull);
      expect(extractAuthorizationCode('koma://anilist#error=access_denied'),
          isNull);
    });
  });

  test('host guards allow anilist pages and flag the redirect', () {
    expect(isAniListHost(Uri.parse('https://anilist.co/login')), isTrue);
    expect(isAniListHost(Uri.parse('https://evil.example.com')), isFalse);
    expect(isOAuthRedirect(Uri.parse('koma://anilist?code=x')), isTrue);
    expect(isOAuthRedirect(Uri.parse('koma://other?code=x')), isFalse);
  });

  test('secret is injected from the environment (empty in tests)', () {
    // The dart-define is absent under `flutter test`, so the app can
    // detect an unconfigured build instead of failing exchanges.
    expect(isAniListSecretConfigured, isFalse);
    expect(anilistClientSecret, isEmpty);
  });
}
