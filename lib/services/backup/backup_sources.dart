/// Helpers bridging Koma's source ids (`local` and `mihon_<id>`) to the
/// `.tachibk` backup format.
library;

import '../../models/bookmark.dart';

/// Tracker sync ids in Mihon's TrackerManager (MAL=1, AniList=2, Kitsu=3, MangaUpdates=7).
const int kMalSyncId = 1;
const int kAniListSyncId = 2;
const int kKitsuSyncId = 3;
const int kMangaUpdatesSyncId = 7;

int? mihonSyncIdForTracker(String trackerId) => switch (trackerId) {
      'mal' => kMalSyncId,
      'anilist' => kAniListSyncId,
      'kitsu' => kKitsuSyncId,
      'mangaupdates' => kMangaUpdatesSyncId,
      _ => null,
    };

String? trackerIdForMihonSyncId(int syncId) => switch (syncId) {
      kMalSyncId => 'mal',
      kAniListSyncId => 'anilist',
      kKitsuSyncId => 'kitsu',
      kMangaUpdatesSyncId => 'mangaupdates',
      _ => null,
    };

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

/// Koma source id for a Mihon numeric source id.
///
/// With [allowUninstalled] a source this device cannot run still resolves to
/// its id, so a restored title is kept as a stub instead of being dropped.
/// Callers that must not keep unusable titles (the on-demand matcher) leave it
/// false and get null.
String? sourceIdForMihonId(
  int id, {
  Set<String>? installedSourceIds,
  bool allowUninstalled = false,
}) {
  if (id == kLocalMihonSourceId) return 'local';
  final candidate = 'mihon_$id';
  if (allowUninstalled) return candidate;
  return (installedSourceIds?.contains(candidate) ?? false) ? candidate : null;
}

/// Bookmark key prefix for [sourceId], matching what the source itself
/// reports through `ChapterSource.keyPrefix` - the two MUST agree, because
/// every bookmark the app writes is `Bookmark.keyFor(prefix, sourceKey)`.
///
/// `local:` (not `loc`) is `LocalSource.keyPrefix` verbatim; a different
/// prefix here means a restored local title never matches the row already on
/// disk and gets written a second time.
String keyPrefixForSource(String sourceId) {
  if (sourceId == 'local') return 'local:';
  if (sourceId.startsWith('mihon_') && sourceId.length > 6) {
    return mihonKeyPrefixForSourceId(sourceId.substring(6));
  }
  return '';
}

/// The canonical document key for a title with this source identity.
///
/// Every writer in the app keys a row as `Bookmark.keyFor(prefix, sourceKey)`,
/// so this is the only form that can match across stores. Returns [fallback]
/// when the source cannot be resolved (legacy Jikan `mal<id>`, unknown ids).
///
/// Lives here because the source-id -> prefix bridge does; callers outside the
/// backup pipeline (the tracker) use it to repair their own references.
String canonicalKeyForSource(
  String sourceId,
  String sourceKey, {
  required String fallback,
}) {
  if (sourceId.isEmpty || sourceKey.isEmpty) return fallback;
  final prefix = keyPrefixForSource(sourceId);
  if (prefix.isEmpty) return fallback;
  return Bookmark.keyFor(prefix: prefix, key: sourceKey);
}

/// The pre-canonical key form for this source identity: exactly
/// `'$prefix$sourceKey'`, with `/` and `%` left unescaped.
///
/// Only a key in this precise shape is a migration artifact. Callers repairing
/// stored references must compare against it rather than "is this key not
/// canonical?", because a key that is canonical-but-different (a title moved
/// to another source) is legitimate and must be left alone.
String legacyKeyForSource(String sourceId, String sourceKey) {
  if (sourceKey.isEmpty) return '';
  final prefix = keyPrefixForSource(sourceId);
  if (prefix.isEmpty) return '';
  return '$prefix$sourceKey';
}

/// The canonical document key for [b] - the single form every store agrees on.
///
/// Rows written before the key fix (or by an older Koma) can still carry the
/// raw `'$prefix$sourceKey'` form with `/` and `%` unescaped. Deriving the key
/// from `sourceId` + `sourceKey` folds those into the canonical row so a
/// restore matches instead of appending a duplicate. Rows without a resolvable
/// source (legacy Jikan `mal<id>`, unknown ids) are returned untouched.
String canonicalBookmarkKey(Bookmark b) => canonicalKeyForSource(
      b.sourceId,
      b.sourceKey,
      fallback: b.key,
    );

/// The same document under [key]. Thin alias for [Bookmark.withKey], kept so
/// restore code reads as a re-key rather than a model call.
Bookmark rekeyedBookmark(Bookmark b, String key) => b.withKey(key);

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

// ---------------------------------------------------------------------------
// Legacy pre-extension source identities.
//
// An older Koma stored a title under its own source with a short bookmark-key
// prefix (`wc…`, `md…`, `mk…`, `mkak…`). This build cannot run those sources,
// so such a row is unopenable - and because the same export also wrote the
// title on the Mihon side under the extension id, restoring both halves put
// the same title in the library twice. The table below folds the legacy row
// onto the extension identity.
//
// These are interoperability constants only: no site is named, contacted, or
// scraped, and no url here is ever fetched.
// ---------------------------------------------------------------------------

enum LegacySeriesShape {
  /// `/series/<seriesKey>/<slug>`, the slug derived from the title.
  seriesWithSlug,

  /// `/manga/<seriesKey>`.
  manga,
}

enum LegacyChapterShape {
  /// The extension reports the id the legacy source stored.
  asIs,

  /// The legacy source stored an absolute url; the extension reports a path.
  stripOrigin,

  /// The legacy source stored `<series>/<chapter>`; the extension reports
  /// `/manga/<series>/<chapter>`.
  mangaPrefix,
}

/// One source identity an older backup can still reference.
class LegacySourceIdentity {
  const LegacySourceIdentity({
    required this.keyPrefix,
    required this.mihonId,
    required this.seriesShape,
    required this.chapterShape,
  });

  /// Bookmark-key prefix the older build used.
  final String keyPrefix;

  /// The extension id the same export recorded on the Mihon side.
  final int mihonId;

  final LegacySeriesShape seriesShape;
  final LegacyChapterShape chapterShape;

  /// The Koma source id this build can actually open.
  String get sourceId => 'mihon_$mihonId';

  /// The series url the older export wrote for [seriesKey].
  String urlFor(String seriesKey, String title) {
    switch (seriesShape) {
      case LegacySeriesShape.seriesWithSlug:
        final slug = _slugify(title);
        return '/series/$seriesKey/${slug.isEmpty ? seriesKey : slug}';
      case LegacySeriesShape.manga:
        return '/manga/$seriesKey';
    }
  }

  /// The series key the older build stored, recovered from [url].
  String? seriesKeyFromUrl(String url) {
    final segments =
        url.split('/').where((s) => s.isNotEmpty).toList(growable: false);
    switch (seriesShape) {
      case LegacySeriesShape.seriesWithSlug:
        return segments.length >= 2 && segments[0] == 'series'
            ? segments[1]
            : null;
      case LegacySeriesShape.manga:
        if (segments.length >= 2 && segments[0] == 'manga') return segments[1];
        if (segments.length == 2 && segments[0] == 'title') return segments[1];
        // A bare key is still a series key.
        if (segments.length == 1 && segments[0] != 'manga') return segments[0];
        return null;
    }
  }

  /// The bookmark key the older build used for [seriesKey].
  String legacyKeyFor(String seriesKey) =>
      Bookmark.keyFor(prefix: keyPrefix, key: seriesKey);

  /// [chapterId] in the form this identity's extension reports.
  String chapterIdFor(String chapterId) {
    if (chapterId.isEmpty) return chapterId;
    switch (chapterShape) {
      case LegacyChapterShape.asIs:
        return chapterId;
      case LegacyChapterShape.stripOrigin:
        final uri = Uri.tryParse(chapterId);
        if (uri == null || !uri.hasScheme || uri.path.isEmpty) {
          return chapterId;
        }
        return uri.path.startsWith('/') ? uri.path : '/${uri.path}';
      case LegacyChapterShape.mangaPrefix:
        if (chapterId.startsWith('http') || chapterId.startsWith('/manga/')) {
          return chapterId;
        }
        final id =
            chapterId.startsWith('/') ? chapterId.substring(1) : chapterId;
        return '/manga/$id';
    }
  }
}

/// Longest prefix first, so `mkak` is never mistaken for `mk`.
const List<LegacySourceIdentity> kLegacySourceIdentities = [
  LegacySourceIdentity(
    keyPrefix: 'mkak',
    mihonId: 2528986671771677900,
    seriesShape: LegacySeriesShape.manga,
    chapterShape: LegacyChapterShape.mangaPrefix,
  ),
  LegacySourceIdentity(
    keyPrefix: 'wc',
    mihonId: 2131019126180322627,
    seriesShape: LegacySeriesShape.seriesWithSlug,
    chapterShape: LegacyChapterShape.asIs,
  ),
  LegacySourceIdentity(
    keyPrefix: 'md',
    mihonId: 2499283573021220255,
    seriesShape: LegacySeriesShape.manga,
    chapterShape: LegacyChapterShape.asIs,
  ),
  LegacySourceIdentity(
    keyPrefix: 'mk',
    mihonId: 3170561626848540385,
    seriesShape: LegacySeriesShape.manga,
    chapterShape: LegacyChapterShape.stripOrigin,
  ),
];

/// The identity a `.tachibk` numeric source id belongs to, or null.
LegacySourceIdentity? legacyIdentityForMihonId(int mihonId) {
  for (final identity in kLegacySourceIdentities) {
    if (identity.mihonId == mihonId) return identity;
  }
  return null;
}

/// The identity a stored row was written under, or null for a normal row.
LegacySourceIdentity? legacyIdentityForBookmark(Bookmark b) {
  if (b.sourceId == 'local' || b.sourceId.startsWith('mihon_')) return null;
  if (b.key.startsWith('local:') || b.key.startsWith('mhn')) return null;
  for (final identity in kLegacySourceIdentities) {
    if (b.key.startsWith(identity.keyPrefix)) return identity;
  }
  return null;
}

String _slugify(String title) => title
    .toLowerCase()
    .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
    .replaceAll(RegExp(r'^-+|-+$'), '');

/// The key the older build used for the payload row of [url], or null.
String? legacyKeyFromMihonUrl(int mihonId, String url) {
  final identity = legacyIdentityForMihonId(mihonId);
  if (identity == null) return null;
  final seriesKey = identity.seriesKeyFromUrl(url);
  if (seriesKey == null || seriesKey.isEmpty) return null;
  return identity.legacyKeyFor(seriesKey);
}

/// [b] with its read state re-expressed in the ids [identity]'s extension
/// reports. Identity is untouched, so this is usable on a row that is already
/// keyed correctly but was written by the legacy source.
Bookmark legacyReadStateForExtension(
  LegacySourceIdentity identity,
  Bookmark b,
) {
  if (b.lastChapterId.isEmpty &&
      b.pinnedChapterId.isEmpty &&
      b.completedChapterIds.isEmpty) {
    return b;
  }
  return b.copyWith(
    lastChapterId: identity.chapterIdFor(b.lastChapterId),
    pinnedChapterId: identity.chapterIdFor(b.pinnedChapterId),
    completedChapterIds: <String>{
      for (final id in b.completedChapterIds) identity.chapterIdFor(id),
    }.toList(growable: false),
    // copyWith defaults updatedAt to "now"; a migration must never look like
    // fresh reading activity.
    updatedAt: b.updatedAt,
  );
}

/// Re-homes a payload row written by a legacy source onto the extension
/// identity this build can open. Returns null for anything else.
///
/// The source key becomes the series url the older export wrote, because that
/// is what an extension reports and what this build stores - so the re-homed
/// row has the SAME key as the `mihon_<id>` row derived from the same backup
/// and the two merge instead of duplicating. Read state follows the same
/// route, so the restored chapters match the ones the extension reports.
Bookmark? rehomeLegacyBookmark(Bookmark b) {
  final identity = legacyIdentityForBookmark(b);
  if (identity == null || b.sourceKey.isEmpty) return null;
  final prefix = keyPrefixForSource(identity.sourceId);
  if (prefix.isEmpty) return null;
  final sourceKey = identity.urlFor(b.sourceKey, b.title);
  final moved = legacyReadStateForExtension(identity, b);
  return moved
      .withKey(Bookmark.keyFor(prefix: prefix, key: sourceKey))
      .copyWith(
        sourceId: identity.sourceId,
        sourceKey: sourceKey,
        updatedAt: moved.updatedAt,
      );
}
