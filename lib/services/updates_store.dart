import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../providers/updates_provider.dart';
import 'koma_database.dart';

/// Persisted store for notification updates and last-checked timestamp.
///
/// Ensures unread chapter updates (like new releases for followed manga)
/// remain visible across app restarts without delay or flickering to empty.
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

  /// Loads persisted updates and lastCheck from disk. Safe to call repeatedly.
  Future<void> load() async {
    final prefs = await _ensurePrefs();
    final String? raw;
    if (_useDatabase) {
      raw = await _db.readString(storageKey, legacyPrefs: prefs);
    } else {
      raw = prefs.getString(storageKey);
    }
    final lastCheckRaw = prefs.getString(lastCheckKey);

    if (lastCheckRaw != null) {
      _lastCheck = DateTime.tryParse(lastCheckRaw);
    }

    _updates.clear();
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        for (final entry in decoded.entries) {
          if (entry.value is Map<String, dynamic>) {
            _updates[entry.key] =
                TitleUpdate.fromJson(entry.value as Map<String, dynamic>);
          }
        }
      } catch (e) {
        debugPrint('Failed to decode persisted updates: $e');
      }
    }
    _loaded = true;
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
      final mapToEncode = <String, dynamic>{
        for (final entry in _updates.entries) entry.key: entry.value.toJson(),
      };
      final encoded = jsonEncode(mapToEncode);
      if (_useDatabase) {
        await _db.writeString(storageKey, encoded, fallbackPrefs: _prefsOverride);
      } else {
        await prefs.setString(storageKey, encoded);
      }
      if (_lastCheck != null) {
        await prefs.setString(lastCheckKey, _lastCheck!.toIso8601String());
      }
    } catch (e) {
      debugPrint('Failed to save persisted updates: $e');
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
    await save(_updates);
  }

  /// Removes an individual update key from persistence.
  Future<void> remove(String key) async {
    if (!_loaded) await load();
    if (!_updates.containsKey(key)) return;

    _updates.remove(key);
    await save(_updates);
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
  Future<void> prune(Set<String> validKeys) async {
    _updates.removeWhere((k, _) => !validKeys.contains(k));
  }

  @override
  Future<void> remove(String key) async {
    _updates.remove(key);
  }
}
