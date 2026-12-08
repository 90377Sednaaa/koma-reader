import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../models/manga.dart';
import '../../models/unified_manga_metadata.dart';
import '../../tracker/anilist/anilist_api.dart';
import '../chapter_source.dart';
import '../mihon/mihon_extension_service.dart';
import '../title_normalizer.dart';
import 'manga_metadata_service.dart';

/// Category of an AniList-backed suggestion entry.
enum SuggestionKind {
  recommended,
  related,
}

/// A single suggested title (either community-recommended or a franchise
/// relation such as Sequel/Prequel/Spin-off).
class MangaSuggestion {
  const MangaSuggestion({
    required this.metadata,
    required this.kind,
    this.relationLabel,
    this.rating,
  });

  final UnifiedMangaMetadata metadata;
  final SuggestionKind kind;
  final String? relationLabel;
  final int? rating;

  int get id => metadata.id;
  String get title => metadata.displayTitle();
  String get coverUrl => metadata.coverUrl;

  /// Concise chip label (`Sequel`, `Spin-off`, `+42`, etc.).
  String? get badgeLabel {
    if (relationLabel != null && relationLabel!.isNotEmpty) {
      return relationLabel;
    }
    if (rating != null && rating! > 0) {
      return '+$rating';
    }
    return null;
  }

  /// Converts this suggestion into a [Manga] suitable for [DetailArgs].
  Manga toManga() {
    final english = metadata.titleEnglish.trim();
    final romaji = metadata.titleRomaji.trim();
    final preferred = metadata.titleUserPreferred.trim();
    final primaryTitle = romaji.isNotEmpty
        ? romaji
        : (preferred.isNotEmpty ? preferred : english);

    return Manga(
      id: metadata.id,
      title: primaryTitle,
      titleEnglish: english.isNotEmpty ? english : null,
      coverUrl: metadata.coverUrl,
      synopsis: metadata.description.isNotEmpty ? metadata.description : null,
      score: metadata.averageScore != null ? metadata.averageScore! / 10.0 : 0,
      genres: metadata.genres,
      authors: metadata.authors,
      artists: metadata.artists,
      chapters: metadata.totalChapters,
      status: metadata.status.isNotEmpty ? metadata.status : null,
    );
  }
}

/// Recommended and related titles resolved for a manga entry.
class MangaSuggestionsBundle {
  const MangaSuggestionsBundle({
    required this.anilistId,
    required this.recommended,
    required this.related,
    this.hasError = false,
  });

  const MangaSuggestionsBundle.empty({this.hasError = false})
      : anilistId = 0,
        recommended = const [],
        related = const [];

  final int anilistId;
  final List<MangaSuggestion> recommended;
  final List<MangaSuggestion> related;
  final bool hasError;

  bool get isEmpty => recommended.isEmpty && related.isEmpty;
  bool get isNotEmpty => !isEmpty;

  /// Combined list prioritizing community recommendations, followed by any
  /// additional related titles without duplicate AniList IDs.
  List<MangaSuggestion> get allMerged {
    final seen = <int>{};
    final out = <MangaSuggestion>[];
    for (final item in [...recommended, ...related]) {
      if (item.id > 0 && !seen.add(item.id)) continue;
      out.add(item);
    }
    return out;
  }
}

/// Fetches and caches Komikku-style Suggestions (AniList community
/// recommendations + related entries) for Community Extensions and sources
/// without native similar-series endpoints.
class SuggestionsService {
  SuggestionsService({
    MangaMetadataService? metadataService,
    AniListApiClient? apiClient,
    this.allowAdultProvider,
  })  : metadataServiceOverride = metadataService,
        apiOverride = apiClient;

  static SuggestionsService? _instance;
  static SuggestionsService get instance => _instance ??= SuggestionsService();

  @visibleForTesting
  static set instanceForTesting(SuggestionsService? service) {
    _instance = service;
  }

  final MangaMetadataService? metadataServiceOverride;
  final AniListApiClient? apiOverride;
  final bool Function()? allowAdultProvider;

  static const int _maxCacheEntries = 64;
  final Map<String, MangaSuggestionsBundle> _cache = {};
  final Map<String, Future<MangaSuggestionsBundle>> _inFlight = {};

  bool get _allowAdult =>
      (allowAdultProvider ?? () => MihonExtensionService.instance.showNsfw)();

  MangaMetadataService get _metadata =>
      metadataServiceOverride ?? MangaMetadataService.instance;

  AniListApiClient get _api => apiOverride ?? _metadata.apiClient;

  bool get _skipNetworkInTests =>
      Platform.environment.containsKey('FLUTTER_TEST') &&
      apiOverride == null &&
      !_metadata.hasCustomApiClient;

  void clearCache() {
    _cache.clear();
    _inFlight.clear();
  }

  /// Resolves AniList recommendations and related manga for [entry] / [title].
  Future<MangaSuggestionsBundle> loadSuggestions({
    required String title,
    int? anilistId,
    SourceEntry? entry,
    bool forceRefresh = false,
  }) async {
    if (_skipNetworkInTests) {
      return const MangaSuggestionsBundle.empty();
    }

    var resolvedId = (anilistId != null && anilistId > 0) ? anilistId : 0;
    var hadLookupError = false;
    if (resolvedId <= 0 && entry != null) {
      final cachedId =
          forceRefresh ? null : _metadata.getCachedAniListIdForEntry(entry);
      if (cachedId != null && cachedId > 0) {
        resolvedId = cachedId;
      } else {
        _metadata.cancelPrefetch();
        try {
          final id = await _metadata.resolveAniListId(
            entry,
            priority: true,
            rethrowNetworkError: true,
            forceRefresh: forceRefresh,
          );
          if (id != null && id > 0) resolvedId = id;
        } catch (_) {
          hadLookupError = true;
        }
      }
    }
    final cleanTitle = title.trim();
    final shouldFallbackTitleSearch = resolvedId <= 0 &&
        cleanTitle.isNotEmpty &&
        (entry == null ||
            normalizeTitleForMatch(cleanTitle) !=
                normalizeTitleForMatch(entry.title));
    if (shouldFallbackTitleSearch) {
      final synthetic = SourceEntry(
        sourceId: entry?.sourceId ?? 'al',
        key: entry?.key ?? cleanTitle,
        title: cleanTitle,
        coverUrl: entry?.coverUrl ?? '',
      );
      _metadata.cancelPrefetch();
      try {
        final id = await _metadata.resolveAniListId(
          synthetic,
          priority: true,
          rethrowNetworkError: true,
          forceRefresh: forceRefresh,
        );
        if (id != null && id > 0) resolvedId = id;
      } catch (_) {
        hadLookupError = true;
      }
    }

    if (resolvedId <= 0) {
      return MangaSuggestionsBundle.empty(hasError: hadLookupError);
    }

    final allowAdult = _allowAdult;
    final cacheKey = '$resolvedId:${allowAdult ? 1 : 0}';

    if (!forceRefresh) {
      final cachedBundle = _cache[cacheKey];
      if (cachedBundle != null && !cachedBundle.hasError) {
        return cachedBundle;
      }
    }

    final pending = _inFlight[cacheKey];
    if (pending != null) return pending;

    _metadata.cancelPrefetch();
    final future = _fetchAndCache(
      resolvedId,
      cacheKey: cacheKey,
      allowAdult: allowAdult,
    );
    _inFlight[cacheKey] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlight[cacheKey], future)) {
        unawaited(_inFlight.remove(cacheKey));
      }
    }
  }

  Future<MangaSuggestionsBundle> _fetchAndCache(
    int mediaId, {
    required String cacheKey,
    required bool allowAdult,
  }) async {
    try {
      final raw = await _api.fetchMediaSuggestionsRaw(
        id: mediaId,
        priority: true,
      );
      if (raw == null) {
        return const MangaSuggestionsBundle.empty();
      }
      final bundle = parseMediaSuggestions(
        mediaId,
        raw,
        allowAdult: allowAdult,
      );
      if (!bundle.hasError) {
        _remember(cacheKey, bundle);
      }
      return bundle;
    } catch (_) {
      return const MangaSuggestionsBundle.empty(hasError: true);
    }
  }

  void _remember(String cacheKey, MangaSuggestionsBundle bundle) {
    _cache.remove(cacheKey);
    _cache[cacheKey] = bundle;
    while (_cache.length > _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  /// Pure parser transforming AniList `Media` JSON (`relations` +
  /// `recommendations`) into a [MangaSuggestionsBundle].
  static MangaSuggestionsBundle parseMediaSuggestions(
    int mediaId,
    Map<String, dynamic> mediaJson, {
    bool allowAdult = false,
  }) {
    final recommended = <MangaSuggestion>[];
    final seenRec = <int>{mediaId};
    final recObj = mediaJson['recommendations'];
    if (recObj is Map<String, dynamic>) {
      final nodes = recObj['nodes'] as List<dynamic>? ?? const [];
      for (final node in nodes) {
        if (node is! Map<String, dynamic>) continue;
        final rating = (node['rating'] as num?)?.toInt();
        if (rating != null && rating < 0) continue;
        final media = node['mediaRecommendation'];
        if (media is! Map<String, dynamic>) continue;
        if (!_isReadableMangaNode(media, allowAdult: allowAdult)) continue;
        final meta = UnifiedMangaMetadata.fromAniListJson(media);
        if (meta.id <= 0 || !seenRec.add(meta.id)) continue;
        recommended.add(
          MangaSuggestion(
            metadata: meta,
            kind: SuggestionKind.recommended,
            rating: rating,
          ),
        );
      }
    }

    final relatedScored = <(int priority, int order, MangaSuggestion item)>[];
    final seenRel = <int>{mediaId};
    final relObj = mediaJson['relations'];
    if (relObj is Map<String, dynamic>) {
      final edges = relObj['edges'] as List<dynamic>? ?? const [];
      var order = 0;
      for (final edge in edges) {
        if (edge is! Map<String, dynamic>) continue;
        final media = edge['node'];
        if (media is! Map<String, dynamic>) continue;
        if (!_isReadableMangaNode(media, allowAdult: allowAdult)) continue;
        final meta = UnifiedMangaMetadata.fromAniListJson(media);
        if (meta.id <= 0 || !seenRel.add(meta.id)) continue;
        final rawType = edge['relationType']?.toString() ?? '';
        final relationLabel = formatRelationType(rawType);
        relatedScored.add((
          _relationPriority(rawType),
          order++,
          MangaSuggestion(
            metadata: meta,
            kind: SuggestionKind.related,
            relationLabel: relationLabel,
          ),
        ));
      }
    }
    relatedScored.sort((a, b) {
      final byPriority = a.$1.compareTo(b.$1);
      return byPriority != 0 ? byPriority : a.$2.compareTo(b.$2);
    });
    final related = [for (final entry in relatedScored) entry.$3];

    return MangaSuggestionsBundle(
      anilistId: mediaId,
      recommended: recommended,
      related: related,
    );
  }

  static int _relationPriority(String raw) => switch (raw.trim().toUpperCase()) {
        'SEQUEL' => 0,
        'PREQUEL' => 1,
        'PARENT' => 2,
        'SIDE_STORY' => 3,
        'SPIN_OFF' => 4,
        'ALTERNATIVE' => 5,
        'SUMMARY' => 6,
        'COMPILATION' => 7,
        'CONTAINS' => 8,
        'CHARACTER' => 9,
        'OTHER' => 10,
        _ => 11,
      };

  static bool _isReadableMangaNode(
    Map<String, dynamic> node, {
    bool allowAdult = false,
  }) {
    final type = (node['type'] ?? 'MANGA').toString().toUpperCase();
    if (type != 'MANGA') return false;
    final format = (node['format'] ?? '').toString().toUpperCase();
    if (format == 'NOVEL') return false;
    if (!allowAdult && node['isAdult'] == true) return false;
    return true;
  }

  static String? formatRelationType(String raw) {
    switch (raw.trim().toUpperCase()) {
      case 'SEQUEL':
        return 'Sequel';
      case 'PREQUEL':
        return 'Prequel';
      case 'SIDE_STORY':
        return 'Side story';
      case 'SPIN_OFF':
        return 'Spin-off';
      case 'ALTERNATIVE':
        return 'Alternative';
      case 'PARENT':
        return 'Parent story';
      case 'SUMMARY':
        return 'Summary';
      case 'COMPILATION':
        return 'Compilation';
      case 'CONTAINS':
        return 'Contains';
      case 'CHARACTER':
        return 'Character';
      case 'OTHER':
        return 'Related';
      default:
        return null;
    }
  }
}
