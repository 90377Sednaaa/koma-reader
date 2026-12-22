/// Authenticated MyAnimeList API v2 client for zero-secret PKCE tracking.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../tracker_models.dart';
import '../tracker_rate_limiter.dart';
import '../tracker_service_id.dart';
import '../tracker_status.dart';
import 'mal_oauth.dart'
    show malClientId, malRedirectUri, malTokenEndpoint;

class MalTrackerApiException implements Exception {
  MalTrackerApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'MalTrackerApiException($statusCode): $message';
}

class MalTrackerAuthException extends MalTrackerApiException {
  MalTrackerAuthException(super.message) : super(statusCode: 401);
}

class MalTokenBundle {
  const MalTokenBundle({
    required this.accessToken,
    this.refreshToken = '',
    this.expiresIn = 0,
  });

  final String accessToken;
  final String refreshToken;
  final int expiresIn;
}

class MalViewer {
  const MalViewer({
    required this.id,
    required this.username,
    this.avatarUrl = '',
  });

  final int id;
  final String username;
  final String avatarUrl;
}

class MalListEntry {
  const MalListEntry({
    required this.mangaId,
    required this.title,
    this.coverUrl = '',
    this.totalChapters,
    this.status,
    this.progress = 0,
    this.score100 = 0,
  });

  final int mangaId;
  final String title;
  final String coverUrl;
  final int? totalChapters;
  final TrackerStatus? status;
  final int progress;
  final int score100;
}

class MalTrackerApiClient {
  MalTrackerApiClient({
    http.Client? client,
    this.apiBaseUrl = 'https://api.myanimelist.net/v2',
    this.tokenEndpoint = malTokenEndpoint,
    this.requestTimeout = const Duration(seconds: 15),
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

  static MalTrackerApiClient? _shared;
  static MalTrackerApiClient get shared => _shared ??= MalTrackerApiClient();

  static void resetSharedForTest() {
    _shared?.close();
    _shared = null;
  }

  final http.Client? _clientOverride;
  final String apiBaseUrl;
  final String tokenEndpoint;
  final Duration requestTimeout;
  final TrackerRateLimiter _rateLimiter;
  http.Client? _ownedClient;

  http.Client get _client =>
      _clientOverride ?? (_ownedClient ??= http.Client());

  void close() {
    _ownedClient?.close();
    _ownedClient = null;
  }

  Future<MalTokenBundle> exchangeCode({
    required String code,
    required String codeVerifier,
    String? clientId,
  }) =>
      _tokenRequest({
        'client_id': clientId ?? malClientId,
        'grant_type': 'authorization_code',
        'code': code,
        'code_verifier': codeVerifier,
        'redirect_uri': malRedirectUri,
      });

  Future<MalTokenBundle> refreshAccessToken({
    required String refreshToken,
    String? clientId,
  }) =>
      _tokenRequest({
        'client_id': clientId ?? malClientId,
        'grant_type': 'refresh_token',
        'refresh_token': refreshToken,
      });

  Future<MalTokenBundle> _tokenRequest(Map<String, String> fields) async {
    final http.Response response;
    try {
      response = await _rateLimiter.run(
        () => _client
            .post(
              Uri.parse(tokenEndpoint),
              headers: const {
                'Content-Type': 'application/x-www-form-urlencoded',
                'Accept': 'application/json',
              },
              body: fields.entries
                  .map(
                    (e) =>
                        '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
                  )
                  .join('&'),
            )
            .timeout(requestTimeout),
      );
    } on TimeoutException {
      throw MalTrackerApiException('MyAnimeList token request timed out');
    } on http.ClientException catch (e) {
      throw MalTrackerApiException(
        'Network error contacting MyAnimeList: ${e.message}',
      );
    } on IOException catch (e) {
      throw MalTrackerApiException('Network error contacting MyAnimeList: $e');
    }

    final decoded = _decodeJsonMap(response);
    if (response.statusCode == 401) {
      throw MalTrackerAuthException('MyAnimeList authentication rejected');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final msg = (decoded['message'] ??
              decoded['error_description'] ??
              decoded['error'] ??
              'HTTP ${response.statusCode}')
          .toString();
      throw MalTrackerApiException(msg, statusCode: response.statusCode);
    }
    final accessToken = decoded['access_token']?.toString() ?? '';
    if (accessToken.isEmpty) {
      throw MalTrackerApiException(
        'MyAnimeList token exchange returned no access_token',
      );
    }
    return MalTokenBundle(
      accessToken: accessToken,
      refreshToken: decoded['refresh_token']?.toString() ?? '',
      expiresIn: (decoded['expires_in'] as num?)?.toInt() ?? 0,
    );
  }

  Future<MalViewer> fetchViewer(String accessToken) async {
    final decoded = await _sendJson(
      'GET',
      Uri.parse('$apiBaseUrl/users/@me?fields=id,name,picture'),
      accessToken: accessToken,
    );
    return MalViewer(
      id: (decoded['id'] as num?)?.toInt() ?? 0,
      username: decoded['name']?.toString() ?? '',
      avatarUrl: decoded['picture']?.toString() ?? '',
    );
  }

  Future<List<TrackerSearchResult>> searchManga({
    required String accessToken,
    required String query,
  }) async {
    final encoded = Uri.encodeQueryComponent(query.trim());
    final decoded = await _sendJson(
      'GET',
      Uri.parse(
        '$apiBaseUrl/manga?q=$encoded&limit=8'
        '&fields=id,title,main_picture,num_chapters,media_type,status',
      ),
      accessToken: accessToken,
    );
    final data = decoded['data'];
    if (data is! List) return const [];
    final out = <TrackerSearchResult>[];
    for (final raw in data) {
      if (raw is! Map) continue;
      final node = raw['node'];
      if (node is! Map) continue;
      final mediaType =
          (node['media_type'] ?? '').toString().trim().toLowerCase();
      if (mediaType == 'novel' || mediaType == 'light_novel') continue;
      final id = (node['id'] as num?)?.toInt() ?? 0;
      final title = (node['title'] ?? '').toString().trim();
      if (id <= 0 || title.isEmpty) continue;
      final pic = node['main_picture'];
      final coverUrl = pic is Map
          ? (pic['large'] ?? pic['medium'] ?? '').toString().trim()
          : '';
      final chapters = (node['num_chapters'] as num?)?.toInt();
      out.add(
        TrackerSearchResult(
          service: TrackerServiceId.mal,
          remoteId: id,
          title: title,
          coverUrl: coverUrl,
          totalChapters: (chapters != null && chapters > 0) ? chapters : null,
          mediaType: mediaType.isNotEmpty ? mediaType : null,
          status: node['status']?.toString(),
        ),
      );
    }
    return out;
  }

  Future<MalListEntry?> fetchMangaEntry({
    required String accessToken,
    required int mangaId,
  }) async {
    final decoded = await _sendJson(
      'GET',
      Uri.parse(
        '$apiBaseUrl/manga/$mangaId'
        '?fields=id,title,main_picture,num_chapters,my_list_status',
      ),
      accessToken: accessToken,
      allowNotFound: true,
    );
    if (decoded.isEmpty) return null;
    final listStatus = decoded['my_list_status'];
    if (listStatus is! Map) return null;
    final pic = decoded['main_picture'];
    final coverUrl = pic is Map
        ? (pic['large'] ?? pic['medium'] ?? '').toString().trim()
        : '';
    final score10 = (listStatus['score'] as num?)?.toInt() ?? 0;
    final chapters = (decoded['num_chapters'] as num?)?.toInt();
    return MalListEntry(
      mangaId: (decoded['id'] as num?)?.toInt() ?? mangaId,
      title: (decoded['title'] ?? '').toString(),
      coverUrl: coverUrl,
      totalChapters: (chapters != null && chapters > 0) ? chapters : null,
      status: listStatus['status'] != null
          ? trackerStatusFromMal(listStatus['status'].toString())
          : null,
      progress: (listStatus['num_chapters_read'] as num?)?.toInt() ?? 0,
      score100: score10 * 10,
    );
  }

  Future<void> updateMangaListStatus({
    required String accessToken,
    required int mangaId,
    TrackerStatus? status,
    int? numChaptersRead,
    int? score100,
    bool? isRereading,
    DateTime? startDate,
    DateTime? finishDate,
  }) async {
    final effectiveRereading = isRereading ??
        (status == TrackerStatus.repeating
            ? true
            : (status != null ? false : null));
    String fmtDate(DateTime d) =>
        '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';
    final fields = <String, String>{
      if (status != null) 'status': malStatusFor(status),
      if (effectiveRereading != null)
        'is_rereading': effectiveRereading ? 'true' : 'false',
      if (numChaptersRead != null) 'num_chapters_read': '$numChaptersRead',
      if (score100 != null) 'score': '${(score100 / 10).round().clamp(0, 10)}',
      if (startDate != null) 'start_date': fmtDate(startDate),
      if (finishDate != null) 'finish_date': fmtDate(finishDate),
    };
    if (fields.isEmpty) return;

    final http.Response response;
    try {
      response = await _rateLimiter.run(
        () => _client
            .patch(
              Uri.parse('$apiBaseUrl/manga/$mangaId/my_list_status'),
              headers: {
                'Authorization': 'Bearer $accessToken',
                'Content-Type': 'application/x-www-form-urlencoded',
                'Accept': 'application/json',
              },
              body: fields.entries
                  .map(
                    (e) =>
                        '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}',
                  )
                  .join('&'),
            )
            .timeout(requestTimeout),
      );
    } on TimeoutException {
      throw MalTrackerApiException('MyAnimeList update timed out');
    } on http.ClientException catch (e) {
      throw MalTrackerApiException(
        'Network error contacting MyAnimeList: ${e.message}',
      );
    } on IOException catch (e) {
      throw MalTrackerApiException('Network error contacting MyAnimeList: $e');
    }

    if (response.statusCode == 401) {
      throw MalTrackerAuthException('MyAnimeList session expired');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw MalTrackerApiException(
        'MyAnimeList HTTP ${response.statusCode}',
        statusCode: response.statusCode,
      );
    }
  }

  Future<void> deleteMangaListStatus({
    required String accessToken,
    required int mangaId,
  }) async {
    final http.Response response;
    try {
      response = await _rateLimiter.run(
        () => _client
            .delete(
              Uri.parse('$apiBaseUrl/manga/$mangaId/my_list_status'),
              headers: {
                'Authorization': 'Bearer $accessToken',
                'Accept': 'application/json',
              },
            )
            .timeout(requestTimeout),
      );
    } on TimeoutException {
      throw MalTrackerApiException('MyAnimeList delete timed out');
    } on http.ClientException catch (e) {
      throw MalTrackerApiException(
        'Network error contacting MyAnimeList: ${e.message}',
      );
    } on IOException catch (e) {
      throw MalTrackerApiException('Network error contacting MyAnimeList: $e');
    }

    if (response.statusCode == 401) {
      throw MalTrackerAuthException('MyAnimeList session expired');
    }
    if (response.statusCode == 404) return;
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw MalTrackerApiException(
        'MyAnimeList HTTP ${response.statusCode}',
        statusCode: response.statusCode,
      );
    }
  }

  Future<Map<String, dynamic>> _sendJson(
    String method,
    Uri uri, {
    required String accessToken,
    bool allowNotFound = false,
  }) async {
    final http.Response response;
    try {
      response = await _rateLimiter.run(
        () => _client
            .get(
              uri,
              headers: {
                'Authorization': 'Bearer $accessToken',
                'Accept': 'application/json',
              },
            )
            .timeout(requestTimeout),
      );
    } on TimeoutException {
      throw MalTrackerApiException('MyAnimeList request timed out');
    } on http.ClientException catch (e) {
      throw MalTrackerApiException(
        'Network error contacting MyAnimeList: ${e.message}',
      );
    } on IOException catch (e) {
      throw MalTrackerApiException('Network error contacting MyAnimeList: $e');
    }

    if (response.statusCode == 401) {
      throw MalTrackerAuthException('MyAnimeList session expired');
    }
    if (allowNotFound && response.statusCode == 404) {
      return const {};
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw MalTrackerApiException(
        'MyAnimeList HTTP ${response.statusCode}',
        statusCode: response.statusCode,
      );
    }
    return _decodeJsonMap(response);
  }

  Map<String, dynamic> _decodeJsonMap(http.Response response) {
    if (response.body.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) return decoded;
      throw MalTrackerApiException(
        'Malformed MyAnimeList response',
        statusCode: response.statusCode,
      );
    } on FormatException {
      throw MalTrackerApiException(
        'Malformed MyAnimeList JSON',
        statusCode: response.statusCode,
      );
    }
  }
}
