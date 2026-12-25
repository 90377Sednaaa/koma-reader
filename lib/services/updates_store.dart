import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../providers/updates_provider.dart';
import 'koma_database.dart';

/// Persisted store for notification updates and last-checked timestamp.
///
/// Backed by the normalized `updates` table in [KomaDatabase] (schema v6) so
/// single-title checks, dismissals, and bookmark removals execute O(1) row
/// writes instead of re-encoding an entire JSON blob. Falls back transparently
/// to `SharedPreferences` when SQLite is unavailable in headless tests or when
/// an explicit [SharedPreferences] override is injected.
class UpdatesStore {
  UpdatesStore({SharedPreferences? prefs, KomaDatabase? db})
      : _prefsOverride = prefs,
        _dbOverride = db;

  static const String storageKey = 'persisted_updates';
  static const String lastCheckKey = 'last_updates_check';

  final SharedPreferences? _prefsOverride;
  final KomaDatabase? _dbOverride;
  SharedPreferences? _prefs;
  bool _loaded = false;

  final Map<String, TitleUpdate> _updates = {};
  DateTime? _lastCheck;

  bool get _useDatabase => _dbOverride != null || _prefsOverride == null;
  KomaDatabase get _db => _dbOverride ?? KomaDatabase.instance;

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  /// Map of bookmark key -> TitleUpdate.
  Map<String, TitleUpdate> get all => Map.unmodifiable(_updates);

  /// Timestamp when updates were last checked across the library.
  DateTime? get lastCheck => _lastCheck;

  static Map<String, Object?> _toRow(TitleUpdate u) => {
        'bookmark_key': u.key,
        'title': u.title,
        'cover_url': u.coverUrl,
        'mal_id': u.malId,
        'source_id': u.sourceId,
        'source_key': u.sourceKey,
        'new_count': u.newCount,
        'started': u.started ? 1 : 0,
        'latest_label': u.latestLabel,
        'latest_index': u.latestIndex,
        'checked_at_ms': u.checkedAt.millisecondsSinceEpoch,
        'chapters_json': u.chapters.isEmpty
            ? '[]'
            : jsonEncode([for (final c in u.chapters) c.toJson()]),
      };

  static TitleUpdate _fromRow(Map<String, Object?> row) {
    final checkedMs = (row['checked_at_ms'] as num?)?.toInt() ?? 0;
    final rawChapters = row['chapters_json'] as String?;
    final chapters = <ChapterUpdateEntry>[];
    if (rawChapters != null && rawChapters.isNotEmpty && rawChapters != '[]') {
      try {
        final decoded = jsonDecode(rawChapters);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map<String, dynamic>) {
              final entry = ChapterUpdateEntry.fromJson(item);
              if (entry.chapterId.isNotEmpty) {
                chapters.add(entry);
              }
            }
          }
        }
      } catch (_) {}
    }
    return TitleUpdate(
      key: (row['bookmark_key'] as String?) ?? '',
      title: (row['title'] as String?) ?? '',
      coverUrl: (row['cover_url'] as String?) ?? '',
      malId: (row['mal_id'] as num?)?.toInt() ?? 0,
      sourceId: (row['source_id'] as String?) ?? '',
      sourceKey: (row['source_key'] as String?) ?? '',
      newCount: (row['new_count'] as num?)?.toInt() ?? 0,
      started: ((row['started'] as num?)?.toInt() ?? 0) != 0,
      latestLabel: (row['latest_label'] as String?) ?? '',
      latestIndex: (row['latest_index'] as num?)?.toInt() ?? 0,
      checkedAt: checkedMs > 0
          ? DateTime.fromMillisecondsSinceEpoch(checkedMs)
          : DateTime.now(),
      chapters: chapters,
    );
  }

  /// Directly deletes a single title's update row from SQLite (used for
  /// orphan cleanup when a bookmark is removed outside [UpdatesProvider]).
  static Future<void> deleteRowByKey(
    String key, {
    KomaDatabase? db,
  }) async {
    if (key.isEmpty) return;
    final database = await (db ?? KomaDatabase.instance).open();
    if (database == null) return;
    try {
      await database.delete(
        KomaDatabase.tableUpdates,
        where: 'bookmark_key = ?',
        whereArgs: [key],
      );
    } catch (_) {}
  }

  /// Loads persisted updates and lastCheck from disk. Safe to call repeatedly.
  Future<void> load() async {
    final prefs = await _ensurePrefs();
    final lastCheckRaw = prefs.getString(lastCheckKey);
    if (lastCheckRaw != null) {
      _lastCheck = DateTime.tryParse(lastCheckRaw);
    }

    _updates.clear();

    if (_useDatabase) {
      final db = await _db.open();
      if (db != null) {
        final rows = await db.query(KomaDatabase.tableUpdates);
        if (rows.isNotEmpty) {
          for (final row in rows) {
            final update = _fromRow(row);
            if (update.key.isNotEmpty) {
              _updates[update.key] = update;
            }
          }
        } else {
          // One-time fallback migration if legacy SharedPreferences still has
          // a pre-SQLite `persisted_updates` JSON blob.
          final legacyRaw = prefs.getString(storageKey);
          if (legacyRaw != null && legacyRaw.isNotEmpty) {
            _decodeJsonIntoMap(legacyRaw, _updates);
            if (_updates.isNotEmpty) {
              await _writeTableSnapshot(db, _updates);
            }
            try {
              await prefs.remove(storageKey);
            } catch (_) {}
          }
        }
        _loaded = true;
        return;
      }
    }

    final raw = prefs.getString(storageKey);
    if (raw != null && raw.isNotEmpty) {
      _decodeJsonIntoMap(raw, _updates);
    }
    _loaded = true;
  }

  static void _decodeJsonIntoMap(
    String raw,
    Map<String, TitleUpdate> target,
  ) {
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      for (final entry in decoded.entries) {
        if (entry.value is Map<String, dynamic>) {
          target[entry.key] =
              TitleUpdate.fromJson(entry.value as Map<String, dynamic>);
        }
      }
    } catch (e) {
      debugPrint('Failed to decode persisted updates: $e');
    }
  }

  Future<void> _writeTableSnapshot(
    Database db,
    Map<String, TitleUpdate> updates,
  ) async {
    await db.transaction((txn) async {
      final existingRows = await txn.query(
        KomaDatabase.tableUpdates,
        columns: const ['bookmark_key'],
      );
      final staleKeys = <String>[
        for (final row in existingRows)
          if (row['bookmark_key'] is String &&
              !updates.containsKey(row['bookmark_key'] as String))
            row['bookmark_key'] as String,
      ];
      for (var i = 0; i < staleKeys.length; i += 500) {
        final chunk = staleKeys.sublist(
          i,
          (i + 500).clamp(0, staleKeys.length),
        );
        final placeholders = List.filled(chunk.length, '?').join(', ');
        await txn.delete(
          KomaDatabase.tableUpdates,
          where: 'bookmark_key IN ($placeholders)',
          whereArgs: chunk,
        );
      }

      var batch = txn.batch();
      var pending = 0;
      for (final update in updates.values) {
        if (update.key.isEmpty) continue;
        batch.insert(
          KomaDatabase.tableUpdates,
          _toRow(update),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
        pending++;
        if (pending >= 500) {
          await batch.commit(noResult: true);
          batch = txn.batch();
          pending = 0;
        }
      }
      if (pending > 0) {
        await batch.commit(noResult: true);
      }
    });
  }

  Future<void> _saveLegacyPrefsBlob(SharedPreferences prefs) async {
    final mapToEncode = <String, dynamic>{
      for (final entry in _updates.entries) entry.key: entry.value.toJson(),
    };
    await prefs.setString(storageKey, jsonEncode(mapToEncode));
  }

  /// Persists [updates] and optionally updates the [lastCheck] timestamp.
  Future<void> save(
    Map<String, TitleUpdate> updates, {
    DateTime? lastCheck,
  }) async {
    if (!_loaded) await load();

    if (!identical(_updates, updates)) {
      _updates
        ..clear()
        ..addAll(updates);
    }

    if (lastCheck != null) {
      _lastCheck = lastCheck;
    }

    try {
      final prefs = await _ensurePrefs();
      if (_useDatabase) {
        final db = await _db.open();
        if (db != null) {
          await _writeTableSnapshot(db, _updates);
        } else {
          await _saveLegacyPrefsBlob(prefs);
        }
      } else {
        await _saveLegacyPrefsBlob(prefs);
      }
      if (_lastCheck != null) {
        await prefs.setString(lastCheckKey, _lastCheck!.toIso8601String());
      }
    } catch (e) {
      debugPrint('Failed to save persisted updates: $e');
    }
  }

  /// O(1) single-row upsert for one refreshed title.
  Future<void> upsertOne(
    TitleUpdate update, {
    DateTime? lastCheck,
  }) async {
    if (!_loaded) await load();
    if (update.key.isEmpty) return;
    _updates[update.key] = update;
    if (lastCheck != null) {
      _lastCheck = lastCheck;
    }

    try {
      final prefs = await _ensurePrefs();
      if (_useDatabase) {
        final db = await _db.open();
        if (db != null) {
          await db.insert(
            KomaDatabase.tableUpdates,
            _toRow(update),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
          if (_lastCheck != null) {
            await prefs.setString(lastCheckKey, _lastCheck!.toIso8601String());
          }
          return;
        }
      }
      await _saveLegacyPrefsBlob(prefs);
      if (_lastCheck != null) {
        await prefs.setString(lastCheckKey, _lastCheck!.toIso8601String());
      }
    } catch (e) {
      debugPrint('Failed to upsert persisted update: $e');
    }
  }

  /// Prunes updates whose keys are no longer present in [validKeys].
  Future<void> prune(Set<String> validKeys) async {
    if (!_loaded) await load();

    final removed = _updates.keys.where((k) => !validKeys.contains(k)).toList();
    if (removed.isEmpty) return;

    for (final key in removed) {
      _updates.remove(key);
    }

    try {
      if (_useDatabase) {
        final db = await _db.open();
        if (db != null) {
          await db.transaction((txn) async {
            for (var i = 0; i < removed.length; i += 500) {
              final chunk = removed.sublist(
                i,
                (i + 500).clamp(0, removed.length),
              );
              final placeholders = List.filled(chunk.length, '?').join(', ');
              await txn.delete(
                KomaDatabase.tableUpdates,
                where: 'bookmark_key IN ($placeholders)',
                whereArgs: chunk,
              );
            }
          });
          return;
        }
      }
      await save(_updates);
    } catch (e) {
      debugPrint('Failed to prune persisted updates: $e');
    }
  }

  /// Removes an individual update key from persistence in O(1).
  Future<void> remove(String key) async {
    if (!_loaded) await load();
    final existed = _updates.remove(key) != null;

    try {
      if (_useDatabase) {
        final db = await _db.open();
        if (db != null) {
          await db.delete(
            KomaDatabase.tableUpdates,
            where: 'bookmark_key = ?',
            whereArgs: [key],
          );
          return;
        }
      }
      if (existed) {
        await save(_updates);
      }
    } catch (e) {
      debugPrint('Failed to remove persisted update: $e');
    }
  }
}

/// In-memory stand-in for UpdatesStore used in tests.
class InMemoryUpdatesStore extends UpdatesStore {
  InMemoryUpdatesStore([Map<String, TitleUpdate>? seeded]) {
    if (seeded != null) {
      _updates.addAll(seeded);
    }
    _loaded = true;
  }

  @override
  Future<void> load() async {}

  @override
  Future<void> save(
    Map<String, TitleUpdate> updates, {
    DateTime? lastCheck,
  }) async {
    if (!identical(_updates, updates)) {
      _updates
        ..clear()
        ..addAll(updates);
    }
    if (lastCheck != null) {
      _lastCheck = lastCheck;
    }
  }

  @override
  Future<void> upsertOne(
    TitleUpdate update, {
    DateTime? lastCheck,
  }) async {
    if (update.key.isEmpty) return;
    _updates[update.key] = update;
    if (lastCheck != null) {
      _lastCheck = lastCheck;
    }
  }

  @override
  Future<void> prune(Set<String> validKeys) async {
    _updates.removeWhere((k, _) => !validKeys.contains(k));
  }

  @override
  Future<void> remove(String key) async {
    _updates.remove(key);
  }
}
