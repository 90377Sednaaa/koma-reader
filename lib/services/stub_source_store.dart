// lib/services/stub_source_store.dart
//
// Remembers the sources a restore referenced but this device cannot run, so a
// title whose extension is missing can still name that extension instead of
// showing a bare `mihon_8123456`.
//
// The badge and the detail state both derive "is this a stub?" from
// `CatalogProvider.sourceFor(id) == null`, never from this store - the store
// only supplies the human label. That keeps the check synchronous and means a
// stale entry here can never mislabel an installed source.
import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/stub_source.dart';

class StubSourceStore {
  StubSourceStore({SharedPreferences? prefs}) : _prefsOverride = prefs;

  /// SharedPreferences key backing the whole map.
  static const String storageKey = 'stub_sources_v1';

  final SharedPreferences? _prefsOverride;
  SharedPreferences? _prefs;
  bool _loaded = false;

  final Map<String, StubSource> _byId = {};

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  /// Loads persisted stubs. Safe to call repeatedly; the first successful load
  /// wins so a concurrent write is never cleared.
  Future<void> load() async {
    if (_loaded) return;
    try {
      final raw = (await _ensurePrefs()).getString(storageKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          decoded.forEach((key, value) {
            if (value is Map) {
              _byId['$key'] = StubSource.fromMap('$key', value);
            }
          });
        }
      }
    } catch (_) {
      // A corrupt map degrades to empty; the next write re-serializes.
    }
    _loaded = true;
  }

  /// The stub for [sourceId], or null when this source was never stubbed.
  StubSource? forSourceId(String sourceId) => _byId[sourceId];

  Map<String, StubSource> get all => Map.unmodifiable(_byId);

  /// Records [sources], merging onto anything already stored. A stored entry
  /// keeps its name when the new one is blank (a later backup may omit it).
  Future<void> recordAll(Iterable<StubSource> sources) async {
    await load();
    var changed = false;
    for (final source in sources) {
      if (source.sourceId.isEmpty) continue;
      final existing = _byId[source.sourceId];
      final merged = existing == null
          ? source
          : StubSource(
              sourceId: source.sourceId,
              name: source.name.isNotEmpty ? source.name : existing.name,
              lang: source.lang.isNotEmpty ? source.lang : existing.lang,
            );
      if (merged != existing) {
        _byId[source.sourceId] = merged;
        changed = true;
      }
    }
    if (changed) await _persist();
  }

  Future<void> remove(String sourceId) async {
    await load();
    if (_byId.remove(sourceId) == null) return;
    await _persist();
  }

  Future<void> clear() async {
    await load();
    if (_byId.isEmpty) return;
    _byId.clear();
    await _persist();
  }

  Future<void> _persist() async {
    try {
      final prefs = await _ensurePrefs();
      await prefs.setString(
        storageKey,
        jsonEncode({
          for (final entry in _byId.entries) entry.key: entry.value.toMap(),
        }),
      );
    } catch (_) {
      // Best-effort: memory keeps serving this session.
    }
  }
}
