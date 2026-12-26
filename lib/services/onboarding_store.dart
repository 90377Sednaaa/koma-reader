import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Tracks whether the user has completed (or skipped) Koma's first-run setup.
///
/// Existing users upgrading from earlier versions are auto-detected via
/// previously persisted preference keys or an optional [hasExistingUserData]
/// probe and silently marked completed so they are never interrupted by
/// first-run onboarding.
class OnboardingStore extends ChangeNotifier {
  OnboardingStore({SharedPreferences? prefs}) : _prefsOverride = prefs;

  static OnboardingStore? _instance;
  static OnboardingStore get instance => _instance ??= OnboardingStore();

  @visibleForTesting
  static void resetInstanceForTesting() {
    _instance = null;
  }

  static const String storageKey = 'koma_onboarding_completed_v1';

  /// Keys written by prior versions of Koma that prove this install is an
  /// upgrade rather than a brand-new install.
  static const Set<String> _existingInstallMarkerKeys = <String>{
    'app_theme',
    'theme_mode',
    'theme_preset',
    'pure_black_dark_mode',
    'reader_mode',
    'reader_series_modes',
    'primary_source_id',
    'koma_primary_source_v1',
    'mihon_extension_repos',
    'mihon_repos_v1',
    'koma_local_progress_v1',
    'koma_bookmarks_v1',
    'koma_tracker_settings_v1',
    'koma_update_last_check_ms',
    'koma_app_lock_enabled_v1',
  };

  final SharedPreferences? _prefsOverride;
  SharedPreferences? _prefs;
  bool _loaded = false;
  bool _completed = true;

  bool get isLoaded => _loaded;
  bool get completed => _completed;
  bool get needsOnboarding => _loaded && !_completed;

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  Future<void> load({
    Future<bool> Function()? hasExistingUserData,
  }) async {
    final prefs = await _ensurePrefs();
    final stored = prefs.getBool(storageKey);
    if (stored != null) {
      _completed = stored;
      _loaded = true;
      notifyListeners();
      return;
    }

    var existing = false;
    final keys = prefs.getKeys();
    for (final marker in _existingInstallMarkerKeys) {
      if (keys.contains(marker)) {
        existing = true;
        break;
      }
    }
    if (!existing && hasExistingUserData != null) {
      try {
        existing = await hasExistingUserData();
      } catch (_) {
        existing = false;
      }
    }

    if (existing) {
      _completed = true;
      _loaded = true;
      await prefs.setBool(storageKey, true);
    } else {
      _completed = false;
      _loaded = true;
    }
    notifyListeners();
  }

  Future<void> markCompleted() async {
    final prefs = await _ensurePrefs();
    _completed = true;
    _loaded = true;
    await prefs.setBool(storageKey, true);
    notifyListeners();
  }

  @visibleForTesting
  Future<void> reset() async {
    final prefs = await _ensurePrefs();
    _completed = false;
    _loaded = true;
    await prefs.remove(storageKey);
    notifyListeners();
  }
}
