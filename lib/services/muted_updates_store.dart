import 'package:shared_preferences/shared_preferences.dart';

/// Persisted per-title notification mutes (bookmark keys). A muted title
/// is skipped by the updates sweep entirely - no network, no counts - and
/// filtered out of the notification list until unmuted. Stored as a single
/// SharedPreferences string list, mirroring [NotificationReadStore]'s
/// shape.
class MutedUpdatesStore {
  MutedUpdatesStore({SharedPreferences? prefs}) : _prefsOverride = prefs;

  /// SharedPreferences key backing the muted set.
  static const String storageKey = 'muted_updates';

  final SharedPreferences? _prefsOverride;
  SharedPreferences? _prefs;
  bool _loaded = false;

  final Set<String> _mutedKeys = <String>{};

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  /// Single-flight guard: a concurrent [load] call joins the in-flight
  /// future instead of re-reading and clearing state another caller is
  /// already mutating.
  Future<void>? _loading;

  /// Loads persisted mutes. Safe to call repeatedly; the first successful
  /// load wins, so a mute toggled while startup is still reading is never
  /// cleared.
  Future<void> load() =>
      _loading ??= _load().whenComplete(() => _loading = null);

  /// Forces a fresh read from disk (e.g. after a backup restore).
  Future<void> reload() async {
    _loaded = false;
    await load();
  }

  Future<void> _load() async {
    if (_loaded) return;
    final prefs = await _ensurePrefs();
    _mutedKeys
      ..clear()
      ..addAll(prefs.getStringList(storageKey) ?? const <String>[]);
    _loaded = true;
  }

  /// Whether [key]'s title is muted.
  bool isMuted(String key) => _mutedKeys.contains(key);

  /// All muted keys (read-only view).
  Set<String> get keys => Set.unmodifiable(_mutedKeys);

  /// Sets [key]'s mute state and persists immediately. Loads first if
  /// needed so a stray early call cannot wipe persisted state.
  Future<void> setMuted(String key, bool muted) async {
    if (!_loaded) await load();
    final changed = muted ? _mutedKeys.add(key) : _mutedKeys.remove(key);
    if (!changed) return;
    final prefs = await _ensurePrefs();
    await prefs.setStringList(storageKey, _mutedKeys.toList());
  }
}
