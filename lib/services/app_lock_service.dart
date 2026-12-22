import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Manages biometric/device-credential App Lock with configurable idle timeout.
///
/// Mirrors the lock flag to Android's native `koma_app_lock_prefs` via the
/// `koma/security` MethodChannel so home-screen widgets respect App Lock even
/// when Flutter is not running.
class AppLockService extends ChangeNotifier {
  AppLockService({
    MethodChannel? channel,
    SharedPreferences? prefs,
  })  : _channel = channel ?? _defaultChannel,
        _prefsOverride = prefs;

  static const MethodChannel _defaultChannel = MethodChannel('koma/security');
  static const String keyEnabled = 'koma_app_lock_enabled';
  static const String keyTimeoutMinutes = 'koma_app_lock_timeout_min';
  static const List<int> allowedTimeouts = [0, 1, 2, 5, 10];

  static AppLockService instance = AppLockService();

  final MethodChannel _channel;
  final SharedPreferences? _prefsOverride;
  SharedPreferences? _prefs;

  bool _enabled = false;
  int _timeoutMinutes = 0;
  bool _isLocked = false;
  bool _loaded = false;
  DateTime? _backgroundedAt;

  bool get enabled => _enabled;
  int get timeoutMinutes => _timeoutMinutes;
  bool get isLocked => _isLocked;
  bool get isLoaded => _loaded;
  DateTime? get backgroundedAt => _backgroundedAt;

  Future<SharedPreferences> _ensurePrefs() async =>
      _prefs ??= _prefsOverride ?? await SharedPreferences.getInstance();

  static String timeoutLabel(int minutes) => switch (minutes) {
        0 => 'Immediately',
        1 => 'After 1 minute',
        _ => 'After $minutes minutes',
      };

  /// Pure decision helper determining whether returning from background at [now]
  /// should lock the app given [backgroundedAt] and [timeoutMinutes].
  bool shouldLockAfterBackground({
    required DateTime? backgroundedAt,
    required DateTime now,
  }) {
    if (!_enabled) return false;
    if (_timeoutMinutes <= 0) return true;
    if (backgroundedAt == null) return false;
    return now.difference(backgroundedAt) >= Duration(minutes: _timeoutMinutes);
  }

  Future<void> load() async {
    try {
      final prefs = await _ensurePrefs();
      _enabled = prefs.getBool(keyEnabled) ?? false;
      final rawTimeout = prefs.getInt(keyTimeoutMinutes) ?? 0;
      _timeoutMinutes =
          allowedTimeouts.contains(rawTimeout) ? rawTimeout : 0;
    } catch (_) {}
    _loaded = true;
    _isLocked = _enabled;
    await _syncNativeFlag(_enabled);
    notifyListeners();
  }

  Future<bool> canAuthenticate() async {
    try {
      final ok = await _channel.invokeMethod<bool>('canAuthenticate');
      return ok ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> setEnabled(bool value) async {
    _enabled = value;
    _loaded = true;
    if (!value) {
      _isLocked = false;
      _backgroundedAt = null;
    }
    notifyListeners();
    try {
      final prefs = await _ensurePrefs();
      await prefs.setBool(keyEnabled, value);
    } catch (_) {}
    await _syncNativeFlag(value);
  }

  Future<void> setTimeoutMinutes(int minutes) async {
    final normalized = allowedTimeouts.contains(minutes) ? minutes : 0;
    _timeoutMinutes = normalized;
    _loaded = true;
    notifyListeners();
    try {
      final prefs = await _ensurePrefs();
      await prefs.setInt(keyTimeoutMinutes, normalized);
    } catch (_) {}
  }

  void onAppBackgrounded(DateTime now) {
    if (!_enabled) return;
    _backgroundedAt = now;
    if (_timeoutMinutes == 0 && !_isLocked) {
      _isLocked = true;
      notifyListeners();
    }
  }

  void onAppResumed(DateTime now) {
    if (!_enabled) return;
    if (shouldLockAfterBackground(backgroundedAt: _backgroundedAt, now: now)) {
      if (!_isLocked) {
        _isLocked = true;
        notifyListeners();
      }
    }
    _backgroundedAt = null;
  }

  Future<bool> unlockWithBiometrics({
    String reason = 'Unlock Koma',
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>(
        'authenticate',
        <String, Object>{'reason': reason},
      );
      if (ok == true) {
        _isLocked = false;
        _backgroundedAt = null;
        notifyListeners();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  @visibleForTesting
  void unlockForTesting() {
    _isLocked = false;
    _backgroundedAt = null;
    notifyListeners();
  }

  Future<void> _syncNativeFlag(bool enabled) async {
    try {
      await _channel.invokeMethod<bool>(
        'setAppLockEnabled',
        <String, Object>{'enabled': enabled},
      );
    } catch (_) {}
  }
}
