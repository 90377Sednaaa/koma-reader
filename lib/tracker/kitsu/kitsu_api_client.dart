/// Zero-auth Kitsu client powered by Kitsu's public JSON:API Edge endpoint
/// (https://kitsu.app/api/edge).
///
/// Kitsu has no native user-recommendation endpoint, so recommendations are
/// synthesized from the title's most specific non-NSFW categories sorted by
/// popularity (`-userCount`), while franchise relations come directly from
/// `mediaRelationships.destination`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../../models/unified_manga_metadata.dart';
import '../../services/title_normalizer.dart';
import '../matching/title_matcher.dart';

class KitsuApiException implements Exception {
  KitsuApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'KitsuApiException($statusCode): $message';
}

class KitsuRateLimitException extends KitsuApiException {
  KitsuRateLimitException(super.message, {required this.retryAfter})
      : super(statusCode: 429);

  final Duration retryAfter;
}

class KitsuMangaSummary {
  const KitsuMangaSummary({
    required this.kitsuId,
    this.titleEnglish = '',
    this.titleRomaji = '',
    this.titleJapanese = '',
    this.canonicalTitle = '',
    this.abbreviatedTitles = const [],
    this.coverUrl = '',
    this.synopsis = '',
    this.status = '',
    this.subtype = '',
    this.averageScore100,
    this.chapterCount,
  });

  final String kitsuId;
  final String titleEnglish;
  final String titleRomaji;
  final String titleJapanese;
  final String canonicalTitle;
  final List<String> abbreviatedTitles;
  final String coverUrl;
  final String synopsis;
  final String status;
  final String subtype;
  final int? averageScore100;
  final int? chapterCount;

  String get displayTitle {
    if (titleEnglish.trim().isNotEmpty) return titleEnglish.trim();
    if (canonicalTitle.trim().isNotEmpty) return canonicalTitle.trim();
    if (titleRomaji.trim().isNotEmpty) return titleRomaji.trim();
    return titleJapanese.trim();
  }

  /// Converts into [UnifiedMangaMetadata] with `id: 0` so Kitsu IDs never
  /// masquerade as AniList media IDs.
  UnifiedMangaMetadata toMetadata() {
    final normalizedFormat = switch (subtype.trim().toLowerCase()) {
      'manhwa' => 'Manhwa',
      'manhua' => 'Manhua',
      'oel' => 'Manga',
      _ => 'Manga',
    };
    final normalizedStatus = switch (status.trim().toLowerCase()) {
      'current' => 'Ongoing',
      'finished' => 'Completed',
      'tba' || 'unreleased' || 'upcoming' => 'Upcoming',
      _ => '',
    };
    final romaji =
        titleRomaji.trim().isNotEmpty ? titleRomaji.trim() : canonicalTitle.trim();
    final preferred =
        canonicalTitle.trim().isNotEmpty ? canonicalTitle.trim() : displayTitle;

    return UnifiedMangaMetadata(
      id: 0,
      titleEnglish: titleEnglish.trim(),
      titleRomaji: romaji,
      titleNative: titleJapanese.trim(),
      titleUserPreferred: preferred,
      coverUrl: coverUrl,
      description: synopsis.trim(),
      status: normalizedStatus,
      format: normalizedFormat,
      averageScore: averageScore100,
      totalChapters: chapterCount,
      synonyms: abbreviatedTitles,
    );
  }
}

class KitsuRelationItem {
  const KitsuRelationItem({
    required this.manga,
    required this.relationRaw,
    this.relationLabel,
  });

  final KitsuMangaSummary manga;
  final String relationRaw;
  final String? relationLabel;
}

class KitsuSuggestionsData {
  const KitsuSuggestionsData({
    required this.kitsuId,
    this.recommended = const [],
    this.related = const [],
  });

  final String kitsuId;
  final List<KitsuMangaSummary> recommended;
  final List<KitsuRelationItem> related;
}

class _KitsuQueueItem {
  _KitsuQueueItem({
    required this.execute,
    required this.completer,
  });

  final Future<dynamic> Function() execute;
  final Completer<dynamic> completer;
}

class KitsuApiClient {
  KitsuApiClient({
    http.Client? client,
    DateTime Function()? now,
    Future<void> Function(Duration duration)? sleep,
    this.minInterval = const Duration(milliseconds: 300),
    this.baseUrl = 'https://kitsu.app/api/edge',
    this.requestTimeout = const Duration(seconds: 12),
  })  : _clientOverride = client,
        _now = now ?? DateTime.now,
        _sleep = sleep ?? ((d) => Future<void>.delayed(d));

  static KitsuApiClient? _shared;
  static KitsuApiClient get shared => _shared ??= KitsuApiClient();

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

  static const Set<String> _genericCategorySlugs = {
    'manga',
    'manhwa',
    'manhua',
    'japan',
    'korea',
    'china',
    'asia',
    'earth',
    'world',
  };

  final List<_KitsuQueueItem> _queue = [];
  bool _isProcessing = false;

  http.Client get _client =>
      _clientOverride ?? (_ownedClient ??= http.Client());

  void close() {
    _ownedClient?.close();
    _ownedClient = null;
  }

  /// Resolves a Kitsu manga ID using cross-site mappings first (AniList, then
  /// MyAnimeList), falling back to a title search.
  Future<String?> resolveMangaId({
    int? anilistId,
    int? malId,
    required String title,
    List<String> altTitles = const [],
  }) async {
    if (anilistId != null && anilistId > 0) {
      try {
        final mapped = await _resolveByMapping(
          externalSite: 'anilist/manga',
          externalId: '$anilistId',
        );
        if (mapped != null) return mapped;
      } on KitsuRateLimitException {
        rethrow;
      } catch (_) {}
    }

    if (malId != null && malId > 0) {
      try {
        final mapped = await _resolveByMapping(
          externalSite: 'myanimelist/manga',
          externalId: '$malId',
        );
        if (mapped != null) return mapped;
      } on KitsuRateLimitException {
        rethrow;
      } catch (_) {}
    }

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
    String? bestId;
    var bestScore = 0.0;

    for (final q in queries) {
      final encoded = Uri.encodeQueryComponent(q);
      final uri =
          Uri.parse('$baseUrl/manga?filter[text]=$encoded&page[limit]=6');
      final decoded = await _getJson(uri);
      final data = decoded['data'];
      if (data is! List) continue;

      for (final rawItem in data) {
        if (rawItem is! Map<String, dynamic>) continue;
        final summary = parseMangaResource(rawItem);
        if (summary == null || _isNovelSubtype(summary.subtype)) continue;
        final candidates = [
          summary.canonicalTitle,
          summary.titleEnglish,
          summary.titleRomaji,
          summary.titleJapanese,
          ...summary.abbreviatedTitles,
        ].where((t) => t.trim().isNotEmpty).toList();
        if (candidates.isEmpty) continue;
        final cluster = TitleCluster(candidates);
        if (cluster.normalizedMatches(target)) {
          return summary.kitsuId;
        }
        final score = cluster.fuzzyScoreAgainst(target);
        if (score > bestScore) {
          bestScore = score;
          bestId = summary.kitsuId;
        }
      }
      if (bestScore >= 0.72) break;
    }

    return bestScore >= 0.72 ? bestId : null;
  }

  Future<String?> _resolveByMapping({
    required String externalSite,
    required String externalId,
  }) async {
    final encodedSite = Uri.encodeQueryComponent(externalSite);
    final encodedId = Uri.encodeQueryComponent(externalId);
    final uri = Uri.parse(
      '$baseUrl/mappings?filter[externalSite]=$encodedSite'
      '&filter[externalId]=$encodedId&include=item',
    );
    final decoded = await _getJson(uri);
    final included = decoded['included'];
    if (included is! List) return null;
    for (final item in included) {
      if (item is! Map<String, dynamic>) continue;
      if ((item['type'] ?? '').toString().toLowerCase() != 'manga') continue;
      final summary = parseMangaResource(item);
      if (summary == null || _isNovelSubtype(summary.subtype)) continue;
      return summary.kitsuId;
    }
    return null;
  }

  /// Fetches related manga (`mediaRelationships.destination`) and tag-similar
  /// popular manga derived from the title's most specific non-NSFW categories.
  Future<KitsuSuggestionsData> fetchSuggestions(String kitsuId) async {
    final encodedId = Uri.encodeComponent(kitsuId);
    final detailJson = await _getJson(
      Uri.parse(
        '$baseUrl/manga/$encodedId?include=mediaRelationships.destination,categories',
      ),
    );

    final related = parseRelations(kitsuId, detailJson);
    final slugs = extractTopCategorySlugs(detailJson);
    final relatedIds = {for (final r in related) r.manga.kitsuId};

    var recommended = const <KitsuMangaSummary>[];
    if (slugs.isNotEmpty) {
      recommended = await _fetchByCategories(
        sourceKitsuId: kitsuId,
        slugs: slugs,
        excludedIds: relatedIds,
      );
      if (recommended.isEmpty && slugs.length >= 2) {
        recommended = await _fetchByCategories(
          sourceKitsuId: kitsuId,
          slugs: [slugs.first],
          excludedIds: relatedIds,
        );
      }
    }

    return KitsuSuggestionsData(
      kitsuId: kitsuId,
      recommended: recommended,
      related: related,
    );
  }

  Future<List<KitsuMangaSummary>> _fetchByCategories({
    required String sourceKitsuId,
    required List<String> slugs,
    required Set<String> excludedIds,
  }) async {
    final encodedCategories = Uri.encodeQueryComponent(slugs.join(','));
    final uri = Uri.parse(
      '$baseUrl/manga?filter[categories]=$encodedCategories'
      '&sort=-userCount&page[limit]=20',
    );
    final json = await _getJson(uri);
    final data = json['data'];
    if (data is! List) return const [];
    final seen = <String>{sourceKitsuId, ...excludedIds};
    final out = <KitsuMangaSummary>[];
    for (final raw in data) {
      if (raw is! Map<String, dynamic>) continue;
      final summary = parseMangaResource(raw);
      if (summary == null || _isNovelSubtype(summary.subtype)) continue;
      if (!seen.add(summary.kitsuId)) continue;
      out.add(summary);
      if (out.length >= 20) break;
    }
    return out;
  }

  /// Pure parser extracting destination manga relations from a Kitsu JSON:API
  /// `manga/{id}?include=mediaRelationships.destination,categories` document.
  static List<KitsuRelationItem> parseRelations(
    String sourceKitsuId,
    Map<String, dynamic> json,
  ) {
    final included = json['included'];
    if (included is! List) return const [];

    final byKey = <String, Map<String, dynamic>>{};
    final relationships = <Map<String, dynamic>>[];
    for (final raw in included) {
      if (raw is! Map<String, dynamic>) continue;
      final type = (raw['type'] ?? '').toString().toLowerCase();
      final id = (raw['id'] ?? '').toString().trim();
      if (type.isNotEmpty && id.isNotEmpty) {
        byKey['$type:$id'] = raw;
      }
      if (type == 'mediarelationships') {
        relationships.add(raw);
      }
    }

    final seen = <String>{sourceKitsuId};
    final out = <KitsuRelationItem>[];
    for (final rel in relationships) {
      final attrs = rel['attributes'];
      final roleRaw =
          attrs is Map ? (attrs['role'] ?? '').toString().trim() : '';
      final rels = rel['relationships'];
      if (rels is! Map) continue;
      final dest = rels['destination'];
      final destData = dest is Map ? dest['data'] : null;
      if (destData is! Map) continue;
      final destType = (destData['type'] ?? '').toString().toLowerCase();
      final destId = (destData['id'] ?? '').toString().trim();
      if (destType != 'manga' || destId.isEmpty || !seen.add(destId)) continue;

      final targetJson = byKey['manga:$destId'];
      if (targetJson == null) continue;
      final summary = parseMangaResource(targetJson);
      if (summary == null || _isNovelSubtype(summary.subtype)) continue;
      out.add(
        KitsuRelationItem(
          manga: summary,
          relationRaw: roleRaw,
          relationLabel: formatRelationRole(roleRaw),
        ),
      );
    }
    return out;
  }

  /// Selects 2–3 specific non-NSFW category slugs for tag-similarity queries.
  static List<String> extractTopCategorySlugs(
    Map<String, dynamic> json, {
    int maxSlugs = 2,
  }) {
    final included = json['included'];
    if (included is! List) return const [];

    final candidates = <(int count, String slug)>[];
    final seen = <String>{};
    for (final raw in included) {
      if (raw is! Map) continue;
      if ((raw['type'] ?? '').toString().toLowerCase() != 'categories') {
        continue;
      }
      final attrs = raw['attributes'];
      if (attrs is! Map) continue;
      if (attrs['nsfw'] == true) continue;
      final slug = (attrs['slug'] ?? '').toString().trim().toLowerCase();
      if (slug.isEmpty ||
          _genericCategorySlugs.contains(slug) ||
          !seen.add(slug)) {
        continue;
      }
      final count = (attrs['totalMediaCount'] as num?)?.toInt() ?? 0;
      candidates.add((count, slug));
    }

    if (candidates.isEmpty) return const [];

    final specific = candidates.where((c) => c.$1 >= 20).toList();
    final pool = specific.isNotEmpty ? specific : candidates;
    pool.sort((a, b) {
      final byCount = a.$1.compareTo(b.$1);
      return byCount != 0 ? byCount : a.$2.compareTo(b.$2);
    });
    return [for (final c in pool.take(maxSlugs)) c.$2];
  }

  /// Pure parser for a single Kitsu JSON:API `manga` resource object.
  static KitsuMangaSummary? parseMangaResource(Map<String, dynamic> raw) {
    final id = (raw['id'] ?? '').toString().trim();
    if (id.isEmpty) return null;
    final attrs = raw['attributes'];
    if (attrs is! Map) return null;

    final titles = attrs['titles'] is Map ? attrs['titles'] as Map : const {};
    final titleEn =
        (titles['en'] ?? titles['en_us'] ?? '').toString().trim();
    final titleRomaji =
        (titles['en_jp'] ?? '').toString().trim();
    final titleJa = (titles['ja_jp'] ?? '').toString().trim();
    final canonical = (attrs['canonicalTitle'] ?? '').toString().trim();

    final abbr = <String>[];
    final rawAbbr = attrs['abbreviatedTitles'];
    if (rawAbbr is List) {
      for (final a in rawAbbr) {
        final s = a?.toString().trim() ?? '';
        if (s.isNotEmpty) abbr.add(s);
      }
    }

    String coverUrl = '';
    final poster = attrs['posterImage'];
    if (poster is Map) {
      for (final key in const ['large', 'medium', 'original', 'small']) {
        final v = poster[key]?.toString().trim() ?? '';
        if (v.isNotEmpty) {
          coverUrl = v;
          break;
        }
      }
    }

    final rawRating = double.tryParse((attrs['averageRating'] ?? '').toString());
    final averageScore100 = rawRating?.round().clamp(0, 100);

    return KitsuMangaSummary(
      kitsuId: id,
      titleEnglish: titleEn,
      titleRomaji: titleRomaji,
      titleJapanese: titleJa,
      canonicalTitle: canonical,
      abbreviatedTitles: abbr,
      coverUrl: coverUrl,
      synopsis: (attrs['synopsis'] ?? '').toString().trim(),
      status: (attrs['status'] ?? '').toString().trim(),
      subtype: (attrs['subtype'] ?? '').toString().trim(),
      averageScore100: averageScore100,
      chapterCount: (attrs['chapterCount'] as num?)?.toInt(),
    );
  }

  static bool _isNovelSubtype(String subtype) {
    final lower = subtype.trim().toLowerCase();
    return lower == 'novel' || lower == 'lightnovel';
  }

  static String? formatRelationRole(String raw) {
    final normalized =
        raw.trim().toLowerCase().replaceAll(RegExp(r'[\s-]+'), '_');
    return switch (normalized) {
      'sequel' => 'Sequel',
      'prequel' => 'Prequel',
      'side_story' => 'Side story',
      'spinoff' || 'spin_off' => 'Spin-off',
      'alternative_setting' ||
      'alternative_version' ||
      'alternative' =>
        'Alternative',
      'parent_story' => 'Parent story',
      'summary' => 'Summary',
      'full_story' || 'compilation' => 'Compilation',
      'character' => 'Character',
      'other' || 'adaptation' => 'Related',
      _ => raw.trim().isNotEmpty ? 'Related' : null,
    };
  }

  Future<Map<String, dynamic>> _getJson(Uri uri) => _enqueue(() async {
        final http.Response response;
        try {
          response = await _client.get(
            uri,
            headers: const {'Accept': 'application/vnd.api+json'},
          ).timeout(requestTimeout);
        } on TimeoutException {
          throw KitsuApiException('Kitsu request timed out');
        } on http.ClientException catch (e) {
          throw KitsuApiException('Network error contacting Kitsu: ${e.message}');
        } on IOException catch (e) {
          throw KitsuApiException('Network error contacting Kitsu: $e');
        }

        if (response.statusCode == 429) {
          final retryAfter = _retryAfterOf(response);
          _setCooldown(retryAfter);
          throw KitsuRateLimitException(
            'Rate limited by Kitsu',
            retryAfter: retryAfter,
          );
        }

        if (response.statusCode < 200 || response.statusCode >= 300) {
          throw KitsuApiException(
            'Kitsu HTTP ${response.statusCode}',
            statusCode: response.statusCode,
          );
        }

        try {
          final decoded = jsonDecode(response.body);
          if (decoded is! Map<String, dynamic>) {
            throw KitsuApiException(
              'Malformed Kitsu response',
              statusCode: response.statusCode,
            );
          }
          return decoded;
        } on FormatException {
          throw KitsuApiException(
            'Malformed Kitsu JSON',
            statusCode: response.statusCode,
          );
        }
      });

  Future<T> _enqueue<T>(Future<T> Function() execute) {
    final completer = Completer<T>();
    _queue.add(_KitsuQueueItem(execute: execute, completer: completer));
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
