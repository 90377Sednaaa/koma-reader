/// Zero-secret Implicit Grant OAuth plumbing for AniList.
///
/// Flow: open [buildAuthorizeUrl] -> user logs in -> AniList redirects to the
/// app's registered redirect URI with `#access_token=...` in the fragment ->
/// the WebView captures the bearer token directly without any client secret.
///
/// Legacy authorization-code helpers ([anilistClientSecret],
/// [isAniListSecretConfigured], [extractAuthorizationCode]) are preserved for
/// backwards compatibility when a confidential client secret is supplied.
library;

/// AniList public OAuth client identifier (overridable at build time via
/// `--dart-define=ANILIST_CLIENT_ID=...`).
const String anilistClientId = String.fromEnvironment(
  'ANILIST_CLIENT_ID',
  defaultValue: '58854',
);

const String anilistRedirectUri = 'koma://anilist';

/// Optional confidential client secret (not required for Implicit Grant).
const String anilistClientSecret =
    String.fromEnvironment('ANILIST_CLIENT_SECRET');

/// True when the public AniList client ID is configured (no secret required).
bool get isAniListConfigured => anilistClientId.isNotEmpty;

/// True when both client ID and legacy client secret are configured.
bool get isAniListSecretConfigured =>
    anilistClientId.isNotEmpty && anilistClientSecret.isNotEmpty;

const String _authorizeBase = 'https://anilist.co/api/v2/oauth/authorize';

const String anilistTokenEndpoint =
    'https://anilist.co/api/v2/oauth/token';

/// Zero-secret Implicit Grant authorize URL.
///
/// AniList's implicit grant omits `redirect_uri` and `client_secret` and
/// returns `#access_token=...` directly on the client's registered redirect.
Uri buildAuthorizeUrl({String? clientId}) => Uri.parse(
      '$_authorizeBase'
      '?client_id=${clientId ?? anilistClientId}'
      '&response_type=token',
    );

/// Extracts the implicit-grant `access_token` from the redirect fragment
/// (`koma://anilist#access_token=...&token_type=Bearer`), query fallback
/// (`?access_token=...`), or a bare fragment string.
String? extractAccessToken(String urlOrFragment) {
  final raw = urlOrFragment.trim();
  if (raw.isEmpty) return null;
  if (raw.contains('#')) {
    final fragment = raw.substring(raw.indexOf('#') + 1);
    final fromFragment = Uri(query: fragment).queryParameters['access_token'];
    if (fromFragment != null && fromFragment.isNotEmpty) return fromFragment;
  }
  if (raw.contains('?')) {
    final fromQuery = Uri.parse(raw).queryParameters['access_token'];
    if (fromQuery != null && fromQuery.isNotEmpty) return fromQuery;
  }
  final bare = Uri(query: raw).queryParameters['access_token'];
  if (bare != null && bare.isNotEmpty) return bare;
  return null;
}

/// Extracts the authorization code from the redirect target. Accepts a full
/// URL (`koma://anilist?code=...`) or a bare `code=...` query string.
/// Returns null when no code parameter is present.
String? extractAuthorizationCode(String urlOrQuery) {
  final code = urlOrQuery.contains('?')
      ? Uri.parse(urlOrQuery).queryParameters['code']
      : Uri(query: urlOrQuery).queryParameters['code'];
  if (code == null || code.isEmpty) return null;
  return code;
}

/// Only HTTPS AniList pages may load in the login WebView.
///
/// The scheme check matters: an `http://anilist.co` link inside the page
/// would otherwise be followed in cleartext, exposing the OAuth token.
bool isAniListHost(Uri url) => url.scheme == 'https' && url.host == 'anilist.co';

/// Whether [url] is this app's OAuth redirect target.
bool isOAuthRedirect(Uri url) =>
    url.scheme == 'koma' && url.host == 'anilist';
