import 'package:shared_preferences/shared_preferences.dart';

/// Persisted rotation cursor for the update sweep's tail phase.
///
/// The sweep checks the newest-touched dozen first, then continues through
/// the rest of the library starting at [offset]. The offset advances after
/// every tail title, so a sweep killed early (app closed mid-sweep) resumes
/// where it stopped - over a few opens every followed title gets checked
/// no matter how short the sessions are.
class UpdateSweepCursor {
  UpdateSweepCursor({SharedPreferences? prefs}) : _prefsOverride = prefs;

  /// SharedPreferences key backing the offset.
  static const String storageKey = 'update_sweep_cursor';

  final SharedPreferences? _prefsOverride;
  SharedPreferences? _prefs;
  bool _loaded = false;
  int _offset = 0;

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  /// Loads the persisted offset. Safe to call repeatedly; callers should
  /// await it before the first sweep is ordered.
  Future<void> load() async {
    final prefs = await _ensurePrefs();
    _offset = prefs.getInt(storageKey) ?? 0;
    _loaded = true;
  }

  /// Tail offset the next sweep should start from.
  int get offset => _offset;

  /// Stores [offset] and persists immediately. Loads first if needed so a
  /// stray early call cannot wipe persisted state. Callers wrap the value
  /// against the current tail length before storing.
  Future<void> put(int offset) async {
    if (!_loaded) await load();
    if (_offset == offset) return;

    _offset = offset;
    try {
      final prefs = await _ensurePrefs();
      await prefs.setInt(storageKey, offset);
    } catch (_) {
      // Persistence is best-effort; the in-memory value still governs
      // this session even when disk writes fail.
    }
  }
}
