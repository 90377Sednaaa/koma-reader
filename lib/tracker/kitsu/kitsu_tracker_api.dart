/// Zero-secret, zero-client-id Kitsu OAuth2 Password Grant & JSON:API client.
///
/// The user's password is sent once over HTTPS to `/api/oauth/token` and never
/// logged or stored on disk — only the returned bearer access/refresh tokens
/// are persisted in Android Keystore via `TrackerTokenStore`.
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

class KitsuTrackerApiException implements Exception {
  KitsuTrackerApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'KitsuTrackerApiException($statusCode): $message';
}

class KitsuTrackerAuthException extends KitsuTrackerApiException {
  KitsuTrackerAuthException(super.message, {super.statusCode = 401});
}

class KitsuTokenBundle {
  const KitsuTokenBundle({
    required this.accessToken,
    this.refreshToken = '',
    this.expiresIn = 0,
  });

  final String accessToken;
  final String refreshToken;
  final int expiresIn;
}

class KitsuViewer {
  const KitsuViewer({
    required this.id,
    required this.username,
    this.avatarUrl = '',
  });

  final String id;
  final String username;
  final String avatarUrl;
}

class KitsuLibraryEntry {
  const KitsuLibraryEntry({
    required this.entryId,
    required this.mangaId,
    this.status,
    this.progress = 0,
    this.score100 = 0,
  });

  final String entryId;
  final int mangaId;
  final TrackerStatus? status;
  final int progress;
  final int score100;
}

class KitsuTrackerApiClient {
  KitsuTrackerApiClient({
    http.Client? client,
    this.hostBaseUrl = 'https://kitsu.app',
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

  static KitsuTrackerApiClient? _shared;
  static KitsuTrackerApiClient get shared =>
      _shared ??= KitsuTrackerApiClient();

  static void resetSharedForTest() {
    _shared?.close();
    _shared = null;
  }

  final http.Client? _clientOverride;
  final String hostBaseUrl;
  final Duration requestTimeout;
  final TrackerRateLimiter _rateLimiter;
  http.Client? _ownedClient;

  String get _oauthUrl => '$hostBaseUrl/api/oauth/token';
  String get _edgeUrl => '$hostBaseUrl/api/edge';

  http.Client get _client =>
      _clientOverride ?? (_ownedClient ??= http.Client());

  void close() {
    _ownedClient?.close();
    _ownedClient = null;
  }

  Future<KitsuTokenBundle> login({
    required String username,
    required String password,
  }) =>
      _tokenRequest({
        'grant_type': 'password',
        'username': username.trim(),
        'password': password,
      });

  Future<KitsuTokenBundle> refreshAccessToken(String refreshToken) =>
      _tokenRequest({
        'grant_type': 'refresh_token',
        'refresh_token': refreshToken,
      });

  Future<KitsuTokenBundle> _tokenRequest(Map<String, dynamic> body) async {
    final http.Response response;
    try {
      response = await _rateLimiter.run(
        () => _client
            .post(
              Uri.parse(_oauthUrl),
              headers: const {
                'Content-Type': 'application/json',
                'Accept': 'application/json',
              },
              body: jsonEncode(body),
            )
            .timeout(requestTimeout),
      );
    } on TimeoutException {
      throw KitsuTrackerApiException('Kitsu login request timed out');
    } on http.ClientException catch (e) {
      throw KitsuTrackerApiException(
        'Network error contacting Kitsu: ${e.message}',
      );
    } on IOException catch (e) {
      throw KitsuTrackerApiException('Network error contacting Kitsu: $e');
    }

    final decoded = _decodeJsonMap(response);
    if (response.statusCode == 401 || response.statusCode == 403) {
      final msg = (decoded['error_description'] ??
              decoded['error'] ??
              'Invalid Kitsu credentials')
          .toString();
      throw KitsuTrackerAuthException(msg, statusCode: response.statusCode);
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final msg = (decoded['error_description'] ??
              decoded['error'] ??
              'HTTP ${response.statusCode}')
          .toString();
      throw KitsuTrackerApiException(msg, statusCode: response.statusCode);
    }

    final accessToken = decoded['access_token']?.toString() ?? '';
    if (accessToken.isEmpty) {
      throw KitsuTrackerApiException('Kitsu returned no access_token');
    }
    return KitsuTokenBundle(
      accessToken: accessToken,
      refreshToken: decoded['refresh_token']?.toString() ?? '',
      expiresIn: (decoded['expires_in'] as num?)?.toInt() ?? 0,
    );
  }

  Future<KitsuViewer> fetchViewer(String accessToken) async {
    final decoded = await _request(
      'GET',
      Uri.parse('$_edgeUrl/users?filter[self]=true'),
      accessToken: accessToken,
    );
    final data = decoded['data'];
    if (data is! List || data.isEmpty || data.first is! Map) {
      throw KitsuTrackerApiException('Kitsu returned no profile for session');
    }
    final user = data.first as Map;
    final attrs = user['attributes'] is Map ? user['attributes'] as Map : const {};
    final avatar = attrs['avatar'];
    final avatarUrl = avatar is Map
        ? (avatar['medium'] ?? avatar['small'] ?? avatar['original'] ?? '')
            .toString()
        : '';
    return KitsuViewer(
      id: (user['id'] ?? '').toString(),
      username: (attrs['name'] ?? attrs['slug'] ?? '').toString(),
      avatarUrl: avatarUrl,
    );
  }

  Future<List<TrackerSearchResult>> searchManga({
    required String query,
  }) async {
    final encoded = Uri.encodeQueryComponent(
      foldTypographicPunctuation(query).trim(),
    );
    final decoded = await _request(
      'GET',
      Uri.parse('$_edgeUrl/manga?filter[text]=$encoded&page[limit]=8'),
    );
    final data = decoded['data'];
    if (data is! List) return const [];
    final out = <TrackerSearchResult>[];
    for (final raw in data) {
      if (raw is! Map) continue;
      final id = int.tryParse((raw['id'] ?? '').toString()) ?? 0;
      if (id <= 0) continue;
      final attrs = raw['attributes'];
      if (attrs is! Map) continue;
      final subtype = (attrs['subtype'] ?? '').toString().trim().toLowerCase();
      if (subtype == 'novel' || subtype == 'lightnovel') continue;
      final titles = attrs['titles'] is Map ? attrs['titles'] as Map : const {};
      final title = (titles['en'] ??
              titles['en_us'] ??
              attrs['canonicalTitle'] ??
              titles['en_jp'] ??
              '')
          .toString()
          .trim();
      if (title.isEmpty) continue;
      final altTitles = <String>[
        for (final key in const ['en', 'en_us', 'en_jp', 'ja_jp'])
          if ((titles[key] ?? '').toString().trim().isNotEmpty)
            titles[key].toString().trim(),
        if ((attrs['canonicalTitle'] ?? '').toString().trim().isNotEmpty)
          attrs['canonicalTitle'].toString().trim(),
        if (attrs['abbreviatedTitles'] is List)
          for (final s in attrs['abbreviatedTitles'] as List)
            if (s != null && s.toString().trim().isNotEmpty)
              s.toString().trim(),
      ];
      final poster = attrs['posterImage'];
      final coverUrl = poster is Map
          ? (poster['large'] ??
                  poster['medium'] ??
                  poster['original'] ??
                  poster['small'] ??
                  '')
              .toString()
              .trim()
          : '';
      final chapters = (attrs['chapterCount'] as num?)?.toInt();
      out.add(
        TrackerSearchResult(
          service: TrackerServiceId.kitsu,
          remoteId: id,
          title: title,
          altTitles: altTitles,
          coverUrl: coverUrl,
          totalChapters: (chapters != null && chapters > 0) ? chapters : null,
          mediaType: subtype.isNotEmpty ? subtype : null,
          status: attrs['status']?.toString(),
        ),
      );
    }
    return out;
  }

  /// Fetches the authenticated user's full Kitsu manga library, normalized
  /// into [AniListMediaListEntry] so reconciliation and import work uniformly.
  /// Each entry's [AniListMediaListEntry.id] preserves the Kitsu library entry
  /// ID when numeric, while `media.id` holds the Kitsu manga ID.
  Future<List<AniListMediaListEntry>> fetchLibrary({
    required String accessToken,
    required String userId,
    int maxPages = 20,
  }) async {
    if (userId.trim().isEmpty) return const [];
    final out = <AniListMediaListEntry>[];
    final seenMangaIds = <int>{};
    Uri? nextUri = Uri.parse(
      '$_edgeUrl/library-entries'
      '?filter[userId]=$userId&filter[kind]=manga&include=manga&page[limit]=100',
    );
    var page = 0;
    while (nextUri != null && page < maxPages) {
      page++;
      final decoded = await _request(
        'GET',
        nextUri,
        accessToken: accessToken,
      );
      final includedManga = <String, Map>{};
      final included = decoded['included'];
      if (included is List) {
        for (final item in included) {
          if (item is Map && item['type'] == 'manga') {
            final id = (item['id'] ?? '').toString();
            if (id.isNotEmpty) includedManga[id] = item;
          }
        }
      }

      final data = decoded['data'];
      if (data is List) {
        for (final raw in data) {
          if (raw is! Map) continue;
          final entryIdStr = (raw['id'] ?? '').toString();
          final entryIdInt = int.tryParse(entryIdStr) ?? 0;
          final attrs =
              raw['attributes'] is Map ? raw['attributes'] as Map : const {};
          final rels = raw['relationships'] is Map
              ? raw['relationships'] as Map
              : const {};
          final mangaRel = rels['manga'] is Map ? rels['manga'] as Map : const {};
          final mangaData =
              mangaRel['data'] is Map ? mangaRel['data'] as Map : const {};
          final mangaIdStr = (mangaData['id'] ?? '').toString();
          final mangaId = int.tryParse(mangaIdStr) ?? 0;
          if (mangaId <= 0 || !seenMangaIds.add(mangaId)) continue;

          final mangaObj = includedManga[mangaIdStr];
          final mAttrs = (mangaObj != null && mangaObj['attributes'] is Map)
              ? mangaObj['attributes'] as Map
              : const {};
          final titles =
              mAttrs['titles'] is Map ? mAttrs['titles'] as Map : const {};
          final titleEn =
              (titles['en'] ?? titles['en_us'] ?? '').toString().trim();
          final titleRomaji =
              (titles['en_jp'] ?? mAttrs['canonicalTitle'] ?? '')
                  .toString()
                  .trim();
          final titleNative = (titles['ja_jp'] ?? '').toString().trim();
          final preferred = (mAttrs['canonicalTitle'] ??
                  (titleEn.isNotEmpty ? titleEn : titleRomaji))
              .toString()
              .trim();
          if (preferred.isEmpty) continue;

          final synonyms = <String>[
            if (mAttrs['abbreviatedTitles'] is List)
              for (final s in mAttrs['abbreviatedTitles'] as List)
                if (s != null && s.toString().trim().isNotEmpty)
                  s.toString().trim(),
          ];
          final poster = mAttrs['posterImage'];
          final coverUrl = poster is Map
              ? (poster['large'] ??
                      poster['medium'] ??
                      poster['original'] ??
                      poster['small'] ??
                      '')
                  .toString()
                  .trim()
              : '';
          final totalChaptersRaw = (mAttrs['chapterCount'] as num?)?.toInt();
          final totalVolumesRaw = (mAttrs['volumeCount'] as num?)?.toInt();

          final reconsuming = attrs['reconsuming'] == true;
          final rawStatus = attrs['status']?.toString();
          final status = reconsuming && rawStatus == 'current'
              ? TrackerStatus.repeating
              : trackerStatusFromKitsu(rawStatus);
          final progress = (attrs['progress'] as num?)?.toInt() ?? 0;
          final ratingTwenty = (attrs['ratingTwenty'] as num?)?.toInt() ?? 0;
          final startedAt = DateTime.tryParse(
            (attrs['startedAt'] ?? '').toString(),
          );
          final completedAt = DateTime.tryParse(
            (attrs['finishedAt'] ?? '').toString(),
          );
          final updatedAt = DateTime.tryParse(
                (attrs['updatedAt'] ?? '').toString(),
              ) ??
              DateTime.fromMillisecondsSinceEpoch(0);

          out.add(
            AniListMediaListEntry(
              id: entryIdInt,
              media: AniListMedia(
                id: mangaId,
                totalChapters: (totalChaptersRaw != null && totalChaptersRaw > 0)
                    ? totalChaptersRaw
                    : null,
                totalVolumes: (totalVolumesRaw != null && totalVolumesRaw > 0)
                    ? totalVolumesRaw
                    : null,
                titleRomaji: titleRomaji.isNotEmpty ? titleRomaji : preferred,
                titleEnglish: titleEn,
                titleNative: titleNative,
                titleUserPreferred: preferred,
                synonyms: synonyms,
                coverUrl: coverUrl,
              ),
              statusRaw: anilistStatusFor(status),
              progress: progress,
              progressVolumes: 0,
              score100:
                  ratingTwenty > 0 ? (ratingTwenty * 5).clamp(0, 100).toDouble() : 0,
              notes: (attrs['notes'] ?? '').toString(),
              startedAt: startedAt,
              completedAt: completedAt,
              remoteUpdatedAt: updatedAt,
            ),
          );
        }
      }

      final links = decoded['links'];
      final nextRaw = links is Map ? links['next']?.toString() : null;
      nextUri = (nextRaw != null && nextRaw.isNotEmpty)
          ? Uri.tryParse(nextRaw)
          : null;
    }
    return out;
  }

  Future<KitsuLibraryEntry?> fetchLibraryEntry({
    required String accessToken,
    required String userId,
    required int mangaId,
  }) async {
    final decoded = await _request(
      'GET',
      Uri.parse(
        '$_edgeUrl/library-entries?filter[userId]=$userId'
        '&filter[mangaId]=$mangaId',
      ),
      accessToken: accessToken,
    );
    final data = decoded['data'];
    if (data is! List || data.isEmpty || data.first is! Map) return null;
    final entry = data.first as Map;
    final attrs =
        entry['attributes'] is Map ? entry['attributes'] as Map : const {};
    final ratingTwenty = (attrs['ratingTwenty'] as num?)?.toInt() ?? 0;
    return KitsuLibraryEntry(
      entryId: (entry['id'] ?? '').toString(),
      mangaId: mangaId,
      status: attrs['status'] != null
          ? trackerStatusFromKitsu(attrs['status'].toString())
          : null,
      progress: (attrs['progress'] as num?)?.toInt() ?? 0,
      score100: ratingTwenty > 0 ? (ratingTwenty * 5).clamp(0, 100) : 0,
    );
  }

  /// Creates or updates a Kitsu library entry and returns the remote `entryId`.
  Future<String> upsertLibraryEntry({
    required String accessToken,
    required String userId,
    required int mangaId,
    String? entryId,
    TrackerStatus? status,
    int? progress,
    int? score100,
    DateTime? startedAt,
    DateTime? finishedAt,
    bool? isPrivate,
  }) async {
    final attrs = <String, dynamic>{
      if (status != null) 'status': kitsuStatusFor(status),
      if (status == TrackerStatus.repeating) 'reconsuming': true,
      if (status != null && status != TrackerStatus.repeating)
        'reconsuming': false,
      'progress': ?progress,
      if (score100 != null)
        'ratingTwenty':
            score100 > 0 ? (score100 / 5).round().clamp(2, 20) : null,
      if (startedAt != null) 'startedAt': startedAt.toUtc().toIso8601String(),
      if (finishedAt != null)
        'finishedAt': finishedAt.toUtc().toIso8601String(),
      'private': ?isPrivate,
    };

    final hasExisting = entryId != null && entryId.isNotEmpty;
    final payload = <String, dynamic>{
      'data': {
        'type': 'libraryEntries',
        if (hasExisting) 'id': entryId,
        'attributes': attrs,
        if (!hasExisting)
          'relationships': {
            'user': {
              'data': {'type': 'users', 'id': userId},
            },
            'manga': {
              'data': {'type': 'manga', 'id': '$mangaId'},
            },
          },
      },
    };

    final decoded = await _request(
      hasExisting ? 'PATCH' : 'POST',
      Uri.parse(
        hasExisting
            ? '$_edgeUrl/library-entries/$entryId'
            : '$_edgeUrl/library-entries',
      ),
      accessToken: accessToken,
      body: payload,
    );
    final data = decoded['data'];
    if (data is Map && data['id'] != null) {
      return data['id'].toString();
    }
    return entryId ?? '';
  }

  Future<void> deleteLibraryEntry({
    required String accessToken,
    required String entryId,
  }) async {
    if (entryId.isEmpty) return;
    await _request(
      'DELETE',
      Uri.parse('$_edgeUrl/library-entries/$entryId'),
      accessToken: accessToken,
      allowNotFound: true,
    );
  }

  Future<Map<String, dynamic>> _request(
    String method,
    Uri uri, {
    String accessToken = '',
    Map<String, dynamic>? body,
    bool allowNotFound = false,
  }) async {
    final headers = <String, String>{
      'Accept': 'application/vnd.api+json',
      if (body != null) 'Content-Type': 'application/vnd.api+json',
      if (accessToken.isNotEmpty) 'Authorization': 'Bearer $accessToken',
    };
    final http.Response response;
    try {
      response = await _rateLimiter.run(
        () => (switch (method) {
          'POST' =>
            _client.post(uri, headers: headers, body: jsonEncode(body)),
          'PATCH' =>
            _client.patch(uri, headers: headers, body: jsonEncode(body)),
          'DELETE' => _client.delete(uri, headers: headers),
          _ => _client.get(uri, headers: headers),
        })
            .timeout(requestTimeout),
      );
    } on TimeoutException {
      throw KitsuTrackerApiException('Kitsu request timed out');
    } on http.ClientException catch (e) {
      throw KitsuTrackerApiException(
        'Network error contacting Kitsu: ${e.message}',
      );
    } on IOException catch (e) {
      throw KitsuTrackerApiException('Network error contacting Kitsu: $e');
    }

    if (response.statusCode == 401 || response.statusCode == 403) {
      throw KitsuTrackerAuthException(
        'Kitsu session expired',
        statusCode: response.statusCode,
      );
    }
    if (allowNotFound && response.statusCode == 404) return const {};
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw KitsuTrackerApiException(
        'Kitsu HTTP ${response.statusCode}',
        statusCode: response.statusCode,
      );
    }
    if (response.body.trim().isEmpty) return const {};
    return _decodeJsonMap(response);
  }

  Map<String, dynamic> _decodeJsonMap(http.Response response) {
    if (response.body.trim().isEmpty) return const {};
    try {
      final decoded = jsonDecode(response.body);
      if (decoded is Map<String, dynamic>) return decoded;
      throw KitsuTrackerApiException(
        'Malformed Kitsu response',
        statusCode: response.statusCode,
      );
    } on FormatException {
      throw KitsuTrackerApiException(
        'Malformed Kitsu JSON',
        statusCode: response.statusCode,
      );
    }
  }
}
