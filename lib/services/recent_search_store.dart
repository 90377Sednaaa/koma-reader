import 'package:shared_preferences/shared_preferences.dart';

/// Device-local recent search history: max [maxEntries] queries,
/// most-recent-first, case-insensitively deduped (a repeat moves the query
/// back to the front). Stored as a single SharedPreferences string list.
class RecentSearchStore {
  RecentSearchStore({SharedPreferences? prefs}) : _prefsOverride = prefs;

  /// SharedPreferences key backing the history.
  static const String storageKey = 'recent_searches';

  /// Cap on stored queries; beyond this the oldest entries drop.
  static const int maxEntries = 10;

  final SharedPreferences? _prefsOverride;
  SharedPreferences? _prefs;
  bool _loaded = false;

  final List<String> _queries = <String>[];

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  /// Loads persisted history. Safe to call repeatedly.
  Future<void> load() async {
    final prefs = await _ensurePrefs();
    _queries
      ..clear()
      ..addAll(prefs.getStringList(storageKey) ?? const <String>[]);
    _loaded = true;
  }

  /// The history, most-recent-first.
  List<String> get queries => List.unmodifiable(_queries);

  /// Records [query] (trimmed, non-empty) at the front, deduped
  /// case-insensitively, and persists immediately. Loads first if needed.
  Future<void> add(String query) async {
    final t = query.trim();
    if (t.isEmpty) return;
    if (!_loaded) await load();
    _queries.removeWhere((q) => q.toLowerCase() == t.toLowerCase());
    _queries.insert(0, t);
    if (_queries.length > maxEntries) {
      _queries.removeRange(maxEntries, _queries.length);
    }
    final prefs = await _ensurePrefs();
    await prefs.setStringList(storageKey, _queries);
  }

  /// Drops one query and persists.
  Future<void> remove(String query) async {
    if (!_loaded) await load();
    if (!_queries.remove(query)) return;
    final prefs = await _ensurePrefs();
    await prefs.setStringList(storageKey, _queries);
  }

  /// Clears the whole history and persists.
  Future<void> clear() async {
    if (!_loaded) await load();
    if (_queries.isEmpty) return;
    _queries.clear();
    final prefs = await _ensurePrefs();
    await prefs.setStringList(storageKey, _queries);
  }
}
