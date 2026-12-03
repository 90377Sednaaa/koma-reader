import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// A fake `koma/mihon_extension` [MethodChannel] for unit testing the Dart
/// service without a device.
///
/// It records every invocation and returns canned responses, so the exact
/// argument maps sent by [MihonExtensionService] (getDetails / getChapters /
/// getPages today, and the memo / timeout contracts in later tasks) can be
/// asserted deterministically.
class FakeMihonChannel {
  FakeMihonChannel({this.channelName = 'koma/mihon_extension'})
      : _channel = MethodChannel(channelName) {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, _onMethodCall);
  }

  final String channelName;
  final MethodChannel _channel;

  /// Every [MethodCall] the service has made, in order.
  final List<MethodCall> calls = [];

  /// Per-method canned response. When absent, a safe default is returned so the
  /// service does not treat the call as a failure.
  final Map<String, dynamic> responses = {};

  /// Methods whose reply never arrives - the platform channel is wedged.
  ///
  /// Used by the timeout contract tests: the Dart side must break out of the
  /// call through its own backstop instead of waiting forever.
  final Set<String> wedgedMethods = {};

  /// Methods that reply a typed platform error - the native host's
  /// `safeReply.error(code, message)` shape. The map value is
  /// `[code, message]`; the Dart side sees a [PlatformException].
  final Map<String, List<String>> errorReplies = {};

  /// The most recent call for [method], or null when never invoked.
  MethodCall? callFor(String method) {
    for (var i = calls.length - 1; i >= 0; i--) {
      if (calls[i].method == method) return calls[i];
    }
    return null;
  }

  /// All calls for [method], in invocation order.
  List<MethodCall> callsFor(String method) =>
      calls.where((c) => c.method == method).toList();

  /// Asserts the most recent [method] call carried [expectedArgs].
  void expectArgs(String method, Map<String, Object?> expectedArgs) {
    final call = callFor(method);
    if (call == null) {
      throw StateError('expected a "$method" call but none was made');
    }
    final args = call.arguments;
    if (args is! Map) {
      throw StateError('"$method" arguments were not a Map: $args');
    }
    final actual = Map<String, Object?>.from(args);
    for (final entry in expectedArgs.entries) {
      if (!actual.containsKey(entry.key) || actual[entry.key] != entry.value) {
        throw StateError(
          'expected $method args $expectedArgs but got $actual',
        );
      }
    }
  }

  Future<dynamic> _onMethodCall(MethodCall call) async {
    calls.add(call);
    if (wedgedMethods.contains(call.method)) {
      return Completer<dynamic>().future;
    }
    final error = errorReplies[call.method];
    if (error != null) {
      throw PlatformException(code: error[0], message: error[1]);
    }
    if (responses.containsKey(call.method)) return responses[call.method];
    switch (call.method) {
      case 'getDetails':
        return {'url': call.arguments is Map ? (call.arguments as Map)['url'] : null};
      case 'getChapters':
      case 'getPages':
        return [];
      default:
        return null;
    }
  }

  void dispose() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(_channel, null);
  }
}
