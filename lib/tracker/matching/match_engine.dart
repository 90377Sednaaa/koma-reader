/// Tiered matching between one AniList media and the app's sources
/// (spec: "Matching engine").
///
/// Tier 1 idLink     - the source ITSELF reports the AniList id
///                     (external source `links.al`): exact, zero ambiguity.
/// Tier 2 exactTitle - normalization-equal across any tracker title variant
///                     vs the entry title.
/// Tier 3 fuzzy      - prefix/containment scoring above [fuzzyThreshold],
///                     accepted only with a clear winner over the runner-up.
///
/// Sources are searched SEQUENTIALLY. external source enforces its own politeness
/// delay; parallelizing here would violate the house rules.
library;

import '../../services/chapter_source.dart';
import '../anilist/anilist_models.dart';
import '../tracker_service_id.dart';
import 'title_matcher.dart';

enum MatchTier { idLink, exactTitle, fuzzy, none }

class SourceMatch {
  const SourceMatch({required this.sourceId, this.entry, this.tier = MatchTier.none});

  final String sourceId;
  final SourceEntry? entry; // null <=> tier none
  final MatchTier tier;
}

int _tierRank(MatchTier tier) => switch (tier) {
      MatchTier.idLink => 3,
      MatchTier.exactTitle => 2,
      MatchTier.fuzzy => 1,
      MatchTier.none => 0,
    };

/// Builds a prioritized, deduplicated list of fallback queries for [media]
/// when the primary search returns zero results:
///  1. First meaningful token ([shortSearchQuery]) for strict site searches
///  2. Distinct alternate official titles (`titleEnglish`, `titleRomaji`)
///  3. Subtitle-stripped prefix (e.g. `"Frieren: Beyond Journey's End"` -> `"Frieren"`)
///  4. Token-dropped shortened queries ([shortenedSearchQueries])
///  5. Latin-script synonyms
List<String> buildAniListFallbackQueries(
  AniListMedia media, {
  required String primaryQuery,
  int maxFallbacks = 4,
}) {
  final ordered = <String>[];
  final seen = <String>{primaryQuery.trim().toLowerCase()};

  void addQuery(String? raw) {
    if (raw == null) return;
    final folded = foldTypographicPunctuation(raw).trim();
    if (folded.isEmpty) return;
    final key = folded.toLowerCase();
    if (seen.add(key)) ordered.add(folded);
  }

  // 1. Short first-token fallback on primary query (proven fast & effective).
  addQuery(shortSearchQuery(primaryQuery));

  // 2. Distinct alternate official titles (English / Romaji).
  addQuery(media.titleEnglish);
  addQuery(media.titleRomaji);

  // 3. Subtitle-stripped prefix (e.g. "Frieren: Beyond Journey's End" -> "Frieren").
  for (final base in [
    primaryQuery,
    media.titleEnglish,
    media.titleRomaji,
  ]) {
    final folded = foldTypographicPunctuation(base).trim();
    final splitIdx = folded.indexOf(RegExp(r'[:\-–—]'));
    if (splitIdx >= 3) {
      addQuery(folded.substring(0, splitIdx).trim());
    }
  }

  // 4. Token-dropped shortened queries on primary title.
  for (final s in shortenedSearchQueries(primaryQuery)) {
    addQuery(s);
  }

  // 5. Latin-script synonyms (skip pure CJK synonyms on EN/Romaji sources).
  final latinRe = RegExp(r'[A-Za-z]{3,}');
  for (final syn in media.synonyms) {
    if (latinRe.hasMatch(syn)) {
      addQuery(syn);
    }
  }

  if (ordered.length > maxFallbacks) {
    return ordered.sublist(0, maxFallbacks);
  }
  return ordered;
}

Future<SourceMatch?> matchOnSource({
  required AniListMedia media,
  required ChapterSource source,
  TrackerServiceId service = TrackerServiceId.anilist,
  double fuzzyThreshold = 0.65,
  int maxFallbacks = 4,
}) async {
  final cluster = TitleCluster(media.searchableTitles);
  if (cluster.isEmpty) return null;

  final primaryQuery = foldTypographicPunctuation(
    media.titleUserPreferred.isNotEmpty
        ? media.titleUserPreferred
        : media.titleEnglish.isNotEmpty
            ? media.titleEnglish
            : media.titleRomaji,
  ).trim();
  if (primaryQuery.isEmpty) return null;

  List<SourceEntry> candidates;
  try {
    candidates = await source.search(primaryQuery);
  } catch (_) {
    return null; // a dying source degrades to "not found"
  }

  final initialMatch = candidates.isEmpty
      ? null
      : _evaluateCandidates(
          candidates,
          media: media,
          cluster: cluster,
          sourceId: source.id,
          service: service,
          fuzzyThreshold: fuzzyThreshold,
        );
  if (initialMatch != null) return initialMatch;

  // Build follow-up queries:
  // - If primary search returned ZERO results, try full bounded fallbacks
  //   (short token, alternate official title, subtitle prefix, shortened, synonyms).
  // - If primary search returned unrelated results, only retry genuinely
  //   different official titles (English <-> Romaji) so we don't spam noisy
  //   single-token retries when a source simply doesn't carry the series.
  final List<String> followUps;
  if (candidates.isEmpty) {
    followUps = buildAniListFallbackQueries(
      media,
      primaryQuery: primaryQuery,
      maxFallbacks: maxFallbacks,
    );
  } else {
    final seen = <String>{primaryQuery.toLowerCase()};
    followUps = <String>[];
    void addFollowUp(String? raw) {
      if (raw == null || followUps.length >= maxFallbacks) return;
      final folded = foldTypographicPunctuation(raw).trim();
      if (folded.isNotEmpty && seen.add(folded.toLowerCase())) {
        followUps.add(folded);
      }
    }

    addFollowUp(media.titleEnglish);
    addFollowUp(media.titleRomaji);
    addFollowUp(subtitlePrefixOf(primaryQuery));
    addFollowUp(subtitlePrefixOf(media.titleEnglish));
    final latinRe = RegExp(r'[A-Za-z]{3,}');
    for (final syn in media.synonyms) {
      if (latinRe.hasMatch(syn)) {
        addFollowUp(syn);
      }
    }
  }

  for (final fallback in followUps) {
    List<SourceEntry> nextCandidates;
    try {
      nextCandidates = await source.search(fallback);
    } catch (_) {
      continue;
    }
    if (nextCandidates.isEmpty) continue;
    final match = _evaluateCandidates(
      nextCandidates,
      media: media,
      cluster: cluster,
      sourceId: source.id,
      service: service,
      fuzzyThreshold: fuzzyThreshold,
    );
    if (match != null) return match;
  }

  return null;
}

TitleCluster _entryTitleCluster(SourceEntry entry) {
  final variants = <String>[
    entry.title,
    stripEditionTags(entry.title),
    for (final alt in entry.altTitles) ...[alt, stripEditionTags(alt)],
  ];
  return TitleCluster(variants);
}

SourceMatch? _evaluateCandidates(
  List<SourceEntry> candidates, {
  required AniListMedia media,
  required TitleCluster cluster,
  required String sourceId,
  required TrackerServiceId service,
  required double fuzzyThreshold,
}) {
  final mediaId = media.id.toString();
  final externalKey = switch (service) {
    TrackerServiceId.anilist => 'al',
    TrackerServiceId.mal => 'mal',
    TrackerServiceId.kitsu => 'kt',
    TrackerServiceId.mangaupdates => 'mu',
  };
  SourceMatch? best;
  double bestScore = 0;

  for (final entry in candidates) {
    if (entry.externalIds[externalKey] == mediaId) {
      return SourceMatch(
          sourceId: sourceId, entry: entry, tier: MatchTier.idLink);
    }
    final entryCluster = _entryTitleCluster(entry);
    if (cluster.normalizedMatches(entryCluster)) {
      return SourceMatch(
          sourceId: sourceId, entry: entry, tier: MatchTier.exactTitle);
    }
    final score = cluster.fuzzyScoreAgainst(entryCluster);
    if (score >= fuzzyThreshold && score > bestScore) {
      bestScore = score;
      best = SourceMatch(sourceId: sourceId, entry: entry, tier: MatchTier.fuzzy);
    }
  }

  // Clear-winner rule for fuzzy: a near-tie means we cannot choose safely.
  if (best?.tier == MatchTier.fuzzy) {
    final runnerUp = _runnerUpScore(candidates, cluster, exclude: best!.entry);
    if (bestScore - runnerUp < 0.05) return null;
  }
  return best;
}

double _runnerUpScore(List<SourceEntry> candidates, TitleCluster cluster,
    {required SourceEntry? exclude}) {
  var worstRunnerUp = 0.0;
  for (final entry in candidates) {
    if (entry == exclude) continue;
    final score = cluster.fuzzyScoreAgainst(_entryTitleCluster(entry));
    if (score > worstRunnerUp) worstRunnerUp = score;
  }
  return worstRunnerUp;
}

Future<Map<String, SourceMatch?>> matchAcrossSources({
  required AniListMedia media,
  required List<ChapterSource> orderedSources,
  TrackerServiceId service = TrackerServiceId.anilist,
}) async {
  final matches = <String, SourceMatch?>{};
  for (final source in orderedSources) {
    matches[source.id] = await matchOnSource(
      media: media,
      source: source,
      service: service,
    );
  }
  return matches;
}

SourceEntry? bestImportCandidate(
    Map<String, SourceMatch?> matches, String preferredSourceId) {
  final preferred = matches[preferredSourceId];
  if (preferred != null && _tierRank(preferred.tier) >= _tierRank(MatchTier.fuzzy)) {
    return preferred.entry;
  }
  SourceMatch? bestAvailable;
  for (final match in matches.values) {
    if (match == null) continue;
    if (bestAvailable == null ||
        _tierRank(match.tier) > _tierRank(bestAvailable.tier)) {
      bestAvailable = match;
    }
  }
  return bestAvailable?.tier == MatchTier.none ? null : bestAvailable?.entry;
}
