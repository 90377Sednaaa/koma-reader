import 'package:shared_preferences/shared_preferences.dart';

/// Persisted record of dismissed update notifications.
///
/// Each entry is a read key built by [key] (`'$bookmarkKey:$latestIndex'`),
/// so dismissing "3 new chapters" hides that row until the next chapter
/// lands - then it resurfaces as a fresh unread notification. Stored as a
/// single SharedPreferences string list; the oldest entries are pruned
/// once the list outgrows [maxEntries].
class NotificationReadStore {
  NotificationReadStore({SharedPreferences? prefs})
    : _prefsOverride = prefs;

  /// SharedPreferences key backing the read set.
  static const String storageKey = 'read_notifications';

  /// Cap on stored entries; beyond this the oldest reads are dropped.
  static const int maxEntries = 500;

  final SharedPreferences? _prefsOverride;
  SharedPreferences? _prefs;
  bool _loaded = false;

  /// Insertion-ordered so "oldest" pruning is deterministic (first
  /// marked read goes first).
  final Set<String> _readKeys = <String>{};

  /// Stable read-state key for one notification row: the bookmark's
  /// document id plus the chapter index that was current when dismissed.
  static String key(String bookmarkKey, int latestIndex) =>
      '$bookmarkKey:$latestIndex';

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  /// Single-flight guard: a concurrent [load] call joins the in-flight
  /// future instead of re-reading and clearing state another caller is
  /// already mutating.
  Future<void>? _loading;

  /// Loads persisted read keys. Safe to call repeatedly; the first
  /// successful load wins, so a dismissal that races startup is never
  /// cleared.
  Future<void> load() =>
      _loading ??= _load().whenComplete(() => _loading = null);

  Future<void> _load() async {
    if (_loaded) return;
    final prefs = await _ensurePrefs();
    _readKeys
      ..clear()
      ..addAll(prefs.getStringList(storageKey) ?? const <String>[]);
    _loaded = true;
  }

  /// Whether this exact read key has been dismissed.
  bool contains(String readKey) => _readKeys.contains(readKey);

  /// Whether the notification for [bookmarkKey] at [latestIndex] was
  /// dismissed.
  bool isRead(String bookmarkKey, int latestIndex) =>
      contains(key(bookmarkKey, latestIndex));

  /// Marks [readKey] dismissed and persists immediately. Loads first if
  /// needed so a stray early call cannot wipe persisted state.
  Future<void> markRead(String readKey) async {
    if (!_loaded) await load();
    if (_readKeys.contains(readKey)) return;

    _readKeys.add(readKey);
    while (_readKeys.length > maxEntries) {
      _readKeys.remove(_readKeys.first);
    }
    try {
      final prefs = await _ensurePrefs();
      await prefs.setStringList(storageKey, _readKeys.toList());
    } catch (_) {
      // Persistence is best-effort; the in-memory set still filters
      // this session even when disk writes fail.
    }
  }

  /// Removes [readKey] from dismissed notifications and persists immediately.
  Future<void> unmarkRead(String readKey) async {
    if (!_loaded) await load();
    if (!_readKeys.contains(readKey)) return;
    _readKeys.remove(readKey);
    try {
      final prefs = await _ensurePrefs();
      await prefs.setStringList(storageKey, _readKeys.toList());
    } catch (_) {
      // Persistence is best-effort.
    }
  }

  /// Marks all [readKeys] as dismissed and persists immediately.
  Future<void> markAllRead(Iterable<String> readKeys) async {
    if (!_loaded) await load();
    var changed = false;
    for (final k in readKeys) {
      if (!_readKeys.contains(k)) {
        if (_readKeys.length >= maxEntries) {
          _readKeys.remove(_readKeys.first);
        }
        _readKeys.add(k);
        changed = true;
      }
    }
    if (changed) {
      try {
        final prefs = await _ensurePrefs();
        await prefs.setStringList(storageKey, _readKeys.toList());
      } catch (_) {
        // Persistence is best-effort.
      }
    }
  }
}

/// Reload helper kept as a same-library extension so test fakes that
/// `implements NotificationReadStore` do not need to implement it.
extension NotificationReadStoreReload on NotificationReadStore {
  /// Forces a fresh read from persistence so dismissals remain authoritative
  /// across disk reloads.
  Future<void> reload() async {
    _loaded = false;
    await load();
  }
}
