/// Authenticated MyAnimeList API v2 client for zero-secret PKCE tracking.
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
    final username = decoded['name']?.toString() ?? '';
    var avatarUrl = decoded['picture']?.toString().trim() ?? '';
    if (avatarUrl.isEmpty && username.isNotEmpty && _clientOverride == null) {
      avatarUrl = await fetchPublicAvatar(username);
    }
    return MalViewer(
      id: (decoded['id'] as num?)?.toInt() ?? 0,
      username: username,
      avatarUrl: avatarUrl,
    );
  }

  /// Best-effort public avatar lookup via Jikan v4 because MyAnimeList API v2
  /// `/users/@me` omits profile pictures. Never throws; returns `''` on miss.
  Future<String> fetchPublicAvatar(String username) async {
    final clean = username.trim();
    if (clean.isEmpty) return '';
    try {
      final response = await _client
          .get(
            Uri.parse(
              'https://api.jikan.moe/v4/users/${Uri.encodeComponent(clean)}',
            ),
            headers: const {'Accept': 'application/json'},
          )
          .timeout(const Duration(seconds: 4));
      if (response.statusCode < 200 || response.statusCode >= 300) return '';
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) return '';
      final data = decoded['data'];
      if (data is! Map) return '';
      final images = data['images'];
      if (images is! Map) return '';
      final webp = images['webp'] is Map ? images['webp'] as Map : const {};
      final jpg = images['jpg'] is Map ? images['jpg'] as Map : const {};
      return (webp['image_url'] ?? jpg['image_url'] ?? '').toString().trim();
    } catch (_) {
      return '';
    }
  }

  /// Sanitizes a search query for MAL API v2's strict query bounds:
  /// `q` must be 3..64 characters (longer queries return HTTP 400).
  static String sanitizeSearchQuery(String raw) {
    var q = foldTypographicPunctuation(raw)
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (q.length > 64) {
      if (q[64] == ' ') {
        q = q.substring(0, 64).trim();
      } else {
        final cut = q.substring(0, 64);
        final lastSpace = cut.lastIndexOf(' ');
        q = (lastSpace >= 20 ? cut.substring(0, lastSpace) : cut).trim();
      }
    }
    return q;
  }

  TrackerSearchResult? _parseSearchNode(Map<dynamic, dynamic> node) {
    final mediaType =
        (node['media_type'] ?? '').toString().trim().toLowerCase();
    if (mediaType == 'novel' || mediaType == 'light_novel') return null;
    final id = (node['id'] as num?)?.toInt() ?? 0;
    final title = (node['title'] ?? '').toString().trim();
    if (id <= 0 || title.isEmpty) return null;
    final alt = node['alternative_titles'] is Map
        ? node['alternative_titles'] as Map
        : const {};
    final altTitles = <String>[
      if ((alt['en'] ?? '').toString().trim().isNotEmpty)
        alt['en'].toString().trim(),
      if ((alt['ja'] ?? '').toString().trim().isNotEmpty)
        alt['ja'].toString().trim(),
      if (alt['synonyms'] is List)
        for (final s in alt['synonyms'] as List)
          if (s != null && s.toString().trim().isNotEmpty)
            s.toString().trim(),
    ];
    final pic = node['main_picture'];
    final coverUrl = pic is Map
        ? (pic['large'] ?? pic['medium'] ?? '').toString().trim()
        : '';
    final chapters = (node['num_chapters'] as num?)?.toInt();
    return TrackerSearchResult(
      service: TrackerServiceId.mal,
      remoteId: id,
      title: title,
      altTitles: altTitles,
      coverUrl: coverUrl,
      totalChapters: (chapters != null && chapters > 0) ? chapters : null,
      mediaType: mediaType.isNotEmpty ? mediaType : null,
      status: node['status']?.toString(),
    );
  }

  Future<List<TrackerSearchResult>> searchManga({
    required String accessToken,
    required String query,
  }) async {
    final sanitized = sanitizeSearchQuery(query);
    if (sanitized.length < 3) return const [];
    final encoded = Uri.encodeQueryComponent(sanitized);
    final decoded = await _sendJson(
      'GET',
      Uri.parse(
        '$apiBaseUrl/manga?q=$encoded&limit=10&nsfw=true'
        '&fields=id,title,alternative_titles,main_picture,num_chapters,media_type,status',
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
      final parsed = _parseSearchNode(node);
      if (parsed != null) out.add(parsed);
    }
    return out;
  }

  /// Fetches a single MyAnimeList manga record by exact [mangaId] as a
  /// [TrackerSearchResult], used when cross-language bridging (e.g. AniList
  /// `idMal`) already identifies the canonical MAL entry for an English title.
  Future<TrackerSearchResult?> fetchMangaById({
    required String accessToken,
    required int mangaId,
  }) async {
    if (mangaId <= 0) return null;
    final decoded = await _sendJson(
      'GET',
      Uri.parse(
        '$apiBaseUrl/manga/$mangaId'
        '?fields=id,title,alternative_titles,main_picture,num_chapters,media_type,status',
      ),
      accessToken: accessToken,
      allowNotFound: true,
    );
    if (decoded.isEmpty) return null;
    return _parseSearchNode(decoded);
  }

  /// Fetches the authenticated user's full MyAnimeList manga list, normalized
  /// into [AniListMediaListEntry] so reconciliation and import work uniformly
  /// across every tracker.
  Future<List<AniListMediaListEntry>> fetchLibrary({
    required String accessToken,
    int maxPages = 20,
  }) async {
    final out = <AniListMediaListEntry>[];
    final seenIds = <int>{};
    Uri? nextUri = Uri.parse(
      '$apiBaseUrl/users/@me/mangalist'
      '?fields=list_status,num_chapters,num_volumes,alternative_titles,main_picture'
      '&limit=100&nsfw=true',
    );
    var page = 0;
    while (nextUri != null && page < maxPages) {
      page++;
      final decoded = await _sendJson(
        'GET',
        nextUri,
        accessToken: accessToken,
      );
      final data = decoded['data'];
      if (data is List) {
        for (final raw in data) {
          if (raw is! Map) continue;
          final node = raw['node'];
          if (node is! Map) continue;
          final mangaId = (node['id'] as num?)?.toInt() ??
              int.tryParse('${node['id']}') ??
              0;
          final title = (node['title'] ?? '').toString().trim();
          if (mangaId <= 0 || title.isEmpty || !seenIds.add(mangaId)) continue;

          final pic = node['main_picture'];
          final coverUrl = pic is Map
              ? (pic['large'] ?? pic['medium'] ?? '').toString().trim()
              : '';
          final alt = node['alternative_titles'] is Map
              ? node['alternative_titles'] as Map
              : const {};
          final titleEnglish = (alt['en'] ?? '').toString().trim();
          final titleNative = (alt['ja'] ?? '').toString().trim();
          final synonyms = <String>[
            if (alt['synonyms'] is List)
              for (final s in alt['synonyms'] as List)
                if (s != null && s.toString().trim().isNotEmpty)
                  s.toString().trim(),
          ];

          final totalChaptersRaw = (node['num_chapters'] as num?)?.toInt();
          final totalVolumesRaw = (node['num_volumes'] as num?)?.toInt();

          final rawLs = raw['list_status'] ?? node['my_list_status'];
          final ls = rawLs is Map ? rawLs : const {};
          final isRereading = ls['is_rereading'] == true;
          final rawStatus = ls['status']?.toString();
          final status = isRereading &&
                  (rawStatus == null || rawStatus == 'reading')
              ? TrackerStatus.repeating
              : trackerStatusFromMal(rawStatus);
          final progress =
              ((ls['num_chapters_read'] ?? ls['chapters_read']) as num?)
                      ?.toInt() ??
                  0;
          final progressVolumes =
              ((ls['num_volumes_read'] ?? ls['volumes_read']) as num?)
                      ?.toInt() ??
                  0;
          final score10 = (ls['score'] as num?)?.toInt() ?? 0;
          final startedAt = DateTime.tryParse(
            (ls['start_date'] ?? '').toString(),
          );
          final completedAt = DateTime.tryParse(
            (ls['finish_date'] ?? '').toString(),
          );
          final updatedAt = DateTime.tryParse(
                (ls['updated_at'] ?? '').toString(),
              ) ??
              DateTime.fromMillisecondsSinceEpoch(0);

          out.add(
            AniListMediaListEntry(
              id: mangaId,
              media: AniListMedia(
                id: mangaId,
                totalChapters: (totalChaptersRaw != null && totalChaptersRaw > 0)
                    ? totalChaptersRaw
                    : null,
                totalVolumes: (totalVolumesRaw != null && totalVolumesRaw > 0)
                    ? totalVolumesRaw
                    : null,
                titleRomaji: title,
                titleEnglish: titleEnglish,
                titleNative: titleNative,
                titleUserPreferred:
                    titleEnglish.isNotEmpty ? titleEnglish : title,
                synonyms: synonyms,
                coverUrl: coverUrl,
              ),
              statusRaw: anilistStatusFor(status),
              progress: progress,
              progressVolumes: progressVolumes,
              score100: (score10 * 10).clamp(0, 100).toDouble(),
              notes: (ls['comments'] ?? '').toString(),
              startedAt: startedAt,
              completedAt: completedAt,
              remoteUpdatedAt: updatedAt,
            ),
          );
        }
      }
      final paging = decoded['paging'];
      final nextRaw = paging is Map ? paging['next']?.toString() : null;
      nextUri = (nextRaw != null && nextRaw.isNotEmpty)
          ? Uri.tryParse(nextRaw)
          : null;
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
