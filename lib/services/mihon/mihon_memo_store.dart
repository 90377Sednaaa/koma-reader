import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// How many memo entries the persistent cold layer keeps. Mirrors the scale
/// of the native host's in-memory memoCache (LRU 64) with headroom for a
/// whole library's worth of series and chapters.
const int kMihonMemoMaxEntries = 512;

/// Builds the memo cache key shared with the native host's `memoCache`:
/// `<sourceId>:<kind>:<url>` (kind is `manga` or `chapter`).
///
/// A leading `mihon_` adapter prefix is stripped so the key matches what the
/// native `getSourceId` normalizes to; both layers must agree on where a
/// memo lives or a restored backup would never be found again.
String mihonMemoKey(String sourceId, String kind, String url) {
  final clean = sourceId.startsWith('mihon_') ? sourceId.substring(6) : sourceId;
  return '$clean:$kind:$url';
}

/// Persistent cold layer for Mihon extension memo state.
///
/// Memo is the opaque per-manga/per-chapter JSON some extensions write during
/// parse and need back to resolve page lists. The native host keeps it in a
/// bounded in-memory LRU, so a process restart loses it - this store is the
/// durable copy the Dart proxies fall back to, and the tier the `.tachibk`
/// backup serializes (payload key `mihonMemo`).
///
/// Values are the raw memo JSON strings exactly as the native host
/// serializes them (`JsonObject.toString()`); the store never interprets
/// them. Follows the repo's injected-store idiom (`UpdateKnownStore`):
/// injectable prefs, single-flight idempotent [load], best-effort writes
/// that never throw into a read path.
class MihonMemoStore {
  MihonMemoStore({SharedPreferences? prefs}) : _prefsOverride = prefs;

  /// SharedPreferences key backing the memo map.
  static const String storageKey = 'mihon_memo';

  final SharedPreferences? _prefsOverride;
  SharedPreferences? _prefs;
  Future<void>? _loading;
  bool _loaded = false;

  /// Insertion-ordered map: the oldest-inserted key is the eviction
  /// candidate. Re-recording refreshes by remove-then-insert.
  final Map<String, String> _memo = {};

  /// Coalescing state so a burst of records (one per chapter row of a
  /// memo-heavy extension) collapses into as few disk writes as possible.
  bool _flushInFlight = false;
  bool _dirty = false;

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  /// Loads persisted memos. Idempotent and single-flight; records taken
  /// while the disk read is in flight win over disk (merge-under-memory),
  /// so an early record can never be clobbered by the load. Never throws.
  Future<void> load() {
    if (_loaded) return SynchronousFuture<void>(null);
    return _loading ??= _load().whenComplete(() => _loading = null);
  }

  Future<void> _load() async {
    if (_loaded) return;
    try {
      final prefs = await _ensurePrefs();
      final raw = prefs.getString(storageKey);
      _decodeRaw(raw)
          .forEach((key, value) => _memo.putIfAbsent(key, () => value));
    } catch (_) {
      // A failed disk read leaves the in-memory layer in charge; the
      // session still works, it just starts cold.
    } finally {
      _loaded = true;
    }
  }

  /// Decodes the persisted map, skipping malformed rows and non-String
  /// values. A corrupt payload reads as empty - never a throw.
  Map<String, String> _decodeRaw(String? raw) {
    if (raw == null || raw.isEmpty) return const {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return const {};
      final out = <String, String>{};
      decoded.forEach((k, v) {
        if (v is String && v.isNotEmpty) out[k.toString()] = v;
      });
      return out;
    } catch (_) {
      return const {};
    }
  }

  /// The stored memo for [url], or null. A store that has not finished
  /// loading simply reports its in-memory view.
  String? memoFor({
    required String sourceId,
    required String kind,
    required String url,
  }) =>
      _memo[mihonMemoKey(sourceId, kind, url)];

  /// Records [memo] under the native key format and persists best-effort.
  /// Re-recording a key refreshes it against eviction; the oldest-inserted
  /// entry beyond [kMihonMemoMaxEntries] is dropped.
  void recordMemo({
    required String sourceId,
    required String kind,
    required String url,
    required String memo,
  }) {
    if (memo.isEmpty) return;
    _insert(mihonMemoKey(sourceId, kind, url), memo);
    _flush();
  }

  /// Seeds restored backup entries. Restored values overwrite same keys -
  /// a restore is the user's canonical device state - and the result is
  /// persisted best-effort. An empty map is a no-op.
  void seedAll(Map<String, String> entries) {
    if (entries.isEmpty) return;
    for (final entry in entries.entries) {
      if (entry.value.isEmpty) continue;
      _insert(entry.key, entry.value);
    }
    _flush();
  }

  /// A copy of every stored memo, keyed in the native `<sourceId>:<kind>:<url>`
  /// format - the shape the backup payload's `mihonMemo` map carries.
  Map<String, String> exportAll() => Map.of(_memo);

  /// Drops every stored memo (replace-mode restore).
  Future<void> clear() async {
    await load();
    _memo.clear();
    try {
      final prefs = await _ensurePrefs();
      await prefs.remove(storageKey);
    } catch (_) {
      // Persistence is best-effort; memory governs this session.
    }
  }

  void _insert(String key, String value) {
    // Remove-then-insert refreshes recency for re-recorded keys.
    _memo.remove(key);
    _memo[key] = value;
    while (_memo.length > kMihonMemoMaxEntries) {
      _memo.remove(_memo.keys.first);
    }
  }

  /// Single-flight, coalescing persistence. The loop rewrites only while a
  /// record landed during the previous write; a failed write is swallowed -
  /// the in-memory map still governs the session.
  void _flush() {
    if (_flushInFlight) {
      _dirty = true;
      return;
    }
    _flushInFlight = true;
    unawaited(() async {
      try {
        while (true) {
          _dirty = false;
          final prefs = await _ensurePrefs();
          await prefs.setString(storageKey, jsonEncode(_memo));
          if (!_dirty) break;
        }
      } catch (_) {
        // Persistence is best-effort; memory governs this session.
      } finally {
        _flushInFlight = false;
      }
      // A record that landed between the last dirty check and the flag
      // reset schedules its own flush from here.
      if (_dirty) _flush();
    }());
  }
}
