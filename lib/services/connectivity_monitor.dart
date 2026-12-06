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
  ConnectivityMonitor({Stream<List<ConnectivityResult>>? streamOverride})
      : _override = streamOverride;

  final Stream<List<ConnectivityResult>>? _override;
  StreamSubscription<List<ConnectivityResult>>? _sub;
  final StreamController<bool> _onOnline =
      StreamController<bool>.broadcast();
  bool? _lastOnline;

  /// Fires `true` each time the device comes back online.
  Stream<bool> get onOnline => _onOnline.stream;

  /// Latest known online state from the connectivity stream, or `null` before
  /// the first platform event arrives.
  bool? get isOnline => _lastOnline;

  /// Starts listening. Safe to call repeatedly.
  void start() {
    if (_sub != null) return;
    _sub = (_override ?? Connectivity().onConnectivityChanged)
        .listen(_onResults);
    if (_override == null) {
      unawaited(
        Connectivity()
            .checkConnectivity()
            .then(_onResults)
            .catchError((Object _) {}),
      );
    }
  }

  void _onResults(List<ConnectivityResult> results) {
    final online = results.isNotEmpty &&
        results.any((r) => r != ConnectivityResult.none);
    if (online && _lastOnline != true) {
      _onOnline.add(true);
    }
    _lastOnline = online;
  }

  Future<void> dispose() async {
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
