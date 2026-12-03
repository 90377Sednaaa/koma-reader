/// Helpers bridging Koma's source ids (`local` and `mihon_<id>`) to the
/// `.tachibk` backup format.
library;

/// AniList's sync id in Mihon's TrackerManager (MAL=1, AniList=2, Kitsu=3).
const int kAniListSyncId = 2;

/// Local source id in Mihon `.tachibk` backups.
const int kLocalMihonSourceId = 0;

/// Generates the deterministic bookmark key prefix for a community Mihon
/// extension source id (`'123456'` -> `'mhn...'`), matching [MihonSourceAdapter].
String mihonKeyPrefixForSourceId(String numericSourceId) {
  try {
    final big = BigInt.parse(numericSourceId);
    return 'mhn${big.toRadixString(36)}';
  } catch (_) {
    return 'mhn${numericSourceId.hashCode.abs().toRadixString(36)}';
  }
}

int? mihonIdForSource(String sourceId) {
  if (sourceId == 'local') return kLocalMihonSourceId;
  if (sourceId.startsWith('mihon_')) {
    return int.tryParse(sourceId.substring(6));
  }
  return null;
}

String? sourceIdForMihonId(int id, {Set<String>? installedSourceIds}) {
  if (id == kLocalMihonSourceId) return 'local';
  if (installedSourceIds != null) {
    final candidate = 'mihon_$id';
    if (installedSourceIds.contains(candidate)) return candidate;
  }
  return null;
}

String keyPrefixForSource(String sourceId) {
  if (sourceId == 'local') return 'loc';
  if (sourceId.startsWith('mihon_') && sourceId.length > 6) {
    return mihonKeyPrefixForSourceId(sourceId.substring(6));
  }
  return '';
}

String sourceDisplayName(String sourceId) {
  if (sourceId == 'local') return 'Local';
  return sourceId;
}

String? sourceKeyFromMihonUrl(String sourceId, String url) {
  if (sourceId == 'local' || sourceId.startsWith('mihon_')) {
    return url.isEmpty ? null : url;
  }
  return url.isEmpty ? null : url;
}

String mihonUrlFor(String sourceId, String key, String title) {
  if (sourceId == 'local' || sourceId.startsWith('mihon_')) return key;
  return '/$key';
}

String chapterIdFromMihon(String sourceId, String chapterUrl) => chapterUrl;

String mihonChapterUrlFor(String sourceId, String chapterId) => chapterId;

String? readerModeNameForViewer(int viewer) {
  switch (viewer) {
    case 1:
      return 'ltr';
    case 2:
      return 'rtl';
    case 3:
    case 4:
    case 5:
      return 'vertical';
  }
  return null;
}

int viewerForReaderModeName(String name) {
  switch (name) {
    case 'ltr':
      return 1;
    case 'rtl':
      return 2;
    case 'vertical':
      return 4; // vertical -> webtoon semantics
  }
  // No per-series override. 0 is Mihon's "unspecified" and lets the
  // receiving app keep ITS OWN default.
  return 0;
}
