import 'dart:async';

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
  static const int _dbVersion = 1;
  static const String _tableKv = 'kv_store';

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
            await db.execute('''
              CREATE TABLE $_tableKv (
                store_key TEXT PRIMARY KEY,
                payload TEXT NOT NULL,
                updated_at INTEGER NOT NULL
              )
            ''');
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
