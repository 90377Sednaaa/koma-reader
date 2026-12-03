// Pure helpers for the `cf_clearance` cookie.
//
// The native solver owns the cookie jar; these functions only read values out
// of a `Cookie` header string and decide whether a visible-WebView visit
// actually minted a NEW clearance. Keeping the parsing here (instead of in a
// screen) makes the "did the challenge pass?" rule testable without a WebView.

const String cfClearanceCookieName = 'cf_clearance';

/// Returns the `cf_clearance` value in [cookieHeader], or null.
///
/// The header is a `name=value; name=value` string as returned by
/// `CookieManager.getCookie`. Names are matched case-insensitively and values
/// are returned verbatim: Cloudflare's value is opaque and case-sensitive.
String? clearanceFromCookieHeader(String? cookieHeader) {
  if (cookieHeader == null || cookieHeader.isEmpty) return null;
  for (final part in cookieHeader.split(';')) {
    final trimmed = part.trim();
    if (trimmed.isEmpty) continue;
    final eq = trimmed.indexOf('=');
    if (eq <= 0) continue;
    final name = trimmed.substring(0, eq).trim();
    if (name.toLowerCase() != cfClearanceCookieName) continue;
    final value = trimmed.substring(eq + 1).trim();
    if (value.isNotEmpty) return value;
  }
  return null;
}

/// True when [current] is a NEW, usable clearance compared to [previous].
///
/// A challenge response proves the previous cookie was rejected, so only a
/// value that CHANGED counts as a solve. Accepting "some cookie exists" was
/// what made an expired clearance a permanent failure.
bool isFreshClearance(String? previous, String? current) {
  if (current == null || current.isEmpty) return false;
  return current != previous;
}
