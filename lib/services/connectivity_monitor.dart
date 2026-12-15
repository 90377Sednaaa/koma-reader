import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

/// Watches device connectivity and emits on every offline -> online
/// transition, so consumers (the sync outbox flush) react to the moment
/// the network returns.
///
/// The stream is injectable for tests; production listens to
/// connectivity_plus. Only TRUE transitions are emitted - moving between
/// two online transports (wifi -> ethernet) stays silent.
class ConnectivityMonitor {
  ConnectivityMonitor({
    Stream<List<ConnectivityResult>>? streamOverride,
    Future<List<ConnectivityResult>> Function()? checkOverride,
  })  : _override = streamOverride,
        _check = checkOverride;

  final Stream<List<ConnectivityResult>>? _override;
  final Future<List<ConnectivityResult>> Function()? _check;
  StreamSubscription<List<ConnectivityResult>>? _sub;
  final StreamController<bool> _onOnline =
      StreamController<bool>.broadcast();
  bool? _lastOnline;
  bool _hasStreamEvent = false;
  bool _disposed = false;

  /// Fires `true` each time the device comes back online.
  Stream<bool> get onOnline => _onOnline.stream;

  /// Latest known online state from the connectivity stream, or `null` before
  /// the first platform event arrives.
  bool? get isOnline => _lastOnline;

  /// Starts listening. Safe to call repeatedly.
  void start() {
    if (_sub != null || _disposed) return;
    _sub = (_override ?? Connectivity().onConnectivityChanged).listen(
      (results) => _onResults(results, fromStream: true),
    );
    if (_override == null || _check != null) {
      final check = _check ?? Connectivity().checkConnectivity;
      unawaited(
        check()
            .then((results) {
              // Do not let a slow initial check clobber a newer stream event.
              if (!_hasStreamEvent) {
                _onResults(results, fromStream: false);
              }
            })
            .catchError((Object _) {}),
      );
    }
  }

  /// Actively re-queries platform connectivity (e.g. on app resume) and emits
  /// on [onOnline] if the device transitioned from offline to online while the
  /// platform callback was missed or backgrounded.
  Future<bool> refresh() async {
    if (_disposed) return _lastOnline ?? false;
    if (_override != null && _check == null) {
      return _lastOnline ?? true;
    }
    try {
      final check = _check ?? Connectivity().checkConnectivity;
      final results = await check();
      _onResults(results, fromStream: false);
      return _lastOnline ?? true;
    } catch (_) {
      return _lastOnline ?? true;
    }
  }

  void _onResults(
    List<ConnectivityResult> results, {
    required bool fromStream,
  }) {
    if (_disposed) return;
    if (fromStream) _hasStreamEvent = true;
    final online = results.isNotEmpty &&
        results.any((r) => r != ConnectivityResult.none);
    if (online && _lastOnline != true && !_onOnline.isClosed) {
      _onOnline.add(true);
    }
    _lastOnline = online;
  }

  Future<void> dispose() async {
    _disposed = true;
    await _sub?.cancel();
    _sub = null;
    await _onOnline.close();
  }
}

/// Optional test hook overriding [isOnlineNow].
@visibleForTesting
Future<bool> Function()? onlineCheckOverride;

/// Whether any transport is currently usable, for one-shot checks.
Future<bool> isOnlineNow() async {
  final override = onlineCheckOverride;
  if (override != null) return override();
  try {
    final results = await Connectivity().checkConnectivity();
    return results.isNotEmpty &&
        results.any((r) => r != ConnectivityResult.none);
  } catch (_) {
    // A missing platform channel must never crash the caller; assume
    // online so writes still get attempted.
    return true;
  }
}

/// Optional test hook overriding [isOnUnmeteredNetworkNow].
@visibleForTesting
Future<bool> Function()? unmeteredNetworkCheckOverride;

/// Whether the device is currently on Wi-Fi or Ethernet (unmetered transport).
/// Assumes `true` if the platform channel is absent in headless tests.
Future<bool> isOnUnmeteredNetworkNow() async {
  final override = unmeteredNetworkCheckOverride;
  if (override != null) return override();
  try {
    final results = await Connectivity().checkConnectivity();
    if (results.isEmpty) return false;
    return results.any(
      (r) => r == ConnectivityResult.wifi || r == ConnectivityResult.ethernet,
    );
  } catch (_) {
    return true;
  }
}
