import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'crash_log_service.dart';

/// App-wide SQLite persistence layer backing Koma's growing JSON stores
/// (`BookmarkStore`, `DownloadStore`, `ReadEventStore`, `UpdatesStore`,
/// `LocalProgressStore`, `LocalTrackerRepository`, `MangaMetadataService`).
///
/// Moving bulky collections out of Android `SharedPreferences` avoids parsing
/// multi-megabyte XML on cold boot and rewriting the entire prefs file on every
/// mutation. On first read of any key, any legacy payload still present in
/// `SharedPreferences` is automatically migrated into SQLite and removed from
/// `SharedPreferences`.
///
/// In headless unit/widget tests where no `sqflite` factory is registered,
/// operations fall back transparently to `SharedPreferences` so existing tests
/// keep working without extra setup.
class KomaDatabase {
  KomaDatabase({
    DatabaseFactory? factory,
    String? pathOverride,
  })  : _factoryOverride = factory,
        _customPath = pathOverride;

  static KomaDatabase instance = KomaDatabase();

  static const String _dbName = 'koma_store_v1.db';

  /// Schema version. Bump for every structural change and add an [onUpgrade]
  /// branch; the file name stays put so existing devices keep their library.
  ///
  /// v2 adds the `chapters` table: per-chapter read state, page progress,
  /// bookmarks and ordering. Before it, a series carried one `page` and a flat
  /// `completedChapterIds` list, which cannot express "read ch.1-5, stopped on
  /// page 12 of ch.6".
  ///
  /// v3 adds the `bookmarks` table so single-bookmark writes do not re-encode
  /// and rewrite the entire library JSON blob in `kv_store`.
  ///
  /// v4 adds `reading_events`, `download_titles`, and `downloads` tables so
  /// high-churn reading history and download mutations execute O(1) row writes
  /// instead of re-encoding and rewriting entire JSON blobs.
  ///
  /// v5 adds `memo` to `chapters` so cold reader opens from `ChapterStore` can
  /// resolve page lists for memo-dependent Mihon extensions without blocking on
  /// a chapter-list HTTP scrape first.
  ///
  /// v6 promotes `updates` and `manga_metadata` out of `kv_store` JSON blobs
  /// into indexed per-key tables so update sweeps and metadata prefetching execute
  /// O(1) row writes with bounded SQL LRU eviction instead of rewriting full blobs.
  /// v7 adds `update_errors` so library update failures persist with real
  /// error types/messages across restarts and surface in `UpdateErrorsScreen`.
  /// v8 adds `reading_history` for dedicated day-grouped reading history with
  /// real session duration, enables `PRAGMA foreign_keys = ON`, adds FK cascade
  /// on `downloads -> download_titles`, partial unread index on `chapters`,
  /// and hot columns (`title`, `status`, `source_id`, `date_added_ms`) on
  /// `bookmarks`.
  /// v9 adds `chapters_json` to `updates` so per-chapter update entries
  /// persist across restarts for the Mihon-style Updates feed.
  static const int _dbVersion = 9;

  static const String _tableKv = 'kv_store';

  /// Per-chapter rows, keyed by `(bookmark_key, chapter_id)`.
  static const String tableChapters = 'chapters';

  /// Per-bookmark rows, keyed by `key`.
  static const String tableBookmarks = 'bookmarks';

  /// Per-completed-chapter reading events, keyed by `(bookmark_key, chapter_id)`.
  static const String tableReadingEvents = 'reading_events';

  /// Per-title download metadata/catalog rows, keyed by `bookmark_key`.
  static const String tableDownloadTitles = 'download_titles';

  /// Per-chapter downloaded entries, keyed by `(bookmark_key, chapter_id)`.
  static const String tableDownloads = 'downloads';

  /// Per-bookmark chapter update notifications, keyed by `bookmark_key`.
  static const String tableUpdates = 'updates';

  /// Per-series cached AniList/source metadata, keyed by `cache_key` with
  /// recency-indexed LRU eviction.
  static const String tableMangaMetadata = 'manga_metadata';

  /// Persisted library update check errors, keyed by `bookmark_key`.
  static const String tableUpdateErrors = 'update_errors';

  /// Dedicated reading history rows with cumulative foreground read duration,
  /// keyed by `(bookmark_key, chapter_id)`.
  static const String tableReadingHistory = 'reading_history';

  final DatabaseFactory? _factoryOverride;
  final String? _customPath;

  Database? _db;
  Future<Database?>? _opening;
  bool _unavailable = false;

  static final Object _txnZoneKey = Object();

  /// Active transaction executor scoped to the current [Zone] by
  /// [runInTransaction], or null outside a transaction.
  DatabaseExecutor? get activeTransaction =>
      Zone.current[_txnZoneKey] as DatabaseExecutor?;

  /// Returns the current Zone-scoped transaction executor when inside
  /// [runInTransaction], otherwise opens the SQLite database (or returns null
  /// in headless tests).
  Future<DatabaseExecutor?> get executor async =>
      activeTransaction ?? await _ensureOpen();

  /// Runs [action] inside a single SQLite transaction propagated via [Zone] so
  /// nested store helpers (`BookmarkStore`, `ChapterStore`, `ReadEventStore`,
  /// `KomaDatabase.readString/writeString/remove`) share the same transaction
  /// without deadlocking. Falls back to calling [action] directly when SQLite
  /// is unavailable in headless tests.
  Future<T> runInTransaction<T>(Future<T> Function() action) async {
    if (activeTransaction != null) {
      return action();
    }
    final db = await _ensureOpen();
    if (db == null) {
      return action();
    }
    return db.transaction<T>(
      (txn) => runZoned(action, zoneValues: {_txnZoneKey: txn}),
    );
  }

  /// True once SQLite has been opened successfully in this process.
  bool get isOpen => _db != null && _db!.isOpen;

  Future<Database?> _ensureOpen() {
    if (_unavailable) return Future<Database?>.value(null);
    if (_db != null && _db!.isOpen) return Future<Database?>.value(_db);
    return _opening ??= _openInternal().whenComplete(() => _opening = null);
  }

  Future<Database?> _openInternal() async {
    try {
      final factory = _factoryOverride ?? databaseFactory;
      final String dbPath;
      if (_customPath != null) {
        dbPath = _customPath;
      } else {
        final dir = await factory.getDatabasesPath();
        dbPath = p.join(dir, _dbName);
      }
      final db = await factory.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: _dbVersion,
          onConfigure: (db) async {
            // Enable SQLite FK enforcement so cascading deletes work reliably.
            try {
              await db.execute('PRAGMA foreign_keys = ON');
            } catch (_) {}
            // WAL allows concurrent reads while writing and reduces fsync stalls.
            // NORMAL synchronous + busy_timeout + MEMORY temp_store keep
            // concurrent download/update writes fast and lock-safe under WAL.
            if (_customPath != inMemoryDatabasePath) {
              try {
                await db.rawQuery('PRAGMA journal_mode = WAL');
                await db.execute('PRAGMA synchronous = NORMAL');
                await db.execute('PRAGMA busy_timeout = 5000');
                await db.execute('PRAGMA temp_store = MEMORY');
              } catch (_) {}
            } else {
              try {
                await db.execute('PRAGMA busy_timeout = 5000');
              } catch (_) {}
            }
          },
          onCreate: (db, version) async {
            await _createKvTable(db);
            await _createChaptersTable(db);
            await _createBookmarksTable(db);
            await _createReadingEventsTable(db);
            await _createDownloadsTables(db);
            await _createUpdatesTable(db);
            await _createMangaMetadataTable(db);
            await _createUpdateErrorsTable(db);
            await _createReadingHistoryTable(db);
          },
          onUpgrade: (db, oldVersion, newVersion) async {
            if (oldVersion < 2) {
              await _createChaptersTable(db);
              await _backfillChapters(db);
            }
            if (oldVersion < 3) {
              await _createBookmarksTable(db);
              await _backfillBookmarks(db);
            }
            if (oldVersion < 4) {
              await _createReadingEventsTable(db);
              await _backfillReadingEvents(db);
              await _createDownloadsTables(db);
              await _backfillDownloads(db);
            }
            if (oldVersion < 5) {
              await _addChapterMemoColumnIfMissing(db);
            }
            if (oldVersion < 6) {
              await _createUpdatesTable(db);
              await _backfillUpdates(db);
              await _createMangaMetadataTable(db);
              await _backfillMangaMetadata(db);
            }
            if (oldVersion < 7) {
              await _createUpdateErrorsTable(db);
            }
            if (oldVersion < 8) {
              await _createReadingHistoryTable(db);
              await _createUnreadChaptersIndex(db);
              await _upgradeBookmarksHotColumns(db);
              await _upgradeDownloadsForeignKey(db);
            }
            if (oldVersion < 9) {
              await _addUpdatesChaptersColumnIfMissing(db);
            }
          },
        ),
      );
      _db = db;
      return db;
    } catch (e, st) {
      // Headless Flutter tests without sqflite_common_ffi hit
      // MissingPluginException / StateError; degrade gracefully to prefs.
      _unavailable = true;
      if (!kDebugMode) {
        CrashLogService.instance.recordSoftError(
          e,
          stack: st,
          context: 'KomaDatabase.open',
        );
      }
      return null;
    }
  }

  static Future<void> _createUpdateErrorsTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableUpdateErrors (
        bookmark_key TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        cover_url TEXT NOT NULL,
        source_id TEXT NOT NULL,
        source_key TEXT NOT NULL,
        error_type TEXT NOT NULL,
        error_message TEXT NOT NULL,
        occurred_at_ms INTEGER NOT NULL
      )
    ''');
  }

  static Future<void> _createReadingHistoryTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableReadingHistory (
        bookmark_key TEXT NOT NULL,
        chapter_id TEXT NOT NULL,
        title TEXT NOT NULL DEFAULT '',
        cover_url TEXT NOT NULL DEFAULT '',
        source_id TEXT NOT NULL DEFAULT '',
        source_key TEXT NOT NULL DEFAULT '',
        chapter_label TEXT NOT NULL DEFAULT '',
        chapter_number REAL NOT NULL DEFAULT 0,
        last_read_ms INTEGER NOT NULL,
        read_duration_ms INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (bookmark_key, chapter_id)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_reading_history_last_read '
      'ON $tableReadingHistory (last_read_ms DESC)',
    );
  }

  static Future<void> _createUnreadChaptersIndex(DatabaseExecutor db) async {
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_chapters_unread '
      'ON $tableChapters (bookmark_key, source_order) WHERE read = 0',
    );
  }

  static Future<void> _upgradeBookmarksHotColumns(DatabaseExecutor db) async {
    final existing = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
      [tableBookmarks],
    );
    if (existing.isEmpty) {
      await _createBookmarksTable(db);
      return;
    }
    final cols = await db.rawQuery('PRAGMA table_info($tableBookmarks)');
    final names = {for (final r in cols) '${r['name']}'};
    if (!names.contains('title')) {
      await db.execute(
        "ALTER TABLE $tableBookmarks ADD COLUMN title TEXT NOT NULL DEFAULT ''",
      );
    }
    if (!names.contains('status')) {
      await db.execute(
        "ALTER TABLE $tableBookmarks ADD COLUMN status TEXT NOT NULL DEFAULT ''",
      );
    }
    if (!names.contains('source_id')) {
      await db.execute(
        "ALTER TABLE $tableBookmarks ADD COLUMN source_id TEXT NOT NULL DEFAULT ''",
      );
    }
    if (!names.contains('date_added_ms')) {
      await db.execute(
        'ALTER TABLE $tableBookmarks ADD COLUMN date_added_ms INTEGER NOT NULL DEFAULT 0',
      );
    }
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_bookmarks_status_source '
      'ON $tableBookmarks (status, source_id)',
    );
    // Backfill hot columns from existing JSON payloads.
    final rows = await db.query(
      tableBookmarks,
      columns: ['key', 'payload', 'updated_at_ms'],
    );
    if (rows.isEmpty) return;
    final batch = db.batch();
    for (final row in rows) {
      final key = row['key'] as String?;
      final raw = row['payload'] as String?;
      if (key == null || raw == null || raw.isEmpty) continue;
      try {
        final decoded = jsonDecode(raw);
        if (decoded is! Map) continue;
        final updatedMs = (row['updated_at_ms'] as num?)?.toInt() ?? 0;
        batch.update(
          tableBookmarks,
          {
            'title': '${decoded['title'] ?? ''}',
            'status': '${decoded['status'] ?? ''}',
            'source_id': '${decoded['sourceId'] ?? ''}',
            'date_added_ms':
                (decoded['dateAddedMs'] as num?)?.toInt() ?? updatedMs,
          },
          where: 'key = ?',
          whereArgs: [key],
        );
      } catch (_) {}
    }
    await batch.commit(noResult: true);
  }

  static Future<void> _upgradeDownloadsForeignKey(DatabaseExecutor db) async {
    final existingTitles = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
      [tableDownloadTitles],
    );
    final existingDownloads = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
      [tableDownloads],
    );
    if (existingTitles.isEmpty || existingDownloads.isEmpty) {
      await _createDownloadsTables(db);
      return;
    }
    await db.execute(
      'DELETE FROM $tableDownloads '
      'WHERE bookmark_key NOT IN (SELECT bookmark_key FROM $tableDownloadTitles)',
    );
    await db.execute('DROP TABLE IF EXISTS ${tableDownloads}_v8_tmp');
    await db.execute('''
      CREATE TABLE ${tableDownloads}_v8_tmp (
        bookmark_key TEXT NOT NULL,
        chapter_id TEXT NOT NULL,
        chapter_label TEXT NOT NULL DEFAULT '',
        chapter_number REAL NOT NULL DEFAULT 0,
        pages_json TEXT NOT NULL DEFAULT '[]',
        groups_json TEXT,
        bytes INTEGER NOT NULL DEFAULT 0,
        downloaded_at_ms INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (bookmark_key, chapter_id),
        FOREIGN KEY (bookmark_key) REFERENCES $tableDownloadTitles (bookmark_key) ON DELETE CASCADE
      )
    ''');
    await db.execute('''
      INSERT OR IGNORE INTO ${tableDownloads}_v8_tmp (
        bookmark_key, chapter_id, chapter_label, chapter_number,
        pages_json, groups_json, bytes, downloaded_at_ms
      )
      SELECT bookmark_key, chapter_id, chapter_label, chapter_number,
             pages_json, groups_json, bytes, downloaded_at_ms
      FROM $tableDownloads
    ''');
    await db.execute('DROP TABLE $tableDownloads');
    await db.execute(
      'ALTER TABLE ${tableDownloads}_v8_tmp RENAME TO $tableDownloads',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_downloads_bookmark '
      'ON $tableDownloads (bookmark_key)',
    );
  }

  /// The open database, or null when SQLite is unavailable.
  ///
  /// Table-backed stores treat null as "no rows": a headless test without an
  /// ffi factory still runs, it just has no chapter data.
  Future<Database?> open() => _ensureOpen();

  static Future<void> _createKvTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE $_tableKv (
        store_key TEXT PRIMARY KEY,
        payload TEXT NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');
  }

  static Future<void> _createChaptersTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE $tableChapters (
        bookmark_key TEXT NOT NULL,
        chapter_id TEXT NOT NULL,
        name TEXT NOT NULL DEFAULT '',
        number REAL NOT NULL DEFAULT 0,
        scanlator TEXT,
        read INTEGER NOT NULL DEFAULT 0,
        bookmarked INTEGER NOT NULL DEFAULT 0,
        last_page_read INTEGER NOT NULL DEFAULT 0,
        source_order INTEGER NOT NULL DEFAULT 0,
        date_upload_ms INTEGER NOT NULL DEFAULT 0,
        last_read_ms INTEGER NOT NULL DEFAULT 0,
        read_duration_ms INTEGER NOT NULL DEFAULT 0,
        memo TEXT,
        PRIMARY KEY (bookmark_key, chapter_id)
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_chapters_bookmark_order '
      'ON $tableChapters (bookmark_key, source_order)',
    );
    await _createUnreadChaptersIndex(db);
  }

  static Future<void> _addChapterMemoColumnIfMissing(
    DatabaseExecutor db,
  ) async {
    final cols = await db.rawQuery('PRAGMA table_info($tableChapters)');
    final hasMemo = cols.any((row) => row['name'] == 'memo');
    if (!hasMemo) {
      await db.execute('ALTER TABLE $tableChapters ADD COLUMN memo TEXT');
    }
  }

  static Future<void> _createBookmarksTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE $tableBookmarks (
        key TEXT PRIMARY KEY,
        payload TEXT NOT NULL,
        updated_at_ms INTEGER NOT NULL DEFAULT 0,
        title TEXT NOT NULL DEFAULT '',
        status TEXT NOT NULL DEFAULT '',
        source_id TEXT NOT NULL DEFAULT '',
        date_added_ms INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_bookmarks_status_source '
      'ON $tableBookmarks (status, source_id)',
    );
  }

  static Future<void> _createReadingEventsTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE $tableReadingEvents (
        bookmark_key TEXT NOT NULL,
        chapter_id TEXT NOT NULL,
        timestamp_ms INTEGER NOT NULL,
        PRIMARY KEY (bookmark_key, chapter_id)
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_reading_events_ts '
      'ON $tableReadingEvents (timestamp_ms DESC)',
    );
  }

  static Future<void> _createDownloadsTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE $tableDownloadTitles (
        bookmark_key TEXT PRIMARY KEY,
        source_id TEXT NOT NULL DEFAULT '',
        source_key TEXT NOT NULL DEFAULT '',
        title TEXT NOT NULL DEFAULT '',
        cover_url TEXT NOT NULL DEFAULT '',
        metadata_json TEXT,
        entry_meta_json TEXT,
        all_chapters_json TEXT
      )
    ''');
    await db.execute('''
      CREATE TABLE $tableDownloads (
        bookmark_key TEXT NOT NULL,
        chapter_id TEXT NOT NULL,
        chapter_label TEXT NOT NULL DEFAULT '',
        chapter_number REAL NOT NULL DEFAULT 0,
        pages_json TEXT NOT NULL DEFAULT '[]',
        groups_json TEXT,
        bytes INTEGER NOT NULL DEFAULT 0,
        downloaded_at_ms INTEGER NOT NULL DEFAULT 0,
        PRIMARY KEY (bookmark_key, chapter_id),
        FOREIGN KEY (bookmark_key) REFERENCES $tableDownloadTitles (bookmark_key) ON DELETE CASCADE
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_downloads_bookmark '
      'ON $tableDownloads (bookmark_key)',
    );
  }

  static Future<void> _createUpdatesTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableUpdates (
        bookmark_key TEXT PRIMARY KEY,
        title TEXT NOT NULL DEFAULT '',
        cover_url TEXT NOT NULL DEFAULT '',
        mal_id INTEGER NOT NULL DEFAULT 0,
        source_id TEXT NOT NULL DEFAULT '',
        source_key TEXT NOT NULL DEFAULT '',
        new_count INTEGER NOT NULL DEFAULT 0,
        started INTEGER NOT NULL DEFAULT 0,
        latest_label TEXT NOT NULL DEFAULT '',
        latest_index INTEGER NOT NULL DEFAULT 0,
        checked_at_ms INTEGER NOT NULL DEFAULT 0,
        chapters_json TEXT NOT NULL DEFAULT '[]'
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_updates_checked_at '
      'ON $tableUpdates (checked_at_ms DESC)',
    );
  }

  static Future<void> _addUpdatesChaptersColumnIfMissing(
    DatabaseExecutor db,
  ) async {
    final existing = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
      [tableUpdates],
    );
    if (existing.isEmpty) {
      await _createUpdatesTable(db);
      return;
    }
    final cols = await db.rawQuery('PRAGMA table_info($tableUpdates)');
    final names = {for (final r in cols) '${r['name']}'};
    if (!names.contains('chapters_json')) {
      await db.execute(
        "ALTER TABLE $tableUpdates ADD COLUMN chapters_json TEXT NOT NULL DEFAULT '[]'",
      );
    }
  }

  static Future<void> _createMangaMetadataTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableMangaMetadata (
        cache_key TEXT PRIMARY KEY,
        payload TEXT NOT NULL,
        updated_at_ms INTEGER NOT NULL DEFAULT 0
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_manga_metadata_updated '
      'ON $tableMangaMetadata (updated_at_ms DESC)',
    );
  }

  /// Seeds v6 `updates` rows from legacy `kv_store['persisted_updates']`
  /// sequentially, then deletes the legacy blob to prevent resurrection.
  static Future<void> _backfillUpdates(DatabaseExecutor db) async {
    try {
      final rows = await db.query(
        _tableKv,
        columns: ['payload'],
        where: 'store_key = ?',
        whereArgs: const ['persisted_updates'],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final payload = rows.first['payload'];
      if (payload is String && payload.isNotEmpty) {
        final decoded = jsonDecode(payload);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final key = entry.key;
            final value = entry.value;
            if (key is! String || key.isEmpty || value is! Map) continue;
            final checkedAtMs = DateTime.tryParse('${value['checkedAt']}')
                    ?.millisecondsSinceEpoch ??
                0;
            await db.insert(
              tableUpdates,
              {
                'bookmark_key': (value['key'] as String?)?.isNotEmpty == true
                    ? value['key'] as String
                    : key,
                'title': '${value['title'] ?? ''}',
                'cover_url': '${value['coverUrl'] ?? ''}',
                'mal_id': (value['malId'] as num?)?.toInt() ?? 0,
                'source_id': '${value['sourceId'] ?? ''}',
                'source_key': '${value['sourceKey'] ?? ''}',
                'new_count': (value['newCount'] as num?)?.toInt() ?? 0,
                'started': value['started'] == true ? 1 : 0,
                'latest_label': '${value['latestLabel'] ?? ''}',
                'latest_index': (value['latestIndex'] as num?)?.toInt() ?? 0,
                'checked_at_ms': checkedAtMs,
              },
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
        }
      }
      await db.delete(
        _tableKv,
        where: 'store_key = ?',
        whereArgs: const ['persisted_updates'],
      );
    } catch (_) {
      // An upgrade must never fail the open.
    }
  }

  /// Seeds v6 `manga_metadata` rows from legacy
  /// `kv_store['unified_manga_metadata_cache_v2']`, preserving insertion
  /// recency via ascending `updated_at_ms`, then deletes the legacy blob.
  static Future<void> _backfillMangaMetadata(DatabaseExecutor db) async {
    try {
      final rows = await db.query(
        _tableKv,
        columns: ['payload'],
        where: 'store_key = ?',
        whereArgs: const ['unified_manga_metadata_cache_v2'],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final payload = rows.first['payload'];
      if (payload is String && payload.isNotEmpty) {
        final decoded = jsonDecode(payload);
        if (decoded is Map) {
          final entries = decoded.entries.toList();
          // Keep at most the newest 500 entries matching the cache cap.
          final start = entries.length > 500 ? entries.length - 500 : 0;
          final baseMs =
              DateTime.now().millisecondsSinceEpoch - (entries.length - start);
          for (var i = start; i < entries.length; i++) {
            final key = entries[i].key;
            final value = entries[i].value;
            if (key is! String || key.isEmpty || value is! Map) continue;
            await db.insert(
              tableMangaMetadata,
              {
                'cache_key': key,
                'payload': jsonEncode(value),
                'updated_at_ms': baseMs + (i - start),
              },
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
        }
      }
      await db.delete(
        _tableKv,
        where: 'store_key = ?',
        whereArgs: const ['unified_manga_metadata_cache_v2'],
      );
    } catch (_) {
      // An upgrade must never fail the open.
    }
  }

  /// Prunes stale `updates` rows not belonging to [activeBookmarkKeys] and
  /// stale `chapters` rows not belonging to [activeBookmarkKeys] or
  /// [preservedProgressKeys] (demoted local-progress titles).
  ///
  /// Returns `(updatesDeleted, chaptersDeleted)`.
  Future<({int updatesDeleted, int chaptersDeleted})> cleanupOrphanRows({
    required Set<String> activeBookmarkKeys,
    Set<String> preservedProgressKeys = const {},
  }) async {
    final db = await _ensureOpen();
    if (db == null) return (updatesDeleted: 0, chaptersDeleted: 0);

    var updatesDeleted = 0;
    var chaptersDeleted = 0;
    try {
      final keepChapters = <String>{
        ...activeBookmarkKeys,
        ...preservedProgressKeys,
      };
      await db.transaction((txn) async {
        final updateRows = await txn.query(
          tableUpdates,
          columns: const ['bookmark_key'],
        );
        final staleUpdates = <String>[
          for (final row in updateRows)
            if (row['bookmark_key'] is String &&
                !activeBookmarkKeys.contains(row['bookmark_key'] as String))
              row['bookmark_key'] as String,
        ];
        for (var i = 0; i < staleUpdates.length; i += 500) {
          final chunk =
              staleUpdates.sublist(i, (i + 500).clamp(0, staleUpdates.length));
          final placeholders = List.filled(chunk.length, '?').join(', ');
          updatesDeleted += await txn.delete(
            tableUpdates,
            where: 'bookmark_key IN ($placeholders)',
            whereArgs: chunk,
          );
        }

        final chapterKeys = await txn.rawQuery(
          'SELECT DISTINCT bookmark_key FROM $tableChapters',
        );
        final staleChapterKeys = <String>[
          for (final row in chapterKeys)
            if (row['bookmark_key'] is String &&
                !keepChapters.contains(row['bookmark_key'] as String))
              row['bookmark_key'] as String,
        ];
        for (var i = 0; i < staleChapterKeys.length; i += 500) {
          final chunk = staleChapterKeys.sublist(
            i,
            (i + 500).clamp(0, staleChapterKeys.length),
          );
          final placeholders = List.filled(chunk.length, '?').join(', ');
          chaptersDeleted += await txn.delete(
            tableChapters,
            where: 'bookmark_key IN ($placeholders)',
            whereArgs: chunk,
          );
        }
      });
    } catch (e, st) {
      CrashLogService.instance.recordSoftError(
        e,
        stack: st,
        context: 'KomaDatabase.cleanupOrphanRows',
      );
    }
    return (updatesDeleted: updatesDeleted, chaptersDeleted: chaptersDeleted);
  }

  /// Seeds v4 `reading_events` rows from legacy `kv_store['reading_events']`
  /// sequentially, then deletes the legacy blob to prevent resurrection.
  static Future<void> _backfillReadingEvents(DatabaseExecutor db) async {
    try {
      final rows = await db.query(
        _tableKv,
        columns: ['payload'],
        where: 'store_key = ?',
        whereArgs: const ['reading_events'],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final payload = rows.first['payload'];
      if (payload is String && payload.isNotEmpty) {
        final decoded = jsonDecode(payload);
        if (decoded is List) {
          for (final element in decoded) {
            if (element is! Map) continue;
            final ts = element['ts']?.toString();
            final k = element['k']?.toString();
            final c = element['c']?.toString();
            if (ts == null || k == null || c == null || k.isEmpty) continue;
            final time = DateTime.tryParse(ts);
            if (time == null) continue;
            await db.insert(
              tableReadingEvents,
              {
                'bookmark_key': k,
                'chapter_id': c,
                'timestamp_ms': time.millisecondsSinceEpoch,
              },
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
        }
      }
      await db.delete(
        _tableKv,
        where: 'store_key = ?',
        whereArgs: const ['reading_events'],
      );
    } catch (_) {
      // An upgrade must never fail the open.
    }
  }

  /// Seeds v4 `download_titles` and `downloads` rows from legacy
  /// `kv_store['downloads']` sequentially, then deletes the legacy blob.
  static Future<void> _backfillDownloads(DatabaseExecutor db) async {
    try {
      final rows = await db.query(
        _tableKv,
        columns: ['payload'],
        where: 'store_key = ?',
        whereArgs: const ['downloads'],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final payload = rows.first['payload'];
      if (payload is String && payload.isNotEmpty) {
        final decoded = jsonDecode(payload);
        if (decoded is Map) {
          for (final entry in decoded.entries) {
            final key = entry.key;
            final value = entry.value;
            if (key is! String || key.isEmpty || value is! Map) continue;
            await db.insert(
              tableDownloadTitles,
              {
                'bookmark_key': key,
                'source_id': '${value['sourceId'] ?? ''}',
                'source_key': '${value['sourceKey'] ?? ''}',
                'title': '${value['title'] ?? ''}',
                'cover_url': '${value['coverUrl'] ?? ''}',
                'metadata_json': value['metadata'] != null
                    ? jsonEncode(value['metadata'])
                    : null,
                'entry_meta_json': value['entryMeta'] != null
                    ? jsonEncode(value['entryMeta'])
                    : null,
                'all_chapters_json': value['allChapters'] != null
                    ? jsonEncode(value['allChapters'])
                    : null,
              },
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
            final chapters = value['chapters'];
            if (chapters is Map) {
              for (final chEntry in chapters.entries) {
                final chId = chEntry.key;
                final chVal = chEntry.value;
                if (chId is! String || chId.isEmpty || chVal is! Map) continue;
                await db.insert(
                  tableDownloads,
                  {
                    'bookmark_key': key,
                    'chapter_id': chId,
                    'chapter_label': '${chVal['label'] ?? ''}',
                    'chapter_number':
                        (chVal['number'] as num?)?.toDouble() ?? 0.0,
                    'pages_json': jsonEncode(chVal['pages'] ?? const []),
                    'groups_json': chVal['groups'] != null
                        ? jsonEncode(chVal['groups'])
                        : null,
                    'bytes': (chVal['bytes'] as num?)?.toInt() ?? 0,
                    'downloaded_at_ms':
                        (chVal['downloadedAt'] as num?)?.toInt() ?? 0,
                  },
                  conflictAlgorithm: ConflictAlgorithm.ignore,
                );
              }
            }
          }
        }
      }
      await db.delete(
        _tableKv,
        where: 'store_key = ?',
        whereArgs: const ['downloads'],
      );
    } catch (_) {
      // An upgrade must never fail the open.
    }
  }

  /// Seeds v3 `bookmarks` rows from the legacy `saved_bookmarks_v1` blob so an
  /// upgraded device keeps its entire library without re-reading the blob.
  /// Inserts sequentially (never `batch().commit()` inside `onUpgrade`).
  static Future<void> _backfillBookmarks(DatabaseExecutor db) async {
    try {
      final rows = await db.query(
        _tableKv,
        columns: ['payload'],
        where: 'store_key = ?',
        whereArgs: const ['saved_bookmarks_v1'],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final payload = rows.first['payload'];
      if (payload is! String || payload.isEmpty) return;
      final decoded = jsonDecode(payload);
      if (decoded is! Map) return;

      final seed = <Map<String, Object?>>[];
      decoded.forEach((key, value) {
        if (key is! String || key.isEmpty || value is! Map) return;
        final updatedAtMs =
            DateTime.tryParse('${value['updatedAt']}')?.millisecondsSinceEpoch ??
                0;
        seed.add({
          'key': key,
          'payload': jsonEncode(value),
          'updated_at_ms': updatedAtMs,
        });
      });

      for (final row in seed) {
        await db.insert(
          tableBookmarks,
          row,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      // Remove the legacy blob once migrated so clearing the library later
      // never resurrects pre-upgrade bookmarks on the next launch.
      await db.delete(
        _tableKv,
        where: 'store_key = ?',
        whereArgs: const ['saved_bookmarks_v1'],
      );
    } catch (_) {
      // An upgrade must never fail the open.
    }
  }

  /// Seeds v2 chapter rows from the v1 bookmark blob so an upgraded device
  /// keeps the read state it had.
  ///
  /// v1 stored a flat `completedChapterIds` list and one `page` per series, so
  /// this can only recover "these chapters were read" and the resume page of
  /// the last one - chapter names, numbers and scanlators were never persisted.
  /// Best-effort by design: a malformed payload leaves the table empty rather
  /// than failing the open.
  static Future<void> _backfillChapters(DatabaseExecutor db) async {
    try {
      final rows = await db.query(
        _tableKv,
        columns: ['payload'],
        where: 'store_key = ?',
        whereArgs: const ['saved_bookmarks_v1'],
        limit: 1,
      );
      if (rows.isEmpty) return;
      final payload = rows.first['payload'];
      if (payload is! String || payload.isEmpty) return;
      final decoded = jsonDecode(payload);
      if (decoded is! Map) return;

      // Collect first, then insert one by one: `onUpgrade` already runs inside
      // a transaction, and a nested `batch().commit()` there is not portable
      // across sqflite implementations. Sequential inserts inside the existing
      // transaction are, and this only ever runs once per device.
      final seed = <Map<String, Object?>>[];

      void seedChapter(
        String bookmarkKey,
        String chapterId,
        int order, {
        required bool read,
        required bool isLast,
        required int lastPage,
        required int lastReadMs,
      }) {
        seed.add({
          'bookmark_key': bookmarkKey,
          'chapter_id': chapterId,
          'name': '',
          'number': 0,
          'scanlator': null,
          'read': read ? 1 : 0,
          'bookmarked': 0,
          'last_page_read': isLast ? lastPage : 0,
          'source_order': order,
          'date_upload_ms': 0,
          'last_read_ms': isLast ? lastReadMs : 0,
          'read_duration_ms': 0,
        });
      }

      decoded.forEach((key, value) {
        if (key is! String || value is! Map) return;
        final completed = value['completedChapterIds'];
        final ids = <String>[
          if (completed is List)
            for (final id in completed)
              if (id is String && id.isNotEmpty) id,
        ];
        final lastId = value['lastChapterId'];
        final lastPage = (value['page'] as num?)?.toInt() ?? 0;
        final lastReadMs =
            DateTime.tryParse('${value['updatedAt']}')?.millisecondsSinceEpoch ??
                0;

        for (var i = 0; i < ids.length; i++) {
          seedChapter(
            key,
            ids[i],
            i,
            read: true,
            isLast: ids[i] == lastId,
            lastPage: lastPage,
            lastReadMs: lastReadMs,
          );
        }
        if (lastId is String && lastId.isNotEmpty && !ids.contains(lastId)) {
          seedChapter(
            key,
            lastId,
            ids.length,
            read: false,
            isLast: true,
            lastPage: lastPage,
            lastReadMs: lastReadMs,
          );
        }
      });

      for (final row in seed) {
        await db.insert(
          tableChapters,
          row,
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
    } catch (_) {
      // An upgrade must never fail the open.
    }
  }

  /// Reads [key] from SQLite. If absent, checks `SharedPreferences` for
  /// [legacyKey] (defaulting to [key]), migrates it into SQLite, and deletes
  /// the legacy `SharedPreferences` entry so the XML file stays small.
  Future<String?> readString(
    String key, {
    SharedPreferences? legacyPrefs,
    String? legacyKey,
  }) async {
    final effectiveLegacyKey = legacyKey ?? key;
    final db = await executor;
    if (db == null) {
      final prefs = legacyPrefs ?? await SharedPreferences.getInstance();
      return prefs.getString(effectiveLegacyKey);
    }

    try {
      final rows = await db.query(
        _tableKv,
        columns: const ['payload'],
        where: 'store_key = ?',
        whereArgs: [key],
        limit: 1,
      );
      if (rows.isNotEmpty) {
        return rows.first['payload'] as String?;
      }
    } catch (e, st) {
      CrashLogService.instance.recordSoftError(
        e,
        stack: st,
        context: 'KomaDatabase.readString($key)',
      );
    }

    // One-time auto-migration from SharedPreferences.
    try {
      final prefs = legacyPrefs ?? await SharedPreferences.getInstance();
      final legacy = prefs.getString(effectiveLegacyKey);
      if (legacy != null) {
        await writeString(key, legacy);
        await prefs.remove(effectiveLegacyKey);
        return legacy;
      }
    } catch (e, st) {
      CrashLogService.instance.recordSoftError(
        e,
        stack: st,
        context: 'KomaDatabase.migrate($key)',
      );
    }
    return null;
  }

  /// Atomically writes [value] for [key] into SQLite (or falls back to
  /// `SharedPreferences` when SQLite is unavailable in headless tests).
  Future<void> writeString(
    String key,
    String value, {
    SharedPreferences? fallbackPrefs,
    String? legacyKey,
  }) async {
    final db = await executor;
    if (db == null) {
      final prefs = fallbackPrefs ?? await SharedPreferences.getInstance();
      await prefs.setString(legacyKey ?? key, value);
      return;
    }
    await db.insert(
      _tableKv,
      {
        'store_key': key,
        'payload': value,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  /// Removes [key] from SQLite (and from `SharedPreferences` fallback).
  Future<void> remove(
    String key, {
    SharedPreferences? fallbackPrefs,
    String? legacyKey,
  }) async {
    final db = await executor;
    if (db == null) {
      final prefs = fallbackPrefs ?? await SharedPreferences.getInstance();
      await prefs.remove(legacyKey ?? key);
      return;
    }
    await db.delete(
      _tableKv,
      where: 'store_key = ?',
      whereArgs: [key],
    );
  }

  /// Closes the underlying SQLite connection (used in tests).
  Future<void> close() async {
    final db = _db;
    _db = null;
    _unavailable = false;
    if (db != null && db.isOpen) {
      await db.close();
    }
  }
}
