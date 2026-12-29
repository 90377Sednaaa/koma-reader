/// Throttled GraphQL client for the AniList API (https://graphql.anilist.co).
///
/// All traffic goes through here - nothing else in the app talks to AniList
/// (spec requirement: isolated service layer). Requests are serialized and
/// spaced at least [minInterval] apart so bursts of pushes stay well inside
/// AniList's public rate limits. Errors surface as typed exceptions so the
/// sync engine can distinguish retryable / fatal / re-auth situations.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../tracker_status.dart';
import 'anilist_models.dart';
import 'anilist_oauth.dart'
    show anilistClientId, anilistRedirectUri, anilistTokenEndpoint;
import 'anilist_parser.dart';
import 'anilist_queries.dart';
import '../../models/unified_manga_metadata.dart';


class AniListApiException implements Exception {
  AniListApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() =>
      'AniListApiException($statusCode): $message';
}

/// HTTP 429 - the engine decides how long to wait via [retryAfter].
class AniListRateLimitException extends AniListApiException {
  AniListRateLimitException(super.message, {required this.retryAfter});

  final Duration retryAfter;
}

/// Token invalid or revoked - the only error that maps to Reconnect state.
class AniListAuthException extends AniListApiException {
  AniListAuthException(super.message);
}

class _AniListQueueItem {
  _AniListQueueItem({
    required this.execute,
    required this.completer,
    this.priority = false,
    this.throttle = true,
  });

  final Future<dynamic> Function() execute;
  final Completer<dynamic> completer;
  final bool priority;
  final bool throttle;
}

class AniListApiClient {
  /// Process-wide shared client so metadata prefetching, tracker sync/import,
  /// and source migration share one serialized priority queue and 429 cooldown
  /// window (starting at the safe 2100ms degraded-mode floor and adapting from
  /// live `X-RateLimit-*` response headers).
  static AniListApiClient? _shared;
  static AniListApiClient get shared => _shared ??= AniListApiClient();

  /// Resets the shared singleton (intended for test isolation so rate-limit
  /// timestamps and queues never bleed across independent test cases).
  static void resetSharedForTest() {
    _shared?.close();
    _shared = null;
  }

  AniListApiClient({
    http.Client? client,
    DateTime Function()? now,
    Future<void> Function(Duration duration)? sleep,
    this.minInterval = const Duration(milliseconds: 2100),
    this.endpoint = 'https://graphql.anilist.co',
    this.requestTimeout = defaultRequestTimeout,
  })  : _clientOverride = client,
        _now = now ?? DateTime.now,
        _sleep = sleep ?? ((d) => Future<void>.delayed(d));

  final http.Client? _clientOverride;
  final DateTime Function() _now;
  final Future<void> Function(Duration duration) _sleep;
  final Duration minInterval;
  final String endpoint;

  /// Per-request bound (overridable in tests). All calls share one queue,
  /// so one hung socket must never block every other AniList operation.
  static const Duration defaultRequestTimeout = Duration(seconds: 15);
  final Duration requestTimeout;

  http.Client? _ownedClient;
  DateTime _lastRequestAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// Adaptive pacing derived from AniList's `X-RateLimit-*` response headers.
  /// Null until the server reports rate-limit headers, falling back to
  /// [minInterval].
  Duration? _adaptiveInterval;

  /// Server-signaled cooldown window (when `X-RateLimit-Remaining == 0` or an
  /// HTTP 429 arrives) so subsequent queued requests wait for the reset instead
  /// of hammering into repeated 429s.
  DateTime? _cooldownUntil;

  static const Duration _minAdaptiveInterval = Duration(milliseconds: 350);
  static const Duration _maxAdaptiveInterval = Duration(seconds: 15);
  static const Duration _maxCooldown = Duration(seconds: 120);

  /// Priority queue for serializing requests while allowing urgent
  /// interactive lookups (e.g. user opening a title) to jump ahead of
  /// background prefetch operations.
  final List<_AniListQueueItem> _queue = [];
  bool _isProcessing = false;

  http.Client get _client =>
      _clientOverride ?? (_ownedClient ??= http.Client());

  /// Closes the internally-owned [http.Client] if one was instantiated.
  void close() {
    _ownedClient?.close();
    _ownedClient = null;
  }

  Future<T> _enqueue<T>(
    Future<T> Function() execute, {
    bool priority = false,
    bool throttle = true,
  }) {
    final completer = Completer<T>();
    final item = _AniListQueueItem(
      execute: execute,
      completer: completer,
      priority: priority,
      throttle: throttle,
    );

    if (priority) {
      final lastPriority = _queue.lastIndexWhere((e) => e.priority);
      if (lastPriority == -1) {
        _queue.insert(0, item);
      } else {
        _queue.insert(lastPriority + 1, item);
      }
    } else {
      _queue.add(item);
    }

    _processQueue();
    return completer.future;
  }

  Future<void> _processQueue() async {
    if (_isProcessing) return;
    _isProcessing = true;
    while (_queue.isNotEmpty) {
      // Only await _throttle() when a cooldown or pacing delay is actually
      // active — and do so BEFORE dequeuing so a priority lookup arriving
      // during a sleep jumps ahead of normal queued items. When idle, pop
      // synchronously so the first caller immediately takes the in-flight slot.
      if (_queue.first.throttle) {
        if (_needsThrottleWait()) {
          await _throttle();
          if (_queue.isEmpty) break;
        } else {
          _cooldownUntil = null;
          _lastRequestAt = _now();
        }
      }
      final item = _queue.removeAt(0);
      try {
        final result = await item.execute();
        if (!item.completer.isCompleted) {
          item.completer.complete(result);
        }
      } catch (e, st) {
        if (!item.completer.isCompleted) {
          item.completer.completeError(e, st);
        }
      }
    }
    _isProcessing = false;
  }

  Future<AniListViewer> fetchViewer(String accessToken) async =>
      parseViewer(await _run(
        anilistViewerQuery,
        const {},
        accessToken,
        priority: true,
      ));

  Future<List<AniListMediaListEntry>> fetchLibrary({
    required String accessToken,
    required int userId,
  }) async =>
      parseLibrary(await _run(
        anilistLibraryQuery,
        {'userId': userId},
        accessToken,
        priority: true,
      ));

  Map<String, int>? _fuzzyDate(DateTime? d) => d == null
      ? null
      : {'year': d.year, 'month': d.month, 'day': d.day};

  Future<void> saveEntry({
    required String accessToken,
    required int mediaId,
    int? progress,
    TrackerStatus? status,
    int? scoreRaw,
    DateTime? startedAt,
    DateTime? completedAt,
    bool? isPrivate,
  }) async {
    await _run(
      anilistSaveEntryMutation,
      {
        'mediaId': mediaId,
        'progress': ?progress,
        if (status != null) 'status': anilistStatusFor(status),
        if (scoreRaw != null) 'scoreRaw': scoreRaw.clamp(0, 100),
        if (startedAt != null) 'startedAt': _fuzzyDate(startedAt),
        if (completedAt != null) 'completedAt': _fuzzyDate(completedAt),
        'private': ?isPrivate,
      },
      accessToken,
      priority: true,
    );
  }

  /// Removes a list entry from AniList by its remote `MediaList.id`.
  Future<bool> deleteEntry({
    required String accessToken,
    required int entryId,
  }) async {
    final envelope = await _run(
      anilistDeleteEntryMutation,
      {'id': entryId},
      accessToken,
      priority: true,
    );
    final data = (envelope['data'] as Map<String, dynamic>?) ?? envelope;
    final res = data['DeleteMediaListEntry'];
    return res is Map && res['deleted'] == true;
  }

  /// Ranked manga search for auto-identifying untracked bookmarks.
  Future<List<AniListMedia>> searchMedia({
    String accessToken = '',
    required String query,
    bool priority = false,
  }) async =>
      parseMediaSearch(
          await _run(anilistMediaSearchQuery, {'search': query}, accessToken, priority: priority));


  /// Rich manga search for unified metadata resolution. Unauthenticated.
  Future<List<UnifiedMangaMetadata>> searchMediaRich({
    String accessToken = '',
    required String query,
    bool priority = false,
  }) async {
    final envelope = await _run(
      anilistMediaSearchRichQuery,
      {'search': query},
      accessToken,
      priority: priority,
    );
    final data = (envelope['data'] as Map<String, dynamic>?) ?? envelope;
    final page = data['Page'] as Map<String, dynamic>? ?? const {};
    final list = page['media'] as List<dynamic>? ?? const [];
    return [
      for (final item in list)
        if (item is Map<String, dynamic>)
          UnifiedMangaMetadata.fromAniListJson(item),
    ];
  }

  /// Resolves multiple title searches in one GraphQL POST using aliased pages.
  Future<Map<String, List<UnifiedMangaMetadata>>> searchMediaRichBatch(
    List<String> queries, {
    String accessToken = '',
    bool priority = false,
  }) =>
      _searchMediaBatchWithQuery(
        queries,
        queryBuilder: buildAniListBatchSearchRichQuery,
        accessToken: accessToken,
        priority: priority,
      );

  /// Lightweight aliased batch search returning only format/genre/tag/title
  /// classification fields for Comic Preferences filtering (no covers, banners,
  /// synopses, or staff).
  Future<Map<String, List<UnifiedMangaMetadata>>> searchMediaFilterBatch(
    List<String> queries, {
    String accessToken = '',
    bool priority = false,
  }) =>
      _searchMediaBatchWithQuery(
        queries,
        queryBuilder: buildAniListBatchSearchFilterQuery,
        accessToken: accessToken,
        priority: priority,
      );

  Future<Map<String, List<UnifiedMangaMetadata>>> _searchMediaBatchWithQuery(
    List<String> queries, {
    required String Function(int count) queryBuilder,
    String accessToken = '',
    bool priority = false,
  }) async {
    final unique = <String>[];
    final seen = <String>{};
    for (final raw in queries) {
      final q = raw.trim();
      if (q.isEmpty || !seen.add(q)) continue;
      unique.add(q);
    }
    if (unique.isEmpty) return const {};

    final variables = <String, dynamic>{
      for (var i = 0; i < unique.length; i++) 'q$i': unique[i],
    };
    final envelope = await _run(
      queryBuilder(unique.length),
      variables,
      accessToken,
      priority: priority,
    );
    final data = (envelope['data'] as Map<String, dynamic>?) ?? envelope;
    final results = <String, List<UnifiedMangaMetadata>>{};
    for (var i = 0; i < unique.length; i++) {
      final page = data['q$i'] as Map<String, dynamic>? ?? const {};
      final list = page['media'] as List<dynamic>? ?? const [];
      results[unique[i]] = [
        for (final item in list)
          if (item is Map<String, dynamic>)
            UnifiedMangaMetadata.fromAniListJson(item),
      ];
    }
    return results;
  }

  /// Direct lookup by AniList media ID. Unauthenticated.
  Future<UnifiedMangaMetadata?> fetchMediaRichById({
    String accessToken = '',
    required int id,
    bool priority = false,
  }) async {
    final envelope = await _run(
      anilistMediaByIdQuery,
      {'id': id},
      accessToken,
      priority: priority,
    );
    final data = (envelope['data'] as Map<String, dynamic>?) ?? envelope;
    final media = data['Media'] as Map<String, dynamic>?;
    if (media == null) return null;
    return UnifiedMangaMetadata.fromAniListJson(media);
  }

  /// Batched direct lookup by AniList media IDs (`id_in`). Unauthenticated.
  Future<Map<int, UnifiedMangaMetadata>> fetchMediaRichByIds(
    List<int> ids, {
    String accessToken = '',
    bool priority = false,
  }) async {
    final unique = ids.where((id) => id > 0).toSet().toList(growable: false);
    if (unique.isEmpty) return const {};
    final envelope = await _run(
      anilistMediaByIdsQuery,
      {'ids': unique},
      accessToken,
      priority: priority,
    );
    final data = (envelope['data'] as Map<String, dynamic>?) ?? envelope;
    final page = data['Page'] as Map<String, dynamic>? ?? const {};
    final list = page['media'] as List<dynamic>? ?? const [];
    final out = <int, UnifiedMangaMetadata>{};
    for (final item in list) {
      if (item is Map<String, dynamic>) {
        final meta = UnifiedMangaMetadata.fromAniListJson(item);
        if (meta.id > 0) out[meta.id] = meta;
      }
    }
    return out;
  }

  /// Zero-auth lookup of related entries and community recommendations for
  /// AniList [id]. Returns the raw `Media` map or null if absent.
  Future<Map<String, dynamic>?> fetchMediaSuggestionsRaw({
    String accessToken = '',
    required int id,
    bool priority = true,
  }) async {
    final envelope = await _run(
      anilistMediaSuggestionsQuery,
      {'id': id},
      accessToken,
      priority: priority,
    );
    final data = (envelope['data'] as Map<String, dynamic>?) ?? envelope;
    final media = data['Media'];
    return media is Map<String, dynamic> ? media : null;
  }

  /// Exchanges an OAuth authorization code for an access token.
  ///
  /// Form-encoded POST to the token endpoint (GraphQL's JSON/Bearer shape
  /// does not apply here). Returns the raw access token; throws
  /// [AniListApiException] on any failure shape.
  Future<http.Response> _post(
    Uri uri, {
    Map<String, String>? headers,
    Object? body,
  }) async {
    try {
      return await _client
          .post(uri, headers: headers, body: body)
          .timeout(requestTimeout);
    } on TimeoutException {
      throw AniListApiException('AniList request timed out');
    } on http.ClientException catch (e) {
      throw AniListApiException('Network error contacting AniList: ${e.message}');
    } on IOException catch (e) {
      throw AniListApiException('Network error contacting AniList: $e');
    }
  }

  Future<String> exchangeAuthorizationCode({
    required String code,
    required String clientSecret,
    String? clientId,
  }) {
    Future<String> execute() async {
      await _throttle();
      final response = await _post(
        Uri.parse(anilistTokenEndpoint),
        headers: {
          'Content-Type': 'application/x-www-form-urlencoded',
          'Accept': 'application/json',
        },
        body: {
          'grant_type': 'authorization_code',
          'client_id': clientId ?? anilistClientId,
          'client_secret': clientSecret,
          'redirect_uri': anilistRedirectUri,
          'code': code,
        }.entries.map((e) =>
            '${Uri.encodeQueryComponent(e.key)}='
            '${Uri.encodeQueryComponent(e.value)}').join('&'),
      );

      final Map<String, dynamic> decoded;
      try {
        final rawDecoded = jsonDecode(response.body);
        if (rawDecoded is! Map<String, dynamic>) {
          throw AniListApiException('Malformed token response',
              statusCode: response.statusCode);
        }
        decoded = rawDecoded;
      } on FormatException {
        throw AniListApiException('Malformed token response',
            statusCode: response.statusCode);
      }

      if (response.statusCode != 200 || decoded.containsKey('errors')) {
        final errors = decoded['errors'];
        String? firstErr;
        if (errors is List && errors.isNotEmpty && errors.first is Map) {
          firstErr = (errors.first as Map)['message']?.toString();
        }
        final message =
            firstErr ?? 'Token exchange failed (HTTP ${response.statusCode})';
        throw AniListApiException(message, statusCode: response.statusCode);
      }

      final token = decoded['access_token']?.toString() ?? '';
      if (token.isEmpty) {
        throw AniListApiException('Token exchange returned no access_token');
      }
      return token;
    }

    return _enqueue(execute, throttle: false);
  }

  /// Serializes, throttles, executes one POST, and decodes the envelope.
  Future<Map<String, dynamic>> _run(
    String query,
    Map<String, dynamic> variables,
    String accessToken, {
    bool priority = false,
  }) {
    Future<Map<String, dynamic>> execute() async {
      final headers = {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      };
      if (accessToken.isNotEmpty) {
        headers['Authorization'] = 'Bearer $accessToken';
      }
      final response = await _post(
        Uri.parse(endpoint),
        headers: headers,
        body: jsonEncode({'query': query, 'variables': variables}),
      );

      _recordRateLimit(response);

      if (response.statusCode == 429) {
        final retryAfter = _retryAfterOf(response);
        _setCooldown(retryAfter);
        throw AniListRateLimitException(
          'Rate limited by AniList',
          retryAfter: retryAfter,
        );
      }
      if (response.statusCode == 401) {
        throw AniListAuthException('Unauthorized');
      }

      final Map<String, dynamic> decoded;
      try {
        final rawDecoded = jsonDecode(response.body);
        if (rawDecoded is! Map<String, dynamic>) {
          throw AniListApiException('Malformed response body',
              statusCode: response.statusCode);
        }
        decoded = rawDecoded;
      } on FormatException {
        throw AniListApiException('Malformed response body',
            statusCode: response.statusCode);
      }

      if (response.statusCode != 200) {
        // AniList reports invalid tokens as 400 with an "Invalid token"
        // message; everything else is a plain API failure.
        final message = _firstErrorMessage(decoded) ??
            'HTTP ${response.statusCode}';
        if (response.statusCode == 400 &&
            message.toLowerCase().contains('invalid token')) {
          throw AniListAuthException(message);
        }
        throw AniListApiException(message, statusCode: response.statusCode);
      }

      if (decoded.containsKey('errors')) {
        throw AniListApiException(_firstErrorMessage(decoded) ?? 'Unknown');
      }
      return decoded;
    }

    return _enqueue(execute, priority: priority);
  }

  bool _needsThrottleWait() {
    final cooldown = _cooldownUntil;
    if (cooldown != null && _now().isBefore(cooldown)) return true;
    final effectiveInterval = _adaptiveInterval ?? minInterval;
    final elapsed = _now().difference(_lastRequestAt);
    return elapsed >= Duration.zero && elapsed < effectiveInterval;
  }

  Future<void> _throttle() async {
    final cooldown = _cooldownUntil;
    if (cooldown != null) {
      final now = _now();
      if (now.isBefore(cooldown)) {
        await _sleep(cooldown.difference(now));
      }
      _cooldownUntil = null;
    }

    final effectiveInterval = _adaptiveInterval ?? minInterval;
    final elapsed = _now().difference(_lastRequestAt);
    if (elapsed >= Duration.zero && elapsed < effectiveInterval) {
      final wait = effectiveInterval - elapsed;
      await _sleep(wait);
    }
    _lastRequestAt = _now();
  }

  void _setCooldown(Duration duration) {
    if (duration <= Duration.zero) return;
    final clamped = duration > _maxCooldown ? _maxCooldown : duration;
    final target = _now().add(clamped);
    if (_cooldownUntil == null || target.isAfter(_cooldownUntil!)) {
      _cooldownUntil = target;
    }
  }

  /// Adapts inter-request pacing from AniList's `X-RateLimit-*` headers so the
  /// client stays fast when quota is healthy (e.g. 90 req/min) and slows down
  /// or pauses proactively whenever AniList tightens limits (e.g. 30 req/min)
  /// or budget runs low.
  void _recordRateLimit(http.Response response) {
    final remaining =
        int.tryParse(response.headers['x-ratelimit-remaining'] ?? '');
    final limit = int.tryParse(response.headers['x-ratelimit-limit'] ?? '');
    final resetEpochSec =
        int.tryParse(response.headers['x-ratelimit-reset'] ?? '');

    if (remaining == null && limit == null) return;

    final nowSec = _now().millisecondsSinceEpoch ~/ 1000;
    final resetDeltaSec = resetEpochSec != null
        ? (resetEpochSec - nowSec).clamp(0, _maxCooldown.inSeconds)
        : 60;

    if (remaining != null && remaining <= 0) {
      final waitSec = resetDeltaSec > 0 ? resetDeltaSec : 5;
      _setCooldown(Duration(seconds: waitSec));
      return;
    }

    if (remaining != null && remaining <= 3) {
      final perSlotMs = ((resetDeltaSec * 1000) / (remaining + 1)).ceil();
      final clampedMs = perSlotMs.clamp(
        _minAdaptiveInterval.inMilliseconds,
        _maxAdaptiveInterval.inMilliseconds,
      );
      _adaptiveInterval = Duration(milliseconds: clampedMs);
      return;
    }

    if (limit != null && limit > 0) {
      // Spread across the 60s window with a 15% safety margin.
      final steadyMs = ((60000 / limit) * 1.15).ceil();
      final floorMs = minInterval == Duration.zero
          ? 0
          : _minAdaptiveInterval.inMilliseconds;
      final clampedMs =
          steadyMs.clamp(floorMs, _maxAdaptiveInterval.inMilliseconds);
      _adaptiveInterval = Duration(milliseconds: clampedMs);
    }
  }

  Duration _retryAfterOf(http.Response response) {
    final seconds = int.tryParse(response.headers['retry-after'] ?? '');
    if (seconds != null && seconds >= 0) {
      return Duration(seconds: seconds);
    }
    final resetEpochSec =
        int.tryParse(response.headers['x-ratelimit-reset'] ?? '');
    if (resetEpochSec != null) {
      final nowSec = _now().millisecondsSinceEpoch ~/ 1000;
      final delta = (resetEpochSec - nowSec).clamp(1, _maxCooldown.inSeconds);
      return Duration(seconds: delta);
    }
    return const Duration(seconds: 60);
  }

  String? _firstErrorMessage(Map<String, dynamic> body) {
    final errors = body['errors'] as List?;
    if (errors == null || errors.isEmpty) return null;
    final first = errors.first;
    return first is Map ? first['message']?.toString() : null;
  }
}
