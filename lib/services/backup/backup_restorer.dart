// lib/services/backup/backup_restorer.dart
//
// Pure restore planner: decoded backups -> RestorePlan with monotonic merge
// semantics. No I/O; Task 8's screen gathers the RestoreInput from decoded
// files and stores, then applies the plan's writes.
import '../read_event_store.dart';
import '../../models/bookmark.dart';
import '../../models/chapter_record.dart';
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
    this.chapters = const [],
    this.stubSources = const [],
    this.mihonMemo = const {},
    this.extensionRepos = const [],
    this.mutedUpdates = const [],
    this.libraryDisplayPrefs = const {},
    this.sourcePreferences = const {},
    this.obsoleteKeys = const [],
    this.extensionSettings = const {},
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

  /// Per-chapter rows to write through `ChapterStore`. The series-level fields
  /// on the bookmarks above stay the coarse fallback the UI already reads.
  final List<ChapterRecord> chapters;

  /// Sources referenced by restored titles that this device cannot run yet.
  ///
  /// Those titles ARE in [savedWrites] - a restore never drops a title for a
  /// missing extension. This list lets the app remember the extension's name
  /// so the UI can say which one to install.
  final List<MihonBackupSource> stubSources;

  /// Per-extension settings from the payload, `sourceId -> {key: value}`.
  ///
  /// Only meaningful for sources installed at apply time: a stub's extension
  /// cannot accept writes, so its settings are dropped. Better than the status
  /// quo, where every extension's settings were dropped.
  final Map<String, Map<String, Object?>> sourcePreferences;

  /// Opaque extension memo entries the screen seam seeds into
  /// `MihonMemoStore` after the writes land. Empty for Mihon-only backups
  /// and schema-skipped payloads.
  final Map<String, String> mihonMemo;
  final List<String> extensionRepos;
  final List<String> mutedUpdates;
  final Map<String, dynamic> libraryDisplayPrefs;

  /// Pre-canonical keys present in `currentSaved` that were folded onto a
  /// canonical key during Merge planning and must be deleted so a restore
  /// never leaves two rows for one title.
  final List<String> obsoleteKeys;
  final Map<String, dynamic> extensionSettings;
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
    malId: existing.malId > 0 ? existing.malId : incoming.malId,
    mdMangaId:
        existing.mdMangaId.isNotEmpty ? existing.mdMangaId : incoming.mdMangaId,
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
    // A strategy is a setting, not a position: the newer row decides.
    updateStrategy: position.updateStrategy,
    categories: categories,
    updatedAt: incomingWins ? incoming.updatedAt : existing.updatedAt,
  );
}

Bookmark? bookmarkFromMihon(
  MihonBackupManga m,
  MihonBackup parent, {
  Set<String>? installedSourceIds,
  bool allowUninstalledSources = false,
}) {
  final sourceId = sourceIdForMihonId(
    m.source,
    installedSourceIds: installedSourceIds,
    allowUninstalled: allowUninstalledSources,
  );
  if (sourceId == null) return null;
  final sourceKey = sourceKeyFromMihonUrl(sourceId, m.url);
  final prefix = keyPrefixForSource(sourceId);
  if (sourceKey == null || sourceKey.isEmpty || prefix.isEmpty) return null;

  final byId = <String, MihonBackupChapter>{};
  final chapterOrder = <String>[];
  final readIds = <String>[];
  for (final c in m.chapters) {
    final id = chapterIdFromMihon(sourceId, c.url);
    if (id.isEmpty) continue;
    byId[id] = c;
    chapterOrder.add(id);
    if (c.read) readIds.add(id);
  }
  var lastId = m.historyUrl.isEmpty ? '' : chapterIdFromMihon(sourceId, m.historyUrl);
  if ((lastId.isEmpty || byId[lastId] == null) && readIds.isNotEmpty) {
    lastId = readIds.last;
  }
  final lastChapter = lastId.isEmpty ? null : byId[lastId];
  // `lastChapterIndex` is a 0-based POSITION in the chapter list - the reader
  // only falls back to it when `lastChapterId` is absent from the live list.
  // The count of read chapters is a different number entirely (read ch.1-5 and
  // ch.10 -> position 9, count 6) and pointed resumes at the wrong chapter.
  final lastIndex = chapterOrder.indexOf(lastId);
  final categoryNames = <String>[
    for (final order in m.categories)
      ?(parent.categoryByOrder[order] ??
          (order >= 0 && order < parent.categories.length
              ? parent.categories[order]
              : null)),
  ];
  return Bookmark(
    // Canonical form, never the raw '$prefix$sourceKey': every other writer
    // in the app goes through `Bookmark.keyFor`, which escapes `/` and `%`.
    // Skipping it made the derived key miss both `payloadSavedByKey` and
    // `currentSaved`, so every extension title was restored twice.
    key: Bookmark.keyFor(prefix: prefix, key: sourceKey),
    title: m.title,
    coverUrl: m.thumbnailUrl,
    sourceId: sourceId,
    sourceKey: sourceKey,
    lastChapterId: lastId,
    lastChapterLabel: lastChapter?.name ?? '',
    lastChapterIndex: lastIndex < 0 ? 0 : lastIndex,
    page: lastChapter?.lastPageRead ?? 0,
    chapterCount: m.chapters.length,
    completedChapterIds: readIds,
    categories: categoryNames,
    updateStrategy: m.updateStrategy,
    // `last_modified_at` (106) is the row's own modification time, which is
    // exactly what `updatedAt` models - prefer it over the reading timestamp,
    // which is a different event and made merges pick the wrong side.
    updatedAt: DateTime.fromMillisecondsSinceEpoch(
      m.lastModifiedMs > 0 ? m.lastModifiedMs : m.historyLastReadMs,
    ),
  );
}

/// Display name the backup recorded for [numericId], or '' when it had none.
String _sourceNameIn(MihonBackup backup, int numericId) {
  for (final source in backup.sources) {
    if (source.sourceId == numericId) return source.name;
  }
  return '';
}

/// Turns a decoded Mihon title into per-chapter rows plus reading-log events.
///
/// `m.history` carries the only per-chapter timestamps a Mihon backup has, so
/// it both fills the chapter rows and seeds [ReadEventStore].
void _collectChapters(
  MihonBackupManga m,
  Bookmark owner,
  List<ChapterRecord> chapters,
  List<ReadEventEntry> events,
) {
  final historyById = <String, MihonBackupHistory>{};
  for (final entry in m.history) {
    final id = chapterIdFromMihon(owner.sourceId, entry.url);
    if (id.isEmpty) continue;
    final prior = historyById[id];
    // A backup can list the same chapter twice; keep the newer row.
    if (prior == null || entry.lastReadMs > prior.lastReadMs) {
      historyById[id] = entry;
    }
    if (entry.lastReadMs > 0) {
      events.add(ReadEventEntry(
        timestamp: DateTime.fromMillisecondsSinceEpoch(entry.lastReadMs),
        bookmarkKey: owner.key,
        chapterId: id,
      ));
    }
  }

  for (final c in m.chapters) {
    final id = chapterIdFromMihon(owner.sourceId, c.url);
    if (id.isEmpty) continue;
    final history = historyById[id];
    chapters.add(ChapterRecord(
      bookmarkKey: owner.key,
      chapterId: id,
      name: c.name,
      number: c.chapterNumber,
      scanlator: c.scanlator.isEmpty ? null : c.scanlator,
      read: c.read,
      bookmarked: c.bookmark,
      lastPageRead: c.lastPageRead,
      sourceOrder: c.sourceOrder,
      dateUploadMs: c.dateUploadMs,
      lastReadMs: history?.lastReadMs ?? 0,
      readDurationMs: history?.readDurationMs ?? 0,
    ));
  }
}

RestorePlan planRestore(RestoreInput input) {
  final koma = input.koma;
  final schemaSkipped =
      koma != null && koma.schemaVersion > input.appSupportsSchemaVersion;
  // A payload the app cannot understand contributes NOTHING (never partial).
  final payload = schemaSkipped ? null : koma;

  // Every key on the restore path is canonicalized BEFORE matching. A legacy
  // row (`'$prefix$sourceKey'`, `/` and `%` intact) and a canonical row are
  // the same document, so they must fold into one entry - otherwise the same
  // title is written twice and every count downstream is wrong.
  final currentSavedByKey = <String, Bookmark>{};
  // Track legacy stored keys by their canonical target so Merge restore only
  // deletes an old key when its canonical replacement is actually written in
  // savedWrites (never deleting unrelated library titles absent from backup).
  final legacyCurrentKeysByCanonical = <String, List<String>>{};
  for (final b in input.currentSaved.values) {
    final key = canonicalBookmarkKey(b);
    if (!input.replace && key != b.key) {
      legacyCurrentKeysByCanonical.putIfAbsent(key, () => []).add(b.key);
    }
    final row = rekeyedBookmark(b, key);
    final existing = currentSavedByKey[key];
    currentSavedByKey[key] = existing == null ? row : mergeBookmarks(existing, row);
  }
  final currentLocalByKey = <String, Bookmark>{};
  for (final b in input.currentLocal.values) {
    final key = canonicalBookmarkKey(b);
    final row = rekeyedBookmark(b, key);
    final existing = currentLocalByKey[key];
    currentLocalByKey[key] = existing == null ? row : mergeBookmarks(existing, row);
  }

  final payloadSavedByKey = <String, Bookmark>{};
  // Legacy payload key -> canonical key, so per-key tiers (reader modes,
  // update baselines, tracker links) keep pointing at the re-keyed document.
  final rekeyedFrom = <String, String>{};
  if (payload != null) {
    for (final b in payload.saved) {
      final key = canonicalBookmarkKey(b);
      if (key != b.key) rekeyedFrom[b.key] = key;
      final row = rekeyedBookmark(b, key);
      final existing = payloadSavedByKey[key];
      payloadSavedByKey[key] = existing == null ? row : mergeBookmarks(existing, row);
    }
  }
  String rekey(String key) => rekeyedFrom[key] ?? key;

  // Reader modes are keyed by bookmark key too. Normalize them up front, so
  // the Mihon loop below can consult the payload's override under the same
  // canonical key the derived row will carry.
  final payloadModes = <String, String>{};
  if (payload != null) {
    payload.readerSeriesModes.forEach((key, mode) {
      payloadModes[rekey(key)] = mode;
    });
  }

  final savedWrites = <Bookmark>[];
  // Bookmark key -> index in [savedWrites], so two halves of the same title
  // (the Mihon view and a payload-only legacy row) can never produce two
  // writes even when they are discovered in different loops.
  final savedWriteIndex = <String, int>{};
  final localWrites = <Bookmark>[];
  final localWriteIndex = <String, int>{};
  final unsupportedSourceManga = <MihonBackupManga>[];
  final chapterRecords = <ChapterRecord>[];
  final historyEvents = <ReadEventEntry>[];
  final mihonTrackers = <(String, String), BackupTrackerMapping>{};
  final stubSources = <MihonBackupSource>[];
  final stubSourceIds = <String>{};
  final modes = <String, String>{};
  var merged = 0;
  var added = 0;
  var skipped = 0;
  final skippedSample = <String>[];
  void noteSkipped(String title, String reason) {
    skipped++;
    if (skippedSample.length < 5) skippedSample.add('$title ($reason)');
  }

  void writeLocal(Bookmark row) {
    final pending = localWriteIndex[row.key];
    if (pending != null) {
      localWrites[pending] = mergeBookmarks(localWrites[pending], row);
      return;
    }
    final existing = input.replace ? null : currentLocalByKey[row.key];
    localWriteIndex[row.key] = localWrites.length;
    localWrites.add(existing == null ? row : mergeBookmarks(existing, row));
  }

  void writeSaved(Bookmark row) {
    final pending = savedWriteIndex[row.key];
    if (pending != null) {
      // Already counted as added or merged when first placed in savedWrites;
      // folding a duplicate in-place must not inflate mergedCount.
      savedWrites[pending] = mergeBookmarks(savedWrites[pending], row);
      return;
    }
    final existing = input.replace ? null : currentSavedByKey[row.key];
    savedWriteIndex[row.key] = savedWrites.length;
    if (existing == null) {
      savedWrites.add(row);
      added++;
    } else {
      savedWrites.add(mergeBookmarks(existing, row));
      merged++;
    }
  }

  /// Remembers the extension a re-homed legacy title now needs, so the
  /// library can name it instead of an opaque `mihon_…` when the backup
  /// recorded one.
  void noteLegacyStub(LegacySourceIdentity identity) {
    if (input.installedSourceIds.contains(identity.sourceId)) return;
    if (!stubSourceIds.add(identity.sourceId)) return;
    stubSources.add(MihonBackupSource(
      sourceId: identity.mihonId,
      name: _sourceNameIn(input.mihon, identity.mihonId),
    ));
  }

  for (final m in input.mihon.manga) {
    final derived = bookmarkFromMihon(
      m,
      input.mihon,
      installedSourceIds: input.installedSourceIds,
      // Keep titles whose extension is missing. Dropping them is exactly the
      // data loss this restore path exists to avoid; the UI annotates them
      // instead of the restorer hiding them.
      allowUninstalledSources: true,
    );
    if (derived == null) {
      unsupportedSourceManga.add(m);
      noteSkipped(m.title.isEmpty ? m.url : m.title, 'unsupported source');
      continue;
    }
    if (!input.installedSourceIds.contains(derived.sourceId) &&
        stubSourceIds.add(derived.sourceId)) {
      stubSources.add(MihonBackupSource(
        sourceId: m.source,
        name: _sourceNameIn(input.mihon, m.source),
      ));
    }
    // A payload row written by a legacy pre-extension source carries an
    // identity (`wc…`, `md…`, `mk…`, `mkak…`) no source here can open. The
    // export wrote the same title on the Mihon side under the extension id,
    // so fold the payload row onto the derived document instead of writing it
    // a second time.
    final legacy = legacyIdentityForMihonId(m.source);
    final legacyKey =
        legacy == null ? null : legacyKeyFromMihonUrl(m.source, m.url);
    if (legacyKey != null) rekeyedFrom[legacyKey] = derived.key;

    Bookmark? legacyRow;
    if (legacyKey != null) {
      final raw = payloadSavedByKey.remove(legacyKey);
      // The payload row's chapter ids are the legacy source's, not the
      // extension's - normalize before merging or restored read state would
      // never match a chapter the extension reports.
      if (raw != null) {
        legacyRow = legacyReadStateForExtension(legacy!, raw);
      }
    }
    final payloadRow = payloadSavedByKey.remove(derived.key);
    // The payload doc is richer than the Mihon view, so it stays the base
    // (unchanged Koma-to-Koma precedence); the re-homed built-in row only
    // contributes what it alone carries (unsaved-tier progress, categories).
    final incoming = payloadRow != null
        ? (legacyRow == null
            ? payloadRow
            : mergeBookmarks(payloadRow, legacyRow))
        : (legacyRow == null ? derived : mergeBookmarks(derived, legacyRow));

    // Mihon backups can include non-library entries (favorite == false) that
    // only have reading history. Keep those in the device-local tier unless
    // the Koma payload explicitly saved the title.
    if (!m.favorite && payloadRow == null) {
      writeLocal(incoming);
    } else {
      writeSaved(incoming);
    }
    _collectChapters(m, derived, chapterRecords, historyEvents);
    for (final t in m.tracking) {
      final trackerId = trackerIdForMihonSyncId(t.syncId);
      if (trackerId != null && t.mediaId > 0) {
        mihonTrackers[(derived.key, trackerId)] = BackupTrackerMapping(
          bookmarkKey: derived.key,
          tracker: trackerId,
          remoteId: t.mediaId,
        );
      }
    }
    final payloadMode = payloadModes.remove(derived.key) ??
        (legacyKey == null ? null : payloadModes.remove(legacyKey));
    if (payloadMode != null) {
      modes[derived.key] = payloadMode;
    } else if (readerModeNameForViewer(m.viewer) case final mode?) {
      modes[derived.key] = mode;
    }
  }
  // Payload rows with no Mihon entry (legacy source-less, keyless) still
  // restore - they are complete documents. A row from a legacy pre-extension
  // source is re-homed onto its extension identity first, so it lands on the
  // same document that side would write instead of an unopenable duplicate.
  for (final b in payloadSavedByKey.values) {
    final rehomed = rehomeLegacyBookmark(b);
    if (rehomed == null) {
      writeSaved(b);
      continue;
    }
    rekeyedFrom[b.key] = rehomed.key;
    if (legacyIdentityForBookmark(b) case final identity?) {
      noteLegacyStub(identity);
    }
    writeSaved(rehomed);
  }

  if (payload != null) {
    for (final b in payload.local) {
      final canonical = rekeyedBookmark(b, canonicalBookmarkKey(b));
      // Unsaved progress from a legacy source follows the title to the
      // extension, exactly like the saved tier - otherwise "Continue reading"
      // points at a key no reader can resolve.
      final row = rehomeLegacyBookmark(canonical) ?? canonical;
      if (row.key != b.key) rekeyedFrom[b.key] = row.key;
      writeLocal(row);
    }
    for (final c in payload.chapters) {
      chapterRecords.add(c.withBookmarkKey(rekey(c.bookmarkKey)));
    }
  }

  // Rows restored through the loops above never all passed through the Mihon
  // loop, so their per-series reader modes would be lost. Copy every
  // remaining payload mode into the plan (through the same key remapping) so
  // a Koma-to-Koma restore stays lossless; keys already set keep their value
  // (the payload value already wins there).
  payloadModes.forEach((key, mode) {
    final target = rekey(key);
    if (!modes.containsKey(target)) modes[target] = mode;
  });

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

  final obsoleteKeys = <String>[
    for (final entry in legacyCurrentKeysByCanonical.entries)
      if (savedWriteIndex.containsKey(entry.key)) ...entry.value,
  ];

  return RestorePlan(
    savedWrites: savedWrites,
    localWrites: localWrites,
    mergedCount: merged,
    addedCount: added,
    skippedCount: skipped,
    skippedSample: skippedSample,
    readerSeriesModes: modes,
    defaultReaderMode: payload?.defaultReaderMode ?? '',
    // Mihon history is the ONLY per-chapter timestamp source, so it has to
    // seed the reading log too: before this, a Mihon restore left Reading
    // Stats and Unfold empty because the log only ever read the Koma payload.
    // Payload events follow the same key remapping as the rows they point at.
    readingEvents: [
      for (final event in payload?.readingEvents ?? const <ReadEventEntry>[])
        ReadEventEntry(
          timestamp: event.timestamp,
          bookmarkKey: rekey(event.bookmarkKey),
          chapterId: event.chapterId,
        ),
      ...historyEvents,
    ],
    mangaPreferencesJson: prefsApply ? payload.mangaPreferencesJson : null,
    // Both tiers are keyed by bookmark key, so a legacy key would silently
    // drop its baseline / tracker link once the bookmark is re-keyed.
    updateBaselines: {
      for (final entry
          in (payload?.updateBaselines ?? const <String, int>{}).entries)
        rekey(entry.key): entry.value,
    },
    trackerMappings: [
      for (final mapping in {
        ...mihonTrackers,
        for (final mapping
            in payload?.trackerMappings ?? const <BackupTrackerMapping>[])
          if (mapping.remoteId > 0)
            (rekey(mapping.bookmarkKey), mapping.tracker): BackupTrackerMapping(
              bookmarkKey: rekey(mapping.bookmarkKey),
              tracker: mapping.tracker,
              remoteId: mapping.remoteId,
              remoteEntryId: mapping.remoteEntryId,
            ),
      }.values)
        mapping,
    ],
    wipeFirst: input.replace,
    categoriesSeen: categoriesSeen,
    schemaSkipped: schemaSkipped,
    unsupportedSourceManga: unsupportedSourceManga,
    chapters: chapterRecords,
    stubSources: stubSources,
    mihonMemo: payload?.mihonMemo ?? const {},
    extensionRepos: extensionRepos,
    mutedUpdates: [
      for (final k in payload?.mutedUpdates ?? const <String>[]) rekey(k),
    ],
    libraryDisplayPrefs: payload?.libraryDisplayPrefs ?? const {},
    sourcePreferences: (payload?.sourcePreferences.isNotEmpty ?? false)
        ? payload!.sourcePreferences
        : _sourcePreferencesFromMihon(input.mihon.sourcePreferences),
    obsoleteKeys: obsoleteKeys,
    extensionSettings: payload?.extensionSettings ?? const {},
  );
}

Map<String, Map<String, Object?>> _sourcePreferencesFromMihon(
  List<MihonBackupSourcePreferences> list,
) {
  if (list.isEmpty) return const {};
  final out = <String, Map<String, Object?>>{};
  for (final sp in list) {
    final sourceId = sp.sourceKey.startsWith('source_')
        ? 'mihon_${sp.sourceKey.substring('source_'.length)}'
        : sp.sourceKey;
    final map = <String, Object?>{};
    for (final pref in sp.prefs) {
      map[pref.key] = pref.value;
    }
    if (map.isNotEmpty) {
      out[sourceId] = map;
    }
  }
  return out;
}

/// One missing extension and how many titles in a [RestorePlan] depend on it.
class GroupedMissingSource {
  const GroupedMissingSource({
    required this.sourceId,
    required this.name,
    required this.titleCount,
  });

  final String sourceId;
  final String name;
  final int titleCount;
}

/// Groups [RestorePlan.stubSources] into one row per missing extension with
/// its title count (sorted by count descending, then name).
List<GroupedMissingSource> groupedMissingSources(RestorePlan plan) {
  if (plan.stubSources.isEmpty) return const [];
  final counts = <String, int>{};
  for (final b in plan.savedWrites) {
    counts[b.sourceId] = (counts[b.sourceId] ?? 0) + 1;
  }
  for (final b in plan.localWrites) {
    counts[b.sourceId] = (counts[b.sourceId] ?? 0) + 1;
  }
  final out = <GroupedMissingSource>[
    for (final stub in plan.stubSources)
      () {
        final id = 'mihon_${stub.sourceId}';
        final label = stub.name.trim().isNotEmpty ? stub.name.trim() : id;
        return GroupedMissingSource(
          sourceId: id,
          name: label,
          titleCount: counts[id] ?? 0,
        );
      }(),
  ];
  out.sort((a, b) {
    final cmp = b.titleCount.compareTo(a.titleCount);
    return cmp != 0 ? cmp : a.name.toLowerCase().compareTo(b.name.toLowerCase());
  });
  return out;
}
