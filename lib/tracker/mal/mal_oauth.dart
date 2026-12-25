/// Zero-secret OAuth2 PKCE plumbing for MyAnimeList.
///
/// MyAnimeList requires `code_challenge_method=plain` where `code_challenge`
/// equals the cryptographically random `code_verifier`. No client secret is
/// needed for public mobile apps — only the public `MAL_CLIENT_ID`.
library;

import 'dart:math';

import 'package:shared_preferences/shared_preferences.dart';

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

const Set<String> _malExternalSsoHosts = <String>{
  'accounts.google.com',
  'appleid.apple.com',
  'facebook.com',
  'www.facebook.com',
  'm.facebook.com',
  'twitter.com',
  'api.twitter.com',
  'x.com',
  'api.x.com',
  'discord.com',
};

/// Whether [url] initiates or continues a third-party social login (Google,
/// Apple, Facebook, X/Twitter, Discord) on MyAnimeList.
///
/// Google blocks OAuth inside embedded Android WebViews (`403
/// disallowed_useragent`), so these flows hand off to Chrome Custom Tabs / the
/// system browser and return via the `koma://mal` deep link.
bool isMalExternalSsoUrl(Uri url) {
  if (url.scheme != 'https') return false;
  final host = url.host.toLowerCase();
  if (_malExternalSsoHosts.contains(host)) return true;
  if (isMalAuthHost(url) && url.path.toLowerCase().startsWith('/sns/')) {
    return true;
  }
  return false;
}

/// Whether [url] is this app's MyAnimeList OAuth redirect target.
bool isMalOAuthRedirect(Uri url) => url.scheme == 'koma' && url.host == 'mal';

const String malPkceVerifierPrefKey = 'mal_pkce_verifier';
const String malPkceCreatedMsPrefKey = 'mal_pkce_created_ms';
const Duration malPkceTtl = Duration(minutes: 15);

/// Persists the active PKCE `code_verifier` so process death during browser
/// authorization does not invalidate the returning OAuth callback.
Future<void> savePendingMalPkceVerifier(
  String verifier, {
  SharedPreferences? prefs,
  DateTime? now,
}) async {
  final store = prefs ?? await SharedPreferences.getInstance();
  final ts = (now ?? DateTime.now()).millisecondsSinceEpoch;
  await store.setString(malPkceVerifierPrefKey, verifier);
  await store.setInt(malPkceCreatedMsPrefKey, ts);
}

/// Returns a non-expired persisted PKCE `code_verifier`, or null (clearing any
/// expired residue).
Future<String?> loadPendingMalPkceVerifier({
  SharedPreferences? prefs,
  DateTime? now,
}) async {
  final store = prefs ?? await SharedPreferences.getInstance();
  final verifier = store.getString(malPkceVerifierPrefKey);
  final createdMs = store.getInt(malPkceCreatedMsPrefKey);
  if (verifier == null || verifier.isEmpty || createdMs == null) {
    return null;
  }
  final age = (now ?? DateTime.now()).difference(
    DateTime.fromMillisecondsSinceEpoch(createdMs),
  );
  if (age.isNegative || age > malPkceTtl) {
    await clearPendingMalPkceVerifier(prefs: store);
    return null;
  }
  return verifier;
}

Future<void> clearPendingMalPkceVerifier({SharedPreferences? prefs}) async {
  final store = prefs ?? await SharedPreferences.getInstance();
  await store.remove(malPkceVerifierPrefKey);
  await store.remove(malPkceCreatedMsPrefKey);
}
