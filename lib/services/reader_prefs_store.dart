import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../models/reader_background_color.dart';
import '../models/reader_color_filter.dart';
import '../models/reader_double_tap_zoom_speed.dart';
import '../models/reader_mode.dart';
import '../models/reader_page_turn_feel.dart';
import '../models/reader_scale_type.dart';
import '../models/reader_spread_mode.dart';
import '../models/reader_tap_zone_layout.dart';

/// Screen orientation lock mode inside the reader.
enum ReaderOrientationLock {
  free('Free'),
  portrait('Portrait'),
  landscape('Landscape');

  const ReaderOrientationLock(this.label);
  final String label;

  static ReaderOrientationLock fromName(String? raw) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    return ReaderOrientationLock.free;
  }
}

/// Device-local per-series reading-mode overrides and general reader preferences.
///
/// Maps bookmark keys (`md<uuid>`, `wc<seriesId>`, ... - the same identity
/// [Bookmark.keyFor] derives) to the [ReaderMode] the user picked for that
/// series in the reader's mode sheet. Series without an entry here fall
/// back to the global default (SharedPreferences `reader_mode`, editable
/// in Profile > Default reading mode).
///
/// Reading comfort is a per-device setting, so this store deliberately
/// never touches Firestore or the [Bookmark] document - and it works for
/// titles the user never saved, because the reader's key exists in
/// entry-mode regardless of bookmark state.
///
/// Also manages reader customizability preferences: scale type, canvas
/// background color, reading HUD indicators (page number, battery, clock),
/// and navigation gesture/volume inversion.
class ReaderPrefsStore {
  ReaderPrefsStore({SharedPreferences? prefs}) : _prefsOverride = prefs;

  /// SharedPreferences key backing the whole series modes map.
  static const String storageKey = 'reader_series_modes';

  /// SharedPreferences keys for general customizability preferences.
  static const String keyScaleType = 'reader_scale_type';
  static const String keyBackgroundColor = 'reader_background_color';
  static const String keyShowPageNumber = 'reader_show_page_number';
  static const String keyShowBattery = 'reader_show_battery';
  static const String keyShowClock = 'reader_show_clock';
  static const String keyInvertTaps = 'reader_invert_taps';
  static const String keyInvertVolume = 'reader_invert_volume';
  static const String keyCropBorders = 'reader_crop_borders';
  static const String keySpreadMode = 'reader_spread_mode';
  static const String keyAutoDownloadNext = 'reader_auto_download_next';
  static const String keyAutoDownloadWifiOnly =
      'reader_auto_download_wifi_only';
  static const String keyPreloadNextWifiOnly =
      'reader_preload_next_wifi_only';
  static const String keyTapZoneLayout = 'reader_tap_zone_layout';
  static const String keyColorFilter = 'reader_color_filter';
  static const String keyControlsTapSensitivity =
      'reader_controls_tap_sensitivity';
  static const String keyDoubleTapZoomSpeed = 'reader_double_tap_zoom_speed';
  static const String keyPageTransitions = 'reader_page_transitions';
  static const String keyPageTurnFeel = 'reader_page_turn_feel';
  static const String keyAlwaysShowChapterTransition =
      'reader_always_show_chapter_transition';
  static const String keyDim = 'reader_dim';
  static const String keyWarmth = 'reader_warmth';
  static const String keyVolumePaging = 'reader_volume_paging';
  static const String keyTapPaging = 'reader_tap_paging';
  static const String keyDoubleTapZoom = 'reader_double_tap_zoom';
  static const String keyVerticalPageGap = 'reader_vertical_page_gap';
  static const String keyPrefetchAhead = 'reader_prefetch_ahead';
  static const int minPrefetchAhead = 2;
  static const int maxPrefetchAhead = 12;
  static const int defaultPrefetchAhead = 5;
  static const String keyOrientationLock = 'reader_orientation_lock';
  static const String keyKeepScreenOn = 'reader_keep_screen_on';
  static const String keyDisplayCutout = 'reader_display_cutout';
  static const String keyAutoScrollSpeed = 'reader_auto_scroll_speed';
  static const double minAutoScrollSpeed = 0.5;
  static const double maxAutoScrollSpeed = 5.0;
  static const double defaultAutoScrollSpeed = 1.5;

  /// Last loaded/saved reader canvas background color for this process, so
  /// [ReaderScreen] can paint the chosen background on Frame 0 before async
  /// `SharedPreferences` hydration finishes.
  static ReaderBackgroundColor? lastKnownBackgroundColor;

  final SharedPreferences? _prefsOverride;
  SharedPreferences? _prefs;
  bool _loaded = false;

  final Map<String, ReaderMode> _modes = {};

  ReaderScaleType _scaleType = ReaderScaleType.fitScreen;
  ReaderBackgroundColor _backgroundColor = ReaderBackgroundColor.black;
  bool _showPageNumber = true;
  bool _showBattery = false;
  bool _showClock = false;
  bool _invertTaps = false;
  bool _invertVolume = false;
  bool _cropBorders = false;
  ReaderSpreadMode _spreadMode = ReaderSpreadMode.smartPan;
  bool _autoDownloadNext = false;
  bool _autoDownloadWifiOnly = true;
  bool _preloadNextWifiOnly = false;
  ReaderTapZoneLayout _tapZoneLayout = ReaderTapZoneLayout.rightAndLeft;
  ReaderColorFilter _colorFilter = ReaderColorFilter.none;
  double _controlsTapSensitivity = kDefaultControlsTapSensitivity;
  ReaderDoubleTapZoomSpeed _doubleTapZoomSpeed = ReaderDoubleTapZoomSpeed.fast;
  bool _pageTransitions = true;
  ReaderPageTurnFeel _pageTurnFeel = ReaderPageTurnFeel.smooth;
  bool _alwaysShowChapterTransition = true;
  double _dim = 0.0;
  double _warmth = 0.0;
  bool _volumePaging = false;
  bool _tapPaging = false;
  double _doubleTapZoom = 2.0;
  double _verticalPageGap = 0.0;
  int _prefetchAhead = defaultPrefetchAhead;
  ReaderOrientationLock _orientationLock = ReaderOrientationLock.free;
  bool _keepScreenOn = true;
  bool _displayCutout = true;
  double _autoScrollSpeed = defaultAutoScrollSpeed;

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  /// Decodes persisted rows into memory. Safe to call repeatedly; writes
  /// call it first so a stray early write cannot wipe persisted state.
  Future<void> load() async {
    final prefs = await _ensurePrefs();
    _modes.clear();
    final raw = prefs.getString(storageKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          decoded.forEach((key, value) {
            for (final mode in ReaderMode.values) {
              if (mode.name == value) {
                _modes[key] = mode;
                break;
              }
            }
            // Unknown mode names (renamed/removed enum values) are dropped
            // so a stale payload can never resolve to a broken mode.
          });
        }
      } catch (_) {
        // Corrupt payloads degrade to an empty map rather than crashing;
        // the next write re-serializes whatever rows remain in memory.
      }
    }

    _scaleType = readerScaleTypeFromName(prefs.getString(keyScaleType));
    _backgroundColor =
        readerBackgroundColorFromName(prefs.getString(keyBackgroundColor));
    if (_prefsOverride == null) {
      lastKnownBackgroundColor = _backgroundColor;
    }
    _showPageNumber = prefs.getBool(keyShowPageNumber) ?? true;
    _showBattery = prefs.getBool(keyShowBattery) ?? false;
    _showClock = prefs.getBool(keyShowClock) ?? false;
    _invertTaps = prefs.getBool(keyInvertTaps) ?? false;
    _invertVolume = prefs.getBool(keyInvertVolume) ?? false;
    _cropBorders = prefs.getBool(keyCropBorders) ?? false;
    _spreadMode = readerSpreadModeFromName(prefs.getString(keySpreadMode));
    _autoDownloadNext = prefs.getBool(keyAutoDownloadNext) ?? false;
    _autoDownloadWifiOnly = prefs.getBool(keyAutoDownloadWifiOnly) ?? true;
    _preloadNextWifiOnly = prefs.getBool(keyPreloadNextWifiOnly) ?? false;
    _tapZoneLayout =
        readerTapZoneLayoutFromName(prefs.getString(keyTapZoneLayout));
    _colorFilter = readerColorFilterFromName(prefs.getString(keyColorFilter));
    _controlsTapSensitivity = (prefs.getDouble(keyControlsTapSensitivity) ??
            kDefaultControlsTapSensitivity)
        .clamp(kMinControlsTapSensitivity, kMaxControlsTapSensitivity);
    _doubleTapZoomSpeed = readerDoubleTapZoomSpeedFromName(
      prefs.getString(keyDoubleTapZoomSpeed),
    );
    _pageTransitions = prefs.getBool(keyPageTransitions) ?? true;
    _pageTurnFeel =
        readerPageTurnFeelFromName(prefs.getString(keyPageTurnFeel));
    _alwaysShowChapterTransition =
        prefs.getBool(keyAlwaysShowChapterTransition) ?? true;
    _dim = ((prefs.getInt(keyDim) ?? 0).clamp(0, 75)) / 100.0;
    _warmth = ((prefs.getInt(keyWarmth) ?? 0).clamp(0, 100)) / 100.0;
    _volumePaging = prefs.getBool(keyVolumePaging) ?? false;
    _tapPaging = prefs.getBool(keyTapPaging) ?? false;
    _doubleTapZoom = (prefs.getDouble(keyDoubleTapZoom) ?? 2.0).clamp(1.25, 3.0);
    _verticalPageGap =
        (prefs.getDouble(keyVerticalPageGap) ?? 0.0).clamp(0.0, 32.0);
    _prefetchAhead = (prefs.getInt(keyPrefetchAhead) ?? defaultPrefetchAhead)
        .clamp(minPrefetchAhead, maxPrefetchAhead);
    _orientationLock =
        ReaderOrientationLock.fromName(prefs.getString(keyOrientationLock));
    _keepScreenOn = prefs.getBool(keyKeepScreenOn) ?? true;
    _displayCutout = prefs.getBool(keyDisplayCutout) ?? true;
    _autoScrollSpeed =
        (prefs.getDouble(keyAutoScrollSpeed) ?? defaultAutoScrollSpeed)
            .clamp(minAutoScrollSpeed, maxAutoScrollSpeed);

    _loaded = true;
  }

  /// Number of upcoming pages prefetched into disk/bounded cache (2..12).
  int get prefetchAhead => _prefetchAhead;

  Future<void> setPrefetchAhead(int count) async {
    if (!_loaded) await load();
    _prefetchAhead = count.clamp(minPrefetchAhead, maxPrefetchAhead);
    try {
      final prefs = await _ensurePrefs();
      await prefs.setInt(keyPrefetchAhead, _prefetchAhead);
    } catch (_) {}
  }

  ReaderOrientationLock get orientationLock => _orientationLock;
  bool get keepScreenOn => _keepScreenOn;
  bool get displayCutout => _displayCutout;
  double get autoScrollSpeed => _autoScrollSpeed;

  Future<void> setOrientationLock(ReaderOrientationLock lock) async {
    if (!_loaded) await load();
    _orientationLock = lock;
    try {
      final prefs = await _ensurePrefs();
      await prefs.setString(keyOrientationLock, lock.name);
    } catch (_) {}
  }

  Future<void> setKeepScreenOn(bool value) async {
    if (!_loaded) await load();
    _keepScreenOn = value;
    try {
      final prefs = await _ensurePrefs();
      await prefs.setBool(keyKeepScreenOn, value);
    } catch (_) {}
  }

  Future<void> setDisplayCutout(bool value) async {
    if (!_loaded) await load();
    _displayCutout = value;
    try {
      final prefs = await _ensurePrefs();
      await prefs.setBool(keyDisplayCutout, value);
    } catch (_) {}
  }

  Future<void> setAutoScrollSpeed(double speed) async {
    if (!_loaded) await load();
    _autoScrollSpeed = speed.clamp(minAutoScrollSpeed, maxAutoScrollSpeed);
    try {
      final prefs = await _ensurePrefs();
      await prefs.setDouble(keyAutoScrollSpeed, _autoScrollSpeed);
    } catch (_) {}
  }

  /// Current scale type (default [ReaderScaleType.fitScreen]).
  ReaderScaleType get scaleType => _scaleType;

  /// Current canvas background color (default [ReaderBackgroundColor.black]).
  ReaderBackgroundColor get backgroundColor => _backgroundColor;

  /// Current tap-zone layout (default [ReaderTapZoneLayout.rightAndLeft]).
  ReaderTapZoneLayout get tapZoneLayout => _tapZoneLayout;

  /// Current color filter preset (default [ReaderColorFilter.none]).
  ReaderColorFilter get colorFilter => _colorFilter;

  /// Controls/menu overlay tap sensitivity (`0.2..1.0`, default `1.0`).
  double get controlsTapSensitivity => _controlsTapSensitivity;

  /// Double-tap zoom animation speed (default [ReaderDoubleTapZoomSpeed.fast]).
  ReaderDoubleTapZoomSpeed get doubleTapZoomSpeed => _doubleTapZoomSpeed;

  Future<void> setControlsTapSensitivity(double value) async {
    if (!_loaded) await load();
    _controlsTapSensitivity = value.clamp(
      kMinControlsTapSensitivity,
      kMaxControlsTapSensitivity,
    );
    try {
      final prefs = await _ensurePrefs();
      await prefs.setDouble(keyControlsTapSensitivity, _controlsTapSensitivity);
    } catch (_) {}
  }

  Future<void> setDoubleTapZoomSpeed(ReaderDoubleTapZoomSpeed value) async {
    if (!_loaded) await load();
    _doubleTapZoomSpeed = value;
    try {
      final prefs = await _ensurePrefs();
      await prefs.setString(keyDoubleTapZoomSpeed, value.name);
    } catch (_) {}
  }

  Future<void> setTapZoneLayout(ReaderTapZoneLayout value) async {
    if (!_loaded) await load();
    _tapZoneLayout = value;
    try {
      final prefs = await _ensurePrefs();
      await prefs.setString(keyTapZoneLayout, value.name);
    } catch (_) {}
  }

  Future<void> setColorFilter(ReaderColorFilter value) async {
    if (!_loaded) await load();
    _colorFilter = value;
    try {
      final prefs = await _ensurePrefs();
      await prefs.setString(keyColorFilter, value.name);
    } catch (_) {}
  }

  /// Whether page number is shown in the HUD (default true).
  bool get showPageNumber => _showPageNumber;

  /// Whether battery status is shown in the HUD (default false).
  bool get showBattery => _showBattery;

  /// Whether clock is shown in the HUD (default false).
  bool get showClock => _showClock;

  /// Whether tap navigation zones are inverted (default false).
  bool get invertTaps => _invertTaps;

  /// Whether volume key navigation direction is inverted (default false).
  bool get invertVolume => _invertVolume;

  /// Whether uniform page borders are auto-cropped in horizontal mode.
  bool get cropBorders => _cropBorders;

  /// How double-page spreads are displayed in horizontal mode.
  ReaderSpreadMode get spreadMode => _spreadMode;

  /// Whether the reader automatically downloads the next chapter in background.
  bool get autoDownloadNext => _autoDownloadNext;

  /// When [autoDownloadNext] is enabled, restrict auto-downloads to Wi-Fi/Ethernet.
  bool get autoDownloadWifiOnly => _autoDownloadWifiOnly;

  /// When true, restricts next-chapter prebuffering to Wi-Fi/Ethernet to save
  /// mobile data.
  bool get preloadNextWifiOnly => _preloadNextWifiOnly;

  /// Whether tap and volume-key page turns animate (`true`) or cut
  /// instantaneously (`false`). Default `true`.
  bool get pageTransitions => _pageTransitions;

  /// Paged reader snap/turn feel (`smooth` default silky 60Hz glide,
  /// `balanced` crisp mid-speed glide, or `snappy` Mihon quintic snap).
  ReaderPageTurnFeel get pageTurnFeel => _pageTurnFeel;

  Future<void> setPageTurnFeel(ReaderPageTurnFeel value) async {
    if (!_loaded) await load();
    _pageTurnFeel = value;
    try {
      final prefs = await _ensurePrefs();
      await prefs.setString(keyPageTurnFeel, value.name);
    } catch (_) {}
  }

  /// Whether an interstitial transition page is always shown between
  /// consecutive loaded chapters (`true`, matching Mihon's default) or omitted
  /// when the next chapter is already loaded with no gap (`false`).
  bool get alwaysShowChapterTransition => _alwaysShowChapterTransition;

  double get dim => _dim;
  double get warmth => _warmth;
  bool get volumePaging => _volumePaging;
  bool get tapPaging => _tapPaging;
  double get doubleTapZoom => _doubleTapZoom;
  double get verticalPageGap => _verticalPageGap;

  Future<void> setDim(double value) async {
    if (!_loaded) await load();
    _dim = value.clamp(0.0, 0.75);
    final prefs = await _ensurePrefs();
    await prefs.setInt(keyDim, (_dim * 100).round());
  }

  Future<void> setWarmth(double value) async {
    if (!_loaded) await load();
    _warmth = value.clamp(0.0, 1.0);
    final prefs = await _ensurePrefs();
    await prefs.setInt(keyWarmth, (_warmth * 100).round());
  }

  Future<void> setVolumePaging(bool value) async {
    if (!_loaded) await load();
    _volumePaging = value;
    final prefs = await _ensurePrefs();
    await prefs.setBool(keyVolumePaging, value);
  }

  Future<void> setTapPaging(bool value) async {
    if (!_loaded) await load();
    _tapPaging = value;
    final prefs = await _ensurePrefs();
    await prefs.setBool(keyTapPaging, value);
  }

  Future<void> setDoubleTapZoom(double value) async {
    if (!_loaded) await load();
    _doubleTapZoom = value.clamp(1.25, 3.0);
    final prefs = await _ensurePrefs();
    await prefs.setDouble(keyDoubleTapZoom, _doubleTapZoom);
  }

  Future<void> setVerticalPageGap(double value) async {
    if (!_loaded) await load();
    _verticalPageGap = value.clamp(0.0, 32.0);
    final prefs = await _ensurePrefs();
    await prefs.setDouble(keyVerticalPageGap, _verticalPageGap);
  }

  /// Updates and persists the scale type.
  Future<void> setScaleType(ReaderScaleType type) async {
    if (!_loaded) await load();
    _scaleType = type;
    final prefs = await _ensurePrefs();
    await prefs.setString(keyScaleType, type.name);
  }

  /// Updates and persists the canvas background color.
  Future<void> setBackgroundColor(ReaderBackgroundColor color) async {
    if (!_loaded) await load();
    _backgroundColor = color;
    if (_prefsOverride == null) {
      lastKnownBackgroundColor = color;
    }
    final prefs = await _ensurePrefs();
    await prefs.setString(keyBackgroundColor, color.name);
  }

  /// Updates and persists the show page number toggle.
  Future<void> setShowPageNumber(bool show) async {
    if (!_loaded) await load();
    _showPageNumber = show;
    final prefs = await _ensurePrefs();
    await prefs.setBool(keyShowPageNumber, show);
  }

  /// Updates and persists the show battery toggle.
  Future<void> setShowBattery(bool show) async {
    if (!_loaded) await load();
    _showBattery = show;
    final prefs = await _ensurePrefs();
    await prefs.setBool(keyShowBattery, show);
  }

  /// Updates and persists the show clock toggle.
  Future<void> setShowClock(bool show) async {
    if (!_loaded) await load();
    _showClock = show;
    final prefs = await _ensurePrefs();
    await prefs.setBool(keyShowClock, show);
  }

  /// Updates and persists the invert taps toggle.
  Future<void> setInvertTaps(bool invert) async {
    if (!_loaded) await load();
    _invertTaps = invert;
    final prefs = await _ensurePrefs();
    await prefs.setBool(keyInvertTaps, invert);
  }

  /// Updates and persists the invert volume keys toggle.
  Future<void> setInvertVolume(bool invert) async {
    if (!_loaded) await load();
    _invertVolume = invert;
    final prefs = await _ensurePrefs();
    await prefs.setBool(keyInvertVolume, invert);
  }

  /// Updates and persists the crop borders toggle.
  Future<void> setCropBorders(bool crop) async {
    if (!_loaded) await load();
    _cropBorders = crop;
    final prefs = await _ensurePrefs();
    await prefs.setBool(keyCropBorders, crop);
  }

  /// Updates and persists the double-page spread handling mode.
  Future<void> setSpreadMode(ReaderSpreadMode mode) async {
    if (!_loaded) await load();
    _spreadMode = mode;
    final prefs = await _ensurePrefs();
    await prefs.setString(keySpreadMode, mode.name);
  }

  /// Updates and persists the auto-download next chapter toggle.
  Future<void> setAutoDownloadNext(bool enabled) async {
    if (!_loaded) await load();
    _autoDownloadNext = enabled;
    final prefs = await _ensurePrefs();
    await prefs.setBool(keyAutoDownloadNext, enabled);
  }

  /// Updates and persists the Wi-Fi-only guard for auto-downloading next chapter.
  Future<void> setAutoDownloadWifiOnly(bool wifiOnly) async {
    if (!_loaded) await load();
    _autoDownloadWifiOnly = wifiOnly;
    final prefs = await _ensurePrefs();
    await prefs.setBool(keyAutoDownloadWifiOnly, wifiOnly);
  }

  /// Updates and persists the Wi-Fi-only guard for next-chapter prebuffering.
  Future<void> setPreloadNextWifiOnly(bool wifiOnly) async {
    if (!_loaded) await load();
    _preloadNextWifiOnly = wifiOnly;
    final prefs = await _ensurePrefs();
    await prefs.setBool(keyPreloadNextWifiOnly, wifiOnly);
  }

  /// Updates and persists the page transitions toggle.
  Future<void> setPageTransitions(bool enabled) async {
    if (!_loaded) await load();
    _pageTransitions = enabled;
    final prefs = await _ensurePrefs();
    await prefs.setBool(keyPageTransitions, enabled);
  }

  /// Updates and persists the chapter transition page toggle.
  Future<void> setAlwaysShowChapterTransition(bool enabled) async {
    if (!_loaded) await load();
    _alwaysShowChapterTransition = enabled;
    final prefs = await _ensurePrefs();
    await prefs.setBool(keyAlwaysShowChapterTransition, enabled);
  }

  /// The stored override for [key], or null when the series follows the
  /// global default.
  ReaderMode? modeFor(String key) => _modes[key];

  /// Whether [key] has an override (drives the sheet's reset row).
  bool hasOverride(String key) => _modes.containsKey(key);

  /// Every per-series override, keyed by bookmark key. Unmodifiable copy
  /// for restore planners and UI summaries.
  Map<String, ReaderMode> allOverrides() => Map.unmodifiable(_modes);

  /// Stores the series' override and persists immediately.
  Future<void> setMode(String key, ReaderMode mode) async {
    if (!_loaded) await load();
    _modes[key] = mode;
    await _persist();
  }

  /// Stores several overrides in ONE write. Same contract as [setMode], for a
  /// restore that would otherwise persist once per title.
  Future<void> setModes(Map<String, ReaderMode> modes) async {
    if (modes.isEmpty) return;
    if (!_loaded) await load();
    var changed = false;
    for (final entry in modes.entries) {
      if (_modes[entry.key] == entry.value) continue;
      _modes[entry.key] = entry.value;
      changed = true;
    }
    if (!changed) return;
    await _persist();
  }

  /// Drops the series' override and persists; no-op when absent.
  Future<void> clear(String key) async {
    if (!_loaded) await load();
    if (_modes.remove(key) == null) return;
    await _persist();
  }

  /// Drops every override (replace-mode restore) and persists.
  Future<void> clearAll() async {
    if (!_loaded) await load();
    if (_modes.isEmpty) return;
    _modes.clear();
    await _persist();
  }

  Future<void> _persist() async {
    final payload = {
      for (final entry in _modes.entries) entry.key: entry.value.name,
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
