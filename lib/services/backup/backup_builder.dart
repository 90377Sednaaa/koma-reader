// lib/services/backup/backup_builder.dart
//
// Pure builder: app state -> KomaBackup -> Mihon-compatible backup and
// gzipped .tachibk bytes. No I/O; callers gather the BackupBuildInput from
// stores/providers and hand it in.
import 'dart:isolate';

import '../../models/bookmark.dart';
import '../../models/chapter_record.dart';
import '../read_event_store.dart';
import 'backup_codec.dart';
import 'backup_model.dart';
import 'backup_sources.dart';

class BackupBuildInput {
  const BackupBuildInput({
    required this.saved,
    required this.local,
    required this.readerSeriesModes,
    required this.defaultReaderMode,
    required this.readingEvents,
    required this.mangaPreferencesJson,
    required this.updateBaselines,
    required this.trackerMappings,
    required this.appVersion,
    this.mihonMemo = const {},
    this.extensionRepos = const [],
    this.mutedUpdates = const [],
    this.libraryDisplayPrefs = const {},
    this.chaptersByKey = const {},
    this.sourcePreferences = const {},
    this.extensionSettings = const {},
  });

  final List<Bookmark> saved;
  final List<Bookmark> local;
  final Map<String, String> readerSeriesModes;
  final String defaultReaderMode;
  final List<ReadEventEntry> readingEvents;
  final String mangaPreferencesJson;
  final Map<String, int> updateBaselines;
  final List<BackupTrackerMapping> trackerMappings;
  final String appVersion;

  /// The extension memo cold layer (`MihonMemoStore.exportAll()`); empty
  /// when the store has nothing, which leaves the payload key absent.
  final Map<String, String> mihonMemo;

  /// Custom Mihon extension repository URLs.
  final List<String> extensionRepos;

  /// Bookmark keys muted from update checks.
  final List<String> mutedUpdates;

  /// Library display preferences map (`LibraryDisplayPrefs.toMap()`).
  final Map<String, dynamic> libraryDisplayPrefs;

  /// Per-chapter rows per saved bookmark key, from `ChapterStore`.
  ///
  /// Empty falls back to the series-level view derived from the bookmark, so a
  /// library that has never recorded per-chapter progress still exports.
  final Map<String, List<ChapterRecord>> chaptersByKey;

  /// Per-extension settings, `sourceId -> {key: value}`, read from the native
  /// host. Empty on platforms without extensions.
  final Map<String, Map<String, Object?>> sourcePreferences;

  /// Extension toggle preferences & installed extension list for migration.
  final Map<String, dynamic> extensionSettings;
}

KomaBackup buildKomaBackup(BackupBuildInput input) => KomaBackup(
      schemaVersion: kKomaBackupSchemaVersion,
      appVersion: input.appVersion,
      createdAt: DateTime.now(),
      saved: input.saved,
      local: input.local,
      readerSeriesModes: input.readerSeriesModes,
      defaultReaderMode: input.defaultReaderMode,
      readingEvents: input.readingEvents,
      mangaPreferencesJson: input.mangaPreferencesJson,
      updateBaselines: input.updateBaselines,
      trackerMappings: input.trackerMappings,
      mihonMemo: input.mihonMemo,
      extensionRepos: input.extensionRepos,
      mutedUpdates: input.mutedUpdates,
      libraryDisplayPrefs: input.libraryDisplayPrefs,
      sourcePreferences: input.sourcePreferences,
      extensionSettings: input.extensionSettings,
      chapters: [
        for (final list in input.chaptersByKey.values) ...list,
      ],
    );

/// Category order = first-seen across saved. Bookmarks with an empty
/// `sourceId` OR an empty `sourceKey` get NO Mihon entry - the Koma payload
/// carries them, so nothing is lost.
MihonBackup toMihonBackup(
  KomaBackup backup, {
  Map<String, List<ChapterRecord>> chaptersByKey = const {},
}) {
  final categoryOrder = <String>[];
  for (final b in backup.saved) {
    for (final c in b.categories) {
      if (c.isNotEmpty && !categoryOrder.contains(c)) categoryOrder.add(c);
    }
  }
  final mappingsByKey = <String, List<BackupTrackerMapping>>{};
  for (final t in backup.trackerMappings) {
    mappingsByKey.putIfAbsent(t.bookmarkKey, () => []).add(t);
  }
  final effectiveChaptersByKey = chaptersByKey.isNotEmpty
      ? chaptersByKey
      : () {
          final grouped = <String, List<ChapterRecord>>{};
          for (final c in backup.chapters) {
            grouped.putIfAbsent(c.bookmarkKey, () => []).add(c);
          }
          return grouped;
        }();
  final manga = <MihonBackupManga>[];
  final sourceIdByMihonId = <int, String>{};
  for (final b in backup.saved) {
    final mihonId = mihonIdForSource(b.sourceId);
    if (mihonId == null || b.sourceKey.isEmpty) continue; // payload-only row
    sourceIdByMihonId[mihonId] = b.sourceId;
    final historyUrl = b.lastChapterId.isEmpty
        ? ''
        : mihonChapterUrlFor(b.sourceId, b.lastChapterId);

    final stored = effectiveChaptersByKey[b.key] ?? const <ChapterRecord>[];
    final chapters = <MihonBackupChapter>[];
    final history = <MihonBackupHistory>[];

    if (stored.isNotEmpty) {
      // Real per-chapter state: names, numbers, scanlators, chapter bookmarks
      // and each chapter's own page survive the round trip.
      for (final c in stored) {
        final url = mihonChapterUrlFor(b.sourceId, c.chapterId);
        if (url.isEmpty) continue;
        chapters.add(MihonBackupChapter(
          url: url,
          name: c.name,
          read: c.read,
          lastPageRead: c.lastPageRead,
          sourceOrder: c.sourceOrder,
          scanlator: c.scanlator ?? '',
          bookmark: c.bookmarked,
          dateUploadMs: c.dateUploadMs,
          chapterNumber: c.number,
        ));
        if (c.lastReadMs > 0) {
          history.add(MihonBackupHistory(
            url: url,
            lastReadMs: c.lastReadMs,
            readDurationMs: c.readDurationMs,
          ));
        }
      }
    } else {
      // Series-level fallback for a library with no per-chapter rows yet: the
      // completed list is emitted read=true and the last-read chapter carries
      // its label and page so the resume point survives.
      for (final id in b.completedChapterIds) {
        final isLastRead = id == b.lastChapterId;
        chapters.add(MihonBackupChapter(
          url: mihonChapterUrlFor(b.sourceId, id),
          name: isLastRead ? b.lastChapterLabel : '',
          read: true,
          lastPageRead: isLastRead ? b.page : 0,
          sourceOrder: chapters.length,
        ));
      }
      if (b.lastChapterId.isNotEmpty &&
          !b.completedChapterIds.contains(b.lastChapterId)) {
        chapters.add(MihonBackupChapter(
          url: historyUrl,
          name: b.lastChapterLabel,
          lastPageRead: b.page,
          sourceOrder: chapters.length,
        ));
      }
      if (historyUrl.isNotEmpty) {
        history.add(MihonBackupHistory(
          url: historyUrl,
          lastReadMs: b.updatedAt.millisecondsSinceEpoch,
        ));
      }
    }

    final tracking = <MihonBackupTracking>[];
    for (final t in mappingsByKey[b.key] ?? const <BackupTrackerMapping>[]) {
      final syncId = mihonSyncIdForTracker(t.tracker);
      if (syncId == null || t.remoteId <= 0) continue;
      tracking.add(MihonBackupTracking(
        syncId: syncId,
        libraryId: int.tryParse(t.remoteEntryId) ?? 0,
        mediaId: t.remoteId,
        title: b.title,
      ));
    }
    manga.add(MihonBackupManga(
      source: mihonId,
      url: mihonUrlFor(b.sourceId, b.sourceKey, b.title),
      title: b.title,
      thumbnailUrl: b.coverUrl,
      dateAddedMs: b.updatedAt.millisecondsSinceEpoch,
      viewer: viewerForReaderModeName(backup.readerSeriesModes[b.key] ?? ''),
      chapters: chapters,
      categories: [
        for (final c in b.categories)
          if (categoryOrder.contains(c)) categoryOrder.indexOf(c),
      ],
      tracking: tracking,
      history: history,
      updateStrategy: b.updateStrategy,
      // The backup's 106 is what Mihon uses to decide which side of a merge
      // is newer, so it must reflect this row's own timestamp.
      lastModifiedMs: b.updatedAt.millisecondsSinceEpoch,
    ));
  }
  return MihonBackup(
    manga: manga,
    categories: categoryOrder,
    sources: [
      for (final entry in sourceIdByMihonId.entries)
        MihonBackupSource(
            sourceId: entry.key,
            name: sourceDisplayName(entry.value)),
    ],
    extensionRepos: backup.extensionRepos,
    sourcePreferences: _toMihonSourcePreferences(backup.sourcePreferences),
  );
}

List<MihonBackupSourcePreferences> _toMihonSourcePreferences(
  Map<String, Map<String, Object?>> sourcePreferences,
) {
  final out = <MihonBackupSourcePreferences>[];
  for (final entry in sourcePreferences.entries) {
    final sourceKey = entry.key.startsWith('mihon_')
        ? 'source_${entry.key.substring('mihon_'.length)}'
        : entry.key;
    final prefs = <MihonBackupPreference>[];
    for (final pref in entry.value.entries) {
      final value = pref.value;
      if (value == null) continue;
      final String? type;
      final Object encodedValue;
      if (value is bool) {
        type = 'eu.kanade.tachiyomi.data.backup.models.BooleanPreferenceValue';
        encodedValue = value;
      } else if (value is int) {
        type = 'eu.kanade.tachiyomi.data.backup.models.LongPreferenceValue';
        encodedValue = value;
      } else if (value is double) {
        type = 'eu.kanade.tachiyomi.data.backup.models.FloatPreferenceValue';
        encodedValue = value;
      } else if (value is String) {
        type = 'eu.kanade.tachiyomi.data.backup.models.StringPreferenceValue';
        encodedValue = value;
      } else if (value is List) {
        type = 'eu.kanade.tachiyomi.data.backup.models.StringSetPreferenceValue';
        encodedValue = [for (final item in value) item.toString()];
      } else {
        continue;
      }
      prefs.add(MihonBackupPreference(
        key: pref.key,
        type: type,
        value: encodedValue,
      ));
    }
    if (prefs.isNotEmpty) {
      out.add(MihonBackupSourcePreferences(sourceKey: sourceKey, prefs: prefs));
    }
  }
  return out;
}

List<int> encodeBackupFile(
  KomaBackup backup, {
  Map<String, List<ChapterRecord>> chaptersByKey = const {},
}) =>
    gzipBackup(encodeMihonBackup(
      toMihonBackup(backup, chaptersByKey: chaptersByKey),
      komaPayloadJson: komaPayloadToJson(backup),
    ));

/// Offloads protobuf encoding + gzip compression to a background isolate so
/// large backups never hitch the UI thread.
///
/// [chaptersByKey] is captured into the closure because `Isolate.run` cannot
/// close over live state.
Future<List<int>> encodeBackupFileAsync(
  KomaBackup backup, {
  Map<String, List<ChapterRecord>> chaptersByKey = const {},
}) =>
    Isolate.run(() => encodeBackupFile(backup, chaptersByKey: chaptersByKey));
