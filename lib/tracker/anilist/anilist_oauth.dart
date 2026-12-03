/// Authorization-code grant OAuth plumbing for AniList.
///
/// Flow: open [buildAuthorizeUrl] -> user logs in -> AniList redirects to
/// `koma://anilist?code=...` -> the app exchanges code + client secret for
/// an access token (POST [anilistTokenEndpoint], see AniListApiClient).
///
/// Why not implicit grant (`response_type=token`): AniList rejects it for
/// confidential clients (every client that has a secret) with
/// `unsupported_grant_type` - league/oauth2-server only serves implicit
/// when the server enables it, and AniList does not.
///
/// Secret handling: the secret authenticates the CLIENT during the token
/// exchange, never a user. It is injected at build time via
/// `--dart-define-from-file` and never committed to the repository.
library;

/// AniList OAuth client identifier, injected at build time via `--dart-define`.
const String anilistClientId =
    String.fromEnvironment('ANILIST_CLIENT_ID');

const String anilistRedirectUri = 'koma://anilist';

/// Injected at build time from an untracked dart-define file or CI secrets.
/// Empty string when the developer has not configured it.
const String anilistClientSecret =
    String.fromEnvironment('ANILIST_CLIENT_SECRET');

bool get isAniListSecretConfigured =>
    anilistClientId.isNotEmpty && anilistClientSecret.isNotEmpty;

const String _authorizeBase = 'https://anilist.co/api/v2/oauth/authorize';

const String anilistTokenEndpoint =
    'https://anilist.co/api/v2/oauth/token';

/// Authorization-CODE authorize URL.
///
/// The redirect_uri is interpolated RAW (colon/slash are legal query
/// characters and must reach AniList unencoded - Dart's
/// `Uri.replace(queryParameters:)` percent-encodes them and AniList
/// compares redirects without decoding).
Uri buildAuthorizeUrl() => Uri.parse(
      '$_authorizeBase'
      '?client_id=$anilistClientId'
      '&redirect_uri=$anilistRedirectUri'
      '&response_type=code',
    );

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
/// would otherwise be followed in cleartext, exposing the OAuth code.
bool isAniListHost(Uri url) => url.scheme == 'https' && url.host == 'anilist.co';

/// Whether [url] is this app's OAuth redirect target.
bool isOAuthRedirect(Uri url) =>
    url.scheme == 'koma' && url.host == 'anilist';
