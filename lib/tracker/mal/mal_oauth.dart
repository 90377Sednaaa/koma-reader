/// Zero-secret OAuth2 PKCE plumbing for MyAnimeList.
///
/// MyAnimeList requires `code_challenge_method=plain` where `code_challenge`
/// equals the cryptographically random `code_verifier`. No client secret is
/// needed for public mobile apps — only the public `MAL_CLIENT_ID`.
library;

import 'dart:math';

/// Public MyAnimeList OAuth client identifier (overridable at build time via
/// `--dart-define=MAL_CLIENT_ID=...`; not a secret).
const String malClientId = String.fromEnvironment(
  'MAL_CLIENT_ID',
  defaultValue: '5f263c8457c7e7fbb12fc1eab878b59f',
);

const String malRedirectUri = 'koma://mal';

const String _malAuthorizeBase = 'https://myanimelist.net/v1/oauth2/authorize';

const String malTokenEndpoint = 'https://myanimelist.net/v1/oauth2/token';

/// True when the public MyAnimeList client ID is configured.
bool get isMalConfigured => malClientId.isNotEmpty;

const String _verifierChars =
    'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._~-';

/// Generates a 64-character URL-safe PKCE code verifier.
String generateMalPkceVerifier([Random? rng]) {
  final random = rng ?? Random.secure();
  return List.generate(
    64,
    (_) => _verifierChars[random.nextInt(_verifierChars.length)],
  ).join();
}

/// Builds the zero-secret MyAnimeList PKCE authorize URL (`plain` method).
///
/// `redirect_uri` is interpolated raw so custom scheme characters stay intact.
Uri buildMalAuthorizeUrl({
  required String codeVerifier,
  String? clientId,
}) =>
    Uri.parse(
      '$_malAuthorizeBase'
      '?response_type=code'
      '&client_id=${clientId ?? malClientId}'
      '&code_challenge=${Uri.encodeQueryComponent(codeVerifier)}'
      '&code_challenge_method=plain'
      '&redirect_uri=$malRedirectUri',
    );

/// Extracts the authorization code from a redirect URL (`koma://mal?code=...`)
/// or bare query string.
String? extractMalAuthorizationCode(String urlOrQuery) {
  final raw = urlOrQuery.trim();
  if (raw.isEmpty) return null;
  final code = raw.contains('?')
      ? Uri.parse(raw).queryParameters['code']
      : Uri(query: raw).queryParameters['code'];
  if (code == null || code.isEmpty) return null;
  return code;
}

/// Only HTTPS MyAnimeList authentication pages may load inside the login WebView.
bool isMalAuthHost(Uri url) =>
    url.scheme == 'https' &&
    (url.host == 'myanimelist.net' || url.host == 'accounts.myanimelist.net');

/// Whether [url] is this app's MyAnimeList OAuth redirect target.
bool isMalOAuthRedirect(Uri url) => url.scheme == 'koma' && url.host == 'mal';
