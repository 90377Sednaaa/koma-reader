import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/bookmark.dart';
import 'koma_database.dart';

/// Device-local reading progress for titles the reader never explicitly
/// saved. Reading a chapter auto-records here instead of creating a Firestore
/// bookmark; saving the title ([BookmarkProvider.toggleEntry]) promotes the
/// row into the synced bookmark and retires it.
///
/// Backed by SQLite ([KomaDatabase]) with automatic one-time migration from
/// legacy `SharedPreferences` key [storageKey].
class LocalProgressStore {
  LocalProgressStore({SharedPreferences? prefs, KomaDatabase? db})
      : _prefsOverride = prefs,
        _dbOverride = db;

  /// Storage key backing the whole local tier.
  static const String storageKey = 'local_progress';

  final SharedPreferences? _prefsOverride;
  final KomaDatabase? _dbOverride;
  SharedPreferences? _prefs;
  bool _loaded = false;
  Future<void>? _loading;

  final Map<String, Bookmark> _rows = {};

  bool get _useDatabase => _dbOverride != null || _prefsOverride == null;
  KomaDatabase get _db => _dbOverride ?? KomaDatabase.instance;

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  /// Decodes persisted rows into memory. Safe to call repeatedly; writes
  /// call it first so a stray early upsert cannot wipe persisted state.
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
    final nextRows = <String, Bookmark>{};
    final String? raw;
    if (_useDatabase) {
      raw = await _db.readString(storageKey, legacyPrefs: _prefsOverride);
    } else {
      final prefs = await _ensurePrefs();
      raw = prefs.getString(storageKey);
    }
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        decoded.forEach((key, value) {
          if (value is Map<String, dynamic>) {
            nextRows[key] = Bookmark.fromMap(key, value);
          }
        });
      } catch (_) {
        // Corrupt payloads degrade to an empty tier rather than crashing;
        // the next write re-serializes whatever rows exist in memory.
      }
    }
    _rows
      ..clear()
      ..addAll(nextRows);
    _loaded = true;
  }

  /// The stored local progress for [key], or null.
  Bookmark? get(String key) => _rows[key];

  /// Every locally-tracked title, unordered.
  List<Bookmark> entries() => _rows.values.toList(growable: false);

  /// Inserts or replaces [bookmark]'s row and persists immediately.
  Future<void> upsert(Bookmark bookmark) async {
    if (!_loaded) await load();
    _rows[bookmark.key] = bookmark;
    await _persist();
  }

  /// Drops [key]'s row and persists; no-op when absent.
  Future<void> remove(String key) async {
    if (!_loaded) await load();
    if (_rows.remove(key) == null) return;
    await _persist();
  }

  /// Drops every row (replace-mode restore).
  Future<void> clear() async {
    if (!_loaded) await load();
    _rows.clear();
    await _persist();
  }

  Future<void> _persist() async {
    final payload = {
      for (final entry in _rows.entries)
        entry.key: {
          ...entry.value.toMap(),
          // DateTime is not JSON-encodable; fromMap parses ISO strings back.
          'updatedAt': entry.value.updatedAt.toIso8601String(),
        },
    };
    try {
      final encoded = jsonEncode(payload);
      if (_useDatabase) {
        await _db.writeString(storageKey, encoded, fallbackPrefs: _prefsOverride);
      } else {
        final prefs = await _ensurePrefs();
        await prefs.setString(storageKey, encoded);
      }
    } catch (_) {
      // Persistence is best-effort; memory keeps serving this session even
      // when the disk write fails.
    }
  }
}

/// Batched write helper kept as a same-library extension so test fakes that
/// `implements LocalProgressStore` do not need to implement it.
extension LocalProgressStoreBatch on LocalProgressStore {
  Future<void> upsertAll(Iterable<Bookmark> bookmarks) async {
    final list = bookmarks is List<Bookmark> ? bookmarks : bookmarks.toList();
    if (list.isEmpty) return;
    if (!_loaded) await load();
    for (final b in list) {
      _rows[b.key] = b;
    }
    await _persist();
  }
}
