/// Zero-secret, zero-client-id MangaUpdates API v1 authenticated client.
///
/// The user's password is sent once over HTTPS via `PUT /v1/account/login` and
/// never logged or stored — only the returned `session_token` is saved in
/// Android Keystore via `TrackerTokenStore`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../anilist/anilist_models.dart';
import '../matching/title_matcher.dart' show foldTypographicPunctuation;
import '../tracker_models.dart';
import '../tracker_rate_limiter.dart';
import '../tracker_service_id.dart';
import '../tracker_status.dart';

class MangaUpdatesTrackerApiException implements Exception {
  MangaUpdatesTrackerApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() =>
      'MangaUpdatesTrackerApiException($statusCode): $message';
}

class MangaUpdatesTrackerAuthException extends MangaUpdatesTrackerApiException {
  MangaUpdatesTrackerAuthException(super.message) : super(statusCode: 401);
}

class MangaUpdatesSession {
  const MangaUpdatesSession({
    required this.sessionToken,
    this.uid = 0,
  });

  final String sessionToken;
  final int uid;
}

class MangaUpdatesViewer {
  const MangaUpdatesViewer({
    required this.id,
    required this.username,
    this.avatarUrl = '',
  });

  final int id;
  final String username;
  final String avatarUrl;
}

class MangaUpdatesListEntry {
  const MangaUpdatesListEntry({
    required this.seriesId,
    required this.status,
    this.progress = 0,
  });

  final int seriesId;
  final TrackerStatus status;
  final int progress;
}

class MangaUpdatesTrackerApiClient {
  MangaUpdatesTrackerApiClient({
    http.Client? client,
    this.baseUrl = 'https://api.mangaupdates.com/v1',
    this.requestTimeout = const Duration(seconds: 15),
    this.userAgent = 'KomaMangaReader/1.0 (https://github.com/koma-reader)',
    Duration? minRequestInterval,
    Future<void> Function(Duration)? delay,
    DateTime Function()? now,
  })  : _clientOverride = client,
        _rateLimiter = TrackerRateLimiter(
          minInterval: minRequestInterval ??
              (client != null
                  ? Duration.zero
                  : const Duration(milliseconds: 350)),
          delay: delay,
          now: now,
        );

  static MangaUpdatesTrackerApiClient? _shared;
  static MangaUpdatesTrackerApiClient get shared =>
      _shared ??= MangaUpdatesTrackerApiClient();

  static void resetSharedForTest() {
    _shared?.close();
    _shared = null;
  }

  final http.Client? _clientOverride;
  final String baseUrl;
  final Duration requestTimeout;
  final String userAgent;
  final TrackerRateLimiter _rateLimiter;
  http.Client? _ownedClient;

  static const Set<String> _excludedTypes = {
    'novel',
    'light novel',
    'artbook',
    'drama cd',
  };

  http.Client get _client =>
      _clientOverride ?? (_ownedClient ??= http.Client());

  void close() {
    _ownedClient?.close();
    _ownedClient = null;
  }

  Future<MangaUpdatesSession> login({
    required String username,
    required String password,
  }) async {
    final decoded = await _requestJson(
      'PUT',
      Uri.parse('$baseUrl/account/login'),
      body: {
        'username': username.trim(),
        'password': password,
      },
      isLogin: true,
    );
    final ctx = decoded['context'];
    final token = (ctx is Map ? ctx['session_token'] : null)?.toString() ??
        decoded['session_token']?.toString() ??
        '';
    if (token.isEmpty) {
      throw MangaUpdatesTrackerApiException(
        'MangaUpdates login returned no session token',
      );
    }
    final uid = (ctx is Map ? (ctx['uid'] as num?)?.toInt() : null) ??
        (decoded['uid'] as num?)?.toInt() ??
        0;
    return MangaUpdatesSession(sessionToken: token, uid: uid);
  }

  Future<MangaUpdatesViewer> fetchProfile(String sessionToken) async {
    final decoded = await _requestJson(
      'GET',
      Uri.parse('$baseUrl/account/profile'),
      sessionToken: sessionToken,
    );
    final avatar = decoded['avatar'];
    final avatarUrl =
        avatar is Map ? (avatar['url'] ?? '').toString().trim() : '';
    return MangaUpdatesViewer(
      id: (decoded['user_id'] as num?)?.toInt() ?? 0,
      username: (decoded['username'] ?? '').toString(),
      avatarUrl: avatarUrl,
    );
  }

  Future<List<TrackerSearchResult>> searchManga({
    required String query,
  }) async {
    final decoded = await _requestJson(
      'POST',
      Uri.parse('$baseUrl/series/search'),
      body: {
        'search': foldTypographicPunctuation(query).trim(),
        'stype': 'title',
        'perpage': 8,
      },
    );
    final results = decoded['results'];
    if (results is! List) return const [];
    final out = <TrackerSearchResult>[];
    for (final raw in results) {
      if (raw is! Map) continue;
      final record = raw['record'];
      if (record is! Map) continue;
      final type = (record['type'] ?? raw['type'] ?? '')
          .toString()
          .trim()
          .toLowerCase();
      if (_excludedTypes.contains(type)) continue;
      final id = (record['series_id'] as num?)?.toInt() ??
          int.tryParse('${record['series_id']}') ??
          0;
      final title =
          (record['title'] ?? raw['hit_title'] ?? '').toString().trim();
      if (id <= 0 || title.isEmpty) continue;
      final hitTitle = (raw['hit_title'] ?? '').toString().trim();
      final associated = record['associated'];
      final altTitles = <String>[
        if (hitTitle.isNotEmpty && hitTitle.toLowerCase() != title.toLowerCase())
          hitTitle,
        if (associated is List)
          for (final item in associated)
            if (item is Map &&
                (item['title'] ?? '').toString().trim().isNotEmpty)
              item['title'].toString().trim(),
      ];
      final image = record['image'];
      final urlObj = image is Map ? image['url'] : null;
      final coverUrl = urlObj is Map
          ? (urlObj['original'] ?? urlObj['thumb'] ?? '').toString().trim()
          : '';
      out.add(
        TrackerSearchResult(
          service: TrackerServiceId.mangaupdates,
          remoteId: id,
          title: title,
          altTitles: altTitles,
          coverUrl: coverUrl,
          mediaType: type.isNotEmpty ? type : null,
        ),
      );
    }
    return out;
  }

  /// Fetches all entries across MangaUpdates' five standard reading lists
  /// (Reading=0, Wish=1, Complete=2, Unfinished=3, On Hold=4), normalized into
  /// [AniListMediaListEntry] for unified reconciliation and import.
  Future<List<AniListMediaListEntry>> fetchLibrary({
    required String sessionToken,
    int maxPagesPerList = 15,
  }) async {
    final out = <AniListMediaListEntry>[];
    final seenSeriesIds = <int>{};
    const standardListIds = [0, 1, 2, 3, 4];

    for (final listId in standardListIds) {
      final status = trackerStatusFromMangaUpdatesListId(listId);
      final statusRaw = anilistStatusFor(status);
      for (var page = 1; page <= maxPagesPerList; page++) {
        final decoded = await _requestJson(
          'POST',
          Uri.parse('$baseUrl/lists/$listId/search'),
          sessionToken: sessionToken,
          body: {
            'page': page,
            'perpage': 100,
          },
          allowNotFound: true,
        );
        final results = decoded['results'];
        if (results is! List || results.isEmpty) break;
        for (final raw in results) {
          if (raw is! Map) continue;
          final record = raw['record'] is Map ? raw['record'] as Map : raw;
          final series = record['series'] is Map
              ? record['series'] as Map
              : record;
          final seriesId = (series['id'] as num?)?.toInt() ??
              (series['series_id'] as num?)?.toInt() ??
              int.tryParse('${series['id'] ?? series['series_id']}') ??
              0;
          final title = (series['title'] ?? '').toString().trim();
          if (seriesId <= 0 || title.isEmpty || !seenSeriesIds.add(seriesId)) {
            continue;
          }
          final image = series['image'] is Map ? series['image'] as Map : const {};
          final urlObj = image['url'] is Map ? image['url'] as Map : const {};
          final coverUrl =
              (urlObj['original'] ?? urlObj['thumb'] ?? '').toString().trim();
          final rawStatusObj = record['status'] ?? raw['status'];
          final statusObj = rawStatusObj is Map ? rawStatusObj : const {};
          final chapter = (statusObj['chapter'] as num?)?.toInt() ??
              int.tryParse('${statusObj['chapter']}') ??
              0;
          final volume = (statusObj['volume'] as num?)?.toInt() ??
              int.tryParse('${statusObj['volume']}') ??
              0;
          final rawTimeAdded = record['time_added'] ?? raw['time_added'];
          final timeAdded = rawTimeAdded is Map ? rawTimeAdded : const {};
          final tsSeconds = (timeAdded['timestamp'] as num?)?.toInt() ?? 0;
          final updatedAt = tsSeconds > 0
              ? DateTime.fromMillisecondsSinceEpoch(tsSeconds * 1000, isUtc: true)
              : (DateTime.tryParse('$rawTimeAdded') ??
                  DateTime.fromMillisecondsSinceEpoch(0));

          out.add(
            AniListMediaListEntry(
              id: seriesId,
              media: AniListMedia(
                id: seriesId,
                totalChapters: null,
                totalVolumes: null,
                titleRomaji: title,
                titleEnglish: '',
                titleNative: '',
                titleUserPreferred: title,
                synonyms: const [],
                coverUrl: coverUrl,
              ),
              statusRaw: statusRaw,
              progress: chapter,
              progressVolumes: volume,
              score100: 0,
              notes: '',
              startedAt: null,
              completedAt: null,
              remoteUpdatedAt: updatedAt,
            ),
          );
        }
        if (results.length < 100) break;
      }
    }
    return out;
  }

  Future<MangaUpdatesListEntry?> fetchSeriesListEntry({
    required String sessionToken,
    required int seriesId,
  }) async {
    final decoded = await _requestJson(
      'GET',
      Uri.parse('$baseUrl/lists/series/$seriesId'),
      sessionToken: sessionToken,
      allowNotFound: true,
    );
    if (decoded.isEmpty) return null;
    final statusObj = decoded['status'];
    final chapter = statusObj is Map
        ? (statusObj['chapter'] as num?)?.toInt() ?? 0
        : 0;
    return MangaUpdatesListEntry(
      seriesId: seriesId,
      status: trackerStatusFromMangaUpdatesListId(
        (decoded['list_id'] as num?)?.toInt(),
      ),
      progress: chapter,
    );
  }

  Future<void> upsertSeriesListEntry({
    required String sessionToken,
    required int seriesId,
    required bool existsOnList,
    TrackerStatus? status,
    int? progress,
    int? score100,
  }) async {
    final listId = mangaUpdatesListIdFor(status ?? TrackerStatus.reading);
    final payload = <Map<String, dynamic>>[
      {
        'series': {'id': seriesId},
        'list_id': listId,
        if (progress != null) 'status': {'chapter': progress},
      },
    ];
    final path = existsOnList ? '/lists/series/update' : '/lists/series';
    await _requestRaw(
      'POST',
      Uri.parse('$baseUrl$path'),
      sessionToken: sessionToken,
      body: payload,
    );

    if (score100 != null) {
      if (score100 > 0) {
        await _requestRaw(
          'PUT',
          Uri.parse('$baseUrl/series/$seriesId/rating'),
          sessionToken: sessionToken,
          body: {'rating': (score100 / 10.0).clamp(0.0, 10.0)},
        );
      } else {
        await _requestRaw(
          'DELETE',
          Uri.parse('$baseUrl/series/$seriesId/rating'),
          sessionToken: sessionToken,
          allowNotFound: true,
        );
      }
    }
  }

  Future<void> deleteSeriesListEntry({
    required String sessionToken,
    required int seriesId,
  }) async {
    await _requestRaw(
      'POST',
      Uri.parse('$baseUrl/lists/series/delete'),
      sessionToken: sessionToken,
      body: [seriesId],
    );
  }

  Future<Map<String, dynamic>> _requestJson(
    String method,
    Uri uri, {
    String sessionToken = '',
    Object? body,
    bool allowNotFound = false,
    bool isLogin = false,
  }) async {
    final response = await _requestRaw(
      method,
      uri,
      sessionToken: sessionToken,
      body: body,
      allowNotFound: allowNotFound,
      isLogin: isLogin,
    );
    if (allowNotFound && response.statusCode == 404) return const {};
    if (response.body.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) return decoded;
      throw MangaUpdatesTrackerApiException(
        'Malformed MangaUpdates response',
        statusCode: response.statusCode,
      );
    } on FormatException {
      throw MangaUpdatesTrackerApiException(
        'Malformed MangaUpdates JSON',
        statusCode: response.statusCode,
      );
    }
  }

  Future<http.Response> _requestRaw(
    String method,
    Uri uri, {
    String sessionToken = '',
    Object? body,
    bool allowNotFound = false,
    bool isLogin = false,
  }) async {
    final headers = <String, String>{
      'Accept': 'application/json',
      'User-Agent': userAgent,
      if (body != null) 'Content-Type': 'application/json',
      if (sessionToken.isNotEmpty) 'Authorization': 'Bearer $sessionToken',
    };
    final http.Response response;
    try {
      response = await _rateLimiter.run(
        () => (switch (method) {
          'POST' =>
            _client.post(uri, headers: headers, body: jsonEncode(body)),
          'PUT' => _client.put(uri, headers: headers, body: jsonEncode(body)),
          'DELETE' => _client.delete(uri, headers: headers),
          _ => _client.get(uri, headers: headers),
        })
            .timeout(requestTimeout),
      );
    } on TimeoutException {
      throw MangaUpdatesTrackerApiException('MangaUpdates request timed out');
    } on http.ClientException catch (e) {
      throw MangaUpdatesTrackerApiException(
        'Network error contacting MangaUpdates: ${e.message}',
      );
    } on IOException catch (e) {
      throw MangaUpdatesTrackerApiException(
        'Network error contacting MangaUpdates: $e',
      );
    }

    if (response.statusCode == 401) {
      throw MangaUpdatesTrackerAuthException(
        isLogin
            ? 'Invalid MangaUpdates username or password'
            : 'MangaUpdates session expired',
      );
    }
    if (allowNotFound && response.statusCode == 404) {
      return response;
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw MangaUpdatesTrackerApiException(
        'MangaUpdates HTTP ${response.statusCode}',
        statusCode: response.statusCode,
      );
    }
    return response;
  }
}
