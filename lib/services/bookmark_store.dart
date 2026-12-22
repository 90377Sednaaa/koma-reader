import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../models/bookmark.dart';
import 'koma_database.dart';

/// Device-local SQLite persistence for the user's saved library bookmarks.
///
/// Replaces cloud storage with a 100% local-first store backed by
/// [KomaDatabase], with an optional [inMemory] mode for unit/widget tests.
class BookmarkStore {
  BookmarkStore({
    SharedPreferences? prefs,
    KomaDatabase? db,
    this.inMemory = false,
  })  : _prefsOverride = prefs,
        _dbOverride = db;

  /// In-memory store for tests (no disk or SQLite I/O).
  BookmarkStore.inMemory({List<Bookmark> seed = const []})
      : _prefsOverride = null,
        _dbOverride = null,
        inMemory = true {
    for (final b in seed) {
      _rows[b.key] = b;
    }
    _loaded = true;
  }

  static const String storageKey = 'saved_bookmarks_v1';

  final SharedPreferences? _prefsOverride;
  final KomaDatabase? _dbOverride;
  final bool inMemory;

  SharedPreferences? _prefs;
  bool _loaded = false;
  Future<void>? _loading;
  final Map<String, Bookmark> _rows = {};
  final StreamController<List<Bookmark>> _controller =
      StreamController<List<Bookmark>>.broadcast();

  bool get _useDatabase =>
      !inMemory && (_dbOverride != null || _prefsOverride == null);
  KomaDatabase get _db => _dbOverride ?? KomaDatabase.instance;

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  Future<void> _ensureLoaded() {
    if (_loaded) return Future<void>.value();
    return _loading ??= _loadInternal();
  }

  Future<void> _loadInternal() async {
    try {
      if (inMemory) {
        _loaded = true;
        return;
      }
      if (_useDatabase) {
        final db = await _db.open();
        if (db != null) {
          final rows = await db.query(
            KomaDatabase.tableBookmarks,
            columns: ['key', 'payload'],
          );
          for (final row in rows) {
            final key = row['key'];
            final raw = row['payload'];
            if (key is! String || raw is! String || raw.isEmpty) continue;
            try {
              final decoded = jsonDecode(raw);
              if (decoded is Map<String, dynamic>) {
                _rows.putIfAbsent(key, () => Bookmark.fromMap(key, decoded));
              }
            } catch (_) {
              // Corrupt single row degrades cleanly without dropping others.
            }
          }
          // Keep the legacy blob read path until the table is populated (e.g.
          // fresh v3 DB migrating a SharedPreferences-only library).
          if (_rows.isEmpty) {
            final legacy =
                await _db.readString(storageKey, legacyPrefs: _prefsOverride);
            if (legacy != null && legacy.isNotEmpty) {
              _decodeBlobIntoRows(legacy);
              if (_rows.isNotEmpty) {
                await _upsertSqlRows(db, _rows.values);
              }
              await _db.remove(storageKey);
            }
          }
          return;
        }
      }
      // Headless fallback (no SQLite factory registered) or prefs-only override.
      final prefs = await _ensurePrefs();
      final raw = prefs.getString(storageKey);
      if (raw != null && raw.isNotEmpty) {
        _decodeBlobIntoRows(raw);
      }
    } finally {
      _loaded = true;
      _loading = null;
    }
  }

  void _decodeBlobIntoRows(String raw) {
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      decoded.forEach((key, value) {
        if (value is Map<String, dynamic>) {
          _rows.putIfAbsent(key, () => Bookmark.fromMap(key, value));
        }
      });
    } catch (_) {
      // Corrupt payload degrades cleanly rather than crashing startup.
    }
  }

  static Map<String, Object?> _sqlRow(Bookmark b) => {
        'key': b.key,
        'payload': jsonEncode(
          {
            ...b.toMap(),
            'updatedAt': b.updatedAt.toIso8601String(),
          },
          toEncodable: (obj) => obj is DateTime ? obj.toIso8601String() : obj,
        ),
        'updated_at_ms': b.updatedAt.millisecondsSinceEpoch,
        'title': b.title,
        'status': b.status,
        'source_id': b.sourceId,
        'date_added_ms': b.updatedAt.millisecondsSinceEpoch,
      };

  Future<void> _upsertSqlRows(
    DatabaseExecutor db,
    Iterable<Bookmark> bookmarks,
  ) async {
    final list = bookmarks is List<Bookmark> ? bookmarks : bookmarks.toList();
    if (list.isEmpty) return;
    if (list.length == 1) {
      await db.insert(
        KomaDatabase.tableBookmarks,
        _sqlRow(list.single),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
      return;
    }
    final batch = db.batch();
    for (final b in list) {
      batch.insert(
        KomaDatabase.tableBookmarks,
        _sqlRow(b),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  Future<void> _deleteSqlKeys(
    DatabaseExecutor db,
    Iterable<String> keys,
  ) async {
    final list = keys is List<String> ? keys : keys.toList();
    if (list.isEmpty) return;
    if (list.length == 1) {
      await db.delete(
        KomaDatabase.tableBookmarks,
        where: 'key = ?',
        whereArgs: [list.single],
      );
      return;
    }
    final batch = db.batch();
    for (final key in list) {
      batch.delete(
        KomaDatabase.tableBookmarks,
        where: 'key = ?',
        whereArgs: [key],
      );
    }
    await batch.commit(noResult: true);
  }

  Future<List<Bookmark>> loadBookmarks() async {
    await _ensureLoaded();
    return _rows.values.toList(growable: false);
  }

  /// Emits the persisted bookmarks on subscription and whenever mutations land.
  Stream<List<Bookmark>> streamBookmarks() async* {
    await _ensureLoaded();
    yield _rows.values.toList(growable: false);
    await for (final list in _controller.stream) {
      yield list;
    }
  }

  Future<void> upsertBookmark(Bookmark bookmark) async {
    await _ensureLoaded();
    _rows[bookmark.key] = bookmark;
    if (!inMemory) {
      if (_useDatabase) {
        final db = await _db.executor;
        if (db != null) {
          try {
            await _upsertSqlRows(db, [bookmark]);
          } catch (_) {
            if (_db.activeTransaction != null) rethrow;
          }
          _emit();
          return;
        }
      }
      await _persistPrefs();
    }
    _emit();
  }

  Future<void> deleteBookmark(String key) async {
    await _ensureLoaded();
    if (_rows.remove(key) == null) return;
    if (!inMemory) {
      if (_useDatabase) {
        final db = await _db.executor;
        if (db != null) {
          try {
            await _deleteSqlKeys(db, [key]);
          } catch (_) {
            if (_db.activeTransaction != null) rethrow;
          }
          _emit();
          return;
        }
      }
      await _persistPrefs();
    }
    _emit();
  }

  Future<void> upsertBookmarks(List<Bookmark> bookmarks) async {
    if (bookmarks.isEmpty) return;
    await _ensureLoaded();
    for (final b in bookmarks) {
      _rows[b.key] = b;
    }
    if (!inMemory) {
      if (_useDatabase) {
        final db = await _db.executor;
        if (db != null) {
          try {
            await _upsertSqlRows(db, bookmarks);
          } catch (_) {
            if (_db.activeTransaction != null) rethrow;
          }
          _emit();
          return;
        }
      }
      await _persistPrefs();
    }
    _emit();
  }

  Future<void> deleteAllBookmarks(Iterable<String> keys) async {
    await _ensureLoaded();
    final removed = <String>[];
    for (final key in keys) {
      if (_rows.remove(key) != null) removed.add(key);
    }
    if (removed.isEmpty) return;
    if (!inMemory) {
      if (_useDatabase) {
        final db = await _db.executor;
        if (db != null) {
          try {
            await _deleteSqlKeys(db, removed);
          } catch (_) {
            if (_db.activeTransaction != null) rethrow;
          }
          _emit();
          return;
        }
      }
      await _persistPrefs();
    }
    _emit();
  }

  void _emit() {
    if (!_controller.isClosed) {
      _controller.add(_rows.values.toList(growable: false));
    }
  }

  Future<void> _persistPrefs() async {
    if (inMemory) return;
    final payload = {
      for (final entry in _rows.entries)
        entry.key: {
          ...entry.value.toMap(),
          'updatedAt': entry.value.updatedAt.toIso8601String(),
        },
    };
    try {
      final encoded = jsonEncode(
        payload,
        toEncodable: (obj) => obj is DateTime ? obj.toIso8601String() : obj,
      );
      final prefs = await _ensurePrefs();
      await prefs.setString(storageKey, encoded);
    } catch (_) {
      // Best-effort persistence: in-memory map keeps serving this session.
    }
  }
}
