import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Persisted per-title baseline of the newest chapter index already seen.
///
/// Keyed by bookmark document id; values are the 0-based latest chapter
/// index at the time the title was last checked. A title seen for the
/// first time is recorded silently - its current latest becomes the
/// baseline so a whole unread backlog never counts as "new". Only
/// chapters published after that baseline notify.
class UpdateKnownStore {
  UpdateKnownStore({SharedPreferences? prefs}) : _prefsOverride = prefs;

  /// SharedPreferences key backing the baseline map.
  static const String storageKey = 'known_latest_chapter';

  final SharedPreferences? _prefsOverride;
  SharedPreferences? _prefs;
  bool _loaded = false;

  final Map<String, int> _known = {};

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  /// Single-flight guard: a concurrent [load] call joins the in-flight
  /// future instead of re-reading and clearing state another caller is
  /// already mutating.
  Future<void>? _loading;

  /// Loads persisted baselines. Safe to call repeatedly; the first
  /// successful load wins, so a baseline written while startup is still
  /// reading cannot be wiped.
  Future<void> load() =>
      _loading ??= _load().whenComplete(() => _loading = null);

  Future<void> _load() async {
    if (_loaded) return;
    final prefs = await _ensurePrefs();
    final raw = prefs.getString(storageKey);
    _known
      ..clear()
      ..addAll(raw == null
          ? const <String, int>{}
          : (jsonDecode(raw) as Map<String, dynamic>)
              .map((k, v) => MapEntry(k, (v as num).toInt())));
    _loaded = true;
  }

  /// Baseline for [bookmarkKey]; null when the title was never seen.
  int? get(String bookmarkKey) => _known[bookmarkKey];

  /// Stores [latestIndex] as [bookmarkKey]'s baseline and persists
  /// immediately. Loads first if needed so a stray early call cannot
  /// wipe persisted state.
  Future<void> put(String bookmarkKey, int latestIndex) async {
    if (!_loaded) await load();
    if (_known[bookmarkKey] == latestIndex) return;

    _known[bookmarkKey] = latestIndex;
    try {
      final prefs = await _ensurePrefs();
      await prefs.setString(storageKey, jsonEncode(_known));
    } catch (_) {
      // Persistence is best-effort; the in-memory map still governs
      // this session even when disk writes fail.
    }
  }

  /// Raises baselines for [values] in one write.
  ///
  /// Monotonic: a value only moves a baseline forward, so a sweep flush
  /// that races a dismiss cannot lower a baseline the dismiss already
  /// raised. [put] stays the explicit setter used by undo.
  Future<void> putAll(Map<String, int> values) async {
    if (values.isEmpty) return;
    if (!_loaded) await load();
    var changed = false;
    for (final entry in values.entries) {
      final current = _known[entry.key];
      if (current == null || entry.value > current) {
        _known[entry.key] = entry.value;
        changed = true;
      }
    }
    if (!changed) return;
    try {
      final prefs = await _ensurePrefs();
      await prefs.setString(storageKey, jsonEncode(_known));
    } catch (_) {
      // Persistence is best-effort; memory governs this session.
    }
  }

  /// Moves baselines recorded against a legacy document key onto the
  /// bookmark's canonical key. Idempotent: a key already absent is skipped.
  ///
  /// The higher of the two baselines wins, so re-running after a partial
  /// migration can never lower a baseline and re-announce old chapters.
  Future<void> rekey(Map<String, String> keyMap) async {
    if (keyMap.isEmpty) return;
    if (!_loaded) await load();
    var changed = false;
    for (final entry in keyMap.entries) {
      final value = _known.remove(entry.key);
      if (value == null) continue;
      final current = _known[entry.value];
      if (current == null || value > current) _known[entry.value] = value;
      changed = true;
    }
    if (!changed) return;
    try {
      final prefs = await _ensurePrefs();
      await prefs.setString(storageKey, jsonEncode(_known));
    } catch (_) {
      // Persistence is best-effort; memory governs this session.
    }
  }
}

/// Replace-mode wipe & reload helpers kept as a same-library extension so
/// test fakes that `implements UpdateKnownStore` do not need to implement them.
extension UpdateKnownStoreClear on UpdateKnownStore {
  /// Forces a fresh read from persistence so baselines written by Android's
  /// headless background update runner are visible immediately on resume.
  Future<void> reload() async {
    _loaded = false;
    await load();
  }

  Future<void> clearAll() async {
    if (!_loaded) await load();
    _known.clear();
    try {
      final prefs = await _ensurePrefs();
      await prefs.remove(UpdateKnownStore.storageKey);
    } catch (_) {
      // Persistence is best-effort; memory governs this session.
    }
  }
}
