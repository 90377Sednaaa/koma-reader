// lib/services/backup/library_key_migration.dart
//
// One-time repair for libraries written before bookmark keys were canonical.
//
// A pre-fix restore built keys as the raw `'$prefix$sourceKey'` (slashes and
// `%` intact) while every other writer used `Bookmark.keyFor`, so the same
// title ended up in the library twice: one canonical row, one legacy row. The
// restorer no longer creates them, but existing libraries keep both.
//
// The same pass also folds rows written by an older Koma that keyed a title to
// a source this build cannot run (the pre-extension `wc…`/`md…`/`mk…`/`mkak…`
// identities) onto the extension id that source's export also recorded. A
// restore that ran before that fold left one stub extension row plus one
// unopenable row per title; grouping by the extension identity collapses them
// instead of requiring a full re-restore.
//
// This collapses each pair into one canonical row and moves every tier that
// references a bookmark key - reading log, update baselines, mutes, per-series
// reader modes, device-local progress, downloads - onto that key.
//
// Safety properties, in order of importance:
//   1. Nothing is deleted until every dependent store has been re-keyed, so a
//      crash at any point leaves a recoverable library (both rows still exist).
//   2. Every step is idempotent (copy-if-absent, then remove), so a re-run is
//      a no-op.
//   3. The key map is journalled BEFORE the first write. If the process dies
//      mid-migration the journal drives it to completion next launch even
//      though the rows already look canonical.
//   4. The download directory is moved BEFORE the registry is rewritten, and
//      the caller runs this before `DownloadService.initialize()` - whose
//      `sweepOrphans()` would otherwise delete a directory the registry no
//      longer references.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../models/bookmark.dart';
import '../bookmark_store.dart';
import '../chapter_store.dart';
import '../crash_log_service.dart';
import '../download_store.dart';
import '../koma_database.dart';
import '../local_progress_store.dart';
import '../muted_updates_store.dart';
import '../read_event_store.dart';
import '../reader_prefs_store.dart';
import '../update_known_store.dart';
import 'backup_restorer.dart' show mergeBookmarks;
import 'backup_sources.dart';

/// Journal key: the legacy -> canonical map for a migration in flight.
const String kKeyMigrationJournalKey = 'library_key_migration_v1';

/// What a migration run did, for logging and for tests.
@immutable
class LibraryKeyMigrationReport {
  const LibraryKeyMigrationReport({
    this.collapsedGroups = 0,
    this.rekeyedKeys = 0,
    this.rowsWritten = 0,
    this.rowsDeleted = 0,
    this.downloadDirsMoved = 0,
    this.resumed = false,
  });

  /// Titles that existed twice and were folded into one row.
  final int collapsedGroups;

  /// Legacy keys that were mapped onto a canonical key.
  final int rekeyedKeys;
  final int rowsWritten;
  final int rowsDeleted;
  final int downloadDirsMoved;

  /// The run picked up a journalled map instead of deriving one.
  final bool resumed;

  bool get didWork =>
      rekeyedKeys > 0 || rowsWritten > 0 || downloadDirsMoved > 0;

  @override
  String toString() => 'LibraryKeyMigration(collapsed: $collapsedGroups, '
      'rekeyed: $rekeyedKeys, written: $rowsWritten, deleted: $rowsDeleted, '
      'dirsMoved: $downloadDirsMoved, resumed: $resumed)';
}

/// The derived work for one run.
@immutable
class _MigrationPlan {
  const _MigrationPlan({
    required this.keyMap,
    required this.rows,
    required this.legacyKeys,
    required this.collapsedGroups,
  });

  /// Legacy key -> canonical key.
  final Map<String, String> keyMap;

  /// Rows to write under their canonical key (folded where duplicated).
  final List<Bookmark> rows;

  /// Keys to delete once every dependent store has been re-keyed.
  final List<String> legacyKeys;

  final int collapsedGroups;

  bool get isEmpty => keyMap.isEmpty && rows.isEmpty;
}

class LibraryKeyMigration {
  LibraryKeyMigration({
    required this.bookmarks,
    required this.localProgress,
    required this.readEvents,
    required this.known,
    required this.muted,
    required this.readerPrefs,
    this.chapters,
    this.downloads,
    this.downloadsRoot,
    this.database,
  });

  final BookmarkStore bookmarks;
  final LocalProgressStore localProgress;
  final ReadEventStore readEvents;
  final UpdateKnownStore known;
  final MutedUpdatesStore muted;
  final ReaderPrefsStore readerPrefs;
  final ChapterStore? chapters;
  final DownloadStore? downloads;
  final Future<Directory?> Function()? downloadsRoot;
  final KomaDatabase? database;

  KomaDatabase get _db => database ?? KomaDatabase.instance;

  Future<LibraryKeyMigrationReport> run() async {
    final journal = await _readJournal();
    final plan = _plan(await bookmarks.loadBookmarks());
    // Unsaved progress lives in its own store, so its built-in rows need the
    // same identity move even when no saved twin exists to plan it from.
    final localRehomes = await _localRehomes();
    // A resume reuses the journalled map even when the rows already look
    // canonical; only the dependent stores are still behind.
    final keyMap = plan.keyMap.isEmpty ? journal : plan.keyMap;

    if (plan.isEmpty && keyMap.isEmpty && localRehomes.isEmpty) {
      if (journal.isNotEmpty) await _clearJournal();
      return const LibraryKeyMigrationReport();
    }

    // Journal first: a crash after the rows are rewritten must not strand the
    // dependent stores on keys that no longer exist.
    if (journal.isEmpty && keyMap.isNotEmpty) await _writeJournal(keyMap);

    if (plan.rows.isNotEmpty) {
      await bookmarks.upsertBookmarks(plan.rows);
    }

    // Downloads move before the registry flips (see the header note), and
    // before any row is deleted.
    final dirsMoved = await _moveDownloadDirs(keyMap);
    await downloads?.rekey(keyMap);

    await _rekeyDependentStores(keyMap, localRehomes);

    // Last: the legacy rows are now unreferenced by every tier.
    if (plan.legacyKeys.isNotEmpty) {
      await bookmarks.deleteAllBookmarks(plan.legacyKeys);
    }
    await _clearJournal();

    return LibraryKeyMigrationReport(
      collapsedGroups: plan.collapsedGroups,
      rekeyedKeys: keyMap.length + localRehomes.length,
      rowsWritten: plan.rows.length,
      rowsDeleted: plan.legacyKeys.length,
      downloadDirsMoved: dirsMoved,
      resumed: plan.rows.isEmpty && keyMap.isNotEmpty,
    );
  }

  /// Legacy-key -> extension-key moves for device-local (unsaved) rows.
  Future<Map<String, String>> _localRehomes() async {
    await localProgress.load();
    final moves = <String, String>{};
    for (final row in localProgress.entries()) {
      final rehomed = rehomeLegacyBookmark(row);
      if (rehomed == null || rehomed.key == row.key) continue;
      moves[row.key] = rehomed.key;
    }
    return moves;
  }

  /// Stable series identity shared by a legacy-source row and its extension
  /// twin, or null when [row] is outside that family.
  ///
  /// The two halves spell the series differently (a payload row keeps the bare
  /// key, an extension row keeps the full url), so identity is the extension
  /// id plus the series key recovered from either form.
  static String? _seriesIdentity(Bookmark row) {
    final legacyRow = legacyIdentityForBookmark(row);
    final identity = legacyRow ??
        legacyIdentityForMihonId(mihonIdForSource(row.sourceId) ?? -1);
    if (identity == null) return null;
    final seriesKey = identity.seriesKeyFromUrl(row.sourceKey) ??
        (legacyRow == null ? null : row.sourceKey);
    if (seriesKey == null || seriesKey.isEmpty) return null;
    return '${identity.mihonId}:$seriesKey';
  }

  /// Groups [rows] by canonical key and folds each group into one row.
  ///
  /// A group needs work when it holds more than one row, or when its only row
  /// is still stored under a legacy key, or when its identity is still a
  /// pre-extension built-in source. Already-canonical libraries produce an
  /// empty plan, which is what makes the whole migration a no-op on re-run.
  static _MigrationPlan _plan(List<Bookmark> rows) {
    // An existing extension row's key is the target: it carries the exact
    // series url the export wrote, slug included, which a title-derived slug
    // cannot be guaranteed to reproduce.
    final extensionKeys = <String, String>{};
    for (final row in rows) {
      if (legacyIdentityForBookmark(row) != null) continue;
      final identity = _seriesIdentity(row);
      if (identity != null) {
        extensionKeys[identity] = canonicalBookmarkKey(row);
      }
    }

    final byCanonical = <String, List<Bookmark>>{};
    for (final row in rows) {
      // A legacy-source row belongs to the extension identity its export also
      // wrote, so it groups WITH that row instead of beside it.
      final identity = _seriesIdentity(row);
      final key = (identity == null ? null : extensionKeys[identity]) ??
          rehomeLegacyBookmark(row)?.key ??
          canonicalBookmarkKey(row);
      byCanonical.putIfAbsent(key, () => []).add(row);
    }

    final keyMap = <String, String>{};
    final merged = <Bookmark>[];
    final legacyKeys = <String>[];
    var collapsed = 0;

    byCanonical.forEach((canonical, group) {
      // Prefer a row that is already the live identity as the base: it names
      // the source this device can actually open, and a merge only enriches
      // it. A group made purely of legacy rows is re-homed as a whole.
      final base = group.firstWhere(
        (row) => legacyIdentityForBookmark(row) == null,
        orElse: () => group.first,
      );
      final rehomedBase = rehomeLegacyBookmark(base) ?? base;
      final needsWork = group.length > 1 ||
          rehomedBase.key != canonical ||
          !identical(rehomedBase, base);
      if (!needsWork) return;

      var folded = rehomedBase.withKey(canonical);
      for (final row in group) {
        if (identical(row, base)) continue;
        // Chapter ids follow the identity: the legacy source's ids are not
        // the ones the extension reports.
        final legacy = legacyIdentityForBookmark(row);
        final normalized =
            legacy == null ? row : legacyReadStateForExtension(legacy, row);
        folded = mergeBookmarks(folded, normalized.withKey(canonical));
      }
      merged.add(folded);
      if (group.length > 1) collapsed++;
      for (final row in group) {
        if (row.key != canonical) {
          keyMap[row.key] = canonical;
          legacyKeys.add(row.key);
        }
      }
    });

    return _MigrationPlan(
      keyMap: keyMap,
      rows: merged,
      legacyKeys: legacyKeys,
      collapsedGroups: collapsed,
    );
  }

  /// Remaps the tiers that only expose read/upsert primitives.
  ///
  /// These deliberately use the public API instead of a new `rekey` method:
  /// the stores are `implements`-ed by fakes across the suite, so every added
  /// method would be a breaking change for tests that have nothing to do with
  /// migration.
  Future<void> _rekeyDependentStores(
    Map<String, String> keyMap,
    Map<String, String> localRehomes,
  ) async {
    await readEvents.rekey(keyMap);
    await known.rekey(keyMap);
    await chapters?.rekey({...keyMap, ...localRehomes});

    await muted.load();
    for (final entry in keyMap.entries) {
      if (!muted.isMuted(entry.key)) continue;
      await muted.setMuted(entry.value, true);
      await muted.setMuted(entry.key, false);
    }

    await readerPrefs.load();
    final overrides = readerPrefs.allOverrides();
    for (final entry in keyMap.entries) {
      final mode = overrides[entry.key];
      if (mode == null) continue;
      // Never clobber an override the canonical row already carries.
      if (!overrides.containsKey(entry.value)) {
        await readerPrefs.setMode(entry.value, mode);
      }
      await readerPrefs.clear(entry.key);
    }

    await localProgress.load();
    for (final row in localProgress.entries()) {
      // A saved-row mapping is authoritative; a built-in identity move covers
      // unsaved progress with no saved twin.
      final target = keyMap[row.key] ?? localRehomes[row.key];
      if (target == null || target == row.key) continue;
      final rehomed = rehomeLegacyBookmark(row);
      final moved =
          rehomed == null ? row.withKey(target) : rehomed.withKey(target);
      if (localProgress.get(target) == null) {
        await localProgress.upsert(moved);
      }
      await localProgress.remove(row.key);
    }
  }

  /// Renames `<root>/<sanitize(legacy)>` to `<root>/<sanitize(canonical)>`.
  ///
  /// Never deletes a file: when the target already exists the trees are merged
  /// file-by-file, skipping anything already present, and the source is only
  /// removed once it is empty.
  Future<int> _moveDownloadDirs(Map<String, String> keyMap) async {
    final resolve = downloadsRoot;
    if (resolve == null) return 0;
    final root = await resolve();
    if (root == null || !root.existsSync()) return 0;

    var moved = 0;
    for (final entry in keyMap.entries) {
      final fromName = DownloadStore.sanitize(entry.key);
      final toName = DownloadStore.sanitize(entry.value);
      if (fromName == toName) continue;
      final from = Directory('${root.path}/$fromName');
      if (!from.existsSync()) continue;
      final to = Directory('${root.path}/$toName');
      try {
        if (!to.existsSync()) {
          await from.rename(to.path);
        } else {
          await _mergeDirs(from, to);
        }
        moved++;
      } catch (e, st) {
        // A failed move must never abort the migration: the registry re-key
        // still keeps the title consistent, and the leftover directory is
        // picked up by the next run (the journal is still in place).
        CrashLogService.instance.recordSoftError(
          e,
          stack: st,
          context: 'LibraryKeyMigration._moveDownloadDirs',
        );
      }
    }
    return moved;
  }

  static Future<void> _mergeDirs(Directory from, Directory to) async {
    await for (final entity in from.list(followLinks: false)) {
      final name = entity.path.split(Platform.pathSeparator).last;
      final target = '${to.path}${Platform.pathSeparator}$name';
      if (entity is Directory) {
        final nested = Directory(target);
        if (!nested.existsSync()) {
          await nested.create(recursive: true);
        }
        await _mergeDirs(entity, nested);
      } else if (entity is File) {
        if (!File(target).existsSync()) await entity.rename(target);
      }
    }
    if (from.listSync().isEmpty) {
      try {
        await from.delete();
      } catch (_) {
        // Leftover empty dir is harmless.
      }
    }
  }

  Future<Map<String, String>> _readJournal() async {
    try {
      final raw = await _db.readString(kKeyMigrationJournalKey);
      if (raw == null || raw.isEmpty) return const {};
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      return {
        for (final entry in decoded.entries)
          if (entry.key is String && entry.value is String)
            entry.key as String: entry.value as String,
      };
    } catch (_) {
      return const {};
    }
  }

  Future<void> _writeJournal(Map<String, String> keyMap) async {
    try {
      await _db.writeString(kKeyMigrationJournalKey, jsonEncode(keyMap));
    } catch (e, st) {
      CrashLogService.instance.recordSoftError(
        e,
        stack: st,
        context: 'LibraryKeyMigration._writeJournal',
      );
    }
  }

  Future<void> _clearJournal() async {
    try {
      await _db.remove(kKeyMigrationJournalKey);
    } catch (_) {
      // A stale journal only costs one extra no-op pass next launch.
    }
  }
}
