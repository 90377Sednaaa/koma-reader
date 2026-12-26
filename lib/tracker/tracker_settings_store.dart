/// Device-local synchronization preferences for tracker integrations.
///
/// These control BEHAVIOR (what the sync engine does on this device), not
/// data - which is why they live in SharedPreferences next to the theme and
/// primary-source preferences rather than in Firestore. Setters update the
/// in-memory value first and persist best-effort, mirroring ThemeProvider
/// semantics; a failed disk write never breaks the session.
library;

import 'package:shared_preferences/shared_preferences.dart';

import 'tracker_service_id.dart';

enum TrackerSyncFrequency { manual, onAppOpen, onAppOpenHourly }

class TrackerSettingsStore {
  TrackerSettingsStore({SharedPreferences? prefs}) : _prefsOverride = prefs;

  static const String _prefix = 'tracker_';
  static const String _autoProgressKey = '${_prefix}auto_sync_progress';
  static const String _autoTrackOnSaveKey = '${_prefix}auto_track_on_save';
  static const String _autoTrackTrackersKey = '${_prefix}auto_track_trackers';
  static const String _autoImportKey = '${_prefix}auto_import_new';
  static const String _syncStatusKey = '${_prefix}sync_status';
  static const String _syncRatingsKey = '${_prefix}sync_ratings';
  static const String _preferredSourceKey = '${_prefix}preferred_source_id';
  static const String _frequencyKey = '${_prefix}sync_frequency';
  static const String _profileDisplayTrackerKey =
      '${_prefix}profile_display_service';

  final SharedPreferences? _prefsOverride;
  SharedPreferences? _prefs;

  bool _autoSyncProgress = true;
  bool _autoTrackOnSave = true;
  Set<TrackerServiceId> _autoTrackTrackers = {TrackerServiceId.anilist};
  bool _autoImportNew = false;
  bool _syncStatus = true;
  bool _syncRatings = false;
  String _preferredSourceId = '';
  TrackerSyncFrequency _frequency = TrackerSyncFrequency.onAppOpen;
  String _profileDisplayTracker = '';

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  Future<void> load() async {
    final prefs = await _ensurePrefs();
    _autoSyncProgress = prefs.getBool(_autoProgressKey) ?? true;
    _autoTrackOnSave = prefs.getBool(_autoTrackOnSaveKey) ?? true;
    final savedTrackers = prefs.getStringList(_autoTrackTrackersKey);
    if (savedTrackers == null) {
      _autoTrackTrackers = {TrackerServiceId.anilist};
    } else {
      _autoTrackTrackers = {
        for (final raw in savedTrackers)
          if (TrackerServiceId.tryParse(raw) != null)
            TrackerServiceId.tryParse(raw)!,
      };
    }
    _autoImportNew = prefs.getBool(_autoImportKey) ?? false;
    _syncStatus = prefs.getBool(_syncStatusKey) ?? true;
    _syncRatings = prefs.getBool(_syncRatingsKey) ?? false;
    _preferredSourceId = prefs.getString(_preferredSourceKey) ?? '';
    _frequency = TrackerSyncFrequency.values.firstWhere(
      (f) => f.name == prefs.getString(_frequencyKey),
      orElse: () => TrackerSyncFrequency.onAppOpen,
    );
    _profileDisplayTracker =
        prefs.getString(_profileDisplayTrackerKey) ?? '';
  }

  bool get autoSyncProgress => _autoSyncProgress;
  bool get autoTrackOnSave => _autoTrackOnSave;
  Set<TrackerServiceId> get autoTrackTrackers =>
      Set.unmodifiable(_autoTrackTrackers);
  bool isAutoTrackEnabledFor(TrackerServiceId service) =>
      _autoTrackOnSave && _autoTrackTrackers.contains(service);
  bool get autoImportNew => _autoImportNew;
  bool get syncStatus => _syncStatus;
  bool get syncRatings => _syncRatings;

  /// Empty string means "follow the app's primary source".
  String get preferredSourceId => _preferredSourceId;
  TrackerSyncFrequency get frequency => _frequency;

  /// Which connected tracker's profile to display on [ProfileScreen].
  ///
  /// Empty string = automatic (first connected tracker); `'local'` = always
  /// display the local Koma mark; otherwise a [TrackerServiceId.id].
  String get profileDisplayTracker => _profileDisplayTracker;

  set autoSyncProgress(bool value) {
    _autoSyncProgress = value;
    _persist((prefs) => prefs.setBool(_autoProgressKey, value));
  }

  set autoTrackOnSave(bool value) {
    _autoTrackOnSave = value;
    _persist((prefs) => prefs.setBool(_autoTrackOnSaveKey, value));
  }

  void setAutoTrackTracker(TrackerServiceId service, bool enabled) {
    final next = Set<TrackerServiceId>.from(_autoTrackTrackers);
    if (enabled) {
      next.add(service);
    } else {
      next.remove(service);
    }
    _autoTrackTrackers = next;
    _persist(
      (prefs) => prefs.setStringList(
        _autoTrackTrackersKey,
        [for (final s in _autoTrackTrackers) s.id],
      ),
    );
  }

  set autoImportNew(bool value) {
    _autoImportNew = value;
    _persist((prefs) => prefs.setBool(_autoImportKey, value));
  }

  set syncStatus(bool value) {
    _syncStatus = value;
    _persist((prefs) => prefs.setBool(_syncStatusKey, value));
  }

  set syncRatings(bool value) {
    _syncRatings = value;
    _persist((prefs) => prefs.setBool(_syncRatingsKey, value));
  }

  set preferredSourceId(String value) {
    _preferredSourceId = value;
    _persist((prefs) => prefs.setString(_preferredSourceKey, value));
  }

  set frequency(TrackerSyncFrequency value) {
    _frequency = value;
    _persist((prefs) => prefs.setString(_frequencyKey, value.name));
  }

  set profileDisplayTracker(String value) {
    _profileDisplayTracker = value;
    _persist((prefs) => prefs.setString(_profileDisplayTrackerKey, value));
  }

  Future<void> _persist(
      Future<Object?> Function(SharedPreferences) write) async {
    try {
      final prefs = await _ensurePrefs();
      await write(prefs);
    } catch (_) {
      // Persistence is best-effort; memory keeps serving this session.
    }
  }
}
