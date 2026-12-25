/// Normalizes a repository URL to its canonical form, or null when it is not
/// a usable repository address.
///
/// One definition shared by the manual entry field in `ExtensionsScreen` and
/// the `tachiyomi://add-repo` deep link, so the two entry points accept
/// exactly the same set of URLs. Validating in only one of them is how a
/// paste-friendly path ends up stricter than the typed one.
///
/// Scheme and host are canonicalized to lowercase (preserving path/query case),
/// and trailing path slashes are dropped so `.../index.pb` and `.../index.pb/`
/// are one repository rather than two rows that both try to load.
String? normalizeRepoUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.contains(RegExp(r'\s'))) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return null;
  // Deep links and pasted text both routinely carry a `javascript:` or
  // `intent:` payload; only a real web address can be fetched.
  if (uri.scheme != 'http' && uri.scheme != 'https') return null;
  if (uri.host.isEmpty) return null;
  final host = uri.host.toLowerCase();
  if (host == 'github.com' || host == 'www.github.com') {
    final seg = uri.pathSegments;
    if (seg.length >= 4 && seg[2] == 'raw') {
      final rawPath = [seg[0], seg[1], ...seg.sublist(3)].join('/');
      var cleaned = rawPath;
      while (cleaned.endsWith('/')) {
        cleaned = cleaned.substring(0, cleaned.length - 1);
      }
      return 'https://raw.githubusercontent.com/$cleaned';
    }
  }
  var path = uri.path;
  while (path.endsWith('/')) {
    path = path.substring(0, path.length - 1);
  }
  return uri.replace(path: path).toString();
}

/// Whether [url] points at a named index file rather than a directory.
///
/// Advisory only. `MihonRepoClient` tries `index.pb`, then `index.min.json`,
/// then `index.json` for a bare directory URL, so a repository without a
/// recognised extension is still valid - callers may warn, never reject.
///
/// `.pb` matters here: gzipped protobuf is the primary Mihon v2 format and
/// the one the app's own hint text suggests, so treating `.json` as the only
/// "right" answer would flag the recommended format as suspicious.
bool looksLikeRepoIndex(String url) {
  final path = Uri.tryParse(url)?.path.toLowerCase() ?? '';
  return path.endsWith('.pb') || path.endsWith('.json');
}
