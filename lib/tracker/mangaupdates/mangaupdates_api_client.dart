/// Zero-auth MangaUpdates client powered by the public MangaUpdates API v1
/// (https://api.mangaupdates.com/v1).
///
/// Sends a descriptive `User-Agent` header per MangaUpdates' AUP and paces
/// requests conservatively (default 550ms, under 2 req/sec) with HTTP 429
/// cooldown handling and serialized queueing.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../services/title_normalizer.dart';
import '../matching/title_matcher.dart';

class MangaUpdatesApiException implements Exception {
  MangaUpdatesApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'MangaUpdatesApiException($statusCode): $message';
}

class MangaUpdatesRateLimitException extends MangaUpdatesApiException {
  MangaUpdatesRateLimitException(super.message, {required this.retryAfter})
      : super(statusCode: 429);

  final Duration retryAfter;
}

class MangaUpdatesRecommendationItem {
  const MangaUpdatesRecommendationItem({
    required this.seriesId,
    required this.title,
    this.coverUrl = '',
    this.weight = 0,
    this.fromCategory = false,
  });

  final int seriesId;
  final String title;
  final String coverUrl;
  final int weight;
  final bool fromCategory;
}

class MangaUpdatesRelationItem {
  const MangaUpdatesRelationItem({
    required this.seriesId,
    required this.title,
    required this.relationRaw,
    this.relationLabel,
  });

  final int seriesId;
  final String title;
  final String relationRaw;
  final String? relationLabel;
}

class MangaUpdatesSuggestionsData {
  const MangaUpdatesSuggestionsData({
    required this.seriesId,
    this.recommended = const [],
    this.related = const [],
  });

  final int seriesId;
  final List<MangaUpdatesRecommendationItem> recommended;
  final List<MangaUpdatesRelationItem> related;
}

class MangaUpdatesSeriesStatus {
  const MangaUpdatesSeriesStatus({
    required this.seriesId,
    required this.completed,
    this.status = '',
    this.latestChapter,
    this.lastUpdated,
  });

  final int seriesId;
  final bool completed;
  final String status;
  final int? latestChapter;
  final DateTime? lastUpdated;
}

class MangaUpdatesReleaseEntry {
  const MangaUpdatesReleaseEntry({
    required this.releaseId,
    required this.releaseDate,
    this.chapterRaw = '',
    this.chapterNumber,
    this.volume,
    this.groups = const [],
  });

  final int releaseId;
  final DateTime releaseDate;
  final String chapterRaw;
  final double? chapterNumber;
  final String? volume;
  final List<String> groups;
}

class _MuQueueItem {
  _MuQueueItem({
    required this.execute,
    required this.completer,
  });

  final Future<dynamic> Function() execute;
  final Completer<dynamic> completer;
}

class MangaUpdatesApiClient {
  MangaUpdatesApiClient({
    http.Client? client,
    DateTime Function()? now,
    Future<void> Function(Duration duration)? sleep,
    this.minInterval = const Duration(milliseconds: 550),
    this.baseUrl = 'https://api.mangaupdates.com/v1',
    this.requestTimeout = const Duration(seconds: 12),
    this.userAgent = 'KomaMangaReader/1.0 (https://github.com/koma-reader)',
  })  : _clientOverride = client,
        _now = now ?? DateTime.now,
        _sleep = sleep ?? ((d) => Future<void>.delayed(d));

  static MangaUpdatesApiClient? _shared;
  static MangaUpdatesApiClient get shared =>
      _shared ??= MangaUpdatesApiClient();

  static void resetSharedForTest() {
    _shared?.close();
    _shared = null;
  }

  final http.Client? _clientOverride;
  final DateTime Function() _now;
  final Future<void> Function(Duration duration) _sleep;
  final Duration minInterval;
  final String baseUrl;
  final Duration requestTimeout;
  final String userAgent;

  http.Client? _ownedClient;
  DateTime _lastRequestAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _cooldownUntil;
  static const Duration _defaultRateLimitCooldown = Duration(seconds: 3);
  static const Duration _maxCooldown = Duration(seconds: 60);
  static const int _maxRecommendations = 25;

  static const Set<String> _excludedTypes = {
    'novel',
    'light novel',
    'artbook',
    'drama cd',
  };

  final List<_MuQueueItem> _queue = [];
  bool _isProcessing = false;

  http.Client get _client =>
      _clientOverride ?? (_ownedClient ??= http.Client());

  void close() {
    _ownedClient?.close();
    _ownedClient = null;
  }

  /// Resolves a MangaUpdates series ID via `POST /v1/series/search`.
  ///
  /// Excludes non-manga types (`novel`, `light novel`, `artbook`, `drama cd`)
  /// and accepts either an exact normalized title match or fuzzy score >= 0.72.
  Future<int?> resolveSeriesId({
    required String title,
    List<String> altTitles = const [],
    bool allowAdult = false,
  }) async {
    final queries = <String>[];
    final seen = <String>{};
    for (final raw in [title, ...altTitles]) {
      final folded = foldTypographicPunctuation(raw).trim();
      final norm = normalizeTitleForMatch(folded);
      if (folded.isEmpty || norm.isEmpty || !seen.add(norm)) continue;
      queries.add(folded);
      if (queries.length >= 2) break;
    }
    if (queries.isEmpty) return null;

    final target = TitleCluster([title, ...altTitles]);
    int? bestId;
    var bestScore = 0.0;

    for (final q in queries) {
      final body = <String, dynamic>{
        'search': q,
        'stype': 'title',
        'perpage': 8,
        if (!allowAdult) 'exclude_genre': const ['Hentai', 'Adult', 'Smut'],
      };
      final decoded = await _requestJson(
        Uri.parse('$baseUrl/series/search'),
        method: 'POST',
        body: body,
      );
      final results = decoded['results'];
      if (results is! List) continue;

      for (final rawResult in results) {
        if (rawResult is! Map) continue;
        final record = rawResult['record'];
        if (record is! Map) continue;
        final rawType = (record['type'] ?? rawResult['type'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
        if (_excludedTypes.contains(rawType)) continue;
        final seriesId = _parseId(record['series_id']);
        if (seriesId <= 0) continue;

        final candidates = _extractSearchTitles(rawResult, record);
        if (candidates.isEmpty) continue;
        final cluster = TitleCluster(candidates);
        if (cluster.normalizedMatches(target)) {
          return seriesId;
        }
        final score = cluster.fuzzyScoreAgainst(target);
        if (score > bestScore) {
          bestScore = score;
          bestId = seriesId;
        }
      }
      if (bestScore >= 0.72) break;
    }

    return bestScore >= 0.72 ? bestId : null;
  }

  /// Fetches recommendations, category recommendations, and related series in a
  /// single `GET /v1/series/{id}` request.
  Future<MangaUpdatesSuggestionsData> fetchSuggestions(int seriesId) async {
    final decoded = await _requestJson(Uri.parse('$baseUrl/series/$seriesId'));
    return MangaUpdatesSuggestionsData(
      seriesId: seriesId,
      recommended: parseRecommendations(seriesId, decoded),
      related: parseRelations(seriesId, decoded),
    );
  }

  /// Fetches publication status, completion flag, and latest logged chapter
  /// from `GET /v1/series/{id}` (zero-auth public endpoint).
  Future<MangaUpdatesSeriesStatus> fetchSeriesStatus(int seriesId) async {
    final decoded = await _requestJson(Uri.parse('$baseUrl/series/$seriesId'));
    return parseSeriesStatus(seriesId, decoded);
  }

  /// Fetches recent timestamped chapter releases for [seriesId] via
  /// `POST /v1/releases/search` (`search_type: 'series'`, `orderby: 'date'`).
  Future<List<MangaUpdatesReleaseEntry>> fetchSeriesReleases(
    int seriesId, {
    int perPage = 15,
  }) async {
    final decoded = await _requestJson(
      Uri.parse('$baseUrl/releases/search'),
      method: 'POST',
      body: {
        'search': '$seriesId',
        'search_type': 'series',
        'perpage': perPage.clamp(1, 50),
        'orderby': 'date',
      },
    );
    return parseSeriesReleases(decoded);
  }

  /// Pure parser for publication status fields on `GET /v1/series/{id}`.
  static MangaUpdatesSeriesStatus parseSeriesStatus(
    int seriesId,
    Map<String, dynamic> json,
  ) {
    final completed = json['completed'] == true;
    final status = (json['status'] ?? '').toString().trim();
    final latestRaw = json['latest_chapter'];
    final latestChapter = latestRaw is num
        ? latestRaw.toInt()
        : int.tryParse(latestRaw?.toString().trim() ?? '');
    DateTime? lastUpdated;
    final rawUpdated = json['last_updated'];
    if (rawUpdated is Map) {
      final ts = (rawUpdated['timestamp'] as num?)?.toInt();
      if (ts != null && ts > 0) {
        lastUpdated =
            DateTime.fromMillisecondsSinceEpoch(ts * 1000, isUtc: true);
      } else {
        final rfc = rawUpdated['as_rfc3339']?.toString().trim();
        if (rfc != null && rfc.isNotEmpty) {
          lastUpdated = DateTime.tryParse(rfc);
        }
      }
    }
    return MangaUpdatesSeriesStatus(
      seriesId: _parseId(json['series_id']) > 0
          ? _parseId(json['series_id'])
          : seriesId,
      completed: completed,
      status: status,
      latestChapter:
          (latestChapter != null && latestChapter > 0) ? latestChapter : null,
      lastUpdated: lastUpdated,
    );
  }

  /// Pure parser for `POST /v1/releases/search` responses.
  static List<MangaUpdatesReleaseEntry> parseSeriesReleases(
    Map<String, dynamic> json,
  ) {
    final results = json['results'];
    if (results is! List) return const [];
    final out = <MangaUpdatesReleaseEntry>[];
    final seenIds = <int>{};
    for (final raw in results) {
      if (raw is! Map) continue;
      final record = raw['record'] is Map ? raw['record'] as Map : raw;
      final id = _parseId(record['id']);
      if (id > 0 && !seenIds.add(id)) continue;

      final releaseDate = _parseReleaseDate(
        record['release_date'],
        record['time_added'],
      );
      if (releaseDate == null) continue;

      final chapterRaw = (record['chapter'] ?? '').toString().trim();
      final chapterNumber = parseChapterNumberFromRelease(chapterRaw);
      final volRaw = (record['volume'] ?? '').toString().trim();
      final groups = <String>[];
      final rawGroups = record['groups'];
      if (rawGroups is List) {
        for (final g in rawGroups) {
          if (g is Map) {
            final name = (g['name'] ?? '').toString().trim();
            if (name.isNotEmpty) groups.add(name);
          }
        }
      }
      out.add(
        MangaUpdatesReleaseEntry(
          releaseId: id,
          releaseDate: releaseDate,
          chapterRaw: chapterRaw,
          chapterNumber: chapterNumber,
          volume: volRaw.isNotEmpty ? volRaw : null,
          groups: groups,
        ),
      );
    }
    return out;
  }

  /// Parses numeric chapter numbers from MangaUpdates strings such as `"1202"`,
  /// `"45.5"`, `"12-14"` (returns the highest chapter in a multi-chapter drop),
  /// or `"c.10"`. Returns `null` when no numeric chapter is present.
  static double? parseChapterNumberFromRelease(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final matches = RegExp(r'\d+(?:\.\d+)?').allMatches(trimmed).toList();
    if (matches.isEmpty) return null;
    double? best;
    for (final m in matches) {
      final val = double.tryParse(m.group(0)!);
      if (val != null && val > 0 && (best == null || val > best)) {
        best = val;
      }
    }
    return best;
  }

  static DateTime? _parseReleaseDate(Object? rawDate, Object? rawTimeAdded) {
    final dateStr = rawDate?.toString().trim() ?? '';
    if (dateStr.isNotEmpty) {
      final match = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(dateStr);
      if (match != null) {
        final y = int.tryParse(match.group(1)!);
        final m = int.tryParse(match.group(2)!);
        final d = int.tryParse(match.group(3)!);
        if (y != null && m != null && d != null && y >= 1990) {
          return DateTime(y, m, d);
        }
      }
      final parsed = DateTime.tryParse(dateStr);
      if (parsed != null && parsed.year >= 1990) {
        final local = parsed.toLocal();
        return DateTime(local.year, local.month, local.day);
      }
    }
    if (rawTimeAdded is Map) {
      final ts = (rawTimeAdded['timestamp'] as num?)?.toInt();
      if (ts != null && ts > 0) {
        final local =
            DateTime.fromMillisecondsSinceEpoch(ts * 1000, isUtc: true)
                .toLocal();
        return DateTime(local.year, local.month, local.day);
      }
    }
    return null;
  }

  /// Pure parser reading `recommendations` (user-submitted) followed by
  /// `category_recommendations` (tag/category-based), deduplicated by
  /// `series_id`, skipping [sourceSeriesId], capped at 25.
  static List<MangaUpdatesRecommendationItem> parseRecommendations(
    int sourceSeriesId,
    Map<String, dynamic> json,
  ) {
    final seen = <int>{sourceSeriesId};

    List<MangaUpdatesRecommendationItem> parseTier(
      Object? rawList, {
      required bool fromCategory,
    }) {
      if (rawList is! List) return const [];
      final tier = <MangaUpdatesRecommendationItem>[];
      for (final raw in rawList) {
        if (raw is! Map) continue;
        final seriesId = _parseId(raw['series_id']);
        final title =
            (raw['series_name'] ?? raw['title'] ?? '').toString().trim();
        if (seriesId <= 0 || title.isEmpty || !seen.add(seriesId)) continue;
        final weight = (raw['weight'] as num?)?.toInt() ??
            (raw['votes'] as num?)?.toInt() ??
            0;
        tier.add(
          MangaUpdatesRecommendationItem(
            seriesId: seriesId,
            title: title,
            coverUrl: _extractCoverUrl(raw),
            weight: weight < 0 ? 0 : weight,
            fromCategory: fromCategory,
          ),
        );
      }
      tier.sort((a, b) {
        final byWeight = b.weight.compareTo(a.weight);
        return byWeight != 0 ? byWeight : a.seriesId.compareTo(b.seriesId);
      });
      return tier;
    }

    final userRecs = parseTier(json['recommendations'], fromCategory: false);
    final catRecs =
        parseTier(json['category_recommendations'], fromCategory: true);
    final combined = <MangaUpdatesRecommendationItem>[...userRecs, ...catRecs];
    return combined.length > _maxRecommendations
        ? combined.sublist(0, _maxRecommendations)
        : combined;
  }

  /// Pure parser reading `related_series` from `GET /v1/series/{id}`.
  static List<MangaUpdatesRelationItem> parseRelations(
    int sourceSeriesId,
    Map<String, dynamic> json,
  ) {
    final rawList = json['related_series'];
    if (rawList is! List) return const [];
    final seen = <int>{sourceSeriesId};
    final out = <MangaUpdatesRelationItem>[];
    for (final raw in rawList) {
      if (raw is! Map) continue;
      final seriesId = _parseId(raw['related_series_id'] ?? raw['series_id']);
      final title = (raw['related_series_name'] ??
              raw['series_name'] ??
              raw['title'] ??
              '')
          .toString()
          .trim();
      if (seriesId <= 0 || title.isEmpty || !seen.add(seriesId)) continue;
      final relationRaw = (raw['relation_type'] ?? '').toString().trim();
      out.add(
        MangaUpdatesRelationItem(
          seriesId: seriesId,
          title: title,
          relationRaw: relationRaw,
          relationLabel: formatRelationType(relationRaw),
        ),
      );
    }
    return out;
  }

  static String? formatRelationType(String raw) {
    final normalized =
        raw.trim().toLowerCase().replaceAll(RegExp(r'[\s_-]+'), ' ');
    return switch (normalized) {
      'sequel' => 'Sequel',
      'prequel' => 'Prequel',
      'side story' => 'Side story',
      'spin off' || 'spinoff' => 'Spin-off',
      'alternate story' ||
      'alternative setting' ||
      'alternative version' ||
      'alternative' =>
        'Alternative',
      'parent story' || 'main story' => 'Parent story',
      'summary' => 'Summary',
      'full story' || 'compilation' => 'Compilation',
      'character' => 'Character',
      'other' || 'adapted from' || 'adaptation' => 'Related',
      _ => raw.trim().isNotEmpty ? 'Related' : null,
    };
  }

  static int _parseId(Object? raw) {
    if (raw is int) return raw;
    if (raw is num) return raw.toInt();
    return int.tryParse(raw?.toString().trim() ?? '') ?? 0;
  }

  static List<String> _extractSearchTitles(
    Map<dynamic, dynamic> result,
    Map<dynamic, dynamic> record,
  ) {
    final out = <String>[];
    void add(Object? v) {
      final s = v?.toString().trim() ?? '';
      if (s.isNotEmpty && !out.contains(s)) out.add(s);
    }

    add(record['title']);
    add(result['hit_title']);
    final associated = record['associated'];
    if (associated is List) {
      for (final a in associated) {
        if (a is Map) {
          add(a['title']);
        }
      }
    }
    return out;
  }

  static String _extractCoverUrl(Map<dynamic, dynamic> raw) {
    String pickFrom(Object? imgObj) {
      if (imgObj is! Map) return '';
      final urlObj = imgObj['url'];
      if (urlObj is Map) {
        final orig = urlObj['original']?.toString().trim() ?? '';
        if (orig.isNotEmpty) return orig;
        final thumb = urlObj['thumb']?.toString().trim() ?? '';
        if (thumb.isNotEmpty) return thumb;
      }
      return '';
    }

    final fromSeriesImage = pickFrom(raw['series_image']);
    if (fromSeriesImage.isNotEmpty) return fromSeriesImage;
    return pickFrom(raw['image']);
  }

  Future<Map<String, dynamic>> _requestJson(
    Uri uri, {
    String method = 'GET',
    Map<String, dynamic>? body,
  }) =>
      _enqueue(() async {
        final headers = <String, String>{
          'Accept': 'application/json',
          'User-Agent': userAgent,
          if (method == 'POST') 'Content-Type': 'application/json',
        };
        final http.Response response;
        try {
          response = method == 'POST'
              ? await _client
                  .post(
                    uri,
                    headers: headers,
                    body: jsonEncode(body ?? const {}),
                  )
                  .timeout(requestTimeout)
              : await _client.get(uri, headers: headers).timeout(requestTimeout);
        } on TimeoutException {
          throw MangaUpdatesApiException('MangaUpdates request timed out');
        } on http.ClientException catch (e) {
          throw MangaUpdatesApiException(
            'Network error contacting MangaUpdates: ${e.message}',
          );
        } on IOException catch (e) {
          throw MangaUpdatesApiException(
            'Network error contacting MangaUpdates: $e',
          );
        }

        if (response.statusCode == 429) {
          final retryAfter = _retryAfterOf(response);
          _setCooldown(retryAfter);
          throw MangaUpdatesRateLimitException(
            'Rate limited by MangaUpdates',
            retryAfter: retryAfter,
          );
        }

        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw MangaUpdatesApiException(
            'MangaUpdates HTTP ${response.statusCode}',
            statusCode: response.statusCode,
          );
        }

        try {
          final decoded = jsonDecode(response.body);
          if (decoded is! Map<String, dynamic>) {
            throw MangaUpdatesApiException(
              'Malformed MangaUpdates response',
              statusCode: response.statusCode,
            );
          }
          return decoded;
        } on FormatException {
          throw MangaUpdatesApiException(
            'Malformed MangaUpdates JSON',
            statusCode: response.statusCode,
          );
        }
      });

  Future<T> _enqueue<T>(Future<T> Function() execute) {
    final completer = Completer<T>();
    _queue.add(_MuQueueItem(execute: execute, completer: completer));
    _processQueue();
    return completer.future;
  }

  Future<void> _processQueue() async {
    if (_isProcessing) return;
    _isProcessing = true;
    while (_queue.isNotEmpty) {
      await _throttle();
      if (_queue.isEmpty) break;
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

  Future<void> _throttle() async {
    final cooldown = _cooldownUntil;
    if (cooldown != null) {
      final now = _now();
      if (now.isBefore(cooldown)) {
        await _sleep(cooldown.difference(now));
      }
      _cooldownUntil = null;
    }
    final elapsed = _now().difference(_lastRequestAt);
    if (elapsed >= Duration.zero && elapsed < minInterval) {
      await _sleep(minInterval - elapsed);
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

  Duration _retryAfterOf(http.Response response) {
    final seconds = int.tryParse(response.headers['retry-after'] ?? '');
    if (seconds != null && seconds > 0) {
      return Duration(seconds: seconds);
    }
    return _defaultRateLimitCooldown;
  }
}
