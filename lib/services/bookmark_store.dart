import 'dart:async';
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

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
              _rows.putIfAbsent(key, () => Bookmark.fromMap(key, value));
            }
          });
        } catch (_) {
          // Corrupt payload degrades cleanly rather than crashing startup.
        }
      }
    } finally {
      _loaded = true;
      _loading = null;
    }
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
    await _persist();
    _emit();
  }

  Future<void> deleteBookmark(String key) async {
    await _ensureLoaded();
    if (_rows.remove(key) == null) return;
    await _persist();
    _emit();
  }

  Future<void> upsertBookmarks(List<Bookmark> bookmarks) async {
    if (bookmarks.isEmpty) return;
    await _ensureLoaded();
    for (final b in bookmarks) {
      _rows[b.key] = b;
    }
    await _persist();
    _emit();
  }

  Future<void> deleteAllBookmarks(Iterable<String> keys) async {
    await _ensureLoaded();
    var changed = false;
    for (final key in keys) {
      if (_rows.remove(key) != null) changed = true;
    }
    if (!changed) return;
    await _persist();
    _emit();
  }

  void _emit() {
    if (!_controller.isClosed) {
      _controller.add(_rows.values.toList(growable: false));
    }
  }

  Future<void> _persist() async {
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
      if (_useDatabase) {
        await _db.writeString(storageKey, encoded, fallbackPrefs: _prefsOverride);
      } else {
        final prefs = await _ensurePrefs();
        await prefs.setString(storageKey, encoded);
      }
    } catch (_) {
      // Best-effort persistence: in-memory map keeps serving this session.
    }
  }
}
