/// Per-title chapter list view options (Filter / Sort / Display).
///
/// Device-local (SharedPreferences) like the theme and the browse filters:
/// they control what THIS device shows while reading one title, and never
/// leave the phone.
///
/// The whole state lives under one string key holding a JSON map of
/// `ChapterViewOptions.toJson()` documents keyed by the title's bookmark
/// key.
library;

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/chapter_view_options.dart';

class ChapterViewPreferencesStore {
  ChapterViewPreferencesStore({SharedPreferences? prefs})
      : _prefsOverride = prefs;

  static const String storageKey = 'chapter_view_preferences';

  final SharedPreferences? _prefsOverride;
  SharedPreferences? _prefs;
  bool _loaded = false;

  final Map<String, ChapterViewOptions> _rows = {};

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  /// Decodes persisted rows into memory. Safe to call repeatedly; writes
  /// call it first so a stray early save cannot wipe persisted state.
  Future<void> load() async {
    final prefs = await _ensurePrefs();
    _rows.clear();
    final raw = prefs.getString(storageKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        decoded.forEach((key, value) {
          if (value is Map<String, dynamic>) {
            _rows[key] = ChapterViewOptions.fromJson(value);
          }
        });
      } catch (_) {
        // Corrupt payloads degrade to an empty tier rather than crashing;
        // the next write re-serializes whatever rows exist in memory.
      }
    }
    _loaded = true;
  }

  /// The stored options for [titleKey], or the defaults when none.
  ChapterViewOptions get(String titleKey) =>
      _rows[titleKey] ?? const ChapterViewOptions();

  /// Whether [titleKey] has a saved default.
  bool has(String titleKey) => _rows.containsKey(titleKey);

  /// Inserts or replaces [titleKey]'s options and persists immediately.
  Future<void> save(String titleKey, ChapterViewOptions options) async {
    if (!_loaded) await load();
    _rows[titleKey] = options;
    await _persist();
  }

  /// Drops [titleKey]'s saved default; no-op when absent.
  Future<void> remove(String titleKey) async {
    if (!_loaded) await load();
    if (_rows.remove(titleKey) == null) return;
    await _persist();
  }

  Future<void> _persist() async {
    final payload = {
      for (final entry in _rows.entries) entry.key: entry.value.toJson(),
    };
    try {
      final prefs = await _ensurePrefs();
      await prefs.setString(storageKey, jsonEncode(payload));
    } catch (_) {
      // Persistence is best-effort; memory keeps serving this session even
      // when the disk write fails.
    }
  }
}
