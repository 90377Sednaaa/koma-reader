/// Pure decoders from AniList GraphQL envelopes to [AniListViewer] /
/// [AniListMediaListEntry]. Every function tolerates malformed or missing
/// fields by degrading to empty/zero values - never throws on shape drift.
library;

import 'anilist_models.dart';

AniListViewer parseViewer(Map<String, dynamic> body) {
  final viewer = _path(body, ['data', 'Viewer']) ?? const {};
  return AniListViewer(
    id: _toInt(viewer['id']),
    name: viewer['name']?.toString() ?? '',
    avatarUrl: _path(viewer, ['avatar', 'large'])?.toString() ?? '',
  );
}

/// Flattens MediaListCollection.lists[].entries[] into one list, deduplicated
/// by media ID (AniList repeats entries across standard and custom lists).
List<AniListMediaListEntry> parseLibrary(Map<String, dynamic> body) {
  final collection =
      _path(body, ['data', 'MediaListCollection']) ?? const {};
  final lists = (collection['lists'] as List?) ?? const [];
  final byMediaId = <int, AniListMediaListEntry>{};
  for (final list in lists) {
    if (list is! Map) continue;
    for (final raw in (list['entries'] as List?) ?? const []) {
      if (raw is! Map) continue;
      final parsed = _parseEntry(raw);
      final mediaId = parsed.media.id;
      final existing = byMediaId[mediaId];
      if (existing == null ||
          parsed.remoteUpdatedAt.isAfter(existing.remoteUpdatedAt) ||
          (parsed.remoteUpdatedAt == existing.remoteUpdatedAt &&
              parsed.progress > existing.progress)) {
        byMediaId[mediaId] = parsed;
      }
    }
  }
  return byMediaId.values.toList(growable: false);
}

/// Returns the saved entry's mediaId, or null when the response carries an
/// errors envelope (rate limit, validation failure, ...).
int? parseSaveMutationResult(Map<String, dynamic> body) {
  if (body.containsKey('errors')) return null;
  final saved = _path(body, ['data', 'SaveMediaListEntry']);
  if (saved == null) return null;
  return _toIntOrNull(saved['mediaId']);
}

/// Flattens `Page.media[]` search results into a candidate list.
List<AniListMedia> parseMediaSearch(Map<String, dynamic> body) {
  final page = _path(body, ['data', 'Page']) ?? const {};
  return [
    for (final raw in ((page['media'] as List?) ?? const []))
      _parseMedia(raw as Map),
  ];
}

// ---- internals ----

AniListMediaListEntry _parseEntry(Map<dynamic, dynamic> raw) {
  final media = (raw['media'] as Map?) ?? const {};
  return AniListMediaListEntry(
    id: _toInt(raw['id']),
    media: _parseMedia(media),
    statusRaw: raw['status']?.toString() ?? 'CURRENT',
    progress: _toInt(raw['progress']),
    progressVolumes: _toInt(raw['progressVolumes']),
    score100: (raw['score'] as num?)?.toDouble() ?? 0,
    notes: raw['notes']?.toString() ?? '',
    startedAt: _fuzzyDate(raw['startedAt']),
    completedAt: _fuzzyDate(raw['completedAt']),
    remoteUpdatedAt:
        DateTime.fromMillisecondsSinceEpoch(_toInt(raw['updatedAt']) * 1000),
  );
}

AniListMedia _parseMedia(Map<dynamic, dynamic> media) {
  final title = (media['title'] as Map?) ?? const {};
  String t(String key) => title[key]?.toString() ?? '';
  final rawMalId = _toIntOrNull(media['idMal']);
  return AniListMedia(
    id: _toInt(media['id']),
    malId: (rawMalId != null && rawMalId > 0) ? rawMalId : null,
    format: media['format']?.toString() ?? '',
    totalChapters: _toIntOrNull(media['chapters']),
    totalVolumes: _toIntOrNull(media['volumes']),
    titleRomaji: t('romaji'),
    titleEnglish: t('english'),
    titleNative: t('native'),
    titleUserPreferred: t('userPreferred'),
    synonyms: [
      for (final s in (media['synonyms'] as List?) ?? const [])
        s.toString(),
    ],
    coverUrl: _path(media, ['coverImage', 'large'])?.toString() ?? '',
  );
}

/// FuzzyDateInt decoding: AniList sends {year, month, day} with nulls/zeros
/// for unset parts. Year <= 0 means "not set" -> null; missing month/day clamp
/// to 1 so partial dates like {year: 2024, month: null, day: null} decode to
/// 2024-01-01 instead of rolling backward into the previous year.
DateTime? _fuzzyDate(dynamic fuzzy) {
  if (fuzzy is! Map) return null;
  final year = _toInt(fuzzy['year']);
  if (year <= 0) return null;
  final rawMonth = _toInt(fuzzy['month']);
  final rawDay = _toInt(fuzzy['day']);
  final month = rawMonth <= 0 ? 1 : rawMonth.clamp(1, 12);
  final day = rawDay <= 0 ? 1 : rawDay.clamp(1, 31);
  return DateTime(year, month, day);
}

dynamic _path(Map<dynamic, dynamic> root, List<String> keys) {
  dynamic node = root;
  for (final key in keys) {
    if (node is! Map) return null;
    node = node[key];
  }
  return node;
}

int _toInt(dynamic value) => _toIntOrNull(value) ?? 0;

int? _toIntOrNull(dynamic value) => (value is num) ? value.toInt() : null;
