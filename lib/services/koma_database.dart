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
  static const int _dbVersion = 3;

  static const String _tableKv = 'kv_store';

  /// Per-chapter rows, keyed by `(bookmark_key, chapter_id)`.
  static const String tableChapters = 'chapters';

  /// Per-bookmark rows, keyed by `key`.
  static const String tableBookmarks = 'bookmarks';

  /// Column list for [tableChapters], in `ChapterRecord` order.
  static const List<String> chapterColumns = [
    'bookmark_key',
    'chapter_id',
    'name',
    'number',
    'scanlator',
    'read',
    'bookmarked',
    'last_page_read',
    'source_order',
    'date_upload_ms',
    'last_read_ms',
    'read_duration_ms',
  ];

  final DatabaseFactory? _factoryOverride;
  final String? _customPath;

  Database? _db;
  Future<Database?>? _opening;
  bool _unavailable = false;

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
            // WAL allows concurrent reads while writing and reduces fsync stalls.
            if (_customPath != inMemoryDatabasePath) {
              try {
                await db.rawQuery('PRAGMA journal_mode = WAL');
              } catch (_) {}
            }
          },
          onCreate: (db, version) async {
            await _createKvTable(db);
            await _createChaptersTable(db);
            await _createBookmarksTable(db);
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
        PRIMARY KEY (bookmark_key, chapter_id)
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_chapters_bookmark_order '
      'ON $tableChapters (bookmark_key, source_order)',
    );
  }

  static Future<void> _createBookmarksTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE $tableBookmarks (
        key TEXT PRIMARY KEY,
        payload TEXT NOT NULL,
        updated_at_ms INTEGER NOT NULL DEFAULT 0
      )
    ''');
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
    final db = await _ensureOpen();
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
    final db = await _ensureOpen();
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
    final db = await _ensureOpen();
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
