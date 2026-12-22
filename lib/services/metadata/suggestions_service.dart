import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../../models/manga.dart';
import '../../models/unified_manga_metadata.dart';
import '../../tracker/anilist/anilist_api.dart';
import '../../tracker/kitsu/kitsu_api_client.dart';
import '../../tracker/mal/mal_jikan_client.dart';
import '../../tracker/mangaupdates/mangaupdates_api_client.dart';
import '../../tracker/tracker_service_id.dart';
import '../chapter_source.dart';
import '../mihon/mihon_extension_service.dart';
import '../title_normalizer.dart';
import 'manga_metadata_service.dart';
import 'suggestions_preferences.dart';

/// Category of a suggestion entry.
enum SuggestionKind {
  recommended,
  related,
}

/// A single suggested title (either community/tag-recommended or a franchise
/// relation such as Sequel/Prequel/Spin-off) from one or more providers.
class MangaSuggestion {
  const MangaSuggestion({
    required this.metadata,
    required this.kind,
    this.relationLabel,
    this.rating,
    this.sources = const {TrackerServiceId.anilist},
    this.malId,
    this.kitsuId,
    this.mangaUpdatesId,
  });

  final UnifiedMangaMetadata metadata;
  final SuggestionKind kind;
  final String? relationLabel;
  final int? rating;
  final Set<TrackerServiceId> sources;
  final int? malId;
  final String? kitsuId;
  final int? mangaUpdatesId;

  /// AniList media ID (`0` for MAL-only or Kitsu-only suggestions).
  int get id => metadata.id;
  String get title => metadata.displayTitle();
  String get coverUrl => metadata.coverUrl;

  /// Canonical ordered source attribution string (e.g. `'AniList · MAL'`).
  String get sourceAttributionLabel {
    final ordered = [
      for (final p in TrackerServiceId.values)
        if (sources.contains(p)) p.shortLabel,
    ];
    return ordered.join(' · ');
  }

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
      id: metadata.id > 0
          ? metadata.id
          : (malId != null && malId! > 0 ? malId! : 0),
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

/// Recommended and related titles resolved across AniList, MyAnimeList
/// (Jikan v4), and Kitsu.
class MangaSuggestionsBundle {
  const MangaSuggestionsBundle({
    required this.anilistId,
    required this.recommended,
    required this.related,
    this.hasError = false,
    this.malId,
    this.kitsuId,
    this.mangaUpdatesId,
    this.queriedProviders = const {TrackerServiceId.anilist},
    this.failedProviders = const {},
    this.recommendedByProvider = const {},
    this.relatedByProvider = const {},
  });

  const MangaSuggestionsBundle.empty({
    this.hasError = false,
    this.queriedProviders = const {TrackerServiceId.anilist},
    this.failedProviders = const {},
  })  : anilistId = 0,
        malId = null,
        kitsuId = null,
        mangaUpdatesId = null,
        recommended = const [],
        related = const [],
        recommendedByProvider = const {},
        relatedByProvider = const {};

  final int anilistId;
  final int? malId;
  final String? kitsuId;
  final int? mangaUpdatesId;
  final List<MangaSuggestion> recommended;
  final List<MangaSuggestion> related;
  final bool hasError;
  final Set<TrackerServiceId> queriedProviders;
  final Set<TrackerServiceId> failedProviders;
  final Map<TrackerServiceId, List<MangaSuggestion>> recommendedByProvider;
  final Map<TrackerServiceId, List<MangaSuggestion>> relatedByProvider;

  bool get isEmpty => recommended.isEmpty && related.isEmpty;
  bool get isNotEmpty => !isEmpty;

  /// Recommendations for [provider], or the merged list when [provider] is null.
  List<MangaSuggestion> recommendedFor(TrackerServiceId? provider) {
    if (provider == null) return recommended;
    final direct = recommendedByProvider[provider];
    if (direct != null) return direct;
    return recommended
        .where((s) => s.sources.contains(provider))
        .toList(growable: false);
  }

  /// Related titles for [provider], or the merged list when [provider] is null.
  List<MangaSuggestion> relatedFor(TrackerServiceId? provider) {
    if (provider == null) return related;
    final direct = relatedByProvider[provider];
    if (direct != null) return direct;
    return related
        .where((s) => s.sources.contains(provider))
        .toList(growable: false);
  }

  /// True if [provider] failed (or overall bundle failed when null).
  bool hasErrorFor(TrackerServiceId? provider) {
    if (provider == null) return hasError;
    return failedProviders.contains(provider);
  }

  /// Combined list prioritizing community recommendations, followed by any
  /// additional related titles without duplicate AniList/MAL/Kitsu/title hits.
  List<MangaSuggestion> get allMerged {
    final seenAniList = <int>{};
    final seenMal = <int>{};
    final seenKitsu = <String>{};
    final seenMu = <int>{};
    final seenTitle = <String>{};
    final out = <MangaSuggestion>[];
    for (final item in [...recommended, ...related]) {
      final norm = normalizeTitleForMatch(item.title);
      final dupAniList = item.id > 0 && seenAniList.contains(item.id);
      final dupMal =
          item.malId != null && item.malId! > 0 && seenMal.contains(item.malId);
      final dupKitsu = item.kitsuId != null &&
          item.kitsuId!.isNotEmpty &&
          seenKitsu.contains(item.kitsuId);
      final dupMu = item.mangaUpdatesId != null &&
          item.mangaUpdatesId! > 0 &&
          seenMu.contains(item.mangaUpdatesId);
      final dupTitle = norm.isNotEmpty && seenTitle.contains(norm);
      if (dupAniList || dupMal || dupKitsu || dupMu || dupTitle) continue;

      if (item.id > 0) seenAniList.add(item.id);
      if (item.malId != null && item.malId! > 0) seenMal.add(item.malId!);
      if (item.kitsuId != null && item.kitsuId!.isNotEmpty) {
        seenKitsu.add(item.kitsuId!);
      }
      if (item.mangaUpdatesId != null && item.mangaUpdatesId! > 0) {
        seenMu.add(item.mangaUpdatesId!);
      }
      if (norm.isNotEmpty) seenTitle.add(norm);
      out.add(item);
    }
    return out;
  }
}

class _ProviderResult {
  const _ProviderResult({
    required this.provider,
    this.recommended = const [],
    this.related = const [],
    this.failed = false,
    this.anilistId,
    this.malId,
    this.kitsuId,
    this.mangaUpdatesId,
  });

  final TrackerServiceId provider;
  final List<MangaSuggestion> recommended;
  final List<MangaSuggestion> related;
  final bool failed;
  final int? anilistId;
  final int? malId;
  final String? kitsuId;
  final int? mangaUpdatesId;
}

/// Fetches, merges, and caches Komikku-style Suggestions across AniList,
/// MyAnimeList (Jikan v4), Kitsu, and MangaUpdates.
class SuggestionsService {
  SuggestionsService({
    MangaMetadataService? metadataService,
    AniListApiClient? apiClient,
    MalJikanClient? malClient,
    KitsuApiClient? kitsuClient,
    MangaUpdatesApiClient? mangaUpdatesClient,
    SuggestionsPreferences? preferences,
    this.allowAdultProvider,
  })  : metadataServiceOverride = metadataService,
        apiOverride = apiClient,
        malClientOverride = malClient,
        kitsuClientOverride = kitsuClient,
        mangaUpdatesClientOverride = mangaUpdatesClient,
        preferencesOverride = preferences;

  static SuggestionsService? _instance;
  static SuggestionsService get instance => _instance ??= SuggestionsService();

  @visibleForTesting
  static set instanceForTesting(SuggestionsService? service) {
    _instance = service;
  }

  final MangaMetadataService? metadataServiceOverride;
  final AniListApiClient? apiOverride;
  final MalJikanClient? malClientOverride;
  final KitsuApiClient? kitsuClientOverride;
  final MangaUpdatesApiClient? mangaUpdatesClientOverride;
  final SuggestionsPreferences? preferencesOverride;
  final bool Function()? allowAdultProvider;

  static const int _maxCacheEntries = 64;
  final Map<String, MangaSuggestionsBundle> _cache = {};
  final Map<String, Future<MangaSuggestionsBundle>> _inFlight = {};
  final Map<String, List<void Function(MangaSuggestionsBundle)>>
      _inFlightPartials = {};

  bool get _allowAdult =>
      (allowAdultProvider ?? () => MihonExtensionService.instance.showNsfw)();

  MangaMetadataService get _metadata =>
      metadataServiceOverride ?? MangaMetadataService.instance;

  AniListApiClient get _api => apiOverride ?? _metadata.apiClient;
  MalJikanClient get _malApi => malClientOverride ?? MalJikanClient.shared;
  KitsuApiClient get _kitsuApi => kitsuClientOverride ?? KitsuApiClient.shared;
  MangaUpdatesApiClient get _muApi =>
      mangaUpdatesClientOverride ?? MangaUpdatesApiClient.shared;
  SuggestionsPreferences get _prefs =>
      preferencesOverride ?? SuggestionsPreferences.instance;

  bool get _inTest => Platform.environment.containsKey('FLUTTER_TEST');

  bool get _canQueryAniList =>
      !_inTest || apiOverride != null || _metadata.hasCustomApiClient;

  bool get _canQueryMal => !_inTest || malClientOverride != null;

  bool get _canQueryKitsu => !_inTest || kitsuClientOverride != null;

  bool get _canQueryMangaUpdates =>
      !_inTest || mangaUpdatesClientOverride != null;

  bool _canQueryProvider(TrackerServiceId provider) => switch (provider) {
        TrackerServiceId.anilist => _canQueryAniList,
        TrackerServiceId.mal => _canQueryMal,
        TrackerServiceId.kitsu => _canQueryKitsu,
        TrackerServiceId.mangaupdates => _canQueryMangaUpdates,
      };

  void clearCache() {
    _cache.clear();
    _inFlight.clear();
    _inFlightPartials.clear();
  }

  /// Resolves recommendations and related manga across all enabled providers
  /// for [entry] / [title].
  ///
  /// When [onPartial] is provided, it is invoked as each provider finishes so
  /// callers can paint results progressively instead of blocking until the
  /// slowest provider responds.
  Future<MangaSuggestionsBundle> loadSuggestions({
    required String title,
    int? anilistId,
    int? malId,
    int? mangaUpdatesId,
    SourceEntry? entry,
    bool forceRefresh = false,
    void Function(MangaSuggestionsBundle partial)? onPartial,
  }) async {
    if (!_canQueryAniList &&
        !_canQueryMal &&
        !_canQueryKitsu &&
        !_canQueryMangaUpdates) {
      return const MangaSuggestionsBundle.empty();
    }
    if (preferencesOverride == null) {
      await _prefs.load();
    }

    final activeProviders = [
      for (final p in _prefs.orderedEnabledProviders)
        if (_canQueryProvider(p)) p,
    ];
    if (activeProviders.isEmpty) {
      return const MangaSuggestionsBundle.empty();
    }

    final cleanTitle = title.trim();
    final allowAdult = _allowAdult;
    final providerSig = ([for (final p in activeProviders) p.id]..sort()).join(',');
    final explicitMalId = (malId != null && malId > 0)
        ? malId
        : int.tryParse(entry?.externalIds['mal'] ?? '');
    final explicitMuId = (mangaUpdatesId != null && mangaUpdatesId > 0)
        ? mangaUpdatesId
        : int.tryParse(entry?.externalIds['mu'] ?? '');
    var resolvedAniListId = (anilistId != null && anilistId > 0) ? anilistId : 0;

    // Fast path: check cached AniList ID when AniList is active and not forcing.
    if (resolvedAniListId <= 0 &&
        activeProviders.contains(TrackerServiceId.anilist) &&
        entry != null &&
        !forceRefresh) {
      final cachedId = _metadata.getCachedAniListIdForEntry(entry);
      if (cachedId != null && cachedId > 0) {
        resolvedAniListId = cachedId;
      }
    }

    final normLookupTitle = normalizeTitleForMatch(
      cleanTitle.isNotEmpty ? cleanTitle : (entry?.title ?? ''),
    );
    final initialCacheKey = resolvedAniListId > 0
        ? '$providerSig:al:$resolvedAniListId:${allowAdult ? 1 : 0}'
        : (explicitMalId != null && explicitMalId > 0)
            ? '$providerSig:mal:$explicitMalId:${allowAdult ? 1 : 0}'
            : (explicitMuId != null && explicitMuId > 0)
                ? '$providerSig:mu:$explicitMuId:${allowAdult ? 1 : 0}'
                : '$providerSig:t:$normLookupTitle:${allowAdult ? 1 : 0}';

    if (!forceRefresh) {
      final cached = _cache[initialCacheKey];
      if (cached != null && !cached.hasError) {
        return cached;
      }
    }

    if (onPartial != null) {
      (_inFlightPartials[initialCacheKey] ??= []).add(onPartial);
    }

    final pending = _inFlight[initialCacheKey];
    if (pending != null) return pending;

    final future = _loadAcrossProviders(
      activeProviders: activeProviders,
      providerSig: providerSig,
      cacheKey: initialCacheKey,
      title: cleanTitle,
      entry: entry,
      initialAniListId: resolvedAniListId,
      initialMalId: (explicitMalId != null && explicitMalId > 0)
          ? explicitMalId
          : null,
      initialMuId:
          (explicitMuId != null && explicitMuId > 0) ? explicitMuId : null,
      allowAdult: allowAdult,
      forceRefresh: forceRefresh,
    );
    _inFlight[initialCacheKey] = future;
    try {
      return await future;
    } finally {
      if (identical(_inFlight[initialCacheKey], future)) {
        unawaited(_inFlight.remove(initialCacheKey));
        _inFlightPartials.remove(initialCacheKey);
      }
    }
  }

  Future<MangaSuggestionsBundle> _loadAcrossProviders({
    required List<TrackerServiceId> activeProviders,
    required String providerSig,
    required String cacheKey,
    required String title,
    required SourceEntry? entry,
    required int initialAniListId,
    required int? initialMalId,
    required int? initialMuId,
    required bool allowAdult,
    required bool forceRefresh,
  }) async {
    final activeSet = activeProviders.toSet();
    var resolvedAniListId = initialAniListId;
    int? resolvedMalId = initialMalId;
    String? resolvedKitsuId;
    int? resolvedMuId = initialMuId;

    final failedProviders = <TrackerServiceId>{};
    final completedProviders = <TrackerServiceId>{};
    final recByProvider = <TrackerServiceId, List<MangaSuggestion>>{};
    final relByProvider = <TrackerServiceId, List<MangaSuggestion>>{};

    void emitPartial() {
      final listeners = _inFlightPartials[cacheKey];
      if (listeners == null || listeners.isEmpty) return;
      final partialRecommended = mergeSuggestionLists(
        [
          for (final p in activeProviders)
            if (completedProviders.contains(p))
              recByProvider[p] ?? const <MangaSuggestion>[],
        ],
        kind: SuggestionKind.recommended,
      );
      final partialRelated = mergeSuggestionLists(
        [
          for (final p in activeProviders)
            if (completedProviders.contains(p))
              relByProvider[p] ?? const <MangaSuggestion>[],
        ],
        kind: SuggestionKind.related,
      );
      if (partialRecommended.isEmpty && partialRelated.isEmpty) return;
      final partialBundle = MangaSuggestionsBundle(
        anilistId: resolvedAniListId,
        malId: resolvedMalId,
        kitsuId: resolvedKitsuId,
        mangaUpdatesId: resolvedMuId,
        recommended: partialRecommended,
        related: partialRelated,
        hasError: false,
        queriedProviders: Set<TrackerServiceId>.unmodifiable(completedProviders),
        failedProviders: Set<TrackerServiceId>.unmodifiable(failedProviders),
        recommendedByProvider:
            Map<TrackerServiceId, List<MangaSuggestion>>.unmodifiable(
          Map<TrackerServiceId, List<MangaSuggestion>>.of(recByProvider),
        ),
        relatedByProvider:
            Map<TrackerServiceId, List<MangaSuggestion>>.unmodifiable(
          Map<TrackerServiceId, List<MangaSuggestion>>.of(relByProvider),
        ),
      );
      for (final cb in List.of(listeners)) {
        try {
          cb(partialBundle);
        } catch (_) {}
      }
    }

    // 1. Fetch AniList first when enabled so we can hand off exact `id` and
    //    `idMal` directly to Kitsu and MAL without extra title searches.
    if (activeSet.contains(TrackerServiceId.anilist)) {
      final alResult = await _fetchAniList(
        title: title,
        entry: entry,
        initialAniListId: resolvedAniListId,
        allowAdult: allowAdult,
        forceRefresh: forceRefresh,
      );
      completedProviders.add(TrackerServiceId.anilist);
      if (alResult.failed) {
        failedProviders.add(TrackerServiceId.anilist);
      }
      if (alResult.anilistId != null && alResult.anilistId! > 0) {
        resolvedAniListId = alResult.anilistId!;
      }
      if (resolvedMalId == null &&
          alResult.malId != null &&
          alResult.malId! > 0) {
        resolvedMalId = alResult.malId;
      }
      recByProvider[TrackerServiceId.anilist] = alResult.recommended;
      relByProvider[TrackerServiceId.anilist] = alResult.related;
      if (activeSet.length > 1) {
        emitPartial();
      }
    }

    // 2. Fetch MAL (Jikan v4), Kitsu, and MangaUpdates in parallel, emitting
    //    progressively as each provider finishes.
    final lookupTitle = title.isNotEmpty ? title : (entry?.title ?? '');
    final altTitles = <String>[
      if (entry != null && entry.title.trim().isNotEmpty) entry.title.trim(),
      ...?entry?.altTitles,
    ].where((t) => normalizeTitleForMatch(t) != normalizeTitleForMatch(lookupTitle)).toList();

    void recordSecondary(_ProviderResult res) {
      completedProviders.add(res.provider);
      if (res.failed) {
        failedProviders.add(res.provider);
      }
      if (res.malId != null && res.malId! > 0) {
        resolvedMalId ??= res.malId;
      }
      if (res.kitsuId != null && res.kitsuId!.isNotEmpty) {
        resolvedKitsuId ??= res.kitsuId;
      }
      if (res.mangaUpdatesId != null && res.mangaUpdatesId! > 0) {
        resolvedMuId ??= res.mangaUpdatesId;
      }
      recByProvider[res.provider] = res.recommended;
      relByProvider[res.provider] = res.related;
      if (completedProviders.length < activeSet.length) {
        emitPartial();
      }
    }

    final secondaryFutures = <Future<void>>[];
    if (activeSet.contains(TrackerServiceId.mal)) {
      secondaryFutures.add(
        _fetchMal(
          title: lookupTitle,
          altTitles: altTitles,
          malId: resolvedMalId,
          allowAdult: allowAdult,
        ).then(recordSecondary),
      );
    }
    if (activeSet.contains(TrackerServiceId.kitsu)) {
      secondaryFutures.add(
        _fetchKitsu(
          title: lookupTitle,
          altTitles: altTitles,
          anilistId: resolvedAniListId > 0 ? resolvedAniListId : null,
          malId: resolvedMalId,
        ).then(recordSecondary),
      );
    }
    if (activeSet.contains(TrackerServiceId.mangaupdates)) {
      secondaryFutures.add(
        _fetchMangaUpdates(
          title: lookupTitle,
          altTitles: altTitles,
          seriesId: resolvedMuId,
          allowAdult: allowAdult,
        ).then(recordSecondary),
      );
    }

    if (secondaryFutures.isNotEmpty) {
      await Future.wait(secondaryFutures);
    }

    final mergedRecommended = mergeSuggestionLists(
      [
        for (final p in activeProviders)
          recByProvider[p] ?? const <MangaSuggestion>[],
      ],
      kind: SuggestionKind.recommended,
    );
    final mergedRelated = mergeSuggestionLists(
      [
        for (final p in activeProviders)
          relByProvider[p] ?? const <MangaSuggestion>[],
      ],
      kind: SuggestionKind.related,
    );

    final hasError = failedProviders.length == activeSet.length &&
        mergedRecommended.isEmpty &&
        mergedRelated.isEmpty;

    final bundle = MangaSuggestionsBundle(
      anilistId: resolvedAniListId,
      malId: resolvedMalId,
      kitsuId: resolvedKitsuId,
      mangaUpdatesId: resolvedMuId,
      recommended: mergedRecommended,
      related: mergedRelated,
      hasError: hasError,
      queriedProviders: Set<TrackerServiceId>.unmodifiable(activeSet),
      failedProviders: Set<TrackerServiceId>.unmodifiable(failedProviders),
      recommendedByProvider: Map<TrackerServiceId, List<MangaSuggestion>>.unmodifiable(
        recByProvider,
      ),
      relatedByProvider: Map<TrackerServiceId, List<MangaSuggestion>>.unmodifiable(
        relByProvider,
      ),
    );

    if (!bundle.hasError) {
      final normTitle = normalizeTitleForMatch(lookupTitle);
      if (resolvedAniListId > 0) {
        _remember(
          '$providerSig:al:$resolvedAniListId:${allowAdult ? 1 : 0}',
          bundle,
        );
      }
      final cacheMalId = resolvedMalId;
      if (cacheMalId != null && cacheMalId > 0) {
        _remember(
          '$providerSig:mal:$cacheMalId:${allowAdult ? 1 : 0}',
          bundle,
        );
      }
      final cacheMuId = resolvedMuId;
      if (cacheMuId != null && cacheMuId > 0) {
        _remember(
          '$providerSig:mu:$cacheMuId:${allowAdult ? 1 : 0}',
          bundle,
        );
      }
      if (normTitle.isNotEmpty) {
        _remember(
          '$providerSig:t:$normTitle:${allowAdult ? 1 : 0}',
          bundle,
        );
      }
    }

    return bundle;
  }

  Future<_ProviderResult> _fetchAniList({
    required String title,
    required SourceEntry? entry,
    required int initialAniListId,
    required bool allowAdult,
    required bool forceRefresh,
  }) async {
    var resolvedId = initialAniListId;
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

    final shouldFallbackTitleSearch = resolvedId <= 0 &&
        title.isNotEmpty &&
        (entry == null ||
            normalizeTitleForMatch(title) !=
                normalizeTitleForMatch(entry.title));
    if (shouldFallbackTitleSearch) {
      final synthetic = SourceEntry(
        sourceId: entry?.sourceId ?? 'al',
        key: entry?.key ?? title,
        title: title,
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
      return _ProviderResult(
        provider: TrackerServiceId.anilist,
        failed: hadLookupError,
      );
    }

    _metadata.cancelPrefetch();
    try {
      final raw = await _api.fetchMediaSuggestionsRaw(
        id: resolvedId,
        priority: true,
      );
      if (raw == null) {
        return _ProviderResult(
          provider: TrackerServiceId.anilist,
          anilistId: resolvedId,
        );
      }
      final parsed = parseMediaSuggestions(
        resolvedId,
        raw,
        allowAdult: allowAdult,
      );
      return _ProviderResult(
        provider: TrackerServiceId.anilist,
        recommended: parsed.recommended,
        related: parsed.related,
        anilistId: resolvedId,
        malId: parsed.malId,
      );
    } catch (_) {
      return _ProviderResult(
        provider: TrackerServiceId.anilist,
        failed: true,
        anilistId: resolvedId,
      );
    }
  }

  Future<_ProviderResult> _fetchMal({
    required String title,
    required List<String> altTitles,
    required int? malId,
    required bool allowAdult,
  }) async {
    try {
      var resolvedMalId = (malId != null && malId > 0) ? malId : null;
      if (resolvedMalId == null && title.isNotEmpty) {
        resolvedMalId = await _malApi.resolveMangaId(
          title: title,
          altTitles: altTitles,
          allowAdult: allowAdult,
        );
      }
      if (resolvedMalId == null || resolvedMalId <= 0) {
        return const _ProviderResult(provider: TrackerServiceId.mal);
      }

      final data = await _malApi.fetchSuggestions(resolvedMalId);
      final recommended = [
        for (final item in data.recommended)
          MangaSuggestion(
            metadata: UnifiedMangaMetadata(
              id: 0,
              titleRomaji: item.title,
              titleEnglish: item.title,
              titleUserPreferred: item.title,
              coverUrl: item.coverUrl,
            ),
            kind: SuggestionKind.recommended,
            rating: item.votes > 0 ? item.votes : null,
            sources: const {TrackerServiceId.mal},
            malId: item.malId,
          ),
      ];
      final related = [
        for (final item in data.related)
          MangaSuggestion(
            metadata: UnifiedMangaMetadata(
              id: 0,
              titleRomaji: item.title,
              titleEnglish: item.title,
              titleUserPreferred: item.title,
              coverUrl: '',
            ),
            kind: SuggestionKind.related,
            relationLabel: item.relationLabel,
            sources: const {TrackerServiceId.mal},
            malId: item.malId,
          ),
      ];
      return _ProviderResult(
        provider: TrackerServiceId.mal,
        recommended: recommended,
        related: related,
        malId: resolvedMalId,
      );
    } catch (_) {
      return _ProviderResult(
        provider: TrackerServiceId.mal,
        failed: true,
        malId: malId,
      );
    }
  }

  Future<_ProviderResult> _fetchKitsu({
    required String title,
    required List<String> altTitles,
    required int? anilistId,
    required int? malId,
  }) async {
    try {
      final kitsuId = await _kitsuApi.resolveMangaId(
        anilistId: anilistId,
        malId: malId,
        title: title,
        altTitles: altTitles,
      );
      if (kitsuId == null || kitsuId.isEmpty) {
        return const _ProviderResult(provider: TrackerServiceId.kitsu);
      }

      final data = await _kitsuApi.fetchSuggestions(kitsuId);
      final recommended = [
        for (final item in data.recommended)
          MangaSuggestion(
            metadata: item.toMetadata(),
            kind: SuggestionKind.recommended,
            sources: const {TrackerServiceId.kitsu},
            kitsuId: item.kitsuId,
          ),
      ];
      final related = [
        for (final item in data.related)
          MangaSuggestion(
            metadata: item.manga.toMetadata(),
            kind: SuggestionKind.related,
            relationLabel: item.relationLabel,
            sources: const {TrackerServiceId.kitsu},
            kitsuId: item.manga.kitsuId,
          ),
      ];
      return _ProviderResult(
        provider: TrackerServiceId.kitsu,
        recommended: recommended,
        related: related,
        kitsuId: kitsuId,
      );
    } catch (_) {
      return const _ProviderResult(
        provider: TrackerServiceId.kitsu,
        failed: true,
      );
    }
  }

  Future<_ProviderResult> _fetchMangaUpdates({
    required String title,
    required List<String> altTitles,
    required int? seriesId,
    required bool allowAdult,
  }) async {
    try {
      var resolvedSeriesId =
          (seriesId != null && seriesId > 0) ? seriesId : null;
      if (resolvedSeriesId == null && title.isNotEmpty) {
        resolvedSeriesId = await _muApi.resolveSeriesId(
          title: title,
          altTitles: altTitles,
          allowAdult: allowAdult,
        );
      }
      if (resolvedSeriesId == null || resolvedSeriesId <= 0) {
        return const _ProviderResult(provider: TrackerServiceId.mangaupdates);
      }

      final data = await _muApi.fetchSuggestions(resolvedSeriesId);
      final recommended = [
        for (final item in data.recommended)
          MangaSuggestion(
            metadata: UnifiedMangaMetadata(
              id: 0,
              titleRomaji: item.title,
              titleEnglish: item.title,
              titleUserPreferred: item.title,
              coverUrl: item.coverUrl,
            ),
            kind: SuggestionKind.recommended,
            rating: item.weight > 0 ? item.weight : null,
            sources: const {TrackerServiceId.mangaupdates},
            mangaUpdatesId: item.seriesId,
          ),
      ];
      final related = [
        for (final item in data.related)
          MangaSuggestion(
            metadata: UnifiedMangaMetadata(
              id: 0,
              titleRomaji: item.title,
              titleEnglish: item.title,
              titleUserPreferred: item.title,
              coverUrl: '',
            ),
            kind: SuggestionKind.related,
            relationLabel: item.relationLabel,
            sources: const {TrackerServiceId.mangaupdates},
            mangaUpdatesId: item.seriesId,
          ),
      ];
      return _ProviderResult(
        provider: TrackerServiceId.mangaupdates,
        recommended: recommended,
        related: related,
        mangaUpdatesId: resolvedSeriesId,
      );
    } catch (_) {
      return _ProviderResult(
        provider: TrackerServiceId.mangaupdates,
        failed: true,
        mangaUpdatesId: seriesId,
      );
    }
  }

  void _remember(String cacheKey, MangaSuggestionsBundle bundle) {
    _cache.remove(cacheKey);
    _cache[cacheKey] = bundle;
    while (_cache.length > _maxCacheEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  /// Pure merger deduplicating suggestions across AniList, MAL, and Kitsu by
  /// AniList ID, MAL ID, or normalized title/synonyms.
  ///
  /// For [SuggestionKind.recommended], items recommended by multiple providers
  /// bubble to the top, followed by best rank across providers, then rating.
  /// For [SuggestionKind.related], items sort by narrative relation priority,
  /// then consensus count, then original order.
  static List<MangaSuggestion> mergeSuggestionLists(
    List<List<MangaSuggestion>> providerLists, {
    required SuggestionKind kind,
  }) {
    final groups = <_MergedGroup>[];
    final byAniListId = <int, _MergedGroup>{};
    final byMalId = <int, _MergedGroup>{};
    final byMuId = <int, _MergedGroup>{};
    final byTitle = <String, _MergedGroup>{};

    void indexGroup(_MergedGroup group, MangaSuggestion item) {
      if (item.id > 0) byAniListId[item.id] = group;
      if (item.malId != null && item.malId! > 0) byMalId[item.malId!] = group;
      if (item.mangaUpdatesId != null && item.mangaUpdatesId! > 0) {
        byMuId[item.mangaUpdatesId!] = group;
      }
      for (final norm in _normalizedTitlesOf(item)) {
        byTitle.putIfAbsent(norm, () => group);
      }
    }

    var sequence = 0;
    for (final list in providerLists) {
      for (var rank = 0; rank < list.length; rank++) {
        final item = list[rank];
        final norms = _normalizedTitlesOf(item);
        _MergedGroup? match;
        if (item.id > 0) match = byAniListId[item.id];
        if (match == null && item.malId != null && item.malId! > 0) {
          match = byMalId[item.malId!];
        }
        if (match == null &&
            item.mangaUpdatesId != null &&
            item.mangaUpdatesId! > 0) {
          match = byMuId[item.mangaUpdatesId!];
        }
        if (match == null) {
          for (final norm in norms) {
            final hit = byTitle[norm];
            if (hit != null) {
              match = hit;
              break;
            }
          }
        }

        if (match == null) {
          final group = _MergedGroup(
            suggestion: item,
            bestRank: rank,
            firstSeen: sequence++,
          );
          groups.add(group);
          indexGroup(group, item);
        } else {
          match.merge(item, rank: rank);
          indexGroup(match, match.suggestion);
        }
      }
    }

    if (kind == SuggestionKind.recommended) {
      groups.sort((a, b) {
        final byConsensus =
            b.suggestion.sources.length.compareTo(a.suggestion.sources.length);
        if (byConsensus != 0) return byConsensus;
        final byRank = a.bestRank.compareTo(b.bestRank);
        if (byRank != 0) return byRank;
        final byRating = (b.suggestion.rating ?? 0).compareTo(
          a.suggestion.rating ?? 0,
        );
        if (byRating != 0) return byRating;
        return a.firstSeen.compareTo(b.firstSeen);
      });
    } else {
      groups.sort((a, b) {
        final byPriority = _relationPriority(
          a.suggestion.relationLabel ?? '',
        ).compareTo(_relationPriority(b.suggestion.relationLabel ?? ''));
        if (byPriority != 0) return byPriority;
        final byConsensus =
            b.suggestion.sources.length.compareTo(a.suggestion.sources.length);
        if (byConsensus != 0) return byConsensus;
        return a.firstSeen.compareTo(b.firstSeen);
      });
    }

    return [for (final g in groups) g.suggestion];
  }

  static List<String> _normalizedTitlesOf(MangaSuggestion item) {
    final out = <String>[];
    final seen = <String>{};
    for (final raw in [
      item.title,
      item.metadata.titleEnglish,
      item.metadata.titleRomaji,
      item.metadata.titleUserPreferred,
      ...item.metadata.synonyms,
    ]) {
      final norm = normalizeTitleForMatch(raw);
      if (norm.isNotEmpty && seen.add(norm)) {
        out.add(norm);
      }
    }
    return out;
  }

  /// Pure parser transforming AniList `Media` JSON (`relations` +
  /// `recommendations`) into a [MangaSuggestionsBundle].
  static MangaSuggestionsBundle parseMediaSuggestions(
    int mediaId,
    Map<String, dynamic> mediaJson, {
    bool allowAdult = false,
  }) {
    final rootMalId = (mediaJson['idMal'] as num?)?.toInt();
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
        final itemMalId = (media['idMal'] as num?)?.toInt();
        recommended.add(
          MangaSuggestion(
            metadata: meta,
            kind: SuggestionKind.recommended,
            rating: rating,
            sources: const {TrackerServiceId.anilist},
            malId: (itemMalId != null && itemMalId > 0) ? itemMalId : null,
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
        final itemMalId = (media['idMal'] as num?)?.toInt();
        relatedScored.add((
          _relationPriority(rawType),
          order++,
          MangaSuggestion(
            metadata: meta,
            kind: SuggestionKind.related,
            relationLabel: relationLabel,
            sources: const {TrackerServiceId.anilist},
            malId: (itemMalId != null && itemMalId > 0) ? itemMalId : null,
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
      malId: (rootMalId != null && rootMalId > 0) ? rootMalId : null,
      recommended: recommended,
      related: related,
      queriedProviders: const {TrackerServiceId.anilist},
      recommendedByProvider: {TrackerServiceId.anilist: recommended},
      relatedByProvider: {TrackerServiceId.anilist: related},
    );
  }

  static int _relationPriority(String raw) {
    final normalized =
        raw.trim().toUpperCase().replaceAll(RegExp(r'[\s-]+'), '_');
    return switch (normalized) {
      'SEQUEL' => 0,
      'PREQUEL' => 1,
      'PARENT' || 'PARENT_STORY' => 2,
      'SIDE_STORY' => 3,
      'SPIN_OFF' || 'SPINOFF' => 4,
      'ALTERNATIVE' => 5,
      'SUMMARY' => 6,
      'COMPILATION' => 7,
      'CONTAINS' => 8,
      'CHARACTER' => 9,
      'OTHER' || 'RELATED' => 10,
      _ => 11,
    };
  }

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

class _MergedGroup {
  _MergedGroup({
    required this.suggestion,
    required this.bestRank,
    required this.firstSeen,
  });

  MangaSuggestion suggestion;
  int bestRank;
  final int firstSeen;

  void merge(MangaSuggestion other, {required int rank}) {
    if (rank < bestRank) bestRank = rank;
    final existingMeta = suggestion.metadata;
    final incomingMeta = other.metadata;

    final UnifiedMangaMetadata baseMeta;
    final UnifiedMangaMetadata extraMeta;
    if (existingMeta.id > 0 && incomingMeta.id <= 0) {
      baseMeta = existingMeta;
      extraMeta = incomingMeta;
    } else if (incomingMeta.id > 0 && existingMeta.id <= 0) {
      baseMeta = incomingMeta;
      extraMeta = existingMeta;
    } else {
      final existingScore = _metadataRichness(existingMeta);
      final incomingScore = _metadataRichness(incomingMeta);
      if (incomingScore > existingScore) {
        baseMeta = incomingMeta;
        extraMeta = existingMeta;
      } else {
        baseMeta = existingMeta;
        extraMeta = incomingMeta;
      }
    }

    final mergedSynonyms = <String>[
      ...baseMeta.synonyms,
      for (final s in [
        extraMeta.titleEnglish,
        extraMeta.titleRomaji,
        extraMeta.titleUserPreferred,
        ...extraMeta.synonyms,
      ])
        if (s.trim().isNotEmpty &&
            !baseMeta.synonyms.contains(s.trim()) &&
            s.trim() != baseMeta.titleEnglish &&
            s.trim() != baseMeta.titleRomaji &&
            s.trim() != baseMeta.titleUserPreferred)
          s.trim(),
    ];

    final mergedMeta = UnifiedMangaMetadata(
      id: baseMeta.id,
      titleEnglish: baseMeta.titleEnglish.isNotEmpty
          ? baseMeta.titleEnglish
          : extraMeta.titleEnglish,
      titleRomaji: baseMeta.titleRomaji.isNotEmpty
          ? baseMeta.titleRomaji
          : extraMeta.titleRomaji,
      titleNative: baseMeta.titleNative.isNotEmpty
          ? baseMeta.titleNative
          : extraMeta.titleNative,
      titleUserPreferred: baseMeta.titleUserPreferred.isNotEmpty
          ? baseMeta.titleUserPreferred
          : extraMeta.titleUserPreferred,
      coverUrl: baseMeta.coverUrl.isNotEmpty
          ? baseMeta.coverUrl
          : extraMeta.coverUrl,
      bannerUrl: baseMeta.bannerUrl ?? extraMeta.bannerUrl,
      description: baseMeta.description.isNotEmpty
          ? baseMeta.description
          : extraMeta.description,
      genres: baseMeta.genres.isNotEmpty ? baseMeta.genres : extraMeta.genres,
      authors:
          baseMeta.authors.isNotEmpty ? baseMeta.authors : extraMeta.authors,
      artists:
          baseMeta.artists.isNotEmpty ? baseMeta.artists : extraMeta.artists,
      status: baseMeta.status.isNotEmpty ? baseMeta.status : extraMeta.status,
      format: baseMeta.format.isNotEmpty ? baseMeta.format : extraMeta.format,
      averageScore: baseMeta.averageScore ?? extraMeta.averageScore,
      totalChapters: baseMeta.totalChapters ?? extraMeta.totalChapters,
      synonyms: mergedSynonyms,
    );

    final int? mergedRating;
    if (suggestion.rating == null) {
      mergedRating = other.rating;
    } else if (other.rating == null) {
      mergedRating = suggestion.rating;
    } else {
      mergedRating =
          other.rating! > suggestion.rating! ? other.rating : suggestion.rating;
    }

    final mergedRelation = (suggestion.relationLabel != null &&
            suggestion.relationLabel!.isNotEmpty)
        ? suggestion.relationLabel
        : other.relationLabel;

    suggestion = MangaSuggestion(
      metadata: mergedMeta,
      kind: suggestion.kind,
      relationLabel: mergedRelation,
      rating: mergedRating,
      sources: {...suggestion.sources, ...other.sources},
      malId: suggestion.malId ?? other.malId,
      kitsuId: suggestion.kitsuId ?? other.kitsuId,
      mangaUpdatesId: suggestion.mangaUpdatesId ?? other.mangaUpdatesId,
    );
  }

  static int _metadataRichness(UnifiedMangaMetadata meta) {
    var score = 0;
    if (meta.id > 0) score += 10;
    if (meta.coverUrl.isNotEmpty) score += 4;
    if (meta.description.isNotEmpty) score += 2;
    if (meta.genres.isNotEmpty) score += 1;
    if (meta.averageScore != null) score += 1;
    return score;
  }
}
