import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'mihon/mihon_extension_service.dart';

/// When Android's `FLAG_SECURE` window flag should hide Koma in Recents and
/// block screenshots.
enum SecureScreenMode {
  off('off', 'Off'),
  incognitoOnly('incognito', 'Only in Incognito'),
  always('always', 'Always');

  const SecureScreenMode(this.storageValue, this.label);

  final String storageValue;
  final String label;

  static SecureScreenMode fromStorage(String? raw) {
    for (final mode in values) {
      if (mode.storageValue == raw) return mode;
    }
    return SecureScreenMode.off;
  }
}

/// Manages Android's `FLAG_SECURE` state across app launch, mode switches, and
/// live Incognito toggles.
class SecureScreenService extends ChangeNotifier {
  SecureScreenService({
    MethodChannel? channel,
    MihonExtensionService? extensions,
  })  : _channel = channel ?? _defaultChannel,
        _extensionsOverride = extensions;

  static const MethodChannel _defaultChannel = MethodChannel('koma/security');
  static const String prefKey = 'koma_secure_screen_mode';

  static SecureScreenService instance = SecureScreenService();

  final MethodChannel _channel;
  final MihonExtensionService? _extensionsOverride;

  SecureScreenMode _mode = SecureScreenMode.off;
  bool _loaded = false;
  bool _listening = false;
  bool? _lastApplied;

  SecureScreenMode get mode => _mode;
  bool get isLoaded => _loaded;

  MihonExtensionService get _extensions =>
      _extensionsOverride ?? MihonExtensionService.instance;

  bool get shouldSecure => switch (_mode) {
        SecureScreenMode.off => false,
        SecureScreenMode.always => true,
        SecureScreenMode.incognitoOnly =>
            _extensions.globalIncognito ||
            _extensions.incognitoExtensions.isNotEmpty,
      };

  /// Loads the persisted mode, subscribes to Incognito changes, and applies
  /// the window flag immediately. Safe to call repeatedly.
  Future<void> load() async {
    if (!_listening) {
      _listening = true;
      _extensions.addListener(_onExtensionsChanged);
    }
    if (!_loaded) {
      try {
        final prefs = await SharedPreferences.getInstance();
        _mode = SecureScreenMode.fromStorage(prefs.getString(prefKey));
      } catch (_) {}
      _loaded = true;
      notifyListeners();
    }
    await apply();
  }

  Future<void> setMode(SecureScreenMode next) async {
    if (_mode == next && _loaded) {
      await apply();
      return;
    }
    _mode = next;
    _loaded = true;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(prefKey, next.storageValue);
    } catch (_) {}
    await apply();
  }

  void _onExtensionsChanged() {
    if (_mode == SecureScreenMode.incognitoOnly) {
      unawaited(apply());
    }
  }

  Future<void> apply() async {
    final enabled = shouldSecure;
    if (_lastApplied == enabled) return;
    try {
      await _channel.invokeMethod<bool>('setSecureScreen', {
        'enabled': enabled,
      });
      _lastApplied = enabled;
    } catch (_) {
      // Non-Android / headless test host without a security channel, or a
      // transient failure before the Activity attaches. Leave `_lastApplied`
      // unchanged so a subsequent `apply()` retries.
    }
  }

  @override
  void dispose() {
    if (_listening) {
      _listening = false;
      _extensions.removeListener(_onExtensionsChanged);
    }
    super.dispose();
  }
}
