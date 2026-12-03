// lib/services/backup/backup_restorer.dart
//
// Pure restore planner: decoded backups -> RestorePlan with monotonic merge
// semantics. No I/O; Task 8's screen gathers the RestoreInput from decoded
// files and stores, then applies the plan's writes.
import '../read_event_store.dart';
import '../../models/bookmark.dart';
import 'backup_model.dart';
import 'backup_sources.dart';

class RestoreInput {
  const RestoreInput({
    required this.koma,
    required this.mihon,
    required this.currentSaved,
    required this.currentLocal,
    required this.currentMangaPrefsAreDefault,
    required this.replace,
    required this.appSupportsSchemaVersion,
    this.installedSourceIds = const {},
  });

  final KomaBackup? koma;
  final MihonBackup mihon;
  final Map<String, Bookmark> currentSaved;
  final Map<String, Bookmark> currentLocal;
  final bool currentMangaPrefsAreDefault;
  final bool replace;
  final int appSupportsSchemaVersion;
  final Set<String> installedSourceIds;
}

class RestorePlan {
  const RestorePlan({
    required this.savedWrites,
    required this.localWrites,
    required this.mergedCount,
    required this.addedCount,
    required this.skippedCount,
    required this.skippedSample,
    required this.readerSeriesModes,
    required this.defaultReaderMode,
    required this.readingEvents,
    required this.mangaPreferencesJson,
    required this.updateBaselines,
    required this.trackerMappings,
    required this.wipeFirst,
    required this.categoriesSeen,
    required this.schemaSkipped,
    this.unsupportedSourceManga = const [],
    this.mihonMemo = const {},
    this.extensionRepos = const [],
    this.mutedUpdates = const [],
    this.libraryDisplayPrefs = const {},
  });

  final List<Bookmark> savedWrites;
  final List<Bookmark> localWrites;
  final int mergedCount;
  final int addedCount;
  final int skippedCount;
  final List<String> skippedSample;
  final Map<String, String> readerSeriesModes;
  final String defaultReaderMode;
  final List<ReadEventEntry> readingEvents;
  final String? mangaPreferencesJson;
  final Map<String, int> updateBaselines;
  final List<BackupTrackerMapping> trackerMappings;
  final bool wipeFirst;
  final List<String> categoriesSeen;
  final bool schemaSkipped;
  final List<MihonBackupManga> unsupportedSourceManga;

  /// Opaque extension memo entries the screen seam seeds into
  /// `MihonMemoStore` after the writes land. Empty for Mihon-only backups
  /// and schema-skipped payloads.
  final Map<String, String> mihonMemo;
  final List<String> extensionRepos;
  final List<String> mutedUpdates;
  final Map<String, dynamic> libraryDisplayPrefs;
}

/// Monotonic merge: completed chapters union; position latest-wins; pins and
/// statuses survive when already set; categories union; counts take the max.
Bookmark mergeBookmarks(Bookmark existing, Bookmark incoming) {
  final completed = <String>{
    ...existing.completedChapterIds,
    ...incoming.completedChapterIds,
  };
  final incomingWins = incoming.updatedAt.isAfter(existing.updatedAt);
  final position = incomingWins ? incoming : existing;
  final categories = <String>[...existing.categories];
  for (final c in incoming.categories) {
    if (c.isNotEmpty && !categories.contains(c)) categories.add(c);
  }
  return existing.copyWith(
    title: existing.title.isEmpty ? incoming.title : existing.title,
    coverUrl: existing.coverUrl.isEmpty ? incoming.coverUrl : existing.coverUrl,
    lastChapterId: position.lastChapterId,
    lastChapterLabel: position.lastChapterLabel,
    lastChapterIndex: position.lastChapterIndex,
    page: position.page,
    totalPages: position.totalPages,
    chapterCount: existing.chapterCount > incoming.chapterCount
        ? existing.chapterCount
        : incoming.chapterCount,
    completedChapterIds: completed.toList(growable: false),
    pinnedChapterId:
        existing.pinnedChapterId.isNotEmpty ? existing.pinnedChapterId : incoming.pinnedChapterId,
    pinnedChapterIndex:
        existing.pinnedChapterId.isNotEmpty ? existing.pinnedChapterIndex : incoming.pinnedChapterIndex,
    status: existing.status.isNotEmpty ? existing.status : incoming.status,
    score100: existing.score100 > 0 ? existing.score100 : incoming.score100,
    categories: categories,
    updatedAt: incomingWins ? incoming.updatedAt : existing.updatedAt,
  );
}

Bookmark? bookmarkFromMihon(
  MihonBackupManga m,
  MihonBackup parent, {
  Set<String>? installedSourceIds,
}) {
  final sourceId = sourceIdForMihonId(
    m.source,
    installedSourceIds: installedSourceIds,
  );
  if (sourceId == null) return null;
  final sourceKey = sourceKeyFromMihonUrl(sourceId, m.url);
  final prefix = keyPrefixForSource(sourceId);
  if (sourceKey == null || sourceKey.isEmpty || prefix.isEmpty) return null;

  final byId = <String, MihonBackupChapter>{};
  final readIds = <String>[];
  for (final c in m.chapters) {
    final id = chapterIdFromMihon(sourceId, c.url);
    if (id.isEmpty) continue;
    byId[id] = c;
    if (c.read) readIds.add(id);
  }
  var lastId = m.historyUrl.isEmpty ? '' : chapterIdFromMihon(sourceId, m.historyUrl);
  if ((lastId.isEmpty || byId[lastId] == null) && readIds.isNotEmpty) {
    lastId = readIds.last;
  }
  final lastChapter = lastId.isEmpty ? null : byId[lastId];
  final categoryNames = <String>[
    for (final index in m.categories)
      if (index >= 0 && index < parent.categories.length) parent.categories[index],
  ];
  return Bookmark(
    key: '$prefix$sourceKey',
    title: m.title,
    coverUrl: m.thumbnailUrl,
    sourceId: sourceId,
    sourceKey: sourceKey,
    lastChapterId: lastId,
    lastChapterLabel: lastChapter?.name ?? '',
    lastChapterIndex: readIds.length,
    page: lastChapter?.lastPageRead ?? 0,
    chapterCount: m.chapters.length,
    completedChapterIds: readIds,
    categories: categoryNames,
    updatedAt: m.historyLastReadMs > 0
        ? DateTime.fromMillisecondsSinceEpoch(m.historyLastReadMs)
        : DateTime.fromMillisecondsSinceEpoch(0),
  );
}

RestorePlan planRestore(RestoreInput input) {
  final koma = input.koma;
  final schemaSkipped =
      koma != null && koma.schemaVersion > input.appSupportsSchemaVersion;
  // A payload the app cannot understand contributes NOTHING (never partial).
  final payload = schemaSkipped ? null : koma;

  final payloadSavedByKey = <String, Bookmark>{};
  if (payload != null) {
    for (final b in payload.saved) {
      payloadSavedByKey[b.key] = b;
    }
  }

  final savedWrites = <Bookmark>[];
  final unsupportedSourceManga = <MihonBackupManga>[];
  final modes = <String, String>{};
  var merged = 0;
  var added = 0;
  var skipped = 0;
  final skippedSample = <String>[];
  void noteSkipped(String title, String reason) {
    skipped++;
    if (skippedSample.length < 5) skippedSample.add('$title ($reason)');
  }

  for (final m in input.mihon.manga) {
    final derived = bookmarkFromMihon(
      m,
      input.mihon,
      installedSourceIds: input.installedSourceIds,
    );
    if (derived == null) {
      unsupportedSourceManga.add(m);
      noteSkipped(m.title.isEmpty ? m.url : m.title, 'unsupported source');
      continue;
    }
    final incoming = payloadSavedByKey.remove(derived.key) ?? derived;
    final existing = input.replace ? null : input.currentSaved[derived.key];
    if (existing == null) {
      savedWrites.add(incoming);
      added++;
    } else {
      savedWrites.add(mergeBookmarks(existing, incoming));
      merged++;
    }
    if (payload?.readerSeriesModes[derived.key] case final mode?) {
      modes[derived.key] = mode;
    } else if (readerModeNameForViewer(m.viewer) case final mode?) {
      modes[derived.key] = mode;
    }
  }
  // Payload rows with no Mihon entry (legacy source-less, keyless) still
  // restore - they are complete documents.
  for (final b in payloadSavedByKey.values) {
    final existing = input.replace ? null : input.currentSaved[b.key];
    if (existing == null) {
      savedWrites.add(b);
      added++;
    } else {
      savedWrites.add(mergeBookmarks(existing, b));
      merged++;
    }
  }

  // Legacy payload keys restored through the loop above never passed through
  // the Mihon loop, so their per-series reader modes would be lost. Copy every
  // remaining payload mode into the plan so a Koma-to-Koma restore stays
  // lossless; keys the Mihon loop already set keep their value (the payload
  // value already wins there).
  if (payload != null) {
    payload.readerSeriesModes.forEach((key, mode) {
      if (!modes.containsKey(key)) modes[key] = mode;
    });
  }

  final localWrites = <Bookmark>[];
  if (payload != null) {
    for (final b in payload.local) {
      final existing = input.replace ? null : input.currentLocal[b.key];
      if (existing == null) {
        localWrites.add(b);
      } else {
        localWrites.add(mergeBookmarks(existing, b));
      }
    }
  }

  final prefsApply = payload != null &&
      payload.mangaPreferencesJson.isNotEmpty &&
      (input.replace || input.currentMangaPrefsAreDefault);

  // Categories the restore introduces, deduped in first-seen order so the
  // applier never creates the same category twice.
  final categoriesSeen = <String>[...input.mihon.categories];
  if (payload != null) {
    for (final b in payload.saved) {
      for (final c in b.categories) {
        if (c.isNotEmpty && !categoriesSeen.contains(c)) categoriesSeen.add(c);
      }
    }
  }

  final extensionRepos = <String>[
    ...?payload?.extensionRepos,
  ];
  for (final repo in input.mihon.extensionRepos) {
    if (repo.isNotEmpty && !extensionRepos.contains(repo)) {
      extensionRepos.add(repo);
    }
  }

  return RestorePlan(
    savedWrites: savedWrites,
    localWrites: localWrites,
    mergedCount: merged,
    addedCount: added,
    skippedCount: skipped,
    skippedSample: skippedSample,
    readerSeriesModes: modes,
    defaultReaderMode: payload?.defaultReaderMode ?? '',
    readingEvents: payload?.readingEvents ?? const [],
    mangaPreferencesJson: prefsApply ? payload.mangaPreferencesJson : null,
    updateBaselines: payload?.updateBaselines ?? const {},
    trackerMappings: payload?.trackerMappings ?? const [],
    wipeFirst: input.replace,
    categoriesSeen: categoriesSeen,
    schemaSkipped: schemaSkipped,
    unsupportedSourceManga: unsupportedSourceManga,
    mihonMemo: payload?.mihonMemo ?? const {},
    extensionRepos: extensionRepos,
    mutedUpdates: payload?.mutedUpdates ?? const [],
    libraryDisplayPrefs: payload?.libraryDisplayPrefs ?? const {},
  );
}
