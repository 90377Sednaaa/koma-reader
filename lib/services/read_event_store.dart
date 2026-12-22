import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import 'koma_database.dart';

/// One recorded completed-chapter occurrence: when a chapter finished,
/// for which title. The timestamp is what the stats screen adds over
/// the plain completed-chapter lists (which carry no dates).
class ReadEventEntry {
  const ReadEventEntry({
    required this.timestamp,
    required this.bookmarkKey,
    required this.chapterId,
  });

  final DateTime timestamp;
  final String bookmarkKey;
  final String chapterId;
}

/// Device-local log of completed chapters, fed from
/// [BookmarkProvider]'s chapter-completed broadcast.
///
/// Backed by the relational `reading_events` SQLite table in [KomaDatabase]
/// (v4+) for O(1) single-row inserts and atomic batch operations, with
/// transparent fallback to `SharedPreferences` in headless tests. A chapter
/// counts ONCE per title, ever - re-reading or re-marking never inflates stats.
class ReadEventStore {
  ReadEventStore({
    SharedPreferences? prefs,
    KomaDatabase? db,
    this.cap = 20000,
  })  : _prefsOverride = prefs,
        _dbOverride = db;

  /// Legacy storage key backing the log prior to DB v4 and in headless prefs mode.
  static const String storageKey = 'reading_events';

  /// Newest entries kept on write; oldest are pruned.
  final int cap;

  final SharedPreferences? _prefsOverride;
  final KomaDatabase? _dbOverride;
  SharedPreferences? _prefs;
  bool _loaded = false;
  Future<void>? _loading;

  final List<ReadEventEntry> _entries = [];
  final Set<String> _seen = {};

  bool get _useDatabase => _dbOverride != null || _prefsOverride == null;
  KomaDatabase get _db => _dbOverride ?? KomaDatabase.instance;

  /// Chronological (oldest first).
  List<ReadEventEntry> get entries => List.unmodifiable(_entries);

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  Future<DatabaseExecutor?> _openSqlExecutor() async {
    if (!_useDatabase) return null;
    return _db.executor;
  }

  Future<void> _withSqlTxn(
    Future<void> Function(DatabaseExecutor txn) body,
  ) async {
    final active = _db.activeTransaction;
    if (active != null) {
      await body(active);
      return;
    }
    final sqlDb = await _openSqlDb();
    if (sqlDb == null) return;
    await sqlDb.transaction((txn) => body(txn));
  }

  void _parseLegacyPayload(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        for (final element in decoded) {
          if (element is! Map) continue;
          final ts = element['ts']?.toString();
          final k = element['k']?.toString();
          final c = element['c']?.toString();
          if (ts == null || k == null || c == null || k.isEmpty) continue;
          final time = DateTime.tryParse(ts);
          if (time == null) continue;
          final dedupeKey = '$k\u0000$c';
          if (!_seen.add(dedupeKey)) continue;
          _entries.add(
            ReadEventEntry(timestamp: time, bookmarkKey: k, chapterId: c),
          );
        }
        _entries.sort((a, b) => a.timestamp.compareTo(b.timestamp));
      }
    } catch (_) {
      // Corrupt payloads degrade to an empty log.
    }
  }

  /// Decodes persisted entries into memory. Safe to call repeatedly;
  /// writes call it first so a stray early write cannot wipe the log.
  Future<void> load() {
    if (_loaded) return Future<void>.value();
    final inflight = _loading;
    if (inflight != null) return inflight;
    final future = _loadInternal();
    _loading = future;
    return future.whenComplete(() {
      if (identical(_loading, future)) _loading = null;
    });
  }

  Future<void> _loadInternal() async {
    final nextEntries = <ReadEventEntry>[];
    final nextSeen = <String>{};

    final sqlDb = await _openSqlDb();
    if (sqlDb != null) {
      final rows = await sqlDb.query(
        KomaDatabase.tableReadingEvents,
        orderBy: 'timestamp_ms ASC',
      );
      for (final row in rows) {
        final k = row['bookmark_key'] as String? ?? '';
        final c = row['chapter_id'] as String? ?? '';
        final tsMs = (row['timestamp_ms'] as num?)?.toInt();
        if (k.isEmpty || tsMs == null) continue;
        final dedupeKey = '$k\u0000$c';
        if (!nextSeen.add(dedupeKey)) continue;
        nextEntries.add(ReadEventEntry(
          timestamp: DateTime.fromMillisecondsSinceEpoch(tsMs),
          bookmarkKey: k,
          chapterId: c,
        ));
      }

      if (nextEntries.isEmpty) {
        // One-time migration for any unmigrated SharedPreferences/kv_store blob.
        final legacyRaw =
            await _db.readString(storageKey, legacyPrefs: _prefsOverride);
        if (legacyRaw != null && legacyRaw.isNotEmpty) {
          _entries
            ..clear()
            ..addAll(nextEntries);
          _seen
            ..clear()
            ..addAll(nextSeen);
          _parseLegacyPayload(legacyRaw);
          if (_entries.isNotEmpty) {
            await _insertRowsSql(sqlDb, _entries);
          }
          await _db.remove(storageKey);
          _loaded = true;
          return;
        }
      }
      _entries
        ..clear()
        ..addAll(nextEntries);
      _seen
        ..clear()
        ..addAll(nextSeen);
      _loaded = true;
      return;
    }

    final String? raw;
    if (_useDatabase) {
      raw = await _db.readString(storageKey, legacyPrefs: _prefsOverride);
    } else {
      final prefs = await _ensurePrefs();
      raw = prefs.getString(storageKey);
    }
    _entries.clear();
    _seen.clear();
    if (raw != null && raw.isNotEmpty) {
      _parseLegacyPayload(raw);
    }
    _loaded = true;
  }

  /// Appends one completed-chapter occurrence unless this title+chapter
  /// was already recorded. Prunes to [cap] newest on write.
  Future<void> record(
    DateTime timestamp,
    String bookmarkKey,
    String chapterId,
  ) async {
    if (!_loaded) await load();
    final dedupeKey = '$bookmarkKey\u0000$chapterId';
    if (_seen.contains(dedupeKey)) return;
    _seen.add(dedupeKey);
    final entry = ReadEventEntry(
      timestamp: timestamp,
      bookmarkKey: bookmarkKey,
      chapterId: chapterId,
    );
    if (_entries.isEmpty || !entry.timestamp.isBefore(_entries.last.timestamp)) {
      _entries.add(entry);
    } else {
      // Binary-insert out-of-order entries without resorting the full list.
      var lo = 0;
      var hi = _entries.length;
      while (lo < hi) {
        final mid = (lo + hi) >> 1;
        if (_entries[mid].timestamp.isAfter(entry.timestamp)) {
          hi = mid;
        } else {
          lo = mid + 1;
        }
      }
      _entries.insert(lo, entry);
    }

    final pruned = _pruneToCap();

    final sqlDb = await _openSqlDb();
    if (sqlDb != null) {
      try {
        await sqlDb.insert(
          KomaDatabase.tableReadingEvents,
          {
            'bookmark_key': entry.bookmarkKey,
            'chapter_id': entry.chapterId,
            'timestamp_ms': entry.timestamp.millisecondsSinceEpoch,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
        if (pruned.isNotEmpty) {
          await _deleteRowsSql(sqlDb, pruned);
        }
      } catch (_) {}
      return;
    }
    await _persistLegacy();
  }

  List<ReadEventEntry> _pruneToCap() {
    if (_entries.length <= cap) return const [];
    final excess = _entries.length - cap;
    final pruned = _entries.sublist(0, excess);
    for (final removed in pruned) {
      _seen.remove('${removed.bookmarkKey}\u0000${removed.chapterId}');
    }
    _entries.removeRange(0, excess);
    return pruned;
  }

  /// Appends many occurrences in ONE transaction / write.
  Future<void> recordAll(Iterable<ReadEventEntry> events) async {
    if (!_loaded) await load();
    final added = <ReadEventEntry>[];
    var needsSort = false;
    var tail = _entries.isEmpty ? null : _entries.last.timestamp;
    for (final event in events) {
      if (event.bookmarkKey.isEmpty) continue;
      final dedupeKey = '${event.bookmarkKey}\u0000${event.chapterId}';
      if (!_seen.add(dedupeKey)) continue;
      if (tail != null && event.timestamp.isBefore(tail)) {
        needsSort = true;
      } else {
        tail = event.timestamp;
      }
      _entries.add(event);
      added.add(event);
    }
    if (added.isEmpty) return;
    if (needsSort) {
      _entries.sort((a, b) => a.timestamp.compareTo(b.timestamp));
    }

    final pruned = _pruneToCap();

    final sqlDb = await _openSqlExecutor();
    if (sqlDb != null) {
      try {
        await _withSqlTxn((txn) async {
          final batch = txn.batch();
          for (final e in added) {
            batch.insert(
              KomaDatabase.tableReadingEvents,
              {
                'bookmark_key': e.bookmarkKey,
                'chapter_id': e.chapterId,
                'timestamp_ms': e.timestamp.millisecondsSinceEpoch,
              },
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
          for (final p in pruned) {
            batch.delete(
              KomaDatabase.tableReadingEvents,
              where: 'bookmark_key = ? AND chapter_id = ?',
              whereArgs: [p.bookmarkKey, p.chapterId],
            );
          }
          await batch.commit(noResult: true);
        });
      } catch (_) {
        if (_db.activeTransaction != null) rethrow;
      }
      return;
    }
    await _persistLegacy();
  }

  /// Re-keys the log so events recorded against a legacy document key follow
  /// their bookmark onto its canonical key.
  ///
  /// Idempotent: entries whose key is absent from [keyMap] are skipped, so an
  /// interrupted migration can safely run again.
  Future<void> rekey(Map<String, String> keyMap) async {
    if (keyMap.isEmpty) return;
    if (!_loaded) await load();
    final affectedOldKeys = <String>{};
    final remapped = <ReadEventEntry>[];
    final nextEntries = <ReadEventEntry>[];
    final nextSeen = <String>{};
    var changed = false;

    for (final entry in _entries) {
      final target = keyMap[entry.bookmarkKey];
      final effectiveKey =
          (target != null && target != entry.bookmarkKey) ? target : entry.bookmarkKey;
      if (effectiveKey != entry.bookmarkKey) {
        changed = true;
        affectedOldKeys.add(entry.bookmarkKey);
      }
      final dedupeKey = '$effectiveKey\u0000${entry.chapterId}';
      if (!nextSeen.add(dedupeKey)) continue;
      final updated = effectiveKey == entry.bookmarkKey
          ? entry
          : ReadEventEntry(
              timestamp: entry.timestamp,
              bookmarkKey: effectiveKey,
              chapterId: entry.chapterId,
            );
      nextEntries.add(updated);
      if (effectiveKey != entry.bookmarkKey) {
        remapped.add(updated);
      }
    }
    if (!changed) return;

    _entries
      ..clear()
      ..addAll(nextEntries);
    _seen
      ..clear()
      ..addAll(nextSeen);

    final sqlDb = await _openSqlExecutor();
    if (sqlDb != null) {
      try {
        await _withSqlTxn((txn) async {
          final batch = txn.batch();
          for (final oldKey in affectedOldKeys) {
            batch.delete(
              KomaDatabase.tableReadingEvents,
              where: 'bookmark_key = ?',
              whereArgs: [oldKey],
            );
          }
          for (final entry in remapped) {
            batch.insert(
              KomaDatabase.tableReadingEvents,
              {
                'bookmark_key': entry.bookmarkKey,
                'chapter_id': entry.chapterId,
                'timestamp_ms': entry.timestamp.millisecondsSinceEpoch,
              },
              conflictAlgorithm: ConflictAlgorithm.ignore,
            );
          }
          await batch.commit(noResult: true);
        });
      } catch (_) {
        if (_db.activeTransaction != null) rethrow;
      }
      return;
    }
    await _persistLegacy();
  }

  /// Drops every reading event (replace-mode restore).
  Future<void> clear() async {
    if (!_loaded) await load();
    _entries.clear();
    _seen.clear();
    final sqlDb = await _openSqlExecutor();
    if (sqlDb != null) {
      try {
        await sqlDb.delete(KomaDatabase.tableReadingEvents);
        await _db.remove(storageKey);
      } catch (_) {
        if (_db.activeTransaction != null) rethrow;
      }
      return;
    }
    await _persistLegacy();
  }

  static Future<void> _insertRowsSql(
    Database db,
    Iterable<ReadEventEntry> rows,
  ) async {
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final e in rows) {
        batch.insert(
          KomaDatabase.tableReadingEvents,
          {
            'bookmark_key': e.bookmarkKey,
            'chapter_id': e.chapterId,
            'timestamp_ms': e.timestamp.millisecondsSinceEpoch,
          },
          conflictAlgorithm: ConflictAlgorithm.ignore,
        );
      }
      await batch.commit(noResult: true);
    });
  }

  static Future<void> _deleteRowsSql(
    Database db,
    Iterable<ReadEventEntry> rows,
  ) async {
    await db.transaction((txn) async {
      final batch = txn.batch();
      for (final e in rows) {
        batch.delete(
          KomaDatabase.tableReadingEvents,
          where: 'bookmark_key = ? AND chapter_id = ?',
          whereArgs: [e.bookmarkKey, e.chapterId],
        );
      }
      await batch.commit(noResult: true);
    });
  }

  Future<Database?> _openSqlDb() async {
    if (!_useDatabase) return null;
    return _db.open();
  }

  Future<void> _persistLegacy() async {
    final payload = jsonEncode([
      for (final e in _entries)
        {'ts': e.timestamp.toIso8601String(), 'k': e.bookmarkKey, 'c': e.chapterId},
    ]);
    try {
      if (_useDatabase) {
        await _db.writeString(storageKey, payload, fallbackPrefs: _prefsOverride);
      } else {
        final prefs = await _ensurePrefs();
        await prefs.setString(storageKey, payload);
      }
    } catch (_) {
      // Persistence is best-effort; memory keeps serving this session.
    }
  }
}
