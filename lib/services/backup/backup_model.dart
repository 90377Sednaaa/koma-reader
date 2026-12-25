// lib/services/backup/backup_model.dart
import 'dart:convert';

import '../../models/bookmark.dart';
import '../../models/chapter_record.dart';
import '../read_event_store.dart';

/// Current Koma payload schema. Bump ONLY on incompatible payload changes;
/// the restorer imports older payloads unchanged and reports skipping for
/// newer ones it cannot understand.
const int kKomaBackupSchemaVersion = 1;

/// Which optional tiers cross an export or restore boundary. Saved library
/// titles and their per-chapter read state always travel.
class BackupSelection {
  const BackupSelection({
    this.includeLocalProgress = true,
    this.includeHistory = true,
    this.includeTrackers = true,
    this.includeSourcePrefs = true,
  });

  final bool includeLocalProgress;
  final bool includeHistory;
  final bool includeTrackers;
  final bool includeSourcePrefs;

  BackupSelection copyWith({
    bool? includeLocalProgress,
    bool? includeHistory,
    bool? includeTrackers,
    bool? includeSourcePrefs,
  }) =>
      BackupSelection(
        includeLocalProgress:
            includeLocalProgress ?? this.includeLocalProgress,
        includeHistory: includeHistory ?? this.includeHistory,
        includeTrackers: includeTrackers ?? this.includeTrackers,
        includeSourcePrefs: includeSourcePrefs ?? this.includeSourcePrefs,
      );
}

/// One tracker mapping row: enough to re-link a restored bookmark to its
/// tracked media without a re-match.
///
/// [tracker] defaults to `'anilist'` and is omitted in JSON when `'anilist'`
/// so existing `schemaVersion = 1` payloads stay backwards-compatible.
class BackupTrackerMapping {
  const BackupTrackerMapping({
    required this.bookmarkKey,
    this.tracker = 'anilist',
    int? remoteId,
    int? anilistMediaId,
    this.remoteEntryId = '',
  }) : remoteId = remoteId ?? anilistMediaId ?? 0;

  final String bookmarkKey;
  final String tracker;
  final int remoteId;
  final String remoteEntryId;

  int get anilistMediaId => remoteId;

  Map<String, dynamic> toMap() => {
        'key': bookmarkKey,
        'mediaId': remoteId,
        if (tracker != 'anilist') 'tracker': tracker,
        if (remoteEntryId.isNotEmpty) 'remoteEntryId': remoteEntryId,
      };

  factory BackupTrackerMapping.fromMap(Map<String, dynamic> map) {
    final mediaId = map['mediaId'];
    final rawTracker = map['tracker']?.toString().trim() ?? '';
    return BackupTrackerMapping(
      bookmarkKey: map['key']?.toString() ?? '',
      tracker: rawTracker.isEmpty ? 'anilist' : rawTracker,
      remoteId: mediaId is num
          ? mediaId.toInt()
          : int.tryParse(mediaId?.toString() ?? '') ?? 0,
      remoteEntryId: map['remoteEntryId']?.toString() ?? '',
    );
  }
}

/// Full-fidelity Koma backup: every tier the app owns.
class KomaBackup {
  KomaBackup({
    required this.schemaVersion,
    required this.appVersion,
    required this.createdAt,
    this.saved = const [],
    this.local = const [],
    this.readerSeriesModes = const {},
    this.defaultReaderMode = '',
    this.readingEvents = const [],
    this.mangaPreferencesJson = '',
    this.updateBaselines = const {},
    this.trackerMappings = const [],
    this.mihonMemo = const {},
    this.extensionRepos = const [],
    this.mutedUpdates = const [],
    this.libraryDisplayPrefs = const {},
    this.sourcePreferences = const {},
    this.chapters = const [],
    this.extensionSettings = const {},
  });

  final int schemaVersion;
  final String appVersion;
  final DateTime createdAt;
  final List<Bookmark> saved;
  final List<Bookmark> local;
  final Map<String, String> readerSeriesModes;
  final String defaultReaderMode;
  final List<ReadEventEntry> readingEvents;
  final String mangaPreferencesJson;
  final Map<String, int> updateBaselines;
  final List<BackupTrackerMapping> trackerMappings;

  /// Opaque extension memo state (`MihonMemoStore`), keyed exactly like the
  /// native host's memoCache: `<sourceId>:<kind>:<url>`. Purely additive in
  /// the payload - the key is omitted when empty (schemaVersion stays 1) and
  /// older payloads without it parse to an empty map.
  final Map<String, String> mihonMemo;

  /// Custom Mihon extension repository URLs (purely additive, omitted when empty).
  final List<String> extensionRepos;

  /// Per-extension settings, `sourceId -> {preference key: value}`.
  ///
  /// Mihon stores these in `SharedPreferences("source_<id>")`, outside the
  /// `.tachibk` format, so there is no proto field to carry them - they live in
  /// the Koma payload and only survive a Koma -> Koma round trip. Purely
  /// additive: the key is omitted when empty, so older builds read an
  /// unchanged payload.
  final Map<String, Map<String, Object?>> sourcePreferences;

  /// Bookmark keys muted from chapter update sweeps (purely additive).
  final List<String> mutedUpdates;

  /// Persisted `LibraryDisplayPrefs.toMap()` map (purely additive).
  final Map<String, dynamic> libraryDisplayPrefs;

  /// Per-chapter reading state (`ChapterStore` rows, purely additive, omitted
  /// when empty). Lets standalone `.json` backups stay lossless too.
  final List<ChapterRecord> chapters;

  /// Extension toggles & installed-extension manifest (`disabledSources`,
  /// `incognitoExtensions`, `excludedFromGlobalSearch`, `enabledLanguages`,
  /// `installedExtensions`). Purely additive, omitted when empty.
  final Map<String, dynamic> extensionSettings;
}

/// LocalProgressStore idiom: toMap() carries a DateTime, which jsonEncode
/// cannot encode - always overwrite with the ISO string.
Map<String, dynamic> bookmarkToJsonObject(Bookmark b) =>
    {...b.toMap(), 'updatedAt': b.updatedAt.toIso8601String()};

Bookmark bookmarkFromJsonObject(String key, Map<String, dynamic> map) =>
    Bookmark.fromMap(key, map);

Map<String, dynamic> _eventToJsonObject(ReadEventEntry e) =>
    {'ts': e.timestamp.toIso8601String(), 'k': e.bookmarkKey, 'c': e.chapterId};

ReadEventEntry _eventFromJsonObject(Map<String, dynamic> map) {
  final ts = DateTime.tryParse(map['ts']?.toString() ?? '') ??
      DateTime.fromMillisecondsSinceEpoch(0);
  return ReadEventEntry(
    timestamp: ts,
    bookmarkKey: map['k']?.toString() ?? '',
    chapterId: map['c']?.toString() ?? '',
  );
}

List<Bookmark> _bookmarksOf(dynamic value) {
  if (value is! List) return const [];
  return [
    for (final row in value)
      if (row is Map<String, dynamic> && row['key'] is String)
        bookmarkFromJsonObject(row['key'] as String, row),
  ];
}

/// Corrupt-payload guard: accepts a real number or a numeric string and
/// falls back to 0 for anything else - a hand-edited scalar never throws.
int _intOf(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? 0;
}

/// The stored value of one preference definition from the native host.
///
/// A `multiselect` reports its selection as `values`; every other type reports
/// `value`. Returns null for a row that carries neither (a group header), which
/// callers skip rather than storing an empty entry.
Object? sourcePreferenceValue(Map<String, dynamic> definition) =>
    definition['type'] == 'multiselect'
        ? definition['values']
        : definition['value'];

Map<String, dynamic> komaPayloadToMap(KomaBackup backup) => {
      'schemaVersion': backup.schemaVersion,
      'appVersion': backup.appVersion,
      'createdAtMs': backup.createdAt.millisecondsSinceEpoch,
      'saved': [for (final b in backup.saved) {...bookmarkToJsonObject(b), 'key': b.key}],
      'local': [for (final b in backup.local) {...bookmarkToJsonObject(b), 'key': b.key}],
      'readerModes': backup.readerSeriesModes,
      'defaultMode': backup.defaultReaderMode,
      'events': [for (final e in backup.readingEvents) _eventToJsonObject(e)],
      'mangaPrefs': backup.mangaPreferencesJson,
      'baselines': backup.updateBaselines,
      'tracker': [for (final t in backup.trackerMappings) t.toMap()],
      // Purely additive: keys are ABSENT when empty so older builds read an
      // unchanged payload (no schemaVersion bump).
      if (backup.mihonMemo.isNotEmpty) 'mihonMemo': backup.mihonMemo,
      if (backup.extensionRepos.isNotEmpty)
        'extensionRepos': backup.extensionRepos,
      if (backup.mutedUpdates.isNotEmpty) 'mutedUpdates': backup.mutedUpdates,
      if (backup.libraryDisplayPrefs.isNotEmpty)
        'libraryDisplayPrefs': backup.libraryDisplayPrefs,
      if (backup.sourcePreferences.isNotEmpty)
        'sourcePrefs': backup.sourcePreferences,
      if (backup.chapters.isNotEmpty)
        'chapters': [for (final c in backup.chapters) c.toMap()],
      if (backup.extensionSettings.isNotEmpty)
        'extensionSettings': backup.extensionSettings,
    };

String komaPayloadToJson(KomaBackup backup) =>
    jsonEncode(komaPayloadToMap(backup));

KomaBackup komaPayloadFromJson(String json) {
  Map<String, dynamic> decoded;
  try {
    decoded = jsonDecode(json) as Map<String, dynamic>;
  } catch (_) {
    throw const FormatException('koma payload is not JSON');
  }
  Map<String, String> modes = {};
  final rawModes = decoded['readerModes'];
  if (rawModes is Map) {
    rawModes.forEach((k, v) => modes[k.toString()] = v.toString());
  }
  Map<String, int> baselines = {};
  final rawBaselines = decoded['baselines'];
  if (rawBaselines is Map) {
    rawBaselines.forEach((k, v) {
      final n = v is num ? v.toInt() : int.tryParse(v.toString());
      if (n != null) baselines[k.toString()] = n;
    });
  }
  // Additive tier (older payloads have no key): keep only String values so a
  // hand-edited row degrades to a skip instead of poisoning the store.
  Map<String, String> memo = {};
  final rawMemo = decoded['mihonMemo'];
  if (rawMemo is Map) {
    rawMemo.forEach((k, v) {
      if (v is String && v.isNotEmpty) memo[k.toString()] = v;
    });
  }
  final extensionRepos = <String>[
    if (decoded['extensionRepos'] is List)
      for (final item in decoded['extensionRepos'] as List)
        if (item is String && item.trim().isNotEmpty) item.trim(),
  ];
  final mutedUpdates = <String>[
    if (decoded['mutedUpdates'] is List)
      for (final item in decoded['mutedUpdates'] as List)
        if (item is String && item.trim().isNotEmpty) item.trim(),
  ];
  final libraryDisplayPrefs = <String, dynamic>{};
  final rawDisplay = decoded['libraryDisplayPrefs'];
  if (rawDisplay is Map) {
    rawDisplay.forEach((k, v) => libraryDisplayPrefs[k.toString()] = v);
  }
  // Additive tier: only JSON-safe scalars and lists survive, so a hand-edited
  // row degrades to a skipped preference instead of poisoning the store.
  final sourcePreferences = <String, Map<String, Object?>>{};
  final rawSourcePrefs = decoded['sourcePrefs'];
  if (rawSourcePrefs is Map) {
    rawSourcePrefs.forEach((sourceId, values) {
      if (values is! Map) return;
      final flat = <String, Object?>{};
      values.forEach((key, value) {
        if (key is! String || key.isEmpty || value == null) return;
        if (value is bool || value is num || value is String) {
          flat[key] = value;
        } else if (value is List) {
          final items = [
            for (final item in value)
              if (item is String || item is num || item is bool) item,
          ];
          if (items.isNotEmpty) flat[key] = items;
        }
      });
      if (flat.isNotEmpty) sourcePreferences[sourceId.toString()] = flat;
    });
  }
  final chapters = <ChapterRecord>[
    if (decoded['chapters'] is List)
      for (final row in decoded['chapters'] as List)
        if (row is Map<String, dynamic> &&
            row['bookmark_key'] is String &&
            row['chapter_id'] is String)
          ChapterRecord.fromMap(row),
  ];
  final extensionSettings = <String, dynamic>{};
  final rawExtSettings = decoded['extensionSettings'];
  if (rawExtSettings is Map) {
    rawExtSettings.forEach((k, v) => extensionSettings[k.toString()] = v);
  }
  return KomaBackup(
    schemaVersion: _intOf(decoded['schemaVersion']),
    appVersion: decoded['appVersion']?.toString() ?? '',
    createdAt: DateTime.fromMillisecondsSinceEpoch(_intOf(decoded['createdAtMs'])),
    saved: _bookmarksOf(decoded['saved']),
    local: _bookmarksOf(decoded['local']),
    readerSeriesModes: modes,
    defaultReaderMode: decoded['defaultMode']?.toString() ?? '',
    readingEvents: [
      if (decoded['events'] is List)
        for (final row in decoded['events'] as List)
          if (row is Map<String, dynamic>) _eventFromJsonObject(row),
    ],
    mangaPreferencesJson: decoded['mangaPrefs']?.toString() ?? '',
    updateBaselines: baselines,
    trackerMappings: [
      if (decoded['tracker'] is List)
        for (final row in decoded['tracker'] as List)
          if (row is Map<String, dynamic>) BackupTrackerMapping.fromMap(row),
    ],
    mihonMemo: memo,
    extensionRepos: extensionRepos,
    mutedUpdates: mutedUpdates,
    libraryDisplayPrefs: libraryDisplayPrefs,
    sourcePreferences: sourcePreferences,
    chapters: chapters,
    extensionSettings: extensionSettings,
  );
}

// ---------------------------------------------------------------------------
// Mihon-side intermediate model (the Mihon-visible subset). Plain holders;
// mapping to/from Koma types lives in backup_builder / backup_restorer.
// ---------------------------------------------------------------------------

class MihonBackupChapter {
  MihonBackupChapter({
    required this.url,
    required this.name,
    this.read = false,
    this.lastPageRead = 0,
    this.sourceOrder = 0,
    this.scanlator = '',
    this.bookmark = false,
    this.dateFetchMs = 0,
    this.dateUploadMs = 0,
    this.chapterNumber = 0,
  });

  final String url;
  final String name;
  final bool read;
  final int lastPageRead;
  final int sourceOrder;

  /// Group that translated the chapter; drives scanlator filtering.
  final String scanlator;

  /// Reader's own chapter bookmark (a "come back to this" marker), distinct
  /// from the library bookmark a title carries.
  final bool bookmark;

  final int dateFetchMs;
  final int dateUploadMs;

  /// Chapter number as the source reports it - fractional for 10.5, 10.1 etc.
  final double chapterNumber;
}

/// One reading-history row: `BackupHistory`, repeated on `BackupManga`
/// (field 104). Koma used to keep a single url + timestamp pair and drop the
/// rest of the list, so a Mihon backup lost every read session but one.
class MihonBackupHistory {
  MihonBackupHistory({
    required this.url,
    this.lastReadMs = 0,
    this.readDurationMs = 0,
  });

  final String url;
  final int lastReadMs;

  /// `BackupHistory.readDuration` is a Long in Mihon, already in milliseconds
  /// - no unit conversion anywhere in the pipeline.
  final int readDurationMs;
}

class MihonBackupTracking {
  MihonBackupTracking({
    required this.syncId,
    required this.libraryId,
    required this.mediaId,
    this.title = '',
  });

  final int syncId;
  final int libraryId;
  final int mediaId;
  final String title;
}

class MihonBackupManga {
  MihonBackupManga({
    required this.source,
    required this.url,
    this.title = '',
    this.thumbnailUrl = '',
    this.dateAddedMs = 0,
    this.viewer = 0,
    this.favorite = true,
    this.chapters = const [],
    this.categories = const [],
    this.tracking = const [],
    this.history = const [],
    this.updateStrategy = 0,
    this.lastModifiedMs = 0,
  });

  final int source;
  final String url;
  final String title;
  final String thumbnailUrl;
  final int dateAddedMs;
  final int viewer;
  final bool favorite;
  final List<MihonBackupChapter> chapters;
  final List<int> categories;
  final List<MihonBackupTracking> tracking;

  /// Every reading-history row for this title, one per chapter.
  final List<MihonBackupHistory> history;

  /// `BackupManga.update_strategy` (field 105): 0 = always update,
  /// 1 = only fetch once.
  final int updateStrategy;

  /// `BackupManga.last_modified_at` (field 106): the row's own modification
  /// time, which Mihon uses to resolve which side of a merge is newer.
  final int lastModifiedMs;

  /// Latest `lastReadMs` across [history], or 0 when the title has none.
  /// Kept so callers that only need "when was this last opened" do not have to
  /// reduce the list themselves.
  int get historyLastReadMs {
    var latest = 0;
    for (final entry in history) {
      if (entry.lastReadMs > latest) latest = entry.lastReadMs;
    }
    return latest;
  }

  /// The most recently read chapter url, or '' when there is none.
  String get historyUrl {
    var latest = 0;
    var url = '';
    for (final entry in history) {
      if (entry.lastReadMs > latest) {
        latest = entry.lastReadMs;
        url = entry.url;
      }
    }
    return url;
  }
}

class MihonBackupSource {
  MihonBackupSource({required this.sourceId, required this.name});

  final int sourceId;
  final String name;
}

/// One Mihon `BackupPreference` entry inside `BackupSourcePreferences`.
class MihonBackupPreference {
  const MihonBackupPreference({
    required this.key,
    required this.type,
    required this.value,
  });

  final String key;

  /// Protobuf `PreferenceValue.type` discriminator string (e.g.
  /// `eu.kanade.tachiyomi.data.backup.models.StringPreferenceValue`).
  final String type;

  /// Supported values: `String`, `bool`, `int`, `double`, or `List<String>`.
  final Object value;
}

/// Top-level `Backup.backupSourcePreferences` (field 105, NOT `BackupManga`
/// field 105 which is `updateStrategy`).
class MihonBackupSourcePreferences {
  const MihonBackupSourcePreferences({
    required this.sourceKey,
    this.prefs = const [],
  });

  final String sourceKey;
  final List<MihonBackupPreference> prefs;
}

class MihonBackup {
  MihonBackup({
    this.manga = const [],
    this.categories = const [],
    this.categoryByOrder = const {},
    this.sources = const [],
    this.extensionRepos = const [],
    this.sourcePreferences = const [],
  });

  final List<MihonBackupManga> manga;
  final List<String> categories;

  /// Maps each `BackupCategory.order` (field 2) to its name so non-contiguous
  /// order values (e.g. `[0, 2]` after deleting a middle category) still resolve.
  final Map<int, String> categoryByOrder;
  final List<MihonBackupSource> sources;
  final List<String> extensionRepos;
  final List<MihonBackupSourcePreferences> sourcePreferences;
}
