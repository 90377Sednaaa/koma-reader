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
///  2. Distinct alternate official titles (`titleEnglish`, `titleRomaji`) —
///     preferring their clean subtitle prefix first when the full title is long
///  3. Subtitle/clause-stripped prefix (`: `, ` - `, ` ~`, ` / `, `...`) —
///     never splitting mid-word hyphens (`One-Eyed`, `Nijuunen-go`)
///  4. Leading 4-word clean prefix for long light-novel/isekai titles
///  5. Latin-script synonyms (and clean subtitle prefixes for long synonyms)
///  6. Token-dropped shortened queries ([shortenedSearchQueries])
///  7. Trailing 3-word phrase for long Romaji titles whose middle words vary
///     in compound spacing (`Miru Me` vs `Mirume`)
List<String> buildAniListFallbackQueries(
  AniListMedia media, {
  required String primaryQuery,
  int maxFallbacks = 6,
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

  void addOfficialTitle(String raw) {
    final cleaned = stripEditionTags(raw);
    if (cleaned.isEmpty) return;
    final prefix = subtitlePrefixOf(cleaned);
    if (prefix != null && cleaned.length > 50) {
      addQuery(prefix);
    }
    addQuery(cleaned);
    if (prefix != null) {
      addQuery(prefix);
    }
  }

  final cleanedPrimary = stripEditionTags(primaryQuery);

  // 1. Short first-token fallback on primary query (proven fast & effective).
  addQuery(shortSearchQuery(cleanedPrimary.isNotEmpty ? cleanedPrimary : primaryQuery));

  // 2. Clean subtitle/clause prefix on primary query (safe separators only).
  addQuery(subtitlePrefixOf(cleanedPrimary));

  // 3. Distinct alternate official titles (English / Romaji), preferring
  //    clean main titles before 150-char light-novel subtitles.
  addOfficialTitle(media.titleEnglish);
  addOfficialTitle(media.titleRomaji);

  // 4. Clean 4-word leading prefix for long titles (>= 6 words) whose later
  //    words often diverge on numerals or spelling (20-nengo vs Nijuunen-go).
  addQuery(leadingSearchPrefix(cleanedPrimary));

  // 5. Latin-script synonyms (skip pure CJK synonyms on EN/Romaji sources).
  final latinRe = RegExp(r'[A-Za-z]{3,}');
  for (final syn in media.synonyms) {
    if (!latinRe.hasMatch(syn)) continue;
    final cleanedSyn = stripEditionTags(syn);
    final synPrefix = subtitlePrefixOf(cleanedSyn);
    if (synPrefix != null && cleanedSyn.length > 60) {
      addQuery(synPrefix);
    }
    addQuery(cleanedSyn);
  }

  // 6. Token-dropped shortened queries on primary title.
  for (final s in shortenedSearchQueries(primaryQuery)) {
    addQuery(s);
  }

  // 7. Trailing 3-word phrase fallback for long multi-word titles when a
  //    middle compound word differs in spacing ("Miru Me" vs "Mirume").
  final cleanTokens = cleanSearchQuery(primaryQuery)
      .split(RegExp(r'\s+'))
      .where((t) => t.isNotEmpty)
      .toList(growable: false);
  if (cleanTokens.length >= 6) {
    addQuery(cleanTokens.sublist(cleanTokens.length - 3).join(' '));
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
  int maxFallbacks = 6,
}) async {
  final cluster = TitleCluster(media.searchableTitles);
  if (cluster.isEmpty) return null;

  final rawPrimary = media.titleUserPreferred.isNotEmpty
      ? media.titleUserPreferred
      : media.titleEnglish.isNotEmpty
          ? media.titleEnglish
          : media.titleRomaji;
  final strippedPrimary = stripEditionTags(rawPrimary);
  final primaryQuery = foldTypographicPunctuation(
    strippedPrimary.isNotEmpty ? strippedPrimary : rawPrimary,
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
  //   (short token, subtitle prefix, alternate official titles, leading
  //   prefix, synonyms, shortened).
  // - If primary search returned unrelated results, retry genuinely distinct
  //   official titles (English <-> Romaji + their clean subtitle prefixes),
  //   Latin synonyms, and a clean 4-word leading prefix for long (>= 6 word)
  //   titles without spamming noisy single-token retries on short titles.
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

    void addOfficialFollowUp(String raw) {
      final cleaned = stripEditionTags(raw);
      if (cleaned.isEmpty) return;
      final prefix = subtitlePrefixOf(cleaned);
      if (prefix != null && cleaned.length > 50) {
        addFollowUp(prefix);
      }
      addFollowUp(cleaned);
      if (prefix != null) {
        addFollowUp(prefix);
      }
    }

    addOfficialFollowUp(media.titleEnglish);
    addOfficialFollowUp(media.titleRomaji);
    addFollowUp(subtitlePrefixOf(primaryQuery));
    addFollowUp(leadingSearchPrefix(primaryQuery));
    final latinRe = RegExp(r'[A-Za-z]{3,}');
    for (final syn in media.synonyms) {
      if (!latinRe.hasMatch(syn)) continue;
      final cleanedSyn = stripEditionTags(syn);
      final synPrefix = subtitlePrefixOf(cleanedSyn);
      if (synPrefix != null && cleanedSyn.length > 60) {
        addFollowUp(synPrefix);
      }
      addFollowUp(cleanedSyn);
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
