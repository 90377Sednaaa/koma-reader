import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'update_settings_store.dart';

/// Thin Dart bridge for Android's [BackgroundUpdateJobService] (`JobScheduler`).
///
/// Koma's chapter sweep depends on main-isolate state (`BookmarkProvider`,
/// `CatalogProvider`, `MihonExtensionService`, `UpdateSweepCursor`). Instead of
/// duplicating that graph in a headless isolate, this scheduler registers an
/// OS-managed periodic wakeup that:
/// - immediately nudges Dart via `onBackgroundUpdateTick` when the app engine
///   is alive, and
/// - persists a pending-trigger timestamp so the next launch or resume drains
///   the trigger and runs a resumable sweep via `UpdateSweepCursor`.
class BackgroundUpdateScheduler {
  BackgroundUpdateScheduler({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(channelName);

  static const String channelName = 'koma/background_updates';

  static final BackgroundUpdateScheduler instance = BackgroundUpdateScheduler();

  final MethodChannel _channel;

  /// Test seam: enables channel invocation on non-Android host platforms.
  @visibleForTesting
  bool debugForceAndroid = false;

  VoidCallback? _onBackgroundTick;
  bool _handlerInstalled = false;

  bool get _isSupported =>
      debugForceAndroid || (!kIsWeb && Platform.isAndroid);

  /// Whether [interval] should register a periodic OS background job.
  static bool isPeriodicBackgroundInterval(AutoUpdateInterval interval) =>
      switch (interval) {
        AutoUpdateInterval.every6Hours ||
        AutoUpdateInterval.every12Hours ||
        AutoUpdateInterval.daily ||
        AutoUpdateInterval.every2Days =>
          true,
        AutoUpdateInterval.never || AutoUpdateInterval.onLaunch => false,
      };

  /// Syncs the native Android `JobScheduler` job with the user's update
  /// interval and constraints. Cancels the job for `never` and `onLaunch`.
  Future<bool> syncSchedule({
    required AutoUpdateInterval interval,
    required bool wifiOnly,
    required bool chargingOnly,
  }) async {
    if (!_isSupported) return false;
    try {
      if (!isPeriodicBackgroundInterval(interval)) {
        await _channel.invokeMethod<bool>('cancel');
        return false;
      }
      final scheduled = await _channel.invokeMethod<bool>(
        'schedule',
        <String, Object>{
          'interval': interval.name,
          'wifiOnly': wifiOnly,
          'chargingOnly': chargingOnly,
        },
      );
      return scheduled ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  /// Atomically consumes and returns any background wakeup timestamp recorded
  /// by `BackgroundUpdateJobService` while Flutter was inactive, or `null`.
  Future<DateTime?> consumePendingTrigger() async {
    if (!_isSupported) return null;
    try {
      final ts = await _channel.invokeMethod<int>('consumePendingTrigger');
      if (ts == null || ts <= 0) return null;
      return DateTime.fromMillisecondsSinceEpoch(ts);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Subscribes to live `onBackgroundUpdateTick` nudges from Android when the
  /// OS fires the scheduled job while the Flutter engine is mounted.
  void setOnBackgroundTick(VoidCallback? callback) {
    _onBackgroundTick = callback;
    if (callback != null && !_handlerInstalled) {
      _handlerInstalled = true;
      _channel.setMethodCallHandler(_handleNativeCall);
    } else if (callback == null && _handlerInstalled) {
      _handlerInstalled = false;
      _channel.setMethodCallHandler(null);
    }
  }

  Future<Object?> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onBackgroundUpdateTick') {
      _onBackgroundTick?.call();
    }
    return null;
  }
}
