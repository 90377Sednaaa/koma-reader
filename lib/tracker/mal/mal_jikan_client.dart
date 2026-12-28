/// Zero-auth MyAnimeList client powered by the free Jikan v4 REST API
/// (https://api.jikan.moe/v4).
///
/// Enforces conservative client-side pacing (default 400ms between calls, well
/// under Jikan's 3 req/sec / 60 req/min public limit) with HTTP 429 cooldown
/// handling and serialized queueing.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../services/title_normalizer.dart';
import '../matching/title_matcher.dart';
import '../tracker_models.dart';
import '../tracker_service_id.dart';

class MalJikanException implements Exception {
  MalJikanException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'MalJikanException($statusCode): $message';
}

class MalJikanRateLimitException extends MalJikanException {
  MalJikanRateLimitException(super.message, {required this.retryAfter})
      : super(statusCode: 429);

  final Duration retryAfter;
}

class MalRecommendationEntry {
  const MalRecommendationEntry({
    required this.malId,
    required this.title,
    this.coverUrl = '',
    this.votes = 0,
  });

  final int malId;
  final String title;
  final String coverUrl;
  final int votes;
}

class MalRelationEntry {
  const MalRelationEntry({
    required this.malId,
    required this.title,
    required this.relationRaw,
    this.relationLabel,
  });

  final int malId;
  final String title;
  final String relationRaw;
  final String? relationLabel;
}

class MalSuggestionsData {
  const MalSuggestionsData({
    required this.malId,
    this.recommended = const [],
    this.related = const [],
    this.recommendedFailed = false,
    this.relatedFailed = false,
  });

  final int malId;
  final List<MalRecommendationEntry> recommended;
  final List<MalRelationEntry> related;
  final bool recommendedFailed;
  final bool relatedFailed;
}

class _JikanQueueItem {
  _JikanQueueItem({
    required this.execute,
    required this.completer,
  });

  final Future<dynamic> Function() execute;
  final Completer<dynamic> completer;
}

class MalJikanClient {
  MalJikanClient({
    http.Client? client,
    DateTime Function()? now,
    Future<void> Function(Duration duration)? sleep,
    this.minInterval = const Duration(milliseconds: 400),
    this.baseUrl = 'https://api.jikan.moe/v4',
    this.requestTimeout = const Duration(seconds: 12),
  })  : _clientOverride = client,
        _now = now ?? DateTime.now,
        _sleep = sleep ?? ((d) => Future<void>.delayed(d));

  static MalJikanClient? _shared;
  static MalJikanClient get shared => _shared ??= MalJikanClient();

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

  http.Client? _ownedClient;
  DateTime _lastRequestAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime? _cooldownUntil;
  static const Duration _defaultRateLimitCooldown = Duration(seconds: 3);
  static const Duration _maxCooldown = Duration(seconds: 60);
  static const int _maxRecommendations = 25;

  final List<_JikanQueueItem> _queue = [];
  bool _isProcessing = false;

  http.Client get _client =>
      _clientOverride ?? (_ownedClient ??= http.Client());

  void close() {
    _ownedClient?.close();
    _ownedClient = null;
  }

  /// Searches MyAnimeList manga via Jikan v4's multi-language title index
  /// (covering English, Romaji, Japanese, and synonym titles that MAL API v2's
  /// `/v2/manga?q=` search frequently misses). Excludes novels/light novels.
  Future<List<TrackerSearchResult>> searchManga({
    required String query,
    bool allowAdult = true,
    int limit = 8,
  }) async {
    final folded = foldTypographicPunctuation(query).trim();
    if (folded.isEmpty) return const [];
    final encoded = Uri.encodeQueryComponent(folded);
    final sfwParam = allowAdult ? '' : '&sfw';
    final uri = Uri.parse(
      '$baseUrl/manga?q=$encoded&limit=$limit$sfwParam',
    );
    final decoded = await _getJson(uri);
    final data = decoded['data'];
    if (data is! List) return const [];

    final out = <TrackerSearchResult>[];
    final seenIds = <int>{};
    for (final item in data) {
      if (item is! Map) continue;
      final type = (item['type'] ?? '').toString().trim().toLowerCase();
      if (type == 'light novel' || type == 'novel') continue;
      final malId = (item['mal_id'] as num?)?.toInt() ?? 0;
      if (malId <= 0 || !seenIds.add(malId)) continue;
      final primary = (item['title'] ?? '').toString().trim();
      final english = (item['title_english'] ?? '').toString().trim();
      final title = primary.isNotEmpty ? primary : english;
      if (title.isEmpty) continue;
      final allTitles = _extractJikanTitles(item)
          .where((t) => t.toLowerCase() != title.toLowerCase())
          .toList(growable: false);
      final chapters = (item['chapters'] as num?)?.toInt();
      out.add(
        TrackerSearchResult(
          service: TrackerServiceId.mal,
          remoteId: malId,
          title: title,
          altTitles: allTitles,
          coverUrl: _extractCoverUrl(item['images']),
          totalChapters: (chapters != null && chapters > 0) ? chapters : null,
          mediaType: type.isNotEmpty ? type : null,
          status: item['status']?.toString(),
        ),
      );
    }
    return out;
  }

  /// Resolves a MyAnimeList manga ID via Jikan v4 title search.
  ///
  /// Excludes `Light Novel` and `Novel` entries and accepts either an exact
  /// normalized title match or a fuzzy score >= 0.72.
  Future<int?> resolveMangaId({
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
      final encoded = Uri.encodeQueryComponent(q);
      final sfwParam = allowAdult ? '' : '&sfw';
      final uri = Uri.parse('$baseUrl/manga?q=$encoded&limit=6$sfwParam');
      final decoded = await _getJson(uri);
      final data = decoded['data'];
      if (data is! List) continue;

      for (final item in data) {
        if (item is! Map) continue;
        final type = (item['type'] ?? '').toString().trim().toLowerCase();
        if (type == 'light novel' || type == 'novel') continue;
        final malId = (item['mal_id'] as num?)?.toInt() ?? 0;
        if (malId <= 0) continue;

        final candidates = _extractJikanTitles(item);
        if (candidates.isEmpty) continue;
        final cluster = TitleCluster(candidates);
        if (cluster.normalizedMatches(target)) {
          return malId;
        }
        final score = cluster.fuzzyScoreAgainst(target);
        if (score > bestScore) {
          bestScore = score;
          bestId = malId;
        }
      }
      if (bestScore >= 0.72) break;
    }

    return bestScore >= 0.72 ? bestId : null;
  }

  /// Fetches community recommendations and manga relations for [malId].
  ///
  /// Tolerates partial failure: if one sub-endpoint succeeds while the other
  /// fails, returns the successful half and flags the failed side. Throws only
  /// when both endpoints fail.
  Future<MalSuggestionsData> fetchSuggestions(int malId) async {
    Object? recError;
    Object? relError;
    var recommended = const <MalRecommendationEntry>[];
    var related = const <MalRelationEntry>[];

    try {
      final recJson = await _getJson(
        Uri.parse('$baseUrl/manga/$malId/recommendations'),
      );
      recommended = parseRecommendations(malId, recJson);
    } catch (e) {
      recError = e;
    }

    try {
      final relJson = await _getJson(
        Uri.parse('$baseUrl/manga/$malId/relations'),
      );
      related = parseRelations(malId, relJson);
    } catch (e) {
      relError = e;
    }

    if (recError != null && relError != null) {
      throw recError;
    }

    return MalSuggestionsData(
      malId: malId,
      recommended: recommended,
      related: related,
      recommendedFailed: recError != null,
      relatedFailed: relError != null,
    );
  }

  /// Pure parser for `GET /v4/manga/{id}/recommendations`.
  static List<MalRecommendationEntry> parseRecommendations(
    int sourceMalId,
    Map<String, dynamic> json,
  ) {
    final data = json['data'];
    if (data is! List) return const [];
    final seen = <int>{sourceMalId};
    final out = <MalRecommendationEntry>[];
    for (final rawItem in data) {
      if (rawItem is! Map) continue;
      final entry = rawItem['entry'];
      if (entry is! Map) continue;
      final malId = (entry['mal_id'] as num?)?.toInt() ?? 0;
      final title = (entry['title'] ?? '').toString().trim();
      if (malId <= 0 || title.isEmpty || !seen.add(malId)) continue;
      final votes = (rawItem['votes'] as num?)?.toInt() ?? 0;
      out.add(
        MalRecommendationEntry(
          malId: malId,
          title: title,
          coverUrl: _extractCoverUrl(entry['images']),
          votes: votes < 0 ? 0 : votes,
        ),
      );
    }
    out.sort((a, b) {
      final byVotes = b.votes.compareTo(a.votes);
      return byVotes != 0 ? byVotes : a.malId.compareTo(b.malId);
    });
    return out.length > _maxRecommendations
        ? out.sublist(0, _maxRecommendations)
        : out;
  }

  /// Pure parser for `GET /v4/manga/{id}/relations`.
  static List<MalRelationEntry> parseRelations(
    int sourceMalId,
    Map<String, dynamic> json,
  ) {
    final data = json['data'];
    if (data is! List) return const [];
    final seen = <int>{sourceMalId};
    final out = <MalRelationEntry>[];
    for (final group in data) {
      if (group is! Map) continue;
      final relationRaw = (group['relation'] ?? '').toString().trim();
      final relationLabel = formatRelationType(relationRaw);
      final entries = group['entry'];
      if (entries is! List) continue;
      for (final entry in entries) {
        if (entry is! Map) continue;
        final type = (entry['type'] ?? '').toString().trim().toLowerCase();
        if (type != 'manga') continue;
        final malId = (entry['mal_id'] as num?)?.toInt() ?? 0;
        final name = (entry['name'] ?? entry['title'] ?? '').toString().trim();
        if (malId <= 0 || name.isEmpty || !seen.add(malId)) continue;
        out.add(
          MalRelationEntry(
            malId: malId,
            title: name,
            relationRaw: relationRaw,
            relationLabel: relationLabel,
          ),
        );
      }
    }
    return out;
  }

  static String? formatRelationType(String raw) {
    final normalized = raw.trim().toLowerCase().replaceAll(RegExp(r'[\s_-]+'), ' ');
    return switch (normalized) {
      'sequel' => 'Sequel',
      'prequel' => 'Prequel',
      'side story' => 'Side story',
      'spin off' || 'spinoff' => 'Spin-off',
      'alternative setting' ||
      'alternative version' ||
      'alternative' =>
        'Alternative',
      'parent story' => 'Parent story',
      'summary' => 'Summary',
      'full story' || 'compilation' => 'Compilation',
      'character' => 'Character',
      'other' || 'adaptation' => 'Related',
      _ => raw.trim().isNotEmpty ? 'Related' : null,
    };
  }

  static List<String> _extractJikanTitles(Map<dynamic, dynamic> item) {
    final out = <String>[];
    void add(Object? v) {
      final s = v?.toString().trim() ?? '';
      if (s.isNotEmpty && !out.contains(s)) out.add(s);
    }

    add(item['title']);
    add(item['title_english']);
    add(item['title_japanese']);
    final titles = item['titles'];
    if (titles is List) {
      for (final t in titles) {
        if (t is Map) add(t['title']);
      }
    }
    final synonyms = item['title_synonyms'];
    if (synonyms is List) {
      for (final s in synonyms) {
        add(s);
      }
    }
    return out;
  }

  static String _extractCoverUrl(Object? imagesObj) {
    if (imagesObj is! Map) return '';
    String? pick(Object? variant) {
      if (variant is! Map) return null;
      final large = variant['large_image_url']?.toString().trim() ?? '';
      if (large.isNotEmpty) return large;
      final standard = variant['image_url']?.toString().trim() ?? '';
      if (standard.isNotEmpty) return standard;
      return null;
    }

    return pick(imagesObj['webp']) ?? pick(imagesObj['jpg']) ?? '';
  }

  Future<Map<String, dynamic>> _getJson(Uri uri) => _enqueue(() async {
        final http.Response response;
        try {
          response = await _client.get(
            uri,
            headers: const {'Accept': 'application/json'},
          ).timeout(requestTimeout);
        } on TimeoutException {
          throw MalJikanException('Jikan request timed out');
        } on http.ClientException catch (e) {
          throw MalJikanException('Network error contacting Jikan: ${e.message}');
        } on IOException catch (e) {
          throw MalJikanException('Network error contacting Jikan: $e');
        }

        if (response.statusCode == 429) {
          final retryAfter = _retryAfterOf(response);
          _setCooldown(retryAfter);
          throw MalJikanRateLimitException(
            'Rate limited by Jikan',
            retryAfter: retryAfter,
          );
        }

        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw MalJikanException(
            'Jikan HTTP ${response.statusCode}',
            statusCode: response.statusCode,
          );
        }

        try {
          final decoded = jsonDecode(response.body);
          if (decoded is! Map<String, dynamic>) {
            throw MalJikanException(
              'Malformed Jikan response',
              statusCode: response.statusCode,
            );
          }
          return decoded;
        } on FormatException {
          throw MalJikanException(
            'Malformed Jikan JSON',
            statusCode: response.statusCode,
          );
        }
      });

  Future<T> _enqueue<T>(Future<T> Function() execute) {
    final completer = Completer<T>();
    _queue.add(_JikanQueueItem(execute: execute, completer: completer));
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
