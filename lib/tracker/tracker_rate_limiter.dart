/// Lightweight serialized request pacing and HTTP 429 `Retry-After` backoff
/// shared by secondary tracker API clients (MAL, Kitsu, MangaUpdates).
library;

import 'dart:async';

import 'package:http/http.dart' as http;

class TrackerRateLimiter {
  TrackerRateLimiter({
    this.minInterval = const Duration(milliseconds: 350),
    this.maxRetries = 2,
    Future<void> Function(Duration)? delay,
    DateTime Function()? now,
  })  : _delay = delay ?? Future<void>.delayed,
        _now = now ?? DateTime.now;

  final Duration minInterval;
  final int maxRetries;
  final Future<void> Function(Duration) _delay;
  final DateTime Function() _now;

  Future<void> _tail = Future<void>.value();
  DateTime? _lastRequestAt;

  /// Runs [send] serially, enforcing [minInterval] between consecutive starts
  /// and retrying HTTP 429 responses using `Retry-After` (capped at 10s, 1s
  /// fallback) up to [maxRetries] times.
  Future<http.Response> run(Future<http.Response> Function() send) {
    final completer = Completer<http.Response>();
    final previous = _tail;
    _tail = previous.then((_) async {
      try {
        final response = await _executeWithRetry(send);
        completer.complete(response);
      } catch (e, st) {
        completer.completeError(e, st);
      }
    });
    return completer.future;
  }

  Future<http.Response> _executeWithRetry(
    Future<http.Response> Function() send,
  ) async {
    for (var attempt = 0; ; attempt++) {
      await _pace();
      final response = await send();
      if (response.statusCode != 429 || attempt >= maxRetries) {
        return response;
      }
      await _delay(parseRetryAfter(response.headers['retry-after']));
    }
  }

  Future<void> _pace() async {
    if (minInterval > Duration.zero && _lastRequestAt != null) {
      final elapsed = _now().difference(_lastRequestAt!);
      final wait = minInterval - elapsed;
      if (wait > Duration.zero) {
        await _delay(wait);
      }
    }
    _lastRequestAt = _now();
  }

  /// Parses an HTTP `Retry-After` header in integer seconds, clamped to
  /// `0..10s` with a `1s` fallback when missing or unparseable.
  static Duration parseRetryAfter(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return const Duration(seconds: 1);
    }
    final seconds = int.tryParse(raw.trim());
    if (seconds == null) {
      return const Duration(seconds: 1);
    }
    return Duration(seconds: seconds.clamp(0, 10));
  }
}
