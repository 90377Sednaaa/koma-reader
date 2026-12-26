import 'dart:async';

import '../models/bookmark.dart';
import '../models/chapter.dart';
import '../tracker/anilist/anilist_api.dart';
import '../tracker/matching/match_engine.dart';
import '../tracker/matching/title_matcher.dart';
import 'chapter_source.dart';
import 'metadata/manga_metadata_service.dart';

class MigrationCandidate {
  const MigrationCandidate({
    required this.entry,
    required this.tier,
    required this.score,
    this.matchedTitle,
  });

  final SourceEntry entry;
  final MatchTier tier;
  final double score;
  final String? matchedTitle;
}

class MigrationSearchResult {
  const MigrationSearchResult({
    required this.candidates,
    this.error,
  });

  final List<MigrationCandidate> candidates;
  final String? error;
}

String _toTitleCase(String text) {
  if (text.isEmpty) return text;
  return text.split(' ').map((word) {
    if (word.isEmpty) return word;
    return '${word[0].toUpperCase()}${word.substring(1).toLowerCase()}';
  }).join(' ');
}

List<String> _subtitleStrippedVariants(String title) {
  final folded = foldTypographicPunctuation(title).trim();
  if (folded.isEmpty) return const [];
  final out = <String>[];
  for (final sep in const [': ', ' - ', ' — ', ' / ', ' (', ' [']) {
    final idx = folded.indexOf(sep);
    if (idx >= 2) {
      final prefix = folded.substring(0, idx).trim();
      if (prefix.isNotEmpty && prefix.length < folded.length) {
        out.add(prefix);
      }
    }
  }
  return out;
}

List<String> _progressivePrefixes(String title) {
  final folded = foldTypographicPunctuation(title).trim();
  final tokens = folded
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty)
      .toList(growable: false);
  final out = <String>[];
  if (tokens.length >= 4) out.add(tokens.take(3).join(' '));
  if (tokens.length >= 3) out.add(tokens.take(2).join(' '));
  return out;
}

List<String> buildSearchQueries(
  SourceEntry origin, {
  String? romajiFallback,
  List<String>? extraAltTitles,
}) {
  final queries = <String>[];
  final seenLower = <String>{};
  void add(String? q) {
    if (q == null) return;
    final trimmed = foldTypographicPunctuation(q).trim();
    if (trimmed.isEmpty) return;
    if (seenLower.add(trimmed.toLowerCase())) {
      queries.add(trimmed);
    }
  }

  final cleanedPrimary = _stripEditionSuffix(origin.title);
  if (cleanedPrimary.isNotEmpty &&
      cleanedPrimary.toLowerCase() !=
          foldTypographicPunctuation(origin.title).trim().toLowerCase()) {
    add(cleanedPrimary);
  }
  add(origin.title);
  for (final stripped in _subtitleStrippedVariants(origin.title)) {
    add(stripped);
  }
  if (romajiFallback != null) {
    add(romajiFallback);
    for (final stripped in _subtitleStrippedVariants(romajiFallback)) {
      add(stripped);
    }
  }
  for (final alt in origin.altTitles) {
    add(alt);
    for (final stripped in _subtitleStrippedVariants(alt)) {
      add(stripped);
    }
  }
  if (extraAltTitles != null) {
    for (final alt in extraAltTitles) {
      add(alt);
    }
  }
  for (final prefix in _progressivePrefixes(origin.title)) {
    add(prefix);
  }
  // A source can spell the leading word differently from the tracker
  // ("Deliheal ..." vs "Deriheru ..."), so the full query and first token
  // both miss. Retry once per title with the leading token dropped.
  for (final shortened in shortenedSearchQueries(origin.title)) {
    add(shortened);
  }
  if (romajiFallback != null) {
    for (final prefix in _progressivePrefixes(romajiFallback)) {
      add(prefix);
    }
    for (final shortened in shortenedSearchQueries(romajiFallback)) {
      add(shortened);
    }
  }
  final token = shortSearchQuery(origin.title);
  if (token != null && token.isNotEmpty) {
    add(token);
  }
  if (romajiFallback != null) {
    final romajiToken = shortSearchQuery(romajiFallback);
    if (romajiToken != null && romajiToken.isNotEmpty) {
      add(romajiToken);
    }
  }
  return queries;
}

int _tierRank(MatchTier tier) => switch (tier) {
      MatchTier.idLink => 3,
      MatchTier.exactTitle => 2,
      MatchTier.fuzzy => 1,
      MatchTier.none => 0,
    };

Future<List<MigrationCandidate>> findCandidates({
  required SourceEntry origin,
  required ChapterSource targetSource,
  String? manualQuery,
  String? romajiFallback,
  List<String>? extraAltTitles,
}) async {
  final result = await findCandidatesWithStatus(
    origin: origin,
    targetSource: targetSource,
    manualQuery: manualQuery,
    romajiFallback: romajiFallback,
    extraAltTitles: extraAltTitles,
  );
  return result.candidates;
}

final RegExp _migrationEditionSuffixRe = RegExp(
  r'\s*[\(\[](?:official|colored|colour|digital|color|webtoon|manga|manhwa|manhua|full\s*color|hq|raw|uncensored)[^\)\]]*[\)\]]',
  caseSensitive: false,
);

String _stripEditionSuffix(String title) => title
    .replaceAll(_migrationEditionSuffixRe, ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

List<MigrationCandidate> _rankMigrationCandidates({
  required List<SourceEntry> entries,
  required TitleCluster originCluster,
  required String? alId,
}) {
  final results = <MigrationCandidate>[];
  for (final candidate in entries) {
    if (alId != null &&
        alId.isNotEmpty &&
        candidate.externalIds['al'] == alId) {
      results.add(MigrationCandidate(
        entry: candidate,
        tier: MatchTier.idLink,
        score: 1.0,
      ));
      continue;
    }

    final candidateCluster = TitleCluster([
      candidate.title,
      _stripEditionSuffix(candidate.title),
      for (final alt in candidate.altTitles) ...[alt, _stripEditionSuffix(alt)],
    ]);

    if (originCluster.normalizedMatches(candidateCluster)) {
      results.add(MigrationCandidate(
        entry: candidate,
        tier: MatchTier.exactTitle,
        score: 1.0,
      ));
      continue;
    }

    final score = originCluster.fuzzyScoreAgainst(candidateCluster);
    if (score >= 0.65) {
      results.add(MigrationCandidate(
        entry: candidate,
        tier: MatchTier.fuzzy,
        score: score,
      ));
    } else {
      results.add(MigrationCandidate(
        entry: candidate,
        tier: MatchTier.none,
        score: score,
      ));
    }
  }

  results.sort((a, b) {
    final rankCmp = _tierRank(b.tier).compareTo(_tierRank(a.tier));
    if (rankCmp != 0) return rankCmp;
    return b.score.compareTo(a.score);
  });
  return results;
}

Future<MigrationSearchResult> findCandidatesWithStatus({
  required SourceEntry origin,
  required ChapterSource targetSource,
  String? manualQuery,
  String? romajiFallback,
  List<String>? extraAltTitles,
  void Function(List<MigrationCandidate> partial)? onPartialResults,
}) async {
  String? resolvedRomaji = romajiFallback;
  final resolvedAlts = extraAltTitles?.toList() ?? <String>[];
  final isManual = manualQuery != null &&
      manualQuery.trim().isNotEmpty &&
      manualQuery.trim().toLowerCase() != origin.title.trim().toLowerCase();

  // Check instant local metadata cache (0ms) before querying the source;
  // never stall Query #1 on a network AniList lookup.
  var hasCachedMeta = false;
  if (!isManual && resolvedRomaji == null && origin.altTitles.isEmpty) {
    final cachedMeta =
        MangaMetadataService.instance.getCached(origin.sourceId, origin.key);
    if (cachedMeta != null && cachedMeta.id > 0) {
      hasCachedMeta = true;
      if (cachedMeta.titleRomaji.isNotEmpty &&
          cachedMeta.titleRomaji.toLowerCase() != origin.title.toLowerCase()) {
        resolvedRomaji = cachedMeta.titleRomaji;
      }
      for (final t in [
        cachedMeta.titleEnglish,
        cachedMeta.titleRomaji,
        cachedMeta.titleNative,
        ...cachedMeta.synonyms,
      ]) {
        if (t.isNotEmpty &&
            t.toLowerCase() != origin.title.toLowerCase() &&
            !resolvedAlts.contains(t)) {
          resolvedAlts.add(t);
        }
      }
    }
  }

  final alId = origin.externalIds['al'];
  final seenKeys = <String>{};
  final candidateEntries = <SourceEntry>[];
  final triedQueries = <String>{};
  String? lastSourceError;

  TitleCluster buildOriginCluster() {
    final romaji = resolvedRomaji;
    return TitleCluster([
      origin.title,
      _stripEditionSuffix(origin.title),
      if (romaji != null) ...[
        romaji,
        _stripEditionSuffix(romaji),
      ],
      for (final alt in origin.altTitles) ...[alt, _stripEditionSuffix(alt)],
      for (final alt in resolvedAlts) ...[alt, _stripEditionSuffix(alt)],
    ]);
  }

  var originCluster = buildOriginCluster();

  bool hasStrongMatch(List<MigrationCandidate> ranked) {
    if (ranked.isEmpty) return false;
    final top = ranked.first;
    return top.tier == MatchTier.idLink ||
        top.tier == MatchTier.exactTitle ||
        (top.tier == MatchTier.fuzzy && top.score >= 0.80);
  }

  Future<List<SourceEntry>> runSearch(String q) async {
    var page = await targetSource.searchPage(q, page: 1);
    final err = targetSource.lastError;
    if (page.entries.isEmpty && err != null && err.trim().isNotEmpty) {
      lastSourceError = err;
    }
    // Only retry TitleCase when the query was uniform case and returned empty
    // with no source error — avoids redundant 2x round-trips on normal titles.
    if (page.entries.isEmpty &&
        (err == null || err.trim().isEmpty) &&
        q.trim().isNotEmpty) {
      final trimmed = q.trim();
      final isUniformCase =
          trimmed == trimmed.toLowerCase() || trimmed == trimmed.toUpperCase();
      if (isUniformCase) {
        final titleCase = _toTitleCase(trimmed);
        if (titleCase != trimmed) {
          final retry = await targetSource.searchPage(titleCase, page: 1);
          final retryErr = targetSource.lastError;
          if (retry.entries.isNotEmpty) {
            page = retry;
            lastSourceError = null;
          } else if (retryErr != null && retryErr.trim().isNotEmpty) {
            lastSourceError = retryErr;
          }
        }
      }
    } else if (page.entries.isNotEmpty) {
      lastSourceError = null;
    }
    return page.entries;
  }

  Future<List<MigrationCandidate>> runQueryBatch(
    Iterable<String> batch, {
    required int maxCount,
  }) async {
    var ran = 0;
    var ranked = const <MigrationCandidate>[];
    for (final q in batch) {
      if (ran >= maxCount) break;
      final normKey = q.trim().toLowerCase();
      if (normKey.isEmpty || !triedQueries.add(normKey)) continue;
      ran++;
      try {
        final hits = await runSearch(q);
        var addedAny = false;
        for (final hit in hits) {
          if (hit.key.isNotEmpty && seenKeys.add(hit.key)) {
            candidateEntries.add(hit);
            addedAny = true;
          }
        }
        if (addedAny) {
          ranked = _rankMigrationCandidates(
            entries: candidateEntries,
            originCluster: originCluster,
            alId: alId,
          );
          onPartialResults?.call(ranked);
          if (!isManual && hasStrongMatch(ranked)) {
            return ranked;
          }
        }
      } catch (e) {
        lastSourceError ??= e.toString().replaceFirst('Exception: ', '');
      }
    }
    return ranked.isNotEmpty
        ? ranked
        : _rankMigrationCandidates(
            entries: candidateEntries,
            originCluster: originCluster,
            alId: alId,
          );
  }

  // Phase 1: Immediately query the target source with the primary title +
  // local fallbacks (up to 4 queries, stopping immediately on a strong match).
  final initialQueries = isManual
      ? [manualQuery.trim()]
      : buildSearchQueries(
          origin,
          romajiFallback: resolvedRomaji,
          extraAltTitles: resolvedAlts,
        );

  var ranked = await runQueryBatch(
    initialQueries,
    maxCount: isManual ? 1 : 4,
  );

  // Phase 2 (lazy): Only consult AniList for alternate Romaji/English titles
  // when Phase 1 found no strong match AND no local metadata was cached.
  if (!isManual &&
      !hasStrongMatch(ranked) &&
      !hasCachedMeta &&
      resolvedRomaji == null &&
      origin.altTitles.isEmpty) {
    try {
      final mediaList = await AniListApiClient.shared
          .searchMedia(query: foldTypographicPunctuation(origin.title))
          .timeout(const Duration(milliseconds: 1500));
      if (mediaList.isNotEmpty) {
        final media = mediaList.first;
        if (media.titleRomaji.isNotEmpty &&
            media.titleRomaji.toLowerCase() != origin.title.toLowerCase()) {
          resolvedRomaji = media.titleRomaji;
        }
        for (final t in media.searchableTitles) {
          if (t.toLowerCase() != origin.title.toLowerCase() &&
              !resolvedAlts.contains(t)) {
            resolvedAlts.add(t);
          }
        }
        originCluster = buildOriginCluster();
        if (resolvedRomaji != null || resolvedAlts.isNotEmpty) {
          final altQueries = buildSearchQueries(
            origin,
            romajiFallback: resolvedRomaji,
            extraAltTitles: resolvedAlts,
          );
          ranked = await runQueryBatch(altQueries, maxCount: 2);
        }
      }
    } catch (_) {}
  }

  if (candidateEntries.isEmpty &&
      lastSourceError != null &&
      lastSourceError!.trim().isNotEmpty) {
    return MigrationSearchResult(candidates: const [], error: lastSourceError);
  }

  return MigrationSearchResult(candidates: ranked);
}

class ChapterMigrationResult {
  const ChapterMigrationResult({
    required this.completedChapterIds,
    required this.matchedCompletedCount,
    required this.totalSourceCompletedCount,
    required this.newLastChapter,
    required this.newLastIndex,
    required this.newPinnedChapter,
    required this.newPinnedIndex,
    required this.page,
    required this.totalPages,
  });

  final List<String> completedChapterIds;
  final int matchedCompletedCount;
  final int totalSourceCompletedCount;
  final Chapter? newLastChapter;
  final int newLastIndex;
  final Chapter? newPinnedChapter;
  final int newPinnedIndex;
  final int page;
  final int totalPages;
}

/// User-configurable options controlling what transfers during migration.
class MigrationFlags {
  const MigrationFlags({
    this.chapters = true,
    this.fillReadUpToMax = true,
    this.categories = true,
    this.trackers = true,
    this.customCover = false,
    this.deleteOriginal = true,
  });

  final bool chapters;
  final bool fillReadUpToMax;
  final bool categories;
  final bool trackers;
  final bool customCover;
  final bool deleteOriginal;

  MigrationFlags copyWith({
    bool? chapters,
    bool? fillReadUpToMax,
    bool? categories,
    bool? trackers,
    bool? customCover,
    bool? deleteOriginal,
  }) =>
      MigrationFlags(
        chapters: chapters ?? this.chapters,
        fillReadUpToMax: fillReadUpToMax ?? this.fillReadUpToMax,
        categories: categories ?? this.categories,
        trackers: trackers ?? this.trackers,
        customCover: customCover ?? this.customCover,
        deleteOriginal: deleteOriginal ?? this.deleteOriginal,
      );

  Map<String, dynamic> toJson() => {
        'chapters': chapters,
        'fillReadUpToMax': fillReadUpToMax,
        'categories': categories,
        'trackers': trackers,
        'customCover': customCover,
        'deleteOriginal': deleteOriginal,
      };

  static MigrationFlags fromJson(Map<String, dynamic> json) => MigrationFlags(
        chapters: json['chapters'] as bool? ?? true,
        fillReadUpToMax: json['fillReadUpToMax'] as bool? ?? true,
        categories: json['categories'] as bool? ?? true,
        trackers: json['trackers'] as bool? ?? true,
        customCover: json['customCover'] as bool? ?? false,
        deleteOriginal: json['deleteOriginal'] as bool? ?? true,
      );
}

ChapterMigrationResult remapProgress({
  required List<Chapter> sourceChapters,
  required List<Chapter> targetChapters,
  required Bookmark originBookmark,
  bool fillReadUpToMax = false,
}) {
  final sourceNumberById = <String, double>{
    for (final c in sourceChapters) c.id: c.number,
  };

  final completedNumbers = <double>{
    for (final id in originBookmark.completedChapterIds)
      if (sourceNumberById.containsKey(id)) sourceNumberById[id]!,
  };

  final lastReadNumber = sourceNumberById[originBookmark.lastChapterId];
  final pinnedNumber = sourceNumberById[originBookmark.pinnedChapterId];

  double? maxChapterRead = lastReadNumber;
  for (final n in completedNumbers) {
    if (n >= 0 && (maxChapterRead == null || n > maxChapterRead)) {
      maxChapterRead = n;
    }
  }

  final targetCompletedIds = <String>[];
  final targetCompletedSet = <String>{};
  Chapter? newLastChapter;
  var newLastIndex = 0;
  Chapter? newPinnedChapter;
  var newPinnedIndex = 0;

  for (var i = 0; i < targetChapters.length; i++) {
    final targetCh = targetChapters[i];
    final matchesExact = completedNumbers.contains(targetCh.number);
    final matchesBackfill = fillReadUpToMax &&
        maxChapterRead != null &&
        targetCh.number >= 0 &&
        targetCh.number <= maxChapterRead;
    if ((matchesExact || matchesBackfill) && targetCompletedSet.add(targetCh.id)) {
      targetCompletedIds.add(targetCh.id);
    }
    if (lastReadNumber != null && targetCh.number == lastReadNumber) {
      newLastChapter = targetCh;
      newLastIndex = i;
    }
    if (pinnedNumber != null && targetCh.number == pinnedNumber) {
      newPinnedChapter = targetCh;
      newPinnedIndex = i;
    }
  }

  // If exact last-read chapter was not found on target, fall back to the highest
  // completed chapter on target (or highest <= maxChapterRead when backfilling).
  if (newLastChapter == null && targetCompletedIds.isNotEmpty) {
    for (var i = targetChapters.length - 1; i >= 0; i--) {
      if (targetCompletedSet.contains(targetChapters[i].id)) {
        newLastChapter = targetChapters[i];
        newLastIndex = i;
        break;
      }
    }
  }

  final page = newLastChapter != null &&
          lastReadNumber != null &&
          newLastChapter.number == lastReadNumber
      ? originBookmark.page
      : 0;

  final totalPages = newLastChapter != null &&
          lastReadNumber != null &&
          newLastChapter.number == lastReadNumber
      ? originBookmark.totalPages
      : 0;

  return ChapterMigrationResult(
    completedChapterIds: targetCompletedIds,
    matchedCompletedCount: targetCompletedIds.length,
    totalSourceCompletedCount: originBookmark.completedChapterIds.length,
    newLastChapter: newLastChapter,
    newLastIndex: newLastIndex,
    newPinnedChapter: newPinnedChapter,
    newPinnedIndex: newPinnedIndex,
    page: page,
    totalPages: totalPages,
  );
}

Bookmark buildMigratedBookmark({
  required Bookmark originBookmark,
  required SourceEntry targetEntry,
  required ChapterSource targetSource,
  required List<Chapter> targetChapters,
  required ChapterMigrationResult chapterResult,
  MigrationFlags flags = const MigrationFlags(),
}) {
  final newKey =
      Bookmark.keyFor(prefix: targetSource.keyPrefix, key: targetEntry.key);

  final coverUrl = flags.customCover && originBookmark.coverUrl.isNotEmpty
      ? originBookmark.coverUrl
      : (targetEntry.coverUrl.isNotEmpty
          ? targetEntry.coverUrl
          : originBookmark.coverUrl);

  return Bookmark(
    key: newKey,
    title: targetEntry.title.isNotEmpty
        ? targetEntry.title
        : originBookmark.title,
    coverUrl: coverUrl,
    sourceId: targetSource.id,
    sourceKey: targetEntry.key,
    lastChapterId: flags.chapters ? (chapterResult.newLastChapter?.id ?? '') : '',
    lastChapterLabel:
        flags.chapters ? (chapterResult.newLastChapter?.title ?? '') : '',
    lastChapterIndex: flags.chapters ? chapterResult.newLastIndex : 0,
    page: flags.chapters ? chapterResult.page : 0,
    totalPages: flags.chapters ? chapterResult.totalPages : 0,
    chapterCount: targetChapters.length,
    completedChapterIds:
        flags.chapters ? chapterResult.completedChapterIds : const [],
    pinnedChapterId:
        flags.chapters ? (chapterResult.newPinnedChapter?.id ?? '') : '',
    pinnedChapterIndex: flags.chapters ? chapterResult.newPinnedIndex : 0,
    status: originBookmark.status,
    score100: originBookmark.score100,
    malId: originBookmark.malId,
    mdMangaId: originBookmark.mdMangaId,
    updateStrategy: originBookmark.updateStrategy,
    categories: flags.categories ? originBookmark.categories : const [],
    updatedAt: DateTime.now(),
  );
}

