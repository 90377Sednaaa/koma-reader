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

Future<SourceMatch?> matchOnSource({
  required AniListMedia media,
  required ChapterSource source,
  double fuzzyThreshold = 0.65,
}) async {
  final cluster = TitleCluster(media.searchableTitles);
  if (cluster.isEmpty) return null;

  final query = foldTypographicPunctuation(
      media.titleUserPreferred.isNotEmpty
          ? media.titleUserPreferred
          : media.titleEnglish.isNotEmpty
              ? media.titleEnglish
              : media.titleRomaji);
  if (query.isEmpty) return null;

  List<SourceEntry> candidates;
  try {
    candidates = await source.search(query);
  } catch (_) {
    return null; // a dying source degrades to "not found"
  }

  // Some site search engines reject perfectly valid full titles - external source
  // returns zero results for "Kusunoki's Flunking Her High School Glow-Up"
  // while finding the series via "Kusunoki" (verified live). A source can
  // also spell the leading word differently: AniList's "Deriheru ..." misses
  // external source's "Deliheal ...", but the title with the first token dropped
  // ("Yondara Moto Doukyuusei ga Kita") finds it. Try the bounded fallbacks
  // in order and stop at the first query that returns anything.
  if (candidates.isEmpty) {
    final shortQuery = shortSearchQuery(query);
    final fallbacks = <String>[
      ?shortQuery,
      ...shortenedSearchQueries(query),
    ];
    final seen = <String>{query.trim().toLowerCase()};
    for (final fallback in fallbacks) {
      if (!seen.add(fallback.trim().toLowerCase())) continue;
      try {
        candidates = await source.search(fallback);
      } catch (_) {
        candidates = const [];
      }
      if (candidates.isNotEmpty) break;
    }
  }

  // Fast-path: check raw search results first so exact or id-link hits skip
  // expensive sequential details() enrichment (up to 6 x 2s on external source).
  final initialMatch = _evaluateCandidates(
    candidates,
    media: media,
    cluster: cluster,
    sourceId: source.id,
    fuzzyThreshold: fuzzyThreshold,
  );
  if (initialMatch != null &&
      (initialMatch.tier == MatchTier.idLink ||
          initialMatch.tier == MatchTier.exactTitle)) {
    return initialMatch;
  }

  return initialMatch;
}

SourceMatch? _evaluateCandidates(
  List<SourceEntry> candidates, {
  required AniListMedia media,
  required TitleCluster cluster,
  required String sourceId,
  required double fuzzyThreshold,
}) {
  final mediaId = media.id.toString();
  SourceMatch? best;
  double bestScore = 0;

  for (final entry in candidates) {
    if (entry.externalIds['al'] == mediaId) {
      return SourceMatch(
          sourceId: sourceId, entry: entry, tier: MatchTier.idLink);
    }
    final entryCluster = TitleCluster([entry.title, ...entry.altTitles]);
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
    final score = cluster
        .fuzzyScoreAgainst(TitleCluster([entry.title, ...entry.altTitles]));
    if (score > worstRunnerUp) worstRunnerUp = score;
  }
  return worstRunnerUp;
}

Future<Map<String, SourceMatch?>> matchAcrossSources({
  required AniListMedia media,
  required List<ChapterSource> orderedSources,
}) async {
  final matches = <String, SourceMatch?>{};
  for (final source in orderedSources) {
    matches[source.id] = await matchOnSource(media: media, source: source);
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
