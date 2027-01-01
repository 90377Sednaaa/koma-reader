import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart' show DateFormat;
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../models/appearance_settings.dart';
import '../../models/bookmark.dart';
import '../../models/chapter.dart';
import '../../models/chapter_record.dart';
import '../../models/chapter_view_options.dart';
import '../../models/detail_args.dart';
import '../../models/manga.dart';
import '../../models/unified_manga_metadata.dart';
import '../../services/metadata/manga_metadata_service.dart';
import '../../services/metadata/suggestion_match_store.dart';
import '../../services/metadata/suggestions_preferences.dart';
import '../../services/metadata/suggestions_service.dart';
import '../../services/title_normalizer.dart';
import '../../tracker/tracker_service_id.dart';
import '../../tracker/matching/title_matcher.dart';

import '../../providers/bookmark_provider.dart';
import '../../providers/catalog_provider.dart';
import '../../providers/theme_provider.dart';
import '../../providers/tracker_provider.dart';
import '../../providers/updates_provider.dart';
import '../../services/chapter_number.dart';
import '../../services/chapter_pages.dart';
import '../../services/chapter_prewarm_service.dart';
import '../../services/chapter_source.dart';
import '../../services/chapter_store.dart';
import '../../services/chapter_view_preferences.dart';
import '../../services/backup/backup_sources.dart'
    show canonicalKeyForSource;
import '../../services/source_matcher.dart';
import '../../services/stub_source_store.dart';
import '../../services/connectivity_monitor.dart';
import '../../services/mihon/cloudflare_clearance.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../services/mihon/mihon_page_list_cache.dart';
import '../../services/mihon/mihon_source_adapter.dart';
import '../../services/download_cache_manager.dart';
import '../../services/download_service.dart';
import '../../theme/app_theme.dart';
import '../../theme/cover_theme_service.dart';
import '../../theme/koma_motion.dart';
import '../../theme/koma_typography.dart';
import '../extensions/extensions_screen.dart';
import 'widgets/match_source_sheet.dart';
import 'widgets/near_miss_sheet.dart';
import '../../widgets/glass/glass.dart';
import '../../tracker/tracker_status.dart';
import '../../widgets/koma_extended_fab.dart';
import '../../widgets/pressable.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/skeleton.dart';
import '../../widgets/cover_hero.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/section_header.dart';
import '../../widgets/source_entry_rail.dart';
import '../../widgets/manga_tracking_sheet.dart';
import '../../widgets/volume_picker_sheet.dart';
import '../../widgets/tracker_badge.dart' show TrackerLogo;
import '../../widgets/chapter_download_indicator.dart';
import '../../widgets/chapter_page_picker_sheet.dart';
import '../../widgets/koma_motion_widgets.dart';
import '../../widgets/koma_toast.dart';
import '../../widgets/mark_previous_read_icon.dart';
import '../migration/migration_sheet.dart';
import '../reader/reader_screen.dart';
import 'chapter_view_sheet.dart';
import 'cloudflare_solve_flow.dart';
import 'cover_viewer_screen.dart';
import 'detail_selection_controller.dart';
import 'series_webview_screen.dart';
import 'suggestions_screen.dart';
import 'synopsis_markdown.dart';
import '../search/search_screen.dart';

part 'widgets/detail_header.dart';
part 'widgets/detail_info_card.dart';
part 'widgets/detail_chapters_card.dart';
part 'widgets/detail_skeletons.dart';

final RegExp _kTrailingTagPattern = RegExp(
  r'(?:\s*(?:\([^)]*\)|\[[^\]]*\]|\-\s*(?:official|colored|digital\s+colored\s+comics|manga|manhwa|manhua|webtoon)))+\s*$',
  caseSensitive: false,
);

final RegExp _kQueryPunctuationPattern = RegExp(r"[:!?\u2014\u2013\u2018\u2019\u201C\u201D'\x22~]+");

/// Folds common Hepburn/Kunrei Romaji romanization differences so titles like
/// "Sousou no Frieren" and "Soso no Frieren" or "Shounen" and "Shonen" align
/// without loosening sequel guards or word-count checks.
@visibleForTesting
String foldRomajiForMatch(String input) {
  var s = normalizeMangaTitle(input);
  if (s.isEmpty) return '';
  s = s
      .replaceAll('ō', 'o')
      .replaceAll('ū', 'u')
      .replaceAll('ā', 'a')
      .replaceAll('ē', 'e')
      .replaceAll('ī', 'i')
      .replaceAll('ou', 'o')
      .replaceAll('oo', 'o')
      .replaceAll('uu', 'u');
  final words = [
    for (final w in s.split(' '))
      if (w.isNotEmpty) (w == 'wo' ? 'o' : w),
  ];
  return words.join(' ');
}

/// True when [manga] + [metadata] currently only carry a single distinct
/// normalized title (e.g. MAL-only or MangaUpdates-only suggestion cards that
/// did not include both Romaji and English titles).
bool _hasSingleTitleLanguage(Manga manga, UnifiedMangaMetadata? metadata) {
  final norms = <String>{
    for (final raw in <String?>[
      manga.displayTitle,
      manga.title,
      manga.titleEnglish,
      metadata?.titleEnglish,
      metadata?.titleRomaji,
      metadata?.titleUserPreferred,
      if (metadata != null) ...metadata.synonyms,
    ])
      if (raw != null && raw.trim().isNotEmpty) normalizeTitleForMatch(raw),
  }..removeWhere((n) => n.isEmpty);
  return norms.length <= 1;
}

/// Builds an ordered, deduplicated list of high-signal search queries for a
/// suggestion across its English, Romaji, userPreferred, punctuation-cleaned,
/// subtitle-stripped, and synonym variants.
@visibleForTesting
List<String> buildSuggestionSearchQueries({
  required Manga manga,
  UnifiedMangaMetadata? metadata,
  int maxQueries = 6,
}) {
  final out = <String>[];
  final seenNorms = <String>{};
  final seenRaw = <String>{};

  void addQuery(String? raw, {bool allowPunctuationVariant = false}) {
    if (raw == null || out.length >= maxQueries) return;
    final trimmed = foldTypographicPunctuation(raw).trim();
    if (trimmed.length < 2) return;
    final norm = normalizeTitleForMatch(trimmed);
    if (norm.isEmpty) return;
    final rawKey = trimmed.toLowerCase();
    if (seenNorms.add(norm)) {
      seenRaw.add(rawKey);
      out.add(trimmed);
      return;
    }
    // Some extension search endpoints choke on colons/apostrophes/exclamation
    // marks even though they index the same normalized title.
    if (allowPunctuationVariant && seenRaw.add(rawKey)) {
      out.add(trimmed);
    }
  }

  // 1. Primary display title, English title, Romaji title, userPreferred title.
  addQuery(stripEditionTags(manga.displayTitle));
  addQuery(manga.titleEnglish);
  addQuery(metadata?.titleEnglish);
  addQuery(stripEditionTags(manga.title));
  if (metadata != null && metadata.titleRomaji.trim().isNotEmpty) {
    final cleanedRomaji = stripEditionTags(metadata.titleRomaji);
    final romajiPrefix = subtitlePrefixOf(cleanedRomaji);
    if (romajiPrefix != null && cleanedRomaji.length > 50) {
      addQuery(romajiPrefix);
    }
    addQuery(cleanedRomaji);
  }
  addQuery(metadata?.titleUserPreferred);

  // 2. Clean punctuation variant if the primary title contains symbols that
  // often yield 0 results on strict site search engines (e.g. "Re:Zero" / "Title!").
  final primaryRaw = foldTypographicPunctuation(manga.displayTitle).trim();
  if (_kQueryPunctuationPattern.hasMatch(primaryRaw) ||
      primaryRaw.contains('...')) {
    final cleaned = cleanSearchQuery(primaryRaw)
        .replaceAll(_kQueryPunctuationPattern, ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.length >= 3 &&
        cleaned.toLowerCase() != primaryRaw.toLowerCase()) {
      addQuery(cleaned, allowPunctuationVariant: true);
    }
  }

  // 3. High-signal Latin synonyms (up to 3).
  if (metadata != null && metadata.synonyms.isNotEmpty) {
    final synonyms = selectSuggestionFallbackSynonyms(
      metadata.synonyms,
      alreadySearchedNorms: seenNorms,
      maxSynonyms: 3,
    );
    for (final syn in synonyms) {
      addQuery(syn);
    }
  }

  // 4. Subtitle-stripped prefixes of English & Romaji titles + leading/shortened query.
  for (final candidate in <String?>[
    manga.displayTitle,
    manga.titleEnglish,
    metadata?.titleEnglish,
    manga.title,
    metadata?.titleRomaji,
  ]) {
    if (candidate == null || candidate.trim().isEmpty) continue;
    final prefix = _stripSubtitlePrefix(candidate.trim()) ??
        subtitlePrefixOf(candidate.trim());
    if (prefix != null) {
      addQuery(prefix);
    }
    final lead = leadingSearchPrefix(candidate.trim());
    if (lead != null) {
      addQuery(lead);
    } else if (prefix == null &&
        candidate.trim().split(RegExp(r'\s+')).length >= 4) {
      final shortened = shortSearchQuery(candidate.trim());
      if (shortened != null) addQuery(shortened);
    }
  }

  return out;
}

final RegExp _kSubtitleSplitPattern = RegExp(r'\s*(?::|—|–|\s-\s)\s*');
final RegExp _kLatinWordPattern = RegExp(r'[A-Za-z]{3,}');
final RegExp _kAllCapsAcronymPattern = RegExp(r'^[A-Z0-9]{2,4}$');
const Set<String> _kSequelMarkers = {
  '0',
  'zero',
  '2',
  '3',
  '4',
  '5',
  'ii',
  'iii',
  'iv',
  'v',
  'ragnarok',
  'arise',
  'gaiden',
  'prequel',
  'sequel',
  'spinoff',
  'spin',
  'side',
  'extra',
  'omake',
  'oneshot',
  'doujinshi',
  'prologue',
  'epilogue',
  'after',
  'kai',
  'ex',
  'plus',
  'returns',
  'forever',
  'chronicles',
  'anthology',
  'next',
  'part',
  'season',
  'remake',
  'reboot',
};

/// How many refused search hits a source contributes to the manual picker.
/// The list is ordered by the source's own relevance, so the head is what a
/// reader recognises.
const int _kMaxNearMisses = 12;

String? _stripSubtitlePrefix(String raw) {
  final idx = raw.indexOf(_kSubtitleSplitPattern);
  if (idx <= 0) return null;
  final prefix = raw.substring(0, idx).trim();
  // Avoid mangling short prefixes like "Re:Zero" -> "Re".
  if (prefix.length < 5) return null;
  return prefix;
}

final RegExp _kJapaneseCounterAfterDigitRe = RegExp(
  r'^(?:nengo|nen|kaime|kame|dome|banme|shuume|shume|kagetsu|nichime|sai|nin)$',
);

Set<String> _sequelTokensOf(Iterable<String> titles) {
  final tokens = <String>{};
  for (final t in titles) {
    final parts = normalizeMangaTitle(t)
        .split(' ')
        .where((p) => p.isNotEmpty)
        .toList(growable: false);
    for (var i = 0; i < parts.length; i++) {
      final part = parts[i];
      if (!_kSequelMarkers.contains(part)) continue;
      // Do not treat Japanese counter phrases like "2-kaime" ("2nd time") or
      // "3-nen" ("3 years") as sequel volume/part markers.
      if (i + 1 < parts.length &&
          RegExp(r'^\d+$').hasMatch(part) &&
          _kJapaneseCounterAfterDigitRe.hasMatch(parts[i + 1])) {
        continue;
      }
      tokens.add(part);
    }
  }
  return tokens;
}

/// Selects up to [maxSynonyms] high-signal synonyms to query on extensions,
/// prioritizing readable Latin titles over short acronyms and non-Latin titles.
@visibleForTesting
List<String> selectSuggestionFallbackSynonyms(
  Iterable<String> synonyms, {
  required Set<String> alreadySearchedNorms,
  int maxSynonyms = 2,
}) {
  final latin = <String>[];
  final other = <String>[];
  final seen = Set<String>.of(alreadySearchedNorms);

  for (final raw in synonyms) {
    final trimmed = raw.trim();
    if (trimmed.length < 4) continue;
    if (_kAllCapsAcronymPattern.hasMatch(trimmed)) continue;
    final norm = normalizeTitleForMatch(trimmed);
    if (norm.isEmpty || !seen.add(norm)) continue;
    if (_kLatinWordPattern.hasMatch(trimmed)) {
      latin.add(trimmed);
    } else {
      other.add(trimmed);
    }
  }
  return [...latin, ...other].take(maxSynonyms).toList();
}

const Set<String> _kTrailingTitleStopwords = {
  'a',
  'an',
  'the',
  'of',
  'no',
  'manga',
  'manhwa',
  'manhua',
  'webtoon',
  'comic',
  'comics',
  'official',
};

int _levenshtein(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  var prev = List<int>.generate(b.length + 1, (i) => i);
  var curr = List<int>.filled(b.length + 1, 0);
  for (var i = 0; i < a.length; i++) {
    curr[0] = i + 1;
    for (var j = 0; j < b.length; j++) {
      final cost = a.codeUnitAt(i) == b.codeUnitAt(j) ? 0 : 1;
      var best = prev[j] + cost;
      final del = prev[j + 1] + 1;
      final ins = curr[j] + 1;
      if (del < best) best = del;
      if (ins < best) best = ins;
      curr[j + 1] = best;
    }
    final tmp = prev;
    prev = curr;
    curr = tmp;
  }
  return prev[b.length];
}

double _strictFuzzyTitleScore(List<String> candidates, List<String> hitTitles) {
  var best = 0.0;
  for (final rawC in candidates) {
    final c = normalizeMangaTitle(rawC);
    if (c.isEmpty) continue;
    final tokensC = c.split(' ');
    for (final rawH in hitTitles) {
      final h = normalizeMangaTitle(rawH);
      if (h.isEmpty) continue;
      if (c == h) return 1.0;
      final tokensH = h.split(' ');
      final maxTokens =
          tokensC.length >= tokensH.length ? tokensC.length : tokensH.length;
      final diffTokens = (tokensC.length - tokensH.length).abs();
      if (diffTokens > 1) continue;

      if (diffTokens == 1) {
        final longer = tokensC.length > tokensH.length ? tokensC : tokensH;
        final shorter = tokensC.length > tokensH.length ? tokensH : tokensC;
        final shorterSet = shorter.toSet();
        final extras = [
          for (final tok in longer)
            if (!shorterSet.contains(tok)) tok,
        ];
        // Only allow a single extra token when it is a benign stopword/format
        // label, never a distinct content word like "Wizard" or "Max".
        if (extras.length != 1 || !_kTrailingTitleStopwords.contains(extras.first)) {
          continue;
        }
      }

      final maxLen = c.length >= h.length ? c.length : h.length;
      final dist = _levenshtein(c, h);
      final editSim = maxLen == 0 ? 1.0 : 1.0 - (dist / maxLen);
      final setC = tokensC.toSet();
      final setH = tokensH.toSet();
      final union = setC.union(setH).length;
      final jaccard = union == 0 ? 0.0 : setC.intersection(setH).length / union;

      final sameCountTypo = diffTokens == 0 && dist <= 2 && editSim >= 0.88;
      final highOverlap = maxTokens >= 2 && editSim >= 0.88 && jaccard >= 0.75;
      if (sameCountTypo || highOverlap) {
        if (editSim > best) best = editSim;
      }
    }
  }
  return best;
}

/// Matches the best search hit for an AniList/MAL [manga] using:
/// 1. Tier 1: Exact normalized title, leading-article/accent-folded exact match,
///    and scanlator-tag-stripped variants across English, Romaji, and synonyms.
/// 2. Tier 2: Bidirectional sequel/variant guard, asymmetric subtitle-stripped
///    exact prefix match, and strict full-title fuzzy similarity (`>= 0.88`).
@visibleForTesting
SourceEntry? matchSuggestionSearchHit(
  List<SourceEntry> hits, {
  required Manga manga,
  UnifiedMangaMetadata? metadata,
}) {
  if (hits.isEmpty) return null;
  final candidates = <String>[
    manga.displayTitle,
    manga.title,
    if (manga.titleEnglish != null) manga.titleEnglish!,
    if (metadata != null) ...[
      metadata.titleEnglish,
      metadata.titleRomaji,
      metadata.titleUserPreferred,
      ...metadata.synonyms,
    ],
  ];
  final wantedTitles = <String>{
    for (final t in candidates) CatalogProvider.normalizeTitle(t),
  }..removeWhere((t) => t.isEmpty);
  final wantedNorms = <String>{
    for (final t in candidates) normalizeTitleForMatch(t),
  }..removeWhere((t) => t.isEmpty);
  final candidateCluster = TitleCluster(candidates);

  // Tier 1: Exact normalized match (preserves search result order).
  for (final hit in hits) {
    final stripped = hit.title.replaceAll(_kTrailingTagPattern, '').trim();
    final hitNorm = CatalogProvider.normalizeTitle(hit.title);
    final hitMatch = normalizeTitleForMatch(hit.title);
    final strippedNorm = CatalogProvider.normalizeTitle(stripped);
    final strippedMatch = normalizeTitleForMatch(stripped);
    if (wantedTitles.contains(hitNorm) ||
        wantedNorms.contains(hitMatch) ||
        (strippedNorm.isNotEmpty && wantedTitles.contains(strippedNorm)) ||
        (strippedMatch.isNotEmpty && wantedNorms.contains(strippedMatch))) {
      return hit;
    }
    final hitExactCluster = TitleCluster([
      hit.title,
      if (stripped.isNotEmpty) stripped,
    ]);
    if (candidateCluster.normalizedMatches(hitExactCluster)) {
      return hit;
    }
  }

  // Tier 2: Bidirectional sequel/variant guard + Romaji phonetic exact match +
  // asymmetric subtitle-stripped exact prefix match + strict full-title fuzzy match.
  final allowedSequels = _sequelTokensOf(candidates);
  final wantedRomajiFolded = <String>{
    for (final t in candidates) foldRomajiForMatch(t),
  }..removeWhere((t) => t.isEmpty);

  for (final hit in hits) {
    final stripped = hit.title.replaceAll(_kTrailingTagPattern, '').trim();
    final hitSequels = _sequelTokensOf([hit.title, stripped]);
    if (!setEquals(hitSequels, allowedSequels)) continue;
    final foldedHit = foldRomajiForMatch(hit.title);
    final foldedStripped = foldRomajiForMatch(stripped);
    if ((foldedHit.isNotEmpty && wantedRomajiFolded.contains(foldedHit)) ||
        (foldedStripped.isNotEmpty &&
            wantedRomajiFolded.contains(foldedStripped))) {
      return hit;
    }
  }

  final candidatePrefixes = <String>{
    for (final t in candidates)
      if (_stripSubtitlePrefix(t) case final p?) normalizeMangaTitle(p),
  }..removeWhere((p) => p.isEmpty);

  // First check safe asymmetric prefix match: candidate has a subtitle
  // (e.g. "Frieren: Beyond Journey's End") and hit has NO subtitle ("Frieren").
  for (final hit in hits) {
    final stripped = hit.title.replaceAll(_kTrailingTagPattern, '').trim();
    final hitSequels = _sequelTokensOf([hit.title, stripped]);
    if (!setEquals(hitSequels, allowedSequels)) continue;
    if (_stripSubtitlePrefix(stripped) == null) {
      final hitSimple = normalizeMangaTitle(stripped);
      if (hitSimple.isNotEmpty && candidatePrefixes.contains(hitSimple)) {
        return hit;
      }
    }
  }

  SourceEntry? bestHit;
  var bestScore = 0.0;
  for (final hit in hits) {
    final stripped = hit.title.replaceAll(_kTrailingTagPattern, '').trim();
    final hitSequels = _sequelTokensOf([hit.title, stripped]);
    if (!setEquals(hitSequels, allowedSequels)) continue;

    final hitTitles = [hit.title, if (stripped.isNotEmpty) stripped];
    final strictScore = _strictFuzzyTitleScore(candidates, hitTitles);
    final alignedTypo =
        candidateCluster.strictTypoScoreAgainst(TitleCluster(hitTitles));
    final score = alignedTypo > strictScore ? alignedTypo : strictScore;
    if (score >= 0.88 && score > bestScore) {
      bestScore = score;
      bestHit = hit;
    }
  }
  return bestHit;
}

/// The installed source with [id], or null once it is no longer registered.
ChapterSource? _sourceForId(List<ChapterSource> sources, String id) {
  for (final source in sources) {
    if (source.id == id) return source;
  }
  return null;
}

/// Reader-facing summary of the near misses, e.g. "3 similar titles on
/// MangaDex and MangaFire — pick the one that matches."
String _nearMissHint(List<NearMissCandidate> candidates) {
  final names = <String>{for (final c in candidates) c.source.name};
  final listed = names.take(2).join(' and ');
  final extra = names.length > 2 ? ' and ${names.length - 2} more' : '';
  final count = candidates.length;
  return '$count similar ${count == 1 ? 'title' : 'titles'} on $listed$extra '
      '— pick the one that matches.';
}

/// Full title page: metadata, synopsis and the chapter browser.
class MangaDetailScreen extends StatefulWidget {
  const MangaDetailScreen({super.key});

  @override
  State<MangaDetailScreen> createState() => _MangaDetailScreenState();
}

class _MangaDetailScreenState extends State<MangaDetailScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _enter = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 500),
  )..forward();

  bool _synopsisExpanded = false;

  /// Chapter multi-select for batch downloads and status updates. State
  /// lives HERE so the action bar and top bar float above the scrolling page.
  final DetailSelectionController _selection = DetailSelectionController();
  Set<String> get _selectedChapterIds => _selection.selectedIds;
  bool get _chapterSelecting => _selection.isSelecting;

  void _toggleChapterSelection(Chapter chapter) {
    HapticFeedback.selectionClick();
    setState(() => _selection.toggle(chapter));
  }

  void _onRangeSelectChapter(Chapter chapter, List<Chapter> chapters) {
    var ranged = false;
    setState(() {
      ranged = _selection.selectRange(chapter, chapters);
    });
    if (ranged) {
      HapticFeedback.mediumImpact();
    } else {
      HapticFeedback.selectionClick();
    }
  }

  void _invertChapterSelection(List<Chapter> chapters) {
    if (chapters.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() => _selection.invert(chapters));
  }

  void _toggleSelectAllChapters(List<Chapter> chapters) {
    if (chapters.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() => _selection.toggleAll(chapters));
  }

  void _endChapterSelection() {
    setState(_selection.clear);
  }

  /// Queues every selected chapter that is not already downloaded/queued.
  Future<void> _applyBulkChapterDownload(
      DownloadService downloads,
      ChapterSource source,
      SourceEntry entry,
      String bookmarkKey) async {
    final chapters = _chaptersBySource[source.id] ?? const <Chapter>[];
    final batch = [
      for (final c in chapters)
        if (_selectedChapterIds.contains(c.id))
          if (switch (downloads.statusFor(bookmarkKey, c.id)) {
            DownloadTaskStatus.none || DownloadTaskStatus.failed => true,
            _ => false,
          })
            c,
    ];
    if (batch.isEmpty) return;
    await downloads.enqueue(bookmarkKey, source, entry, batch);
    unawaited(
      downloads.store.recordTitleMetadata(
        bookmarkKey,
        metadata: _metadata,
        entry: _entriesBySource[source.id] ?? entry,
        allChapters: chapters,
      ),
    );
    if (!mounted) return;
    showKomaToast(
      context,
      message: 'Downloading ${batch.length} chapter${batch.length == 1 ? '' : 's'}...',
      icon: Icons.download_rounded,
    );
    _endChapterSelection();
  }

  /// Confirms, then deletes every selected downloaded chapter.
  Future<void> _confirmBulkChapterDelete(
      DownloadService downloads,
      ChapterSource source,
      SourceEntry entry,
      String bookmarkKey) async {
    final chapters = _chaptersBySource[source.id] ?? const <Chapter>[];
    final batch = [
      for (final c in chapters)
        if (_selectedChapterIds.contains(c.id))
          if (downloads.statusFor(bookmarkKey, c.id) ==
              DownloadTaskStatus.downloaded)
            c,
    ];
    if (batch.isEmpty) return;
    if (!await confirmDeleteDownloads(context, batch.length)) return;
    for (final c in batch) {
      await downloads.deleteChapter(bookmarkKey, c.id);
    }
    if (!mounted) return;
    showKomaToast(
      context,
      message: 'Removed ${batch.length} download${batch.length == 1 ? '' : 's'}',
      icon: Icons.delete_outline_rounded,
    );
    _endChapterSelection();
  }

  /// The floating bulk-action bar shown while chapters are selected:
  /// Direct unboxed action icons for Read, Unread, Mark Previous as read (when 1 selected),
  /// and Download/Delete.
  Widget _buildChapterSelectionBar(
      DownloadService? downloads,
      BookmarkProvider bookmarks,
      ChapterSource source,
      SourceEntry entry,
      String bookmarkKey,
      List<Chapter> visibleChapters) {
    final colors = context.komaColors;
    final chapters = _chaptersBySource[source.id] ?? const <Chapter>[];
    final selectedCount = _selectedChapterIds.length;
    var downloadable = 0;
    var removable = 0;
    if (downloads != null) {
      for (final c in chapters) {
        if (!_selectedChapterIds.contains(c.id)) continue;
        switch (downloads.statusFor(bookmarkKey, c.id)) {
          case DownloadTaskStatus.none:
          case DownloadTaskStatus.failed:
            downloadable++;
          case DownloadTaskStatus.downloaded:
            removable++;
          case DownloadTaskStatus.queued:
          case DownloadTaskStatus.active:
            break;
        }
      }
    }

    Widget actionIcon({
      IconData? icon,
      Widget? customIcon,
      required String tooltip,
      required VoidCallback onTap,
      Color? color,
    }) {
      return Tooltip(
        message: tooltip,
        child: PressableScale(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: customIcon ??
                Icon(
                  icon,
                  size: 24,
                  color: color ?? colors.textPrimary,
                ),
          ),
        ),
      );
    }

    final List<Widget> actionButtons = [];

    if (selectedCount == 1) {
      final singleChapter = chapters.firstWhere(
        (c) => _selectedChapterIds.contains(c.id),
        orElse: () => chapters.first,
      );
      final isRead = bookmarks
              .progressFor(bookmarkKey)
              ?.isChapterCompleted(singleChapter.id) ??
          false;

      // 1. Read / Unread toggle
      if (isRead) {
        actionButtons.add(actionIcon(
          icon: Icons.remove_done_rounded,
          tooltip: 'Mark as unread',
          onTap: () {
            bookmarks.setChaptersRead(
              key: bookmarkKey,
              chapterIds: [singleChapter.id],
              read: false,
              chapterNumbersById: {for (final c in chapters) c.id: c.number},
            );
            _endChapterSelection();
          },
        ));
      } else {
        actionButtons.add(actionIcon(
          icon: Icons.done_all_rounded,
          tooltip: 'Mark as read',
          onTap: () {
            bookmarks.setChaptersRead(
              key: bookmarkKey,
              chapterIds: [singleChapter.id],
              read: true,
              chapterNumbersById: {for (final c in chapters) c.id: c.number},
            );
            _endChapterSelection();
          },
        ));
      }

      // 2. Mark Previous as Read (scoped to currently visible chapters so
      // hidden releases like Official are never mutated silently).
      actionButtons.add(actionIcon(
        customIcon: MarkPreviousReadIcon(
          size: 24,
          color: colors.textPrimary,
        ),
        tooltip: 'Mark previous as read',
        onTap: () {
          final scope = visibleChapters.isNotEmpty ? visibleChapters : chapters;
          final pressed = scope.indexOf(singleChapter);
          if (pressed > 0) {
            bookmarks.setChaptersRead(
              key: bookmarkKey,
              chapterIds: [for (var i = 0; i < pressed; i++) scope[i].id],
              read: true,
              chapterNumbersById: {for (final c in chapters) c.id: c.number},
            );
          }
          _endChapterSelection();
        },
      ));

      // 3. Pin / Unpin as continue point
      final isPinned =
          bookmarks.progressFor(bookmarkKey)?.pinnedChapterId == singleChapter.id;
      if (isPinned) {
        actionButtons.add(actionIcon(
          icon: Icons.push_pin_rounded,
          tooltip: 'Remove continue point',
          color: context.komaColors.primary,
          onTap: () {
            bookmarks.clearPin(key: bookmarkKey);
            _endChapterSelection();
          },
        ));
      } else {
        actionButtons.add(actionIcon(
          icon: Icons.push_pin_outlined,
          tooltip: 'Pin as continue point',
          onTap: () {
            bookmarks.setPinnedChapter(
              key: bookmarkKey,
              chapterId: singleChapter.id,
              chapterIndex: chapters.indexOf(singleChapter),
            );
            _endChapterSelection();
          },
        ));
      }

      // 3b. Bookmark / Unbookmark chapter
      final isChapterBookmarked =
          _chapterRecords[singleChapter.id]?.bookmarked ?? false;
      actionButtons.add(actionIcon(
        icon: isChapterBookmarked
            ? Icons.bookmark_rounded
            : Icons.bookmark_outline_rounded,
        tooltip: isChapterBookmarked ? 'Remove bookmark' : 'Bookmark chapter',
        color: isChapterBookmarked ? context.komaColors.primary : null,
        onTap: () {
          unawaited(_setChaptersBookmarked(
            bookmarkKey,
            [singleChapter.id],
            !isChapterBookmarked,
          ));
          _endChapterSelection();
        },
      ));

      // 4. Download / Delete
      if (downloads != null) {
        final status = downloads.statusFor(bookmarkKey, singleChapter.id);
        if (status == DownloadTaskStatus.downloaded) {
          actionButtons.add(actionIcon(
            icon: Icons.delete_outline_rounded,
            tooltip: 'Delete download',
            color: AppColors.danger,
            onTap: () async {
              await downloads.deleteChapter(bookmarkKey, singleChapter.id);
              if (!mounted) return;
              _endChapterSelection();
            },
          ));
        } else {
          actionButtons.add(actionIcon(
            icon: Icons.download_rounded,
            tooltip: 'Download',
            onTap: () {
              downloads.enqueue(bookmarkKey, source, entry, [singleChapter]);
              _endChapterSelection();
            },
          ));
        }
      }
    } else {
      // Multiple chapters selected: "Mark Previous as Read" is removed!
      // 1. Mark as Read
      actionButtons.add(actionIcon(
        icon: Icons.done_all_rounded,
        tooltip: 'Mark selected as read',
        onTap: () {
          bookmarks.setChaptersRead(
            key: bookmarkKey,
            chapterIds: _selectedChapterIds.toList(),
            read: true,
            chapterNumbersById: {for (final c in chapters) c.id: c.number},
          );
          _endChapterSelection();
        },
      ));

      // 2. Mark as Unread
      actionButtons.add(actionIcon(
        icon: Icons.remove_done_rounded,
        tooltip: 'Mark selected as unread',
        onTap: () {
          bookmarks.setChaptersRead(
            key: bookmarkKey,
            chapterIds: _selectedChapterIds.toList(),
            read: false,
            chapterNumbersById: {for (final c in chapters) c.id: c.number},
          );
          _endChapterSelection();
        },
      ));

      // 2b. Bookmark / Unbookmark selected chapters
      final allBookmarked = _selectedChapterIds.every(
        (id) => _chapterRecords[id]?.bookmarked ?? false,
      );
      actionButtons.add(actionIcon(
        icon: allBookmarked
            ? Icons.bookmark_remove_outlined
            : Icons.bookmark_add_outlined,
        tooltip: allBookmarked
            ? 'Remove bookmark from selected'
            : 'Bookmark selected',
        color: allBookmarked ? context.komaColors.primary : null,
        onTap: () {
          unawaited(_setChaptersBookmarked(
            bookmarkKey,
            _selectedChapterIds.toList(),
            !allBookmarked,
          ));
          _endChapterSelection();
        },
      ));

      // 3. Download
      if (downloads != null && downloadable > 0) {
        actionButtons.add(actionIcon(
          icon: Icons.download_rounded,
          tooltip: 'Download selected ($downloadable)',
          onTap: () => unawaited(_applyBulkChapterDownload(
              downloads, source, entry, bookmarkKey)),
        ));
      }

      // 4. Delete
      if (downloads != null && removable > 0) {
        actionButtons.add(actionIcon(
          icon: Icons.delete_outline_rounded,
          tooltip: 'Delete downloaded ($removable)',
          color: AppColors.danger,
          onTap: () => unawaited(_confirmBulkChapterDelete(
              downloads, source, entry, bookmarkKey)),
        ));
      }
    }

    final bottomPadding =
        _lockedBottomPadding ?? MediaQuery.paddingOf(context).bottom;
    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        bottom: bottomPadding + 16,
      ),
      child: KomaGlassBar(
        key: const ValueKey('chapter_selection_bar'),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: actionButtons,
        ),
      ),
    );
  }

  // Hardware insets locked to physical screen cutouts. Once measured (> 0),
  // they never collapse to 0 when child routes toggle immersive mode.
  double? _lockedTopPadding;
  double? _lockedBottomPadding;

  // FAB scroll-awareness: collapse to icon while scrolling, expand when
  // the scroll settles. Timer debounces the settle signal. Isolated in a
  // ValueNotifier so scroll updates do not rebuild the entire details screen.
  final ScrollController _scrollController = ScrollController();
  final ValueNotifier<bool> _isFabExpanded = ValueNotifier<bool>(true);
  double _lastScrollOffset = 0.0;

  // Similar series (source-native) - best-effort, shown below chapters.
  List<SourceEntry> _similarEntries = [];
  bool _similarLoading = false;
  String? _similarKey;

  // Multi-provider Suggestions (AniList, MyAnimeList/Jikan, Kitsu) fallback
  // for Community Extensions and sources without native similar-series endpoints.
  MangaSuggestionsBundle? _suggestionsBundle;
  bool _suggestionsLoading = false;
  bool _suggestionsLoadingMore = false;
  String? _suggestionsKey;
  String _suggestionProvidersSig = SuggestionsPreferences.instance.cacheSignature;
  ChapterSource? _lastSuggestionsSource;
  SourceEntry? _lastSuggestionsEntry;
  String _lastSuggestionsTitle = '';
  int? _lastSuggestionsAnilistId;

  /// Search hits per source that the title matcher refused.
  ///
  /// A non-empty map means "this source does know something close, nobody
  /// could confirm which one" - a different state from "no source carries
  /// this title", and the one the screen used to misreport.
  final Map<String, List<SourceEntry>> _nearMissHits = {};

  /// Entries the reader picked by hand for a title whose automatic match
  /// failed, so the pick survives the next visit.
  final SuggestionMatchStore _manualMatches = SuggestionMatchStore.instance;

  // Details enrichment - separate from chapters so the card can show a
  // loader until the enriched entry (authors/genres/status) lands.
  bool _detailsLoading = true;
  String? _detailsKey;

  UnifiedMangaMetadata? _metadata;
  String? _metadataIdentityKey;

  bool get _hasMetadataDetails =>
      _metadata != null &&
      (_metadata!.authors.isNotEmpty || _metadata!.artists.isNotEmpty) &&
      _metadata!.description.isNotEmpty;

  String _detailIdentityKey(Manga? manga, SourceEntry? entry, {int? anilistId}) {
    if (entry != null) return '${entry.sourceId}:${entry.key}';
    if (anilistId != null && anilistId > 0) return 'al:$anilistId';
    if (manga != null && manga.id > 0) return 'mal:${manga.id}';
    final norm = normalizeTitleForMatch(manga?.displayTitle ?? manga?.title ?? '');
    return 'suggestion:$norm';
  }

  void _loadUnifiedMetadata(
    Manga? manga,
    SourceEntry? entry, {
    int? anilistId,
    UnifiedMangaMetadata? initialMetadata,
  }) {
    final hasExplicitAniList = anilistId != null && anilistId > 0;
    final identityKey = _detailIdentityKey(manga, entry, anilistId: anilistId);
    if (_metadataIdentityKey == identityKey && _metadata != null) return;
    _metadataIdentityKey = identityKey;

    final SourceEntry? sourceEntry;
    if (entry != null) {
      sourceEntry = entry;
    } else if (manga != null) {
      final hasPositiveMalId = manga.id > 0;
      final normTitle = normalizeTitleForMatch(manga.displayTitle);
      sourceEntry = SourceEntry(
        sourceId: hasExplicitAniList
            ? 'al'
            : (hasPositiveMalId ? 'mal' : 'suggestion'),
        key: hasExplicitAniList
            ? '$anilistId'
            : (hasPositiveMalId ? '${manga.id}' : normTitle),
        title: manga.displayTitle,
        coverUrl: manga.coverUrl,
        description: manga.synopsis,
        authors: manga.authors,
        genres: manga.genres,
        status: manga.status,
        externalIds: hasExplicitAniList ? {'al': '$anilistId'} : const {},
      );
    } else {
      sourceEntry = null;
    }
    if (sourceEntry == null) return;

    final cached = initialMetadata ??
        (hasExplicitAniList
            ? MangaMetadataService.instance.getCached('al', '$anilistId')
            : null) ??
        MangaMetadataService.instance.getCachedForEntry(sourceEntry);
    _metadata = cached ?? UnifiedMangaMetadata.fromSourceEntry(sourceEntry);
    if (cached != null) {
      if (_hasMetadataDetails) _detailsLoading = false;
      return;
    }

    MangaMetadataService.instance.cancelPrefetch();
    MangaMetadataService.instance.resolveMetadata(sourceEntry).then((resolved) {
      if (mounted && _metadataIdentityKey == identityKey) {
        setState(() {
          _metadata = resolved;
          if (_hasMetadataDetails) {
            _detailsLoading = false;
          }
        });
      }
    }).catchError((_) {});
  }

  Manga? _resolved;
  String? _resolvedKey;

  /// Chapters per source id - populated by [_loadChapters].
  Map<String, List<Chapter>> _chaptersBySource = {};

  /// Resolved series entries per source id (needed to open the reader).
  Map<String, SourceEntry> _entriesBySource = {};

  String? _selectedSourceId;
  bool _chaptersLoading = false;
  bool _loadedOffline = false;
  bool _pendingOnlineRetry = false;
  Timer? _onlineSettleRetryTimer;
  bool _didOnlineSettleRetry = false;
  StreamSubscription<bool>? _connectivitySub;
  bool _connectivityBound = false;
  String? _chaptersError;

  /// Persists full metadata & chapter catalog into [DownloadStore] whenever
  /// this title has downloaded chapters on disk, so offline Detail shows tags,
  /// author, synopsis, real Updated-at date, and the complete chapter list.
  void _persistOfflineSnapshotIfDownloaded(
    String bKey, {
    SourceEntry? entry,
    List<Chapter>? chapters,
  }) {
    final downloadStore =
        _downloads?.store ?? DownloadAwareCacheManager.instance?.store;
    if (downloadStore == null || bKey.isEmpty) return;
    if (downloadStore.titleOf(bKey) == null) return;
    unawaited(
      downloadStore.recordTitleMetadata(
        bKey,
        metadata: _metadata,
        entry: entry,
        allChapters: chapters,
      ),
    );
  }

  /// The chapter list's view options (Filter / Sort / Display). Owned by
  /// the screen so the top-bar sheet and the in-card toggles edit the
  /// same state.
  ChapterViewOptions _chapterView = const ChapterViewOptions();

  /// Per-title saved defaults for the chapter list view.
  final ChapterViewPreferencesStore _viewPreferences =
      ChapterViewPreferencesStore();

  /// Whether the saved defaults finished loading.
  bool _viewPreferencesLoaded = false;

  /// The title whose saved defaults are currently applied.
  String _viewPreferencesKey = '';

  /// Remembers the sources a restore referenced but this device cannot run,
  /// so the missing-extension state can name the extension to install instead
  /// of showing a raw `mihon_8123456`.
  final StubSourceStore _stubSources = StubSourceStore();

  /// The chapters of the active source, kept for the view sheet's
  /// scanlator picker (it lists the origins actually present).
  List<Chapter> _currentChapters = const [];

  /// The bookmark key of the active source, kept for the view sheet's
  /// "save as default" action.
  String _currentBookmarkKey = '';

  /// Identity of whatever this screen is currently showing (entry or manga)
  /// so [_loadChapters] can skip redundant reloads.
  String? _identityKey;

  /// Monotonically incremented on every chapter load / retry / refresh so a
  /// stale slow request can never overwrite a newer result with an error.
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    _viewPreferences.load().then((_) {
      if (!mounted) return;
      setState(() {
        _viewPreferencesLoaded = true;
        // The first build usually ran before the store resolved, so the
        // per-title default was never adopted; pick it up now unless the
        // reader already changed something this session.
        if (_viewPreferencesKey.isNotEmpty &&
            _chapterView == const ChapterViewOptions()) {
          _chapterView = _viewPreferences.get(_viewPreferencesKey);
        }
      });
    });
    // Names the extension in the missing-source state. `forSourceId` is
    // synchronous, so a rebuild is all this needs once the map lands.
    _stubSources.load().then((_) {
      if (mounted) setState(() {});
    });
    // Zero-network SQLite pre-warm so tapping Continue hits cached Mihon page
    // lists synchronously on the first frame.
    unawaited(MihonPageListCache.instance.load());
    SuggestionsPreferences.instance.addListener(_onSuggestionProvidersChanged);
  }

  void _onSuggestionProvidersChanged() {
    final nextSig = SuggestionsPreferences.instance.cacheSignature;
    if (!mounted || nextSig == _suggestionProvidersSig) return;
    _suggestionProvidersSig = nextSig;
    final source = _lastSuggestionsSource;
    if (source != null && _suggestionsKey != null) {
      unawaited(_loadSuggestions(
        source,
        _lastSuggestionsEntry,
        _lastSuggestionsTitle,
        anilistId: _lastSuggestionsAnilistId,
      ));
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_connectivityBound) {
      _connectivityBound = true;
      try {
        final monitor = context.read<ConnectivityMonitor?>();
        _connectivitySub = monitor?.onOnline.listen((_) {
          if (!mounted) return;
          _onlineSettleRetryTimer?.cancel();
          _didOnlineSettleRetry = false;
          if (_chaptersLoading) {
            _pendingOnlineRetry = true;
            return;
          }
          if (_loadedOffline ||
              _chaptersError != null ||
              _chaptersBySource.isEmpty ||
              (_suggestionsBundle?.hasError ?? false)) {
            _retryChapters(includeAuxiliary: true);
          }
        });
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    SuggestionsPreferences.instance.removeListener(_onSuggestionProvidersChanged);
    unawaited(_connectivitySub?.cancel());
    _onlineSettleRetryTimer?.cancel();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _isFabExpanded.dispose();
    _enter.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final offset = _scrollController.offset;
    final delta = offset - _lastScrollOffset;
    if (offset <= 0) {
      if (!_isFabExpanded.value) {
        _isFabExpanded.value = true;
      }
    } else if (delta > 4.0) {
      // Scrolling down -> fold FAB to icon
      if (_isFabExpanded.value) {
        _isFabExpanded.value = false;
      }
    } else if (delta < -4.0) {
      // Scrolling up -> expand FAB to full label
      if (!_isFabExpanded.value) {
        _isFabExpanded.value = true;
      }
    }
    _lastScrollOffset = offset;
  }

  Future<void> _loadSimilar(
    ChapterSource source,
    SourceEntry entry, {
    int? anilistId,
  }) async {
    final key = '${source.id}:${entry.key}';
    if (_similarKey == key) {
      return;
    }
    _similarKey = key;
    final effectiveAnilistId = (anilistId != null && anilistId > 0)
        ? anilistId
        : (_metadata != null && _metadata!.id > 0 ? _metadata!.id : null);
    if (source is MihonSourceAdapter) {
      _similarLoading = false;
      _similarEntries = [];
      unawaited(_loadSuggestions(
        source,
        entry,
        entry.title,
        anilistId: effectiveAnilistId,
      ));
      return;
    }
    _similarLoading = true;
    _similarEntries = [];
    if (mounted) setState(() {});
    try {
      final list = await source.similar(entry);
      if (!mounted || _similarKey != key) return;
      setState(() {
        _similarEntries = list;
        _similarLoading = false;
      });
      if (list.isEmpty) {
        unawaited(_loadSuggestions(
          source,
          entry,
          entry.title,
          anilistId: effectiveAnilistId,
        ));
      }
    } catch (_) {
      if (!mounted || _similarKey != key) return;
      setState(() => _similarLoading = false);
      unawaited(_loadSuggestions(
        source,
        entry,
        entry.title,
        anilistId: effectiveAnilistId,
      ));
    }
  }

  String _suggestionsRequestKey(
    ChapterSource source,
    SourceEntry? entry,
    String title, {
    int? anilistId,
  }) {
    final nsfwFlag = MihonExtensionService.instance.showNsfw ? 1 : 0;
    final providersSig = SuggestionsPreferences.instance.cacheSignature;
    if (anilistId != null && anilistId > 0) {
      return 'al:$anilistId:$providersSig:$nsfwFlag';
    }
    return '${source.id}:${entry?.key ?? title.trim()}:$providersSig:$nsfwFlag';
  }

  Future<void> _loadSuggestions(
    ChapterSource source,
    SourceEntry? entry,
    String title, {
    int? anilistId,
    bool forceRefresh = false,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty && (anilistId == null || anilistId <= 0)) return;
    _lastSuggestionsSource = source;
    _lastSuggestionsEntry = entry;
    _lastSuggestionsTitle = cleanTitle;
    _lastSuggestionsAnilistId = anilistId;
    final key = _suggestionsRequestKey(
      source,
      entry,
      cleanTitle,
      anilistId: anilistId,
    );
    if (!forceRefresh && _suggestionsKey == key) return;
    final nsfwFlag = MihonExtensionService.instance.showNsfw ? 1 : 0;
    final providersSig = SuggestionsPreferences.instance.cacheSignature;
    // If we already have a non-error bundle for this exact AniList ID,
    // provider selection, and NSFW setting, adopt the canonical key without
    // flashing the skeleton again.
    if (!forceRefresh &&
        anilistId != null &&
        anilistId > 0 &&
        _suggestionsBundle != null &&
        !_suggestionsBundle!.hasError &&
        _suggestionsBundle!.anilistId == anilistId &&
        (_suggestionsKey?.endsWith(':$providersSig:$nsfwFlag') ?? false)) {
      _suggestionsKey = key;
      return;
    }
    _suggestionsKey = key;
    _suggestionsLoading = true;
    _suggestionsLoadingMore = false;
    if (mounted) setState(() {});
    try {
      final bundle = await SuggestionsService.instance.loadSuggestions(
        title: cleanTitle,
        anilistId: anilistId,
        entry: entry,
        forceRefresh: forceRefresh,
        onPartial: (partial) {
          if (!mounted || _suggestionsKey != key || partial.isEmpty) return;
          setState(() {
            _suggestionsBundle = partial;
            _suggestionsLoading = false;
            _suggestionsLoadingMore = true;
          });
        },
      );
      if (!mounted || _suggestionsKey != key) return;
      setState(() {
        _suggestionsBundle = bundle;
        _suggestionsLoading = false;
        _suggestionsLoadingMore = false;
        if (!bundle.hasError && bundle.anilistId > 0) {
          _suggestionsKey = 'al:${bundle.anilistId}:$providersSig:$nsfwFlag';
        }
      });
    } catch (_) {
      if (!mounted || _suggestionsKey != key) return;
      setState(() {
        // Publish the failure instead of leaving a null bundle: the section
        // has to stay on screen with a Retry rather than vanish.
        _suggestionsBundle = const MangaSuggestionsBundle.empty(hasError: true);
        _suggestionsLoading = false;
        _suggestionsLoadingMore = false;
      });
    }
  }

  /// Kicks off palette extraction for [url] exactly once per cover. The

  /// Full Jikan record (score, synopsis, tags, authors...) merged over the
  /// possibly-bare manga argument (e.g. opened from Saved).
  void _ensureResolved(Manga manga) {
    final key = _detailIdentityKey(manga, null);
    if (_resolvedKey == key) return;
    _resolvedKey = key;
    _resolved = manga;
  }

  DownloadService? get _downloads {
    try {
      return Provider.of<DownloadService?>(context, listen: false);
    } catch (_) {
      return null;
    }
  }

  /// Resolves the URL for the WebView escape hatch or sharing. Falls back
  /// to the source's baseUrl for Mihon community extensions.
  String? _seriesUrlFor(ChapterSource source, SourceEntry? entry) {
    if (entry != null) {
      final u = source.seriesUrl(entry);
      if (u != null && u.isNotEmpty) return u;
    }
    if (source is MihonSourceAdapter && source.baseUrl.isNotEmpty) {
      return source.baseUrl;
    }
    return null;
  }

  /// Resolves the series on every built-in source and loads each source's
  /// chapter list in parallel. [sources] is [CatalogProvider.orderedSources]
  /// at load time, so for a Jikan `Manga` route the first source with
  /// chapters is the preferred (primary) source. Entry-mode screens only
  /// query their own source -- an explicit entry keeps its identity no matter
  /// how the preference changes.
  /// Reader-facing copy for a chapter fetch failure. Raw socket/Dio text
  /// ("SocketException: Failed host lookup") tells a reader nothing.
  String _friendlyChapterError(Object error) {
    // Translate raw JVM/extension crashes (such as NullPointerException inside
    // an outdated extension's parser/interceptor) into actionable reader copy,
    // while keeping typed host messages ("chapters timed out", "Cloudflare").
    final String message =
        error is MihonSourceCallException ? error.message : error.toString();
    if (message.contains('Attempt to invoke virtual method') ||
        message.contains('NullPointerException')) {
      return 'This extension ran into an internal error loading this title. Try updating the extension, opening the series page, or migrating to another source.';
    }
    if (error is MihonSourceCallException) return error.message;
    if (message.contains('TimeoutException')) {
      return 'The chapter list took too long to load. Check your connection and retry.';
    }
    if (message.contains('SocketException') || message.contains('Connection')) {
      return 'Can\'t reach this source right now. Check your connection and retry.';
    }
    return 'Couldn\'t load the chapter list. Please retry.';
  }

  /// Clears the identity guard so build() re-runs the chapter load.
  void _retryChapters({bool includeAuxiliary = false}) {
    _loadGeneration++;
    _identityKey = null;
    if (includeAuxiliary) {
      if (_suggestionsBundle == null || _suggestionsBundle!.hasError) {
        _suggestionsKey = null;
      }
      if (_similarEntries.isEmpty) {
        _similarKey = null;
      }
    }
    if (mounted) {
      setState(() {
        _selection.clear();
        _chaptersError = null;
        _chaptersLoading = false;
      });
    }
  }

  /// Pull-to-refresh override inside Title Details: bypasses all Smart Update
  /// rules, reloads chapters from sources, and updates [UpdatesProvider].
  Future<void> _forceRefreshSeries({
    required Manga? manga,
    required SourceEntry? entry,
    required List<ChapterSource> sources,
    String? preferredSourceId,
    int? anilistId,
  }) async {
    if (_chaptersLoading) return;
    _identityKey = null;
    if (_suggestionsBundle == null || _suggestionsBundle!.hasError) {
      _suggestionsKey = null;
    }
    if (_similarEntries.isEmpty) {
      _similarKey = null;
    }
    await _loadChapters(
      manga,
      entry,
      sources,
      preferredSourceId: preferredSourceId,
      anilistId: anilistId,
      preserveExisting: true,
    );
    if (!mounted) return;
    final activeSource = sources.firstWhere(
      (s) => s.id == _selectedSourceId && _chaptersBySource.containsKey(s.id),
      orElse: () => sources.firstWhere(
        (s) => _chaptersBySource.containsKey(s.id),
        orElse: () => sources.first,
      ),
    );
    final chapters = _chaptersBySource[activeSource.id];
    final resolvedEntry = _entriesBySource[activeSource.id] ?? entry;
    if (chapters == null || chapters.isEmpty) return;

    final bookmarks = context.read<BookmarkProvider>();
    final bookmarkKey = resolvedEntry != null
        ? Bookmark.keyFor(prefix: activeSource.keyPrefix, key: resolvedEntry.key)
        : (manga != null ? Bookmark.keyFor(malId: manga.id) : '');
    final savedBookmark =
        bookmarkKey.isEmpty ? null : bookmarks.items[bookmarkKey];
    if (savedBookmark == null) return;

    UpdatesProvider? updates;
    try {
      updates = context.read<UpdatesProvider?>();
    } catch (_) {}
    if (updates != null) {
      await updates.recordSeriesChaptersCheck(
        bookmark: savedBookmark,
        chapters: chapters,
      );
    }
  }

  /// Opens the series page in the visible WebView - the manual Cloudflare
  /// fallback. `cf_clearance` is bound to UA + IP, so the WebView browses with
  /// the extension's own UA and, when a NEW clearance appears, its UA is
  /// recorded and the chapter list retries automatically.
  Future<void> _openSeriesPage(
    ChapterSource source,
    SourceEntry? entry,
    String title,
  ) async {
    final url = _seriesUrlFor(source, entry);
    if (url == null) return;
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return;
    final adapter = source is MihonSourceAdapter ? source : null;
    final service = MihonExtensionService.instance;
    final userAgent = await adapter?.resolvedUserAgent();
    final previous = clearanceFromCookieHeader(
      await service.getCookieHeader(url),
    );
    if (!mounted) return;

    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SeriesWebViewScreen(
          title: title,
          url: uri,
          userAgent: userAgent,
        ),
      ),
    );
    if (!mounted) return;

    final cleared = await service.finalizeWebViewSolve(
      url,
      previousClearance: previous,
      userAgent: userAgent,
    );
    if (!cleared) return;
    await service.flushCookies();
    if (adapter != null) {
      await adapter.refreshImageHeadersAfterSolve(url);
    }
    if (!mounted) return;
    _retryChapters();
  }

  Future<void> _loadChapters(
    Manga? manga,
    SourceEntry? entry,
    List<ChapterSource> sources, {
    String? preferredSourceId,
    int? anilistId,
    bool preserveExisting = false,
  }) async {
    if (_chaptersLoading) return;
    final identityKey = _detailIdentityKey(manga, entry, anilistId: anilistId);
    if (_identityKey == identityKey) return;
    final gen = ++_loadGeneration;
    _identityKey = identityKey;
    _chaptersLoading = true;
    _detailsKey = identityKey;
    _detailsLoading = !_hasMetadataDetails;
    if (!preserveExisting) {
      _selection.clear();
      _chaptersError = null;
      _chaptersBySource = {};
      _entriesBySource = {};
      _selectedSourceId = null;
      _nearMissHits.clear();
    } else {
      _selection.clear();
      _chaptersError = null;
    }

    // Stale-while-revalidate: hydrate cached chapters from SQLite immediately
    // for known source entries so returning to a title paints chapters on
    // Frame 1 while the live network fetch refreshes in the background.
    if (entry != null && !preserveExisting) {
      ChapterSource? entrySource;
      for (final s in sources) {
        if (s.id == entry.sourceId) {
          entrySource = s;
          break;
        }
      }
      if (entrySource != null && entrySource.id != 'local') {
        final src = entrySource;
        final bKey = Bookmark.keyFor(prefix: src.keyPrefix, key: entry.key);
        unawaited(
          ChapterStore().cachedChaptersFor(bKey).then((cached) {
            if (!mounted || gen != _loadGeneration) return;
            if (cached.isEmpty || _chaptersBySource.isNotEmpty) return;
            setState(() {
              _chaptersBySource = {src.id: cached};
              _entriesBySource = {..._entriesBySource, src.id: entry};
              _selectedSourceId ??= src.id;
            });
          }).catchError((Object _) {}),
        );
      }
    }

    String? preferredSearchError;

    Future<(ChapterSource, SourceEntry?)> resolveOne(ChapterSource s) async {
      if (entry != null) {
        return s.id == entry.sourceId ? (s, entry) : (s, null);
      }
      final isPreferred =
          preferredSourceId != null && s.id == preferredSourceId;
      if (s is MihonSourceAdapter &&
          !isPreferred &&
          !MihonExtensionService.instance.isIncludedInGlobalSearch(s.sourceId)) {
        return (s, null);
      }
      // A pick the reader made by hand outranks any search: they already told
      // us which entry this title is on this source.
      final remembered = await _rememberedEntryFor(s, manga!);
      if (remembered != null) return (s, remembered);
      // Search across all known title variants (English, Romaji, userPreferred,
      // punctuation-cleaned, synonyms, subtitle-stripped) stopping as soon as
      // a confirmed match lands. Every refused hit is preserved as a near miss.
      final hits = <SourceEntry>[];
      try {
        final queries = buildSuggestionSearchQueries(
          manga: manga,
          metadata: _metadata,
        );
        SourceEntry? match;
        for (final query in queries) {
          final queryHits = await s.search(query);
          if (queryHits.isEmpty) continue;
          hits.addAll(queryHits);
          match = matchSuggestionSearchHit(
            queryHits,
            manga: manga,
            metadata: _metadata,
          );
          if (match != null) break;
        }
        if (match == null && hits.isNotEmpty) {
          match = matchSuggestionSearchHit(
            hits,
            manga: manga,
            metadata: _metadata,
          );
        }
        if (match == null && isPreferred) {
          final err = s.lastError;
          if (err != null && err.isNotEmpty) {
            preferredSearchError ??= err;
          }
        }
        if (match == null) {
          _recordNearMisses(s.id, hits);
        }
        return (s, match);
      } catch (e) {
        if (isPreferred) {
          preferredSearchError ??= _friendlyChapterError(e);
        }
      }
      return (s, null);
    }

    final loaded = <String, List<Chapter>>{};
    final entries = <String, SourceEntry>{};
    String? chapterFailure;

    Future<void> enrichSourceEntry(
      ChapterSource source,
      SourceEntry resolvedEntry,
    ) async {
      try {
        final enriched = await source.details(resolvedEntry);
        entries[source.id] = enriched;
        if (enriched.genres.isNotEmpty ||
            (enriched.format?.trim().isNotEmpty ?? false)) {
          unawaited(MangaMetadataService.instance.updateCached(enriched));
        }
        if (!mounted || _detailsKey != identityKey) return;
        setState(() {
          _entriesBySource = {..._entriesBySource, ...entries};
          if (_metadata == null || _metadata!.id <= 0) {
            _metadata = UnifiedMangaMetadata.fromSourceEntry(enriched);
          }
        });
        _persistOfflineSnapshotIfDownloaded(
          Bookmark.keyFor(prefix: source.keyPrefix, key: enriched.key),
          entry: enriched,
        );
      } catch (_) {}
    }

    Future<void> fetchSourceChapters(
      ChapterSource source,
      SourceEntry resolvedEntry, {
      bool publishImmediately = false,
    }) async {
      try {
        final chapters = await source.chapters(resolvedEntry);
        if (chapters.isNotEmpty) {
          loaded[source.id] = chapters;
          entries.putIfAbsent(source.id, () => resolvedEntry);
          final sourceBookmarkKey = Bookmark.keyFor(
            prefix: source.keyPrefix,
            key: resolvedEntry.key,
          );
          unawaited(
            ChapterStore().syncSourceChapters(sourceBookmarkKey, chapters),
          );
          _persistOfflineSnapshotIfDownloaded(
            sourceBookmarkKey,
            entry: entries[source.id] ?? resolvedEntry,
            chapters: chapters,
          );
          if (publishImmediately && mounted && _identityKey == identityKey) {
            setState(() {
              _chaptersBySource = Map<String, List<Chapter>>.from(loaded);
              _entriesBySource = {..._entriesBySource, ...entries};
              _selectedSourceId ??= source.id;
              _chaptersError = null;
              _chaptersLoading = false;
            });
            _warmResumeChapter(sources, entry, identityKey);
          }
        }
      } catch (e) {
        chapterFailure ??= _friendlyChapterError(e);
      }
    }

    try {
      final hasPreferredFastPath = entry == null &&
          preferredSourceId != null &&
          sources.isNotEmpty &&
          sources.first.id == preferredSourceId;

      final List<(ChapterSource, SourceEntry?)> pairs;
      Future<void>? detailsFuture;

      if (hasPreferredFastPath) {
        final preferredSource = sources.first;
        final otherSources = sources.sublist(1);
        final detailFutures = <Future<void>>[];

        Future<(ChapterSource, SourceEntry?)> runPreferred() async {
          final pair = await resolveOne(preferredSource);
          final resolved = pair.$2;
          if (resolved != null) {
            final detailFut = enrichSourceEntry(preferredSource, resolved);
            if (!_hasMetadataDetails) {
              detailFutures.add(detailFut);
            } else {
              unawaited(detailFut);
            }
            await fetchSourceChapters(
              preferredSource,
              resolved,
              publishImmediately: true,
            );
          }
          return pair;
        }

        Future<List<(ChapterSource, SourceEntry?)>> runOthers() async {
          if (otherSources.isEmpty) return const [];
          final otherPairs = await Future.wait([
            for (final s in otherSources) resolveOne(s),
          ]);
          for (final (source, resolved) in otherPairs) {
            if (resolved != null) {
              final detailFut = enrichSourceEntry(source, resolved);
              if (!_hasMetadataDetails) {
                detailFutures.add(detailFut);
              } else {
                unawaited(detailFut);
              }
            }
          }
          await Future.wait([
            for (final (source, resolved) in otherPairs)
              if (resolved != null) fetchSourceChapters(source, resolved),
          ]);
          return otherPairs;
        }

        final preferredFuture = runPreferred();
        final othersFuture = runOthers();
        final preferredPair = await preferredFuture;
        final otherPairs = await othersFuture;
        pairs = [preferredPair, ...otherPairs];
        if (!_hasMetadataDetails && detailFutures.isNotEmpty) {
          detailsFuture = Future.wait(detailFutures).then((_) {
            if (mounted && _detailsKey == identityKey) {
              setState(() {
                _entriesBySource = {..._entriesBySource, ...entries};
                _detailsLoading = false;
              });
            }
          });
        }
      } else {
        pairs = await Future.wait([
          for (final s in sources) resolveOne(s),
        ]);
        if (mounted) setState(() {});

        // Launch source.details in parallel with chapters when metadata details
        // are not yet available, eliminating artificial sequential delays.
        if (!_hasMetadataDetails) {
          detailsFuture = Future.wait([
            for (final (source, resolvedEntry) in pairs)
              if (resolvedEntry != null)
                enrichSourceEntry(source, resolvedEntry),
          ]).then((_) {
            if (mounted && _detailsKey == identityKey) {
              setState(() {
                _entriesBySource = {..._entriesBySource, ...entries};
                _detailsLoading = false;
              });
            }
          });
        } else {
          detailsFuture = null;
          for (final (source, resolvedEntry) in pairs) {
            if (resolvedEntry != null) {
              unawaited(enrichSourceEntry(source, resolvedEntry));
            }
          }
        }

        await Future.wait([
          for (final (source, resolvedEntry) in pairs)
            if (resolvedEntry != null)
              fetchSourceChapters(source, resolvedEntry),
        ]);
      }

      // Bidirectional Romaji <-> English alias fallback for single-title
      // suggestions (e.g. MAL-only or MangaUpdates-only cards) when the first
      // pass found nothing. Runs strictly for source matching without turning
      // on AniList display metadata.
      if (entry == null &&
          manga != null &&
          loaded.isEmpty &&
          _hasSingleTitleLanguage(manga, _metadata)) {
        final aliases = await MangaMetadataService.instance
            .resolveTitleAliases(manga.displayTitle);
        if (!mounted || gen != _loadGeneration || _identityKey != identityKey) {
          return;
        }
        if (aliases != null && !aliases.isEmpty) {
          final baseMeta = _metadata;
          final aliasMeta = UnifiedMangaMetadata(
            id: baseMeta?.id ?? 0,
            coverUrl: baseMeta?.coverUrl ?? manga.coverUrl,
            titleEnglish: aliases.titleEnglish.isNotEmpty
                ? aliases.titleEnglish
                : (baseMeta?.titleEnglish ?? ''),
            titleRomaji: aliases.titleRomaji.isNotEmpty
                ? aliases.titleRomaji
                : (baseMeta?.titleRomaji ?? ''),
            titleUserPreferred: aliases.titleUserPreferred.isNotEmpty
                ? aliases.titleUserPreferred
                : (baseMeta?.titleUserPreferred ?? ''),
            synonyms: <String>{
              if (baseMeta != null) ...baseMeta.synonyms,
              ...aliases.synonyms,
            }.toList(),
          );

          final alreadySearchedNorms = <String>{
            for (final q in buildSuggestionSearchQueries(
              manga: manga,
              metadata: _metadata,
            ))
              normalizeTitleForMatch(q),
          }..removeWhere((n) => n.isEmpty);

          final extraQueries = <String>[
            for (final q in buildSuggestionSearchQueries(
              manga: manga,
              metadata: aliasMeta,
            ))
              if (!alreadySearchedNorms.contains(normalizeTitleForMatch(q))) q,
          ];

          if (extraQueries.isNotEmpty) {
            Future<(ChapterSource, SourceEntry?)> resolveWithAliases(
              ChapterSource s,
            ) async {
              final isPreferred =
                  preferredSourceId != null && s.id == preferredSourceId;
              if (s is MihonSourceAdapter &&
                  !isPreferred &&
                  !MihonExtensionService.instance
                      .isIncludedInGlobalSearch(s.sourceId)) {
                return (s, null);
              }
              // First re-check any near-miss hits from pass 1 against the new
              // English/Romaji aliases (0 extra network calls if already returned).
              final priorHits = _nearMissHits[s.id];
              if (priorHits != null && priorHits.isNotEmpty) {
                final fromPrior = matchSuggestionSearchHit(
                  priorHits,
                  manga: manga,
                  metadata: aliasMeta,
                );
                if (fromPrior != null) {
                  _nearMissHits.remove(s.id);
                  return (s, fromPrior);
                }
              }
              final newHits = <SourceEntry>[];
              try {
                SourceEntry? match;
                for (final query in extraQueries) {
                  final queryHits = await s.search(query);
                  if (queryHits.isEmpty) continue;
                  newHits.addAll(queryHits);
                  match = matchSuggestionSearchHit(
                    queryHits,
                    manga: manga,
                    metadata: aliasMeta,
                  );
                  if (match != null) break;
                }
                if (match == null && newHits.isNotEmpty) {
                  match = matchSuggestionSearchHit(
                    newHits,
                    manga: manga,
                    metadata: aliasMeta,
                  );
                }
                if (match != null) {
                  _nearMissHits.remove(s.id);
                } else if (newHits.isNotEmpty) {
                  _recordNearMisses(s.id, [
                    ...?_nearMissHits[s.id],
                    ...newHits,
                  ]);
                }
                return (s, match);
              } catch (_) {
                return (s, null);
              }
            }

            final aliasPairs = await Future.wait([
              for (final s in sources) resolveWithAliases(s),
            ]);
            final matchedAliases = [
              for (final p in aliasPairs)
                if (p.$2 != null) p,
            ];
            if (matchedAliases.isNotEmpty) {
              for (final (source, resolved) in matchedAliases) {
                unawaited(enrichSourceEntry(source, resolved!));
              }
              await Future.wait([
                for (final (source, resolved) in matchedAliases)
                  fetchSourceChapters(source, resolved!),
              ]);
            }
          }
        }
      }

      // Offline fallback: when online sources fail or produce no chapters,
      // load the cached full chapter catalog & metadata from DownloadStore.
      var usedOfflineFallback = false;
      UnifiedMangaMetadata? offlineMetadata;
      final downloadStore =
          _downloads?.store ?? DownloadAwareCacheManager.instance?.store;
      if (downloadStore != null) {
        for (final (source, resolvedEntry) in pairs) {
          if (resolvedEntry != null) {
            if (!loaded.containsKey(source.id) ||
                (loaded[source.id]?.isEmpty ?? true)) {
              final bKey = Bookmark.keyFor(
                prefix: source.keyPrefix,
                key: resolvedEntry.key,
              );
              final offlineChapters = downloadStore.catalogChaptersFor(bKey);
              if (offlineChapters.isNotEmpty) {
                usedOfflineFallback = true;
                loaded[source.id] = offlineChapters;
                final cachedEntry = downloadStore.sourceEntryFor(bKey);
                entries[source.id] = cachedEntry ?? resolvedEntry;
                offlineMetadata ??= downloadStore.metadataFor(bKey);
              }
            }
          }
        }
        // If still empty (e.g. Manga without entry passed while offline),
        // look up by title in DownloadStore.
        if (loaded.isEmpty && manga != null) {
          final matchedKey = downloadStore.findKeyByTitle(manga.displayTitle);
          if (matchedKey != null) {
            final offlineChapters =
                downloadStore.catalogChaptersFor(matchedKey);
            final offlineEntry = downloadStore.sourceEntryFor(matchedKey);
            if (offlineChapters.isNotEmpty && offlineEntry != null) {
              usedOfflineFallback = true;
              final matchedSource = sources.firstWhere(
                (s) => s.id == offlineEntry.sourceId,
                orElse: () => sources.first,
              );
              loaded[matchedSource.id] = offlineChapters;
              entries[matchedSource.id] = offlineEntry;
              offlineMetadata ??= downloadStore.metadataFor(matchedKey);
            }
          }
        }
      }

      // Secondary offline fallback: if neither live sources nor DownloadStore
      // yielded chapters, fall back to the SQLite ChapterStore snapshot so
      // previously visited non-downloaded titles stay browsable offline.
      if (loaded.isEmpty) {
        for (final (source, resolvedEntry) in pairs) {
          if (resolvedEntry != null && source.id != 'local') {
            final bKey = Bookmark.keyFor(
              prefix: source.keyPrefix,
              key: resolvedEntry.key,
            );
            try {
              final cachedChapters =
                  await ChapterStore().cachedChaptersFor(bKey);
              if (cachedChapters.isNotEmpty) {
                usedOfflineFallback = true;
                loaded[source.id] = cachedChapters;
                entries.putIfAbsent(source.id, () => resolvedEntry);
              }
            } catch (_) {}
          }
        }
      }

      if (!mounted || gen != _loadGeneration || _identityKey != identityKey) {
        return;
      }
      setState(() {
        _chaptersBySource = loaded;
        _entriesBySource = {..._entriesBySource, ...entries};
        if (offlineMetadata != null &&
            (_metadata == null || _metadata!.id <= 0)) {
          _metadata = offlineMetadata;
        }
        _loadedOffline = usedOfflineFallback;
        if (usedOfflineFallback) _detailsLoading = false;
        if (_selectedSourceId == null ||
            !loaded.containsKey(_selectedSourceId)) {
          _selectedSourceId = sources
              .firstWhere(
                (s) => loaded.containsKey(s.id),
                orElse: () => sources.first,
              )
              .id;
        }
        // Only surface the failure when nothing usable loaded - one source
        // being blocked must not hide a good list from another source, but a
        // preferred source's search failure (e.g. Cloudflare) must not hide
        // behind "No source carries this title yet."
        _chaptersError = loaded.isEmpty
            ? (chapterFailure ?? preferredSearchError)
            : null;
        _chaptersLoading = false;
      });
      if (!_loadedOffline && _chaptersError == null) {
        _onlineSettleRetryTimer?.cancel();
        _didOnlineSettleRetry = false;
        _pendingOnlineRetry = false;
      } else if (_pendingOnlineRetry) {
        _pendingOnlineRetry = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && !_chaptersLoading) {
            _retryChapters(includeAuxiliary: true);
          }
        });
      } else if (!_didOnlineSettleRetry && _knownOnlineState() == true) {
        // Android can fire onConnectivityChanged before DNS/routing settles;
        // retry once after a short settle window if we're still stuck offline.
        _didOnlineSettleRetry = true;
        _onlineSettleRetryTimer?.cancel();
        _onlineSettleRetryTimer = Timer(const Duration(milliseconds: 1500), () {
          if (!mounted || _chaptersLoading) return;
          if (_loadedOffline || _chaptersError != null) {
            _retryChapters(includeAuxiliary: true);
          }
        });
      }
      _warmResumeChapter(sources, entry, identityKey);
      if (detailsFuture != null) {
        await detailsFuture;
      } else if (!_hasMetadataDetails && mounted && _detailsKey == identityKey) {
        setState(() => _detailsLoading = false);
      }
    } catch (e) {
      if (!mounted || gen != _loadGeneration) return;
      setState(() {
        _chaptersError = _friendlyChapterError(e);
        _chaptersLoading = false;
        _detailsLoading = false;
      });
    }
  }

  /// Titles a suggestion can be recognised by on a source: the translations
  /// the screen renders plus, when available, the AniList synonyms.
  List<String> _matchTitleCandidates(Manga manga, {bool withSynonyms = true}) {
    final titles = <String>[
      manga.displayTitle,
      manga.title,
      if (manga.titleEnglish != null) manga.titleEnglish!,
      if (_metadata != null) ...[
        _metadata!.titleEnglish,
        _metadata!.titleRomaji,
        _metadata!.titleUserPreferred,
        if (withSynonyms) ..._metadata!.synonyms,
      ],
    ];
    final out = <String>[];
    final seen = <String>{};
    for (final raw in titles) {
      final title = raw.trim();
      if (title.isEmpty || !seen.add(normalizeTitleForMatch(title))) continue;
      out.add(title);
    }
    return out;
  }

  /// The entry the reader picked by hand for this title on [source], if any.
  Future<SourceEntry?> _rememberedEntryFor(
    ChapterSource source,
    Manga manga,
  ) async {
    await _manualMatches.ensureLoaded();
    for (final title in _matchTitleCandidates(manga)) {
      final match = _manualMatches.lookup(sourceId: source.id, title: title);
      if (match == null) continue;
      return SourceEntry(
        sourceId: source.id,
        key: match.key,
        title: match.title.isNotEmpty ? match.title : title,
        coverUrl: manga.coverUrl,
      );
    }
    return null;
  }

  /// Keeps the hits [sourceId] returned when no title match was confirmed.
  void _recordNearMisses(String sourceId, List<SourceEntry> hits) {
    if (hits.isEmpty) return;
    final seen = <String>{};
    final kept = <SourceEntry>[];
    for (final hit in hits) {
      if (hit.key.isEmpty || !seen.add(hit.key)) continue;
      kept.add(hit);
      if (kept.length == _kMaxNearMisses) break;
    }
    if (kept.isNotEmpty) _nearMissHits[sourceId] = kept;
  }

  /// Offers the refused search hits so the reader can name the right entry.
  Future<void> _openNearMissPicker({
    required String title,
    required List<NearMissCandidate> candidates,
    required List<String> matchTitles,
  }) async {
    if (candidates.isEmpty) return;
    final picked = await showNearMissSheet(
      context: context,
      title: title,
      candidates: candidates,
    );
    if (picked == null || !mounted) return;
    await _adoptNearMiss(picked.source, picked.entry, titles: matchTitles);
  }

  /// Loads the entry the reader picked by hand and remembers it, so the next
  /// visit resolves it before searching at all.
  Future<void> _adoptNearMiss(
    ChapterSource source,
    SourceEntry hit, {
    required List<String> titles,
  }) async {
    setState(() {
      _chaptersLoading = true;
      _chaptersError = null;
      _selectedSourceId = source.id;
      _entriesBySource = {..._entriesBySource, source.id: hit};
      _chaptersBySource = {..._chaptersBySource, source.id: const <Chapter>[]};
      _nearMissHits.clear();
    });
    try {
      final chapters = await source.chapters(hit);
      if (!mounted) return;
      if (chapters.isEmpty) {
        setState(() {
          _chaptersLoading = false;
          _chaptersError = '${source.name} lists this title without chapters.';
        });
        return;
      }
      // Only remember an entry that actually opens: a stale hit would send the
      // next visit down the same dead end with no way to pick again.
      await _manualMatches.rememberForTitles(
        sourceId: source.id,
        titles: titles,
        entryKey: hit.key,
        entryTitle: hit.title,
      );
      if (!mounted) return;
      setState(() {
        _chaptersBySource = {..._chaptersBySource, source.id: chapters};
        _chaptersLoading = false;
        _chaptersError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _chaptersLoading = false;
        _chaptersError = _friendlyChapterError(e);
      });
    }
  }

  /// Identity key of the chapter list we last warmed pages for.
  String? _warmKey;

  /// Warms the page list of the chapter the Continue button points at.
  ///
  /// The reader paints page 1 from this cache, so it must be the *resume*
  /// chapter: warming the oldest chapter would leave every Continue cold.
  /// Best-effort - a failed prewarm only means the reader fetches as before.
  void _warmResumeChapter(
    List<ChapterSource> sources,
    SourceEntry? entry,
    String identityKey,
  ) {
    if (_warmKey == identityKey || sources.isEmpty) return;
    final source = sources.firstWhere(
      (s) => s.id == _selectedSourceId,
      orElse: () => sources.first,
    );
    // Extensions resolve pages over the native channel, which carries its own
    // timeouts and no politeness gap - prewarming them buys nothing and leaks
    // a channel timer into whatever hosts the call.
    if (source is MihonSourceAdapter) return;
    final chapters = _chaptersBySource[source.id];
    if (chapters == null || chapters.isEmpty) return;
    final resolvedEntry = entry ?? _entriesBySource[source.id];
    final bookmarkKey = resolvedEntry == null
        ? ''
        : Bookmark.keyFor(
            prefix: source.keyPrefix,
            key: resolvedEntry.key,
          );
    final bookmark = resolvedEntry == null
        ? null
        : context.read<BookmarkProvider>().progressFor(bookmarkKey);
    final readingChapters = _readingChaptersFor(
      chapters,
      bookmarkKey,
      _chapterView,
    );
    if (readingChapters.isEmpty) return;
    final index = bookmark == null
        ? 0
        : resolveFilteredResumeIndex(
            filteredChapters: readingChapters,
            allChapters: chapters,
            pinnedChapterId: bookmark.pinnedChapterId,
            pinnedChapterIndex: bookmark.pinnedChapterIndex,
            lastChapterId: bookmark.lastChapterId,
            lastChapterIndex: bookmark.lastChapterIndex,
          );
    if (index < 0 || index >= readingChapters.length) return;
    _warmKey = identityKey;
    unawaited(ChapterPrewarmService.instance
        .prewarmChapterPages(source, readingChapters[index]));
  }

  void _toggleSynopsis() {
    HapticFeedback.selectionClick();
    setState(() => _synopsisExpanded = !_synopsisExpanded);
  }

  /// The view options that apply to [key].
  ///
  /// A title with a saved default adopts it the moment the screen shows
  /// that title; switching to another title swaps the whole set back to
  /// that title's own default.
  ChapterViewOptions _chapterViewFor(String key) {
    if (key != _viewPreferencesKey) {
      _viewPreferencesKey = key;
      if (_viewPreferencesLoaded) {
        _chapterView = _viewPreferences.get(key);
      }
    }
    return _chapterView;
  }

  /// Opens the chapter list's Filter / Sort / Display sheet.
  Future<void> _openChapterViewSheet() async {
    final options = _chapterView;
    await showChapterViewSheet(
      context: context,
      options: options,
      originKeys: chapterOriginKeys(_currentChapters),
      originCounts: chapterOriginCounts(_currentChapters),
      totalChapterCount: _currentChapters.length,
      hasSavedDefault: _currentBookmarkKey.isNotEmpty &&
          _viewPreferences.has(_currentBookmarkKey),
      onChanged: (next) {
        if (!mounted) return;
        // A filter change alters what the list shows, so the bulk-select
        // mode ends with it.
        _endChapterSelection();
        setState(() => _chapterView = next);
      },
      onSaveDefault: _currentBookmarkKey.isEmpty
          ? null
          : () {
              _viewPreferences.save(_currentBookmarkKey, _chapterView);
              showKomaToast(
                context,
                message: 'Saved as default for this title',
                icon: Icons.bookmark_added_rounded,
              );
            },
    );
  }

  bool _isChapterDownloaded(String bookmarkKey, Chapter chapter) {
    if (bookmarkKey.isEmpty) return false;
    final downloadStore =
        _downloads?.store ?? DownloadAwareCacheManager.instance?.store;
    if (downloadStore == null) return false;
    return downloadStore.isDownloaded(bookmarkKey, chapter.id);
  }

  List<Chapter> _readingChaptersFor(
    List<Chapter> chapters,
    String bookmarkKey,
    ChapterViewOptions view,
  ) {
    return filterChaptersForReading(
      chapters,
      hiddenOrigins: view.hiddenOrigins,
      downloadedOnly: view.downloadedOnly,
      isDownloaded: (c) => _isChapterDownloaded(bookmarkKey, c),
    );
  }

  Future<void> _openReader({
    required ChapterSource source,
    required SourceEntry entry,
    Chapter? initialChapter,
    int? initialChapterIndex,
    int initialPage = 0,
  }) async {
    final allChapters = _chaptersBySource[source.id];
    final bKey = Bookmark.keyFor(prefix: source.keyPrefix, key: entry.key);
    final view = _chapterView;
    final readingChapters = allChapters == null
        ? null
        : _readingChaptersFor(allChapters, bKey, view);

    if (allChapters != null &&
        allChapters.isNotEmpty &&
        (readingChapters == null || readingChapters.isEmpty)) {
      showKomaToast(
        context,
        message: 'No chapters match your active Chapter view filters',
        icon: Icons.filter_alt_off_rounded,
      );
      return;
    }

    int? targetIndex = initialChapterIndex;
    if (initialChapter != null && readingChapters != null) {
      final matched = readingChapters.indexWhere(
        (c) => identical(c, initialChapter) || c.id == initialChapter.id,
      );
      if (matched >= 0) targetIndex = matched;
    }

    // When offline, only downloaded chapters (or LocalSource titles) can be
    // opened; block undownloaded taps before pushing ReaderScreen.
    // Prefer live ConnectivityMonitor state over the stale `_loadedOffline`
    // snapshot so coming back online unblocks reading immediately even before
    // the background chapter refresh completes.
    final onlineState = _knownOnlineState();
    final isOffline = onlineState == false ||
        (onlineState == null && _loadedOffline);
    if (onlineState == true && _loadedOffline && !_chaptersLoading) {
      _retryChapters(includeAuxiliary: true);
    }
    if (source.id != 'local' && isOffline) {
      final downloadStore =
          _downloads?.store ?? DownloadAwareCacheManager.instance?.store;
      final hasTarget = readingChapters != null &&
          targetIndex != null &&
          targetIndex >= 0 &&
          targetIndex < readingChapters.length;
      final targetDownloaded = hasTarget &&
          downloadStore != null &&
          downloadStore.isDownloaded(bKey, readingChapters[targetIndex].id);
      if (!targetDownloaded) {
        showKomaToast(
          context,
          message: (initialChapter != null || hasTarget)
              ? 'Chapter not downloaded'
              : 'No chapter downloaded',
          icon: Icons.cloud_off_rounded,
        );
        return;
      }
    }
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => ReaderScreen(
        source: source,
        entry: entry,
        initialChapters: readingChapters,
        allChapters: allChapters,
        initialChapterIndex: targetIndex,
        resumePage: initialPage,
        hiddenOrigins: view.hiddenOrigins,
        downloadedOnly: view.downloadedOnly,
      ),
    ));
    if (mounted) {
      unawaited(_refreshChapterRecords(bKey, force: true));
    }
  }

  bool? _knownOnlineState() {
    try {
      return context.read<ConnectivityMonitor?>()?.isOnline;
    } catch (_) {
      return null;
    }
  }

  Map<String, ChapterRecord> _chapterRecords = const {};
  String _chapterRecordsKey = '';

  Future<void> _setChaptersBookmarked(
    String bookmarkKey,
    List<String> chapterIds,
    bool bookmarked,
  ) async {
    if (bookmarkKey.isEmpty || chapterIds.isEmpty) return;
    final updated = Map<String, ChapterRecord>.from(_chapterRecords);
    for (final id in chapterIds) {
      final base =
          updated[id] ?? ChapterRecord(bookmarkKey: bookmarkKey, chapterId: id);
      updated[id] = base.copyWith(bookmarked: bookmarked);
    }
    setState(() => _chapterRecords = updated);
    final store = ChapterStore();
    for (final id in chapterIds) {
      await store.setBookmarked(bookmarkKey, id, bookmarked: bookmarked);
    }
  }

  Future<void> _refreshChapterRecords(String key, {bool force = false}) async {
    if (key.isEmpty) return;
    if (!force && _chapterRecordsKey == key) return;
    _chapterRecordsKey = key;
    try {
      final records = await context.read<BookmarkProvider>().chapterRecordsFor(key);
      if (!mounted || _chapterRecordsKey != key) return;
      setState(() => _chapterRecords = records);
    } catch (_) {}
  }

  /// Opens the extension list so the user can install the missing source.
  ///
  /// The extension browser has no query API, so this is the most specific
  /// destination available - there is no way to land on one extension.
  void _openExtensions() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const ExtensionsScreen()),
    );
  }

  /// Re-points a title whose own source is gone at another installed source.
  ///
  /// On demand by design: a restore keeps the stub instead of guessing, and
  /// only the user can say whether a search hit is the same work. Chapter ids
  /// belong to the old source and are dropped; the reading position carries
  /// over (see `SourceMatcher.migrateToSource`).
  Future<void> _matchToAnotherSource(String bookmarkKey) async {
    final bookmarks = context.read<BookmarkProvider>();
    final bookmark = bookmarks.progressFor(bookmarkKey);
    if (bookmark == null) return;

    final matcher = SourceMatcher(
      sources: context.read<CatalogProvider>().orderedSources,
      existingBookmarks: bookmarks.items,
    );
    final match = await showKomaGlassSheet<SourceMatch>(
      context: context,
      title: 'Match to another source',
      maxHeightFactor: 0.75,
      builder: (_) => MatchSourceSheet(bookmark: bookmark, matcher: matcher),
    );
    if (match == null || !mounted) return;

    final migrated = matcher.migrateToSource(bookmark, match);
    await bookmarks.restoreBookmarks([migrated]);
    // The stub has served its purpose: the library should show one entry.
    await bookmarks.remove(bookmark.key);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => const MangaDetailScreen(),
        settings: RouteSettings(arguments: DetailArgs(entry: match.entry)),
      ),
    );
  }

  /// The chapter ids of the active source, cached.
  @override
  Widget build(BuildContext context) {
    final args = ModalRoute.of(context)?.settings.arguments;
    final detailArgs = args is DetailArgs ? args : null;
    final entry = detailArgs?.entry ?? (args is SourceEntry ? args : null);
    final manga = detailArgs?.manga ?? (args is Manga ? args : null);
    if (manga == null && entry == null) {
      return const Scaffold(body: Center(child: Text('Missing title.')));
    }

    // Narrowed to a key-scoped context.select below once `bookmarkKey` is
    // resolved, so updates to unrelated titles never rebuild this screen.
    final bookmarks = context.read<BookmarkProvider>();

    // Only the source order is rendered here, but if an explicit entry comes
    // from a community extension not yet present in orderedSources, dynamically
    // resolve it so the title's originating source is always present.
    final catalog = context.watch<CatalogProvider>();
    // Tapped suggestions (entry == null) respect Enabled Languages so hidden-
    // language extensions are not hammered or auto-selected; explicit saved
    // entries keep resolving against all registered sources.
    final orderedSources =
        entry == null ? catalog.visibleOrderedSources : catalog.orderedSources;
    final preferredSourceId = detailArgs?.preferredSourceId;
    final List<ChapterSource> sources;
    if (entry != null && !orderedSources.any((s) => s.id == entry.sourceId)) {
      final fallback = catalog.sourceFor(entry.sourceId);
      sources = fallback != null ? [fallback, ...orderedSources] : orderedSources;
    } else if (entry == null &&
        preferredSourceId != null &&
        preferredSourceId.isNotEmpty) {
      final preferred = catalog.sourceFor(preferredSourceId);
      if (preferred != null) {
        sources = [
          preferred,
          ...orderedSources.where((s) => s.id != preferredSourceId),
        ];
      } else {
        sources = orderedSources;
      }
    } else {
      sources = orderedSources;
    }

    // A title restored from a backup can point at a source this device cannot
    // run. That is a state to explain, not an empty chapter list - and the
    // Continue button must not pretend the title is readable.
    final missingSourceId = entry != null &&
            entry.sourceId.startsWith('mihon_') &&
            !catalog.sources.any((s) => s.id == entry.sourceId)
        ? entry.sourceId
        : null;
    final missingSourceLabel = missingSourceId == null
        ? ''
        : (_stubSources.forSourceId(missingSourceId)?.label ?? '');
    // The stub's library key, so the match action can read its progress.
    final missingSourceBookmarkKey = missingSourceId == null
        ? ''
        : canonicalKeyForSource(missingSourceId, entry?.key ?? '',
            fallback: '');

    // Reading position saved by the reader for any title.
    _loadUnifiedMetadata(
      manga,
      entry,
      anilistId: detailArgs?.anilistId,
      initialMetadata: detailArgs?.initialMetadata,
    );
    _loadChapters(
      manga,
      entry,
      sources,
      preferredSourceId: preferredSourceId,
      anilistId: detailArgs?.anilistId,
    );
    final activeSource = sources.firstWhere(
      (s) => s.id == _selectedSourceId && _chaptersBySource.containsKey(s.id),
      orElse: () => sources.firstWhere(
        (s) => _chaptersBySource.containsKey(s.id),
        orElse: () => sources.firstWhere(
          (s) => entry != null && s.id == entry.sourceId,
          orElse: () => sources.first,
        ),
      ),
    );
    final chaptersForSource =
        _chaptersBySource[activeSource.id] ?? const <Chapter>[];
    // Enriched entry wins once details() has responded.
    SourceEntry? candidateEntry =
        _entriesBySource[activeSource.id] ?? entry;
    if (candidateEntry == null && manga != null) {
      final downloadStore = DownloadAwareCacheManager.instance?.store;
      final matchedKey = downloadStore?.findKeyByTitle(manga.displayTitle);
      if (matchedKey != null) {
        candidateEntry = downloadStore?.sourceEntryFor(matchedKey);
      }
    }
    final activeEntry = candidateEntry;

    // Search hits the matcher refused, in the order their sources rank them.
    // They are what turns "no source carries this title" into a pick the
    // reader can act on.
    final nearMissCandidates = <NearMissCandidate>[];
    for (final nearMiss in _nearMissHits.entries) {
      final nearMissSource = _sourceForId(sources, nearMiss.key);
      if (nearMissSource == null) continue;
      for (final hit in nearMiss.value) {
        nearMissCandidates.add(
          NearMissCandidate(source: nearMissSource, entry: hit),
        );
      }
    }
    final matchTitles = manga == null
        ? const <String>[]
        : _matchTitleCandidates(manga, withSynonyms: false);

    // Similar series is source-native and best-effort. Gate post-frame
    // scheduling by key so scrolling/selection rebuilds don't queue no-ops.
    final resolvedAnilistId =
        (detailArgs?.anilistId != null && detailArgs!.anilistId! > 0)
            ? detailArgs.anilistId
            : (_metadata != null && _metadata!.id > 0 ? _metadata!.id : null);
    if (activeEntry != null) {
      final expectedSimilarKey = '${activeSource.id}:${activeEntry.key}';
      if (_similarKey != expectedSimilarKey) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _loadSimilar(
              activeSource,
              activeEntry,
              anilistId: resolvedAnilistId,
            );
          }
        });
      }
      if (_similarEntries.isEmpty &&
          !_similarLoading &&
          !_suggestionsLoading) {
        final suggestionTitle = (_metadata?.displayTitle().isNotEmpty ?? false)
            ? _metadata!.displayTitle()
            : activeEntry.title;
        final expectedSuggestionsKey = _suggestionsRequestKey(
          activeSource,
          activeEntry,
          suggestionTitle,
          anilistId: resolvedAnilistId,
        );
        final needsReload = _suggestionsKey != expectedSuggestionsKey &&
            (resolvedAnilistId != null ||
                _suggestionsBundle == null ||
                _suggestionsBundle!.isEmpty);
        if (needsReload) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && _similarEntries.isEmpty && !_similarLoading) {
              _loadSuggestions(
                activeSource,
                activeEntry,
                suggestionTitle,
                anilistId: resolvedAnilistId,
              );
            }
          });
        }
      }
    } else if (manga != null) {
      final expectedSuggestionsKey = _suggestionsRequestKey(
        activeSource,
        null,
        manga.displayTitle,
        anilistId: resolvedAnilistId,
      );
      if (_suggestionsKey != expectedSuggestionsKey && !_suggestionsLoading) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            _loadSuggestions(
              activeSource,
              null,
              manga.displayTitle,
              anilistId: resolvedAnilistId,
            );
          }
        });
      }
    } else if (_similarEntries.isNotEmpty || _similarLoading) {
      // No active entry (still resolving) - clear stale similar.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _similarKey = null;
          _similarEntries = [];
          _similarLoading = false;
          setState(() {});
        }
      });
    }

    final meta = _metadata;
    final display = meta != null
        ? Manga(
            id: manga?.id ?? (meta.id > 0 ? meta.id : 0),
            title: meta.displayTitle(),
            titleEnglish: meta.titleEnglish.isNotEmpty ? meta.titleEnglish : null,
            coverUrl: meta.coverUrl.isNotEmpty
                ? meta.coverUrl
                : (activeEntry?.coverUrl ?? entry?.coverUrl ?? manga?.coverUrl ?? ''),
            synopsis: meta.description.isNotEmpty
                ? meta.description
                : (activeEntry?.description ?? entry?.description ?? manga?.synopsis),
            authors: meta.authors.isNotEmpty
                ? meta.authors
                : (activeEntry?.authors ?? entry?.authors ?? manga?.authors ?? const []),
            artists: meta.artists.isNotEmpty
                ? meta.artists
                : (activeEntry?.artists ?? entry?.artists ?? manga?.artists ?? const []),
            genres: meta.genres.isNotEmpty
                ? meta.genres
                : (activeEntry?.genres ?? entry?.genres ?? manga?.genres ?? const []),
            status: meta.status.isNotEmpty
                ? meta.status
                : (activeEntry?.status ?? entry?.status ?? manga?.status),
            score: meta.averageScore != null && meta.averageScore! > 0
                ? meta.averageScore! / 10.0
                : (manga?.score ?? 0.0),
            chapters: meta.totalChapters ?? manga?.chapters,
            volumes: manga?.volumes,
          )
        : (manga != null
            ? _resolved ?? manga
            : Manga(
                id: 0,
                title: activeEntry?.title ?? entry!.title,
                coverUrl: activeEntry?.coverUrl ?? entry!.coverUrl,
                synopsis:
                    activeEntry?.description ?? entry?.description,
                authors: activeEntry?.authors ?? const [],
                artists: activeEntry?.artists ?? const [],
                genres: activeEntry?.genres ?? const [],
                status: activeEntry?.status,
              ));
    final bool hasCreatorInfo =
        display.authors.isNotEmpty || display.artists.isNotEmpty;
    final bool hasSynopsis = display.synopsis?.trim().isNotEmpty ?? false;
    final bool hasGenres = display.genres.isNotEmpty;
    final bool detailsPending = _detailsLoading || (entry == null && _resolved == null);
    final bool genresLoading = !hasGenres && detailsPending;
    final bool authorCardLoading = !hasCreatorInfo && detailsPending;
    final bool synopsisLoading = !hasSynopsis && detailsPending;
    final heroTag = detailArgs?.heroTag ??
        coverHeroTag(
          sourceId: entry?.sourceId ?? activeEntry?.sourceId ?? '',
          key: entry?.key ?? activeEntry?.key ?? '',
          malId: manga?.id,
        );
    // Jikan-opened screens enrich with the full MAL record once it arrives;
    // entry-mode screens render pure source metadata. The provider is read
    // (not watched) here: the enriched record lands through the state's own
    // setState, so watching it would only add rebuilds.
    if (manga != null) _ensureResolved(manga);
    final effectiveMalId =
        (detailArgs?.anilistId ?? 0) > 0 ? 0 : (manga?.id ?? 0);
    // Bookmark identity follows whichever source tab is active so progress
    // and completion state match what the reader saved for that source.
    final bookmarkKey = activeEntry == null
        ? (manga != null && manga.id > 0
            ? Bookmark.keyFor(malId: manga.id)
            : '')
        : Bookmark.keyFor(
            prefix: activeSource.keyPrefix,
            key: activeEntry.key,
          );
    final (bookmark, isBookmarked) =
        context.select<BookmarkProvider, (Bookmark?, bool)>(
      (b) => (b.progressFor(bookmarkKey), b.isBookmarkedKey(bookmarkKey)),
    );
    if (bookmarkKey.isNotEmpty && _chapterRecordsKey != bookmarkKey) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _refreshChapterRecords(bookmarkKey);
      });
    }
    // The view sheet needs the active source's chapters (for the origins
    // it can filter on) and its bookmark key (for the saved default).
    _currentChapters = chaptersForSource;
    _currentBookmarkKey = bookmarkKey;
    final chapterView = _chapterViewFor(bookmarkKey);
    final currentStatus = bookmark?.status ?? '';
    // Local status names ('onHold') are NOT AniList wire values; parse
    // them through the local-name mapper so the pill can display them.
    final pillStatus = trackerStatusFromLocalName(currentStatus);
    // Titles linked to one or more trackers surface an interactive tracking pill
    // beside the status and rating pills. Selecting a compact signature keeps
    // rebuilds minimal during route transitions.
    final (
      linkedServicesSig,
      pendingServicesSig,
      resolvingServicesSig,
      trackedScore100,
      hasConnectedTracker,
    ) = context.select<TrackerProvider, (String, String, String, int, bool)>((provider) {
      final list = provider.mappingsForBookmark(bookmarkKey);
      final pending = provider.pendingAutoTrackServicesFor(bookmarkKey);
      final sig = [
        for (final m in list) m.tracker,
      ].join(',');
      final pendingSig = [
        for (final s in pending) s.id,
      ].join(',');
      final resolvingSig = [
        for (final s in pending)
          if (provider.isAutoTrackResolving(bookmarkKey, s)) s.id,
      ].join(',');
      final score = provider.settings.syncRatings && list.isNotEmpty
          ? list.first.score100.round()
          : 0;
      return (sig, pendingSig, resolvingSig, score, provider.hasAnyConnectedTracker);
    });
    final linkedServices = linkedServicesSig.isEmpty
        ? const <TrackerServiceId>[]
        : [
            for (final raw in linkedServicesSig.split(','))
              ?TrackerServiceId.tryParse(raw),
          ];
    final pendingAutoTrackServices = pendingServicesSig.isEmpty
        ? const <TrackerServiceId>[]
        : [
            for (final raw in pendingServicesSig.split(','))
              ?TrackerServiceId.tryParse(raw),
          ];
    final isActivelyResolvingAutoTrack = resolvingServicesSig.isNotEmpty;
    final displayedTrackerServices = [
      for (final s in TrackerServiceId.values)
        if (linkedServices.contains(s) || pendingAutoTrackServices.contains(s))
          s,
    ];
    final currentScore100 =
        (bookmark?.score100 ?? 0) > 0 ? bookmark!.score100 : trackedScore100;

    // Chapters that survive the active reading filters (origin + downloadedOnly)
    // and chapters currently visible in the list (also respecting unreadOnly).
    final readingChapters =
        _readingChaptersFor(chaptersForSource, bookmarkKey, chapterView);
    final visibleChapters = filterChaptersForView(
      chaptersForSource,
      chapterView,
      isRead: (c) => bookmark?.isChapterCompleted(c.id) ?? false,
      isDownloaded: (c) => _isChapterDownloaded(bookmarkKey, c),
      isBookmarked: (c) => _chapterRecords[c.id]?.bookmarked ?? false,
    );

    // Resume anchor shared by the Continue button and the chapter list: a
    // pinned chapter outranks the last-read one when both exist, resolved
    // within [readingChapters] so hidden releases are never opened.
    final resumeIndex = bookmark == null || readingChapters.isEmpty
        ? 0
        : resolveFilteredResumeIndex(
            filteredChapters: readingChapters,
            allChapters: chaptersForSource,
            pinnedChapterId: bookmark.pinnedChapterId,
            pinnedChapterIndex: bookmark.pinnedChapterIndex,
            lastChapterId: bookmark.lastChapterId,
            lastChapterIndex: bookmark.lastChapterIndex,
          );
    // The saved page belongs to the last-read chapter only, so resuming
    // into a pin or release-switched chapter starts from its first page.
    final resumePage = bookmark != null &&
            resumeIndex >= 0 &&
            resumeIndex < readingChapters.length
        ? readingChapters[resumeIndex].id == bookmark.lastChapterId
            ? bookmark.page
            : 0
        : 0;
    // The floating button reads Continue once a resume destination exists,
    // Start otherwise. The RESOLVED resume index (pin outranks last-read)
    // is what travels to the reader below, so tapping always opens the
    // actual destination.
    final resumeChapter = bookmark != null &&
            (bookmark.hasProgress || bookmark.pinnedChapterId.isNotEmpty) &&
            resumeIndex >= 0 &&
            resumeIndex < readingChapters.length
        ? readingChapters[resumeIndex]
        : null;
    // A chapter that is already finished resumes from its first page: its
    // saved position is its LAST page, which sits right next to the FINISHED
    // transition, so resuming there opens the reader onto the panel and looks
    // like the chapter never started. Chapters parked at their end by an older
    // build (the offline open used to record the last page on every mount) are
    // healed the same way, without touching a mid-chapter position in a
    // chapter the reader is re-reading.
    final fabPage = resumeChapter != null &&
            bookmark != null &&
            resumeChapter.id == bookmark.lastChapterId &&
            bookmark.isChapterCompleted(resumeChapter.id) &&
            bookmark.totalPages > 0 &&
            bookmark.page >= bookmark.totalPages - 1
        ? 0
        : resumePage;
    final resumeLabel = resumeChapter != null
        ? resumeChapter.label
        : ((bookmark?.hasProgress ?? false)
            ? (bookmark!.lastChapterLabel.isNotEmpty
                ? formatCompactChapterLabel(
                    number: 0,
                    title: bookmark.lastChapterLabel,
                  )
                : 'Ch. ?')
            : null);

    // Newest chapter publish date on the active source - powers the
    // "Updated at" row on the details card. Hidden until the chapter list
    // (with dates) has landed.
    DateTime? updatedAt;
    for (final c in chaptersForSource) {
      final d = c.publishedAt;
      if (d != null && (updatedAt == null || d.isAfter(updatedAt))) {
        updatedAt = d;
      }
    }

    final screenHeight = MediaQuery.sizeOf(context).height;
    final backdropHeight = (screenHeight * 0.52).clamp(320.0, 520.0);
    final colors = context.komaColors;

    final hardwareTop = MediaQuery.viewPaddingOf(context).top;
    if (hardwareTop > 0) {
      _lockedTopPadding = hardwareTop;
    }
    final topInset = _lockedTopPadding ?? hardwareTop;

    final hardwareBottom = MediaQuery.viewPaddingOf(context).bottom;
    if (hardwareBottom > 0) {
      _lockedBottomPadding = hardwareBottom;
    }
    final bottomInset = (_lockedBottomPadding ?? hardwareBottom) + 90;

    bool dynamicCoverTheme = false;
    CoverPaletteStyle coverPaletteStyle = CoverPaletteStyle.tonalSpot;
    bool pureBlack = false;
    try {
      final prefs = context.select<
          ThemeProvider?,
          ({bool dynamicCover, CoverPaletteStyle style, bool pureBlack})>(
        (t) => (
          dynamicCover: t?.dynamicCoverTheme ?? false,
          style: t?.coverPaletteStyle ?? CoverPaletteStyle.tonalSpot,
          pureBlack: t?.pureBlack ?? false,
        ),
      );
      dynamicCoverTheme = prefs.dynamicCover;
      coverPaletteStyle = prefs.style;
      pureBlack = prefs.pureBlack;
    } catch (_) {}

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final headerIconColor = isDark ? Colors.white : colors.textPrimary;

    return CoverThemeScope(
      coverUrl: display.coverUrl,
      cacheKey: bookmarkKey,
      enabled: dynamicCoverTheme,
      style: coverPaletteStyle,
      pureBlack: pureBlack,
      child: RepaintBoundary(
      child: PopScope(
        canPop: !_chapterSelecting,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop && _chapterSelecting) _endChapterSelection();
        },
        child: Scaffold(
        primary: false,
        resizeToAvoidBottomInset: false,
        backgroundColor: colors.background,
      floatingActionButtonLocation: FloatingActionButtonLocation.endFloat,
      // Keep the FAB MOUNTED while the selection bar is up (hidden, not
      // unmounted): a null <-> widget swap remounts it and replays its
      // entrance morph every time the bar closes, which reads as a glitch.
      floatingActionButton: Visibility(
        visible: !_chapterSelecting,
        maintainState: true,
        child: ValueListenableBuilder<bool>(
          valueListenable: _isFabExpanded,
          builder: (context, expanded, _) => _DetailContinueFab(
            key: const Key('detail_continue_fab'),
            expanded: expanded,
            enabled: activeEntry != null && missingSourceId == null,
            enter: _enter,
            resumeLabel: resumeLabel,
            onPressed: activeEntry == null || missingSourceId != null
                ? null
                : () => _openReader(
                      source: activeSource,
                      entry: activeEntry,
                      // Passing the chapter itself makes the reader resolve it
                      // by id, so a background list refresh between build and
                      // tap cannot point the index at another chapter.
                      initialChapter: resumeChapter,
                      initialChapterIndex:
                          readingChapters.isEmpty ? null : resumeIndex,
                      initialPage: readingChapters.isEmpty ? 0 : fabPage,
                    ),
          ),
        ),
      ),
      body: Stack(
        children: [
          // Frosted glass cover backdrop dissolving smoothly into page background
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: backdropHeight,
            child: IgnorePointer(
              child: _GlassCoverBackdrop(
                coverUrl: display.coverUrl,
                height: backdropHeight,
                nativeSourceId: mihonNativeSourceIdFrom(activeSource.id),
              ),
            ),
          ),
          // Positioned.fill: the scroll viewport must span the whole
          // body, or a short page would shrink the Stack and un-anchor
          // the floating selection bar below.
          Positioned.fill(
            child: RefreshIndicator(
              color: colors.primary,
              backgroundColor: colors.surfaceHigh,
              edgeOffset: topInset,
              onRefresh: () => _forceRefreshSeries(
                manga: manga,
                entry: entry,
                sources: sources,
                preferredSourceId: preferredSourceId,
                anilistId: detailArgs?.anilistId,
              ),
              child: CustomScrollView(
                controller: _scrollController,
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                SliverPadding(
                  padding: EdgeInsets.only(
                    top: topInset,
                    bottom: bottomInset,
                  ),
                  sliver: SliverList(
                    delegate: SliverChildListDelegate([
                  AppTopBar(
                      title: '',
                      // Compact circular glass back disc centered in a 48dp hit
                      // target; white over dark backdrops, dark ink in Light mode.
                      backVisualSize: 40,
                      backIconColor: headerIconColor,
                      // The detail screen owns its download affordances
                      // (per-chapter badges + the bulk action bar), so the
                      // global queue button would only crowd the top bar.
                      showDownloads: false,
                      // Every details screen can save: source-entry routes
                      // toggle under the active source's scoped key, legacy
                      // Manga routes keep their Jikan identity.
                      actions: [
                        if (activeEntry != null)
                          _BookmarkButton.entryMode(
                            bookmarkKey: bookmarkKey,
                            sourceId: activeSource.id,
                            sourceKey: activeEntry.key,
                            entryTitle: display.displayTitle,
                            entryCoverUrl: display.coverUrl,
                            malId: effectiveMalId,
                          )
                        else if (manga != null)
                          _BookmarkButton.mangaMode(manga: manga),
                        // Filter / Sort / Display for the chapter list -
                        // the same affordance Mihon puts on its title page.
                        IconButton(
                          icon: Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Icon(
                                Icons.tune_rounded,
                                color: headerIconColor,
                              ),
                              if (chapterView.isFiltered)
                                Positioned(
                                  right: -2,
                                  top: -2,
                                  child: Container(
                                    key: const ValueKey(
                                        'chapter_view_active_dot'),
                                    width: 7,
                                    height: 7,
                                    decoration: BoxDecoration(
                                      color: isDark
                                          ? Colors.white
                                          : colors.primary,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          tooltip: 'Chapter filters, sort and display',
                          onPressed: _openChapterViewSheet,
                        ),
                        PopupMenuButton<String>(
                          icon: Icon(
                            Icons.more_vert_rounded,
                            color: headerIconColor,
                          ),
                          tooltip: 'More actions',
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                            side: BorderSide(
                              color: context.komaHairline(
                                Theme.of(context).brightness == Brightness.dark
                                    ? Colors.white.withValues(alpha: 0.12)
                                    : Colors.black.withValues(alpha: 0.08),
                              ),
                              width: 1,
                            ),
                          ),
                          color: colors.surfaceHigh,
                          elevation: 8,
                          shadowColor: Colors.black.withValues(alpha: 0.35),
                          onSelected: (value) async {
                            switch (value) {
                              case 'solve':
                                final adapter = activeSource is MihonSourceAdapter
                                    ? activeSource
                                    : null;
                                if (adapter == null) break;
                                final solved = await solveCloudflareForSource(
                                  context,
                                  adapter,
                                  url: _seriesUrlFor(activeSource, activeEntry),
                                  title: display.displayTitle,
                                );
                                if (!context.mounted) return;
                                if (solved) {
                                  _retryChapters();
                                } else {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                        'The challenge is still blocking this source.',
                                      ),
                                    ),
                                  );
                                }
                                break;
                              case 'migrate':
                                if (activeEntry != null) {
                                  unawaited(showMigrationSheet(
                                    context: context,
                                    originEntry: activeEntry,
                                    originBookmark: bookmark,
                                    sourceChapters: chaptersForSource,
                                    onMigrated: (newBookmark, newEntry) {
                                      if (!mounted) return;
                                      Navigator.of(context).pushReplacement(
                                        MaterialPageRoute<void>(
                                          builder: (_) =>
                                              const MangaDetailScreen(),
                                          settings: RouteSettings(
                                            arguments: DetailArgs(
                                              entry: newEntry,
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ));
                                }
                                break;
                              case 'web':
                                final webUrl = _seriesUrlFor(activeSource, activeEntry);
                                if (webUrl != null) {
                                  unawaited(_openSeriesPage(
                                    activeSource,
                                    activeEntry,
                                    display.displayTitle,
                                  ));
                                }
                                break;
                              case 'suggestions':
                                Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => SuggestionsScreen(
                                      baseTitle: display.displayTitle,
                                      initialBundle: _suggestionsBundle,
                                      anilistId: (detailArgs?.anilistId != null &&
                                              detailArgs!.anilistId! > 0)
                                          ? detailArgs.anilistId
                                          : (_metadata != null &&
                                                  _metadata!.id > 0
                                              ? _metadata!.id
                                              : null),
                                      preferredSourceId: activeSource.id,
                                      sourceEntry: activeEntry,
                                    ),
                                  ),
                                );
                                break;
                              case 'share':
                                final shareUrl = _seriesUrlFor(activeSource, activeEntry);
                                if (shareUrl != null) {
                                  unawaited(SharePlus.instance.share(
                                    ShareParams(text: shareUrl),
                                  ));
                                }
                                break;
                            }
                          },
                          itemBuilder: (ctx) => [
                            if (activeSource is MihonSourceAdapter &&
                                (_chaptersError
                                        ?.toLowerCase()
                                        .contains('cloudflare') ??
                                    false))
                              const PopupMenuItem<String>(
                                value: 'solve',
                                child: Row(
                                  children: [
                                    Icon(Icons.shield_outlined, size: 20),
                                    SizedBox(width: 10),
                                    Expanded(
                                      child: Text('Solve Cloudflare challenge'),
                                    ),
                                  ],
                                ),
                              ),
                            const PopupMenuItem<String>(
                              value: 'suggestions',
                              child: Row(
                                children: [
                                  Icon(Icons.recommend_outlined, size: 20),
                                  SizedBox(width: 10),
                                  Expanded(child: Text('Suggestions')),
                                ],
                              ),
                            ),
                            const PopupMenuItem<String>(
                              value: 'migrate',
                              child: Row(
                                children: [
                                  Icon(Icons.swap_horiz_rounded, size: 20),
                                  SizedBox(width: 10),
                                  Expanded(child: Text('Migrate source')),
                                ],
                              ),
                            ),
                            if (_seriesUrlFor(activeSource, activeEntry) != null) ...[
                              const PopupMenuItem<String>(
                                value: 'web',
                                child: Row(
                                  children: [
                                    Icon(Icons.open_in_new_rounded, size: 20),
                                    SizedBox(width: 10),
                                    Expanded(child: Text('Open series page')),
                                  ],
                                ),
                              ),
                              const PopupMenuItem<String>(
                                value: 'share',
                                child: Row(
                                  children: [
                                    Icon(Icons.share_rounded, size: 20),
                                    SizedBox(width: 10),
                                    Expanded(child: Text('Share series')),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                    _TitleBlock(
                      manga: display,
                      heroTag: heroTag,
                      activeSourceName: activeSource.name,
                      nativeSourceId: mihonNativeSourceIdFrom(activeSource.id),
                    ),
                    display.genres.isNotEmpty
                        ? _SmoothContentReveal(
                            child: _MetaChips(manga: display),
                          )
                        : (genresLoading
                            ? const _MetaChipsSkeleton()
                            : const SizedBox.shrink()),
                    _DetailsCard(
                      manga: display,
                      loading: authorCardLoading,
                      chaptersLoading: _chaptersLoading,
                      updatedAt: updatedAt,
                    ),
                    display.synopsis?.isNotEmpty == true
                        ? _SmoothContentReveal(
                            child: _Synopsis(
                              synopsis: display.synopsis!,
                              expanded: _synopsisExpanded,
                              onToggle: _toggleSynopsis,
                            ),
                          )
                        : (synopsisLoading
                            ? const _SynopsisSkeleton()
                            : const SizedBox.shrink()),
                    const SizedBox(height: 18),
                    Padding(
                      // Same 20dp horizontal inset as the surrounding blocks
                      // (_TitleBlock/_MetaChips/_DetailsCard/_ChaptersCard) so
                      // the tracker + status + rating pills stay on one clean
                      // row without overflowing or pushing Rate off-screen.
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
                      child: Row(
                        children: [
                          if (isBookmarked &&
                              (displayedTrackerServices.isNotEmpty ||
                                  hasConnectedTracker)) ...[
                            PressableScale(
                              onTap: () => showMangaTrackingSheet(
                                context,
                                bookmarkKey: bookmarkKey,
                                title: display.displayTitle,
                              ),
                              child: Container(
                                key: const Key('detail_tracking_button'),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: colors.surfaceHigh,
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (displayedTrackerServices.isEmpty) ...[
                                      Icon(
                                        Icons.sync_rounded,
                                        size: 15,
                                        color: colors.textMuted,
                                      ),
                                      const SizedBox(width: 5),
                                      Text(
                                        'Track',
                                        style: context.komaText.label.copyWith(
                                          color: colors.textMuted,
                                        ),
                                      ),
                                    ] else if (displayedTrackerServices.length ==
                                        1) ...[
                                      TrackerLogo(
                                        service: displayedTrackerServices.first,
                                        size: 16,
                                        borderRadius: 4,
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        displayedTrackerServices
                                            .first.shortLabel,
                                        style: KomaText.label,
                                      ),
                                      if (pendingAutoTrackServices
                                          .isNotEmpty) ...[
                                        const SizedBox(width: 5),
                                        if (isActivelyResolvingAutoTrack)
                                          SizedBox(
                                            key: const Key(
                                              'detail_tracking_pending_indicator',
                                            ),
                                            width: 10,
                                            height: 10,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 1.5,
                                              color: colors.textMuted,
                                            ),
                                          )
                                        else
                                          Icon(
                                            Icons.schedule_rounded,
                                            key: const Key(
                                              'detail_tracking_queued_indicator',
                                            ),
                                            size: 12,
                                            color: colors.textMuted,
                                          ),
                                      ],
                                    ] else ...[
                                      Builder(
                                        builder: (context) {
                                          final shown =
                                              displayedTrackerServices.length >
                                                      3
                                                  ? 3
                                                  : displayedTrackerServices
                                                      .length;
                                          const double cardSize = 18;
                                          const double step = 11;
                                          final double stackWidth =
                                              cardSize + (shown - 1) * step;
                                          return SizedBox(
                                            width: stackWidth,
                                            height: cardSize,
                                            child: Stack(
                                              clipBehavior: Clip.none,
                                              children: [
                                                for (var i = 0; i < shown; i++)
                                                  Positioned(
                                                    left: i * step,
                                                    child: Container(
                                                      width: cardSize,
                                                      height: cardSize,
                                                      padding:
                                                          const EdgeInsets.all(
                                                              1.5),
                                                      decoration: BoxDecoration(
                                                        color:
                                                            colors.surfaceHigh,
                                                        borderRadius:
                                                            BorderRadius
                                                                .circular(5.5),
                                                      ),
                                                      child: TrackerLogo(
                                                        service:
                                                            displayedTrackerServices[
                                                                i],
                                                        size: cardSize - 3,
                                                        borderRadius: 4,
                                                      ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          );
                                        },
                                      ),
                                      const SizedBox(width: 6),
                                      const Text(
                                        'Trackers',
                                        style: KomaText.label,
                                      ),
                                      if (pendingAutoTrackServices
                                          .isNotEmpty) ...[
                                        const SizedBox(width: 5),
                                        if (isActivelyResolvingAutoTrack)
                                          SizedBox(
                                            key: const Key(
                                              'detail_tracking_pending_indicator',
                                            ),
                                            width: 10,
                                            height: 10,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 1.5,
                                              color: colors.textMuted,
                                            ),
                                          )
                                        else
                                          Icon(
                                            Icons.schedule_rounded,
                                            key: const Key(
                                              'detail_tracking_queued_indicator',
                                            ),
                                            size: 12,
                                            color: colors.textMuted,
                                          ),
                                      ],
                                    ],
                                  ],
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                          ],
                          Flexible(
                            child: PressableScale(
                              onTap: () {
                              final tracker = context.read<TrackerProvider>();
                              _showStatusSheet(
                                  context,
                                  currentStatus,
                                  bookmarks.isBookmarkedKey(bookmarkKey),
                                  (status, saveToLibrary) async {
                                if (saveToLibrary &&
                                    !bookmarks.isBookmarkedKey(bookmarkKey)) {
                                  if (activeEntry != null) {
                                    await bookmarks.toggleEntry(
                                      key: bookmarkKey,
                                      sourceId: activeEntry.sourceId,
                                      sourceKey: activeEntry.key,
                                      title: display.displayTitle,
                                      coverUrl: display.coverUrl,
                                      malId: effectiveMalId,
                                    );
                                  } else if (manga != null) {
                                    await bookmarks.toggle(manga);
                                  }
                                }
                                await bookmarks.setStatus(
                                    key: bookmarkKey, status: status);
                                final parsed = TrackerStatus.values
                                    .where((s) => s.name == status)
                                    .firstOrNull;
                                // Mirror to AniList whenever connected -
                                // mapped titles push directly, unmapped ones
                                // get auto-tracked (AniList id from the
                                // entry, else a strict title search).
                                final resolvedAniListId =
                                    activeEntry?.externalIds['al'] ??
                                        ((detailArgs?.anilistId ?? 0) > 0
                                            ? '${detailArgs!.anilistId}'
                                            : (_metadata != null &&
                                                    _metadata!.id > 0
                                                ? '${_metadata!.id}'
                                                : null));
                                if (parsed != null) {
                                  if (tracker.hasAnyConnectedTracker) {
                                    unawaited(tracker
                                        .statusAndTrackIfNeeded(
                                          bookmarkKey: bookmarkKey,
                                          status: parsed,
                                          title: activeEntry?.title ??
                                              bookmark?.title ??
                                              display.title,
                                          externalAniListId:
                                              resolvedAniListId,
                                          sourceId: activeEntry?.sourceId,
                                          sourceKey: activeEntry?.key,
                                        )
                                        .catchError((_) {}));
                                  }
                                }
                                if (mounted) {
                                  setState(() {});
                                }
                              });
                            },
                            child: Container(
                              key: const Key('status-button'),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: currentStatus.isEmpty
                                    ? colors.surfaceHigh
                                    : colors.primary
                                        .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Flexible(
                                    child: Text(
                                      pillStatus == null
                                          ? 'Set status'
                                          : trackerStatusLabel(pillStatus),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: context.komaText.label.copyWith(
                                        color: pillStatus == null
                                            ? colors.textMuted
                                            : colors.primary,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 3),
                                  Icon(Icons.keyboard_arrow_down_rounded,
                                      // 16dp matches the AniList mark and rating
                                      // star beside it so all three pills share
                                      // one height cleanly.
                                      size: 16,
                                      color: pillStatus == null
                                          ? colors.textMuted
                                          : colors.primary),
                                ],
                              ),
                            ),
                          ),
                          ),
                          const SizedBox(width: 6),
                          PressableScale(
                            onTap: () {
                              final tracker = context.read<TrackerProvider>();
                              _showRatingSheet(
                                context,
                                title: display.displayTitle,
                                currentScore100: currentScore100,
                                isBookmarked:
                                    bookmarks.isBookmarkedKey(bookmarkKey),
                                onSave: (score100, saveToLibrary) async {
                                  if (saveToLibrary &&
                                      score100 > 0 &&
                                      !bookmarks
                                          .isBookmarkedKey(bookmarkKey)) {
                                    if (activeEntry != null) {
                                      await bookmarks.toggleEntry(
                                        key: bookmarkKey,
                                        sourceId: activeEntry.sourceId,
                                        sourceKey: activeEntry.key,
                                        title: display.displayTitle,
                                        coverUrl: display.coverUrl,
                                        malId: effectiveMalId,
                                      );
                                    } else if (manga != null) {
                                      await bookmarks.toggle(manga);
                                    }
                                  }
                                  await bookmarks.setRating(
                                    key: bookmarkKey,
                                    score100: score100,
                                  );
                                  if (tracker.hasAnyConnectedTracker &&
                                      tracker.settings.syncRatings) {
                                    unawaited(tracker
                                        .rateAndTrackIfNeeded(
                                          bookmarkKey: bookmarkKey,
                                          score100: score100,
                                          title: activeEntry?.title ??
                                              bookmark?.title ??
                                              display.title,
                                          externalAniListId:
                                              activeEntry?.externalIds['al'],
                                          sourceId: activeEntry?.sourceId,
                                          sourceKey: activeEntry?.key,
                                        )
                                        .catchError((_) {}));
                                  }
                                  if (mounted) {
                                    setState(() {});
                                  }
                                },
                              );
                            },
                            child: Container(
                              key: const Key('rating-button'),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: currentScore100 > 0
                                    ? AppColors.warning.withValues(alpha: 0.14)
                                    : colors.surfaceHigh,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    currentScore100 > 0
                                        ? Icons.star_rounded
                                        : Icons.star_outline_rounded,
                                    size: 16,
                                    color: currentScore100 > 0
                                        ? AppColors.warning
                                        : colors.textMuted,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    _formatRatingLabel(currentScore100),
                                    style: context.komaText.label.copyWith(
                                      color: currentScore100 > 0
                                          ? AppColors.warning
                                          : colors.textMuted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    _ChaptersCard(
                      chapters: chaptersForSource.isEmpty ? null : chaptersForSource,
                      loading: _chaptersLoading,
                      missingSource: missingSourceId != null,
                      missingSourceLabel: missingSourceLabel,
                      onOpenExtensions:
                          missingSourceId == null ? null : _openExtensions,
                      onMatchSource: missingSourceId == null
                          ? null
                          : () => _matchToAnotherSource(
                                missingSourceBookmarkKey,
                              ),
                      error: _chaptersError ??
                          (activeEntry == null
                              ? (nearMissCandidates.isEmpty
                                  ? 'No source carries this title yet.'
                                  : 'No exact match found.')
                              : null),
                      errorHint: activeEntry == null && _chaptersError == null
                          ? (nearMissCandidates.isNotEmpty
                              ? _nearMissHint(nearMissCandidates)
                              : 'Sources may list this comic under an alternate English or Romaji title. Search across your sources or install another extension.')
                          : null,
                      nearMissPreview: activeEntry == null &&
                              _chaptersError == null &&
                              nearMissCandidates.isNotEmpty
                          ? nearMissCandidates.take(3).toList()
                          : const [],
                      onPickNearMiss: nearMissCandidates.isEmpty
                          ? null
                          : (picked) => unawaited(
                                _adoptNearMiss(
                                  picked.source,
                                  picked.entry,
                                  titles: matchTitles,
                                ),
                              ),
                      errorActionLabel: nearMissCandidates.isEmpty
                          ? null
                          : 'Choose the right title',
                      onErrorAction: nearMissCandidates.isEmpty
                          ? null
                          : () => _openNearMissPicker(
                                title: display.displayTitle,
                                candidates: nearMissCandidates,
                                matchTitles: matchTitles,
                              ),
                      onRetry: _retryChapters,
                      onSearchAllSources: activeEntry == null && !_chaptersLoading
                          ? () => Navigator.of(context).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => SearchScreen(
                                    initialQuery: display.displayTitle,
                                  ),
                                ),
                              )
                          : null,
                      viewOptions: chapterView,
                      onViewOptionsChanged: (next) {
                        _endChapterSelection();
                        setState(() => _chapterView = next);
                      },
                      currentIndex: bookmark?.lastChapterIndex ?? -1,
                      currentChapterId: bookmark?.lastChapterId ?? '',
                      completedChapterIds:
                          bookmark?.completedChapterIds ?? const [],
                      chapterRecords: _chapterRecords,
                      pinnedChapterId: bookmark?.pinnedChapterId ?? '',
                      // Downloads speak the active source's bookmark key;
                      // legacy manga-mode routes (no entry) hide the UI.
                      downloadKey: activeEntry == null ? '' : bookmarkKey,
                      downloadSource: activeSource,
                      downloadEntry: activeEntry == null
                          ? null
                          : (activeEntry.coverUrl.trim().isNotEmpty ||
                                  display.coverUrl.trim().isEmpty
                              ? activeEntry
                              : activeEntry.copyWith(
                                  coverUrl: display.coverUrl,
                                )),
                      onDownloadEnqueued: activeEntry == null
                          ? null
                          : () => _persistOfflineSnapshotIfDownloaded(
                                bookmarkKey,
                                entry: activeEntry.coverUrl.trim().isNotEmpty ||
                                        display.coverUrl.trim().isEmpty
                                    ? activeEntry
                                    : activeEntry.copyWith(
                                        coverUrl: display.coverUrl,
                                      ),
                                chapters: chaptersForSource,
                              ),
                      selectedChapterIds: _selectedChapterIds,
                      onToggleSelectChapter: activeEntry == null
                          ? null
                          : _toggleChapterSelection,
                      onRangeSelectChapter: activeEntry == null
                          ? null
                          : (chapter) => _onRangeSelectChapter(
                              chapter, visibleChapters),
                      onClearChapterSelection: _endChapterSelection,
                      onOpenChapter: activeEntry == null
                          ? null
                          : (chapter) {
                              final rec = _chapterRecords[chapter.id];
                              final isCompleted = (rec?.read ?? false) ||
                                  (bookmark?.isChapterCompleted(chapter.id) ??
                                      false);
                              final parkedAtBookmarkEnd = bookmark != null &&
                                  chapter.id == bookmark.lastChapterId &&
                                  bookmark.totalPages > 0 &&
                                  bookmark.page >= bookmark.totalPages - 1;
                              final resumePage = isCompleted
                                  ? 0
                                  : (rec != null
                                      ? rec.lastPageRead
                                      : (chapter.id == bookmark?.lastChapterId &&
                                              !parkedAtBookmarkEnd
                                          ? bookmark!.page
                                          : 0));
                              _openReader(
                                source: activeSource,
                                entry: activeEntry,
                                initialChapter: chapter,
                                initialPage: resumePage,
                              );
                            },
                    ),
                    const SizedBox(height: 26),
                    if (_similarLoading) ...[
                      const SizedBox(height: 28),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 20),
                        child: SectionHeader(title: 'Similar Series'),
                      ),
                      const SizedBox(height: 14),
                      const _SimilarSeriesSkeleton(),
                    ] else if (_similarEntries.isNotEmpty) ...[
                      const SizedBox(height: 28),
                      const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 20),
                        child: SectionHeader(title: 'Similar Series'),
                      ),
                      const SizedBox(height: 14),
                      SourceEntryRail(
                        entries: _similarEntries,
                        enableHero: false,
                      ),
                    ] else if (_suggestionsLoading) ...[
                      const SizedBox(height: 28),
                      const SectionHeader(title: 'Suggestions'),
                      const SizedBox(height: 14),
                      const _SimilarSeriesSkeleton(),
                    ] else if (_suggestionsBundle != null) ...[
                      const SizedBox(height: 28),
                      SectionHeader(
                        title: 'Suggestions',
                        actionLabel:
                            _suggestionsBundle!.isNotEmpty ? 'See all' : null,
                        onAction: _suggestionsBundle!.isNotEmpty
                            ? () => Navigator.of(context).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) => SuggestionsScreen(
                                      baseTitle: display.displayTitle,
                                      initialBundle: _suggestionsBundle,
                                      anilistId:
                                          _suggestionsBundle!.anilistId > 0
                                              ? _suggestionsBundle!.anilistId
                                              : null,
                                      preferredSourceId: activeSource.id,
                                      sourceEntry: activeEntry,
                                    ),
                                  ),
                                )
                            : null,
                      ),
                      const SizedBox(height: 14),
                      if (_suggestionsBundle!.isNotEmpty)
                        _SuggestionsRail(
                          suggestions: _suggestionsBundle!.allMerged,
                          preferredSourceId: activeSource.id,
                          loadingMore: _suggestionsLoadingMore,
                        )
                      else
                        // An empty or failed lookup keeps its section: a title
                        // with no AniList neighbours today may have them next
                        // week, and a timeout has to be retryable in place.
                        _SuggestionsEmptyCard(
                          hasError: _suggestionsBundle!.hasError,
                          onRetry: () => _loadSuggestions(
                            activeSource,
                            activeEntry,
                            (_metadata?.displayTitle().isNotEmpty ?? false)
                                ? _metadata!.displayTitle()
                                : (activeEntry?.title ?? display.displayTitle),
                            anilistId: resolvedAnilistId,
                            forceRefresh: true,
                          ),
                        ),
                    ],
                    ]),
                  ),
                ),
              ],
            ),
            ),
          ),
          // Mihon-style Selection Top Bar: floating pill capsule anchored at the top
          // above the scroll view while chapter selection is active.
          if (_chapterSelecting &&
              activeEntry != null &&
              visibleChapters.isNotEmpty)
            Positioned(
              top: topInset + 8,
              left: 16,
              right: 16,
              child: KomaSpringPresence(
                visible: true,
                animateOnMount: true,
                slideOffset: const Offset(0, -0.35),
                initialScale: 0.95,
                child: Material(
                color: colors.surfaceHigh,
                elevation: 10,
                shadowColor: Colors.black.withValues(alpha: 0.40),
                borderRadius: BorderRadius.circular(28),
                child: Container(
                  height: 56,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(28),
                    border: Border.all(
                      color: context.komaHairline(
                        Colors.white.withValues(alpha: 0.10),
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Tooltip(
                        message: 'Clear selection',
                        child: PressableScale(
                          semanticLabel: 'Clear selection',
                          onTap: _endChapterSelection,
                          child: SizedBox(
                            key: const ValueKey('selection_close_button'),
                            width: 44,
                            height: 44,
                            child: Center(
                              child: Icon(Icons.close_rounded,
                                  size: 22, color: colors.textPrimary),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '${_selectedChapterIds.length} selected',
                          style: context.komaText.subtitle.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      Tooltip(
                        message: 'Invert selection',
                        child: PressableScale(
                          onTap: () =>
                              _invertChapterSelection(visibleChapters),
                          child: SizedBox(
                            key: const ValueKey('selection_invert_button'),
                            width: 40,
                            height: 40,
                            child: Center(
                              child: Icon(Icons.flip_to_back_rounded,
                                  size: 20, color: colors.textPrimary),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Tooltip(
                        message: visibleChapters.isNotEmpty &&
                                _selectedChapterIds.length ==
                                    visibleChapters.length
                            ? 'Deselect all'
                            : 'Select all',
                        child: PressableScale(
                          onTap: () =>
                              _toggleSelectAllChapters(visibleChapters),
                          child: SizedBox(
                            key: const ValueKey('selection_select_all_button'),
                            width: 40,
                            height: 40,
                            child: Center(
                              child: Icon(
                                visibleChapters.isNotEmpty &&
                                        _selectedChapterIds.length ==
                                            visibleChapters.length
                                    ? Icons.deselect_rounded
                                    : Icons.select_all_rounded,
                                size: 21,
                                color: colors.textPrimary,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              ),
            ),
          // Floating chapter-selection bar (LAST stack child so it paints
          // above the scroll content): anchored above the bottom edge so
          // batch download actions are reachable from any scroll position
          // (the continue FAB hides while it is up).
          if (_chapterSelecting &&
              activeEntry != null &&
              visibleChapters.isNotEmpty)
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: KomaSpringPresence(
                visible: true,
                animateOnMount: true,
                slideOffset: const Offset(0, 0.35),
                initialScale: 0.95,
                child: Builder(builder: (barContext) {
                  DownloadService? downloads;
                  try {
                    downloads = barContext.watch<DownloadService?>();
                  } catch (_) {}
                  final downloadEntry =
                      activeEntry.coverUrl.trim().isNotEmpty ||
                              display.coverUrl.trim().isEmpty
                          ? activeEntry
                          : activeEntry.copyWith(coverUrl: display.coverUrl);
                  return _buildChapterSelectionBar(
                    downloads,
                    bookmarks,
                    activeSource,
                    downloadEntry,
                    bookmarkKey,
                    visibleChapters,
                  );
                }),
              ),
            ),
        ],
      ),
    ),
    ),
  ),
  );
  }
}

/// Opens the tracking-status picker sheet. [onPick] receives the chosen
/// status ('' = clear) and whether to save to library after the sheet closes;
/// the caller owns the save and the tracker push.
void _showStatusSheet(
  BuildContext context,
  String current,
  bool isBookmarked,
  void Function(String status, bool saveToLibrary) onPick,
) {
  var saveToLibrary = !isBookmarked;
  showKomaGlassSheet<void>(
    context: context,
    title: 'Tracking status',
    subtitle: 'Saved on this device. Mirrored to linked trackers when connected.',
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setSheetState) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!isBookmarked) ...[
            CheckboxListTile(
              value: saveToLibrary,
              contentPadding: const EdgeInsets.symmetric(horizontal: 20),
              activeColor: sheetContext.komaColors.primary,
              title: Text(
                'Add to Saved Library',
                style: sheetContext.komaText.bodyStrong,
              ),
              subtitle: Text(
                'Syncs with your library across devices',
                style: sheetContext.komaText.bodySmall,
              ),
              onChanged: (val) {
                setSheetState(() {
                  saveToLibrary = val ?? true;
                });
              },
            ),
            const Divider(height: 1),
          ],
          for (final s in TrackerStatus.values)
            ListTile(
              title: Text(
                trackerStatusLabel(s),
                style: sheetContext.komaText.bodyStrong,
              ),
              trailing: current == s.name
                  ? Icon(Icons.check_circle_rounded,
                      size: 20, color: sheetContext.komaColors.primary)
                  : null,
              onTap: () {
                Navigator.of(sheetContext).pop();
                onPick(s.name, saveToLibrary);
              },
            ),
          if (current.isNotEmpty)
            ListTile(
              title: Text(
                'Clear status',
                style: sheetContext.komaText.bodyStrong.copyWith(
                  color: sheetContext.komaColors.textMuted,
                ),
              ),
              onTap: () {
                Navigator.of(sheetContext).pop();
                onPick('', saveToLibrary);
              },
            ),
          const SizedBox(height: 10),
        ],
      ),
    ),
  );
}

String _formatRatingLabel(int score100) {
  if (score100 <= 0) return 'Rate';
  if (score100 % 10 == 0) return '${score100 ~/ 10} / 10';
  return '${(score100 / 10.0).toStringAsFixed(1)} / 10';
}

/// Opens the 0–10 (0.5-step) rating picker sheet. Stores normalized `0..100`
/// locally on [Bookmark] and mirrors to AniList via `scoreRaw` when connected
/// and `Sync ratings` is enabled.
void _showRatingSheet(
  BuildContext context, {
  required String title,
  required int currentScore100,
  required bool isBookmarked,
  required void Function(int score100, bool saveToLibrary) onSave,
}) {
  // Snap initial value to the nearest 5-point (0.5 / 10) increment.
  var draftScore100 = currentScore100 > 0
      ? ((currentScore100 / 5).round() * 5).clamp(5, 100)
      : 0;
  var saveToLibrary = !isBookmarked;

  showKomaGlassSheet<void>(
    context: context,
    title: 'Rate manga',
    subtitle: title,
    builder: (sheetContext) => StatefulBuilder(
      builder: (context, setSheetState) {
        final colors = sheetContext.komaColors;
        final double outOfTen = draftScore100 / 10.0;
        final String displayValue = draftScore100 == 0
            ? 'Not rated'
            : (draftScore100 % 10 == 0
                ? '${draftScore100 ~/ 10} / 10'
                : '${outOfTen.toStringAsFixed(1)} / 10');

        void setSteps(int next100) {
          setSheetState(() {
            draftScore100 = next100.clamp(0, 100);
          });
        }

        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Score readout + 5-star visual feedback
              Column(
                children: [
                  Text(
                    displayValue,
                    key: const Key('rating-sheet-value'),
                    style: sheetContext.komaText.headline.copyWith(
                      fontSize: 28,
                      fontWeight: FontWeight.w800,
                      color: draftScore100 > 0
                          ? AppColors.warning
                          : colors.textMuted,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      for (var star = 1; star <= 5; star++)
                        Icon(
                          outOfTen >= star * 2
                              ? Icons.star_rounded
                              : (outOfTen >= star * 2 - 1
                                  ? Icons.star_half_rounded
                                  : Icons.star_outline_rounded),
                          size: 24,
                          color: draftScore100 > 0
                              ? AppColors.warning
                              : colors.textMuted.withValues(alpha: 0.45),
                        ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),
              // Precision stepper + 0.5-step slider
              Row(
                children: [
                  IconButton(
                    key: const Key('rating-decrement'),
                    onPressed:
                        draftScore100 > 0 ? () => setSteps(draftScore100 - 5) : null,
                    icon: const Icon(Icons.remove_circle_outline_rounded),
                    color: colors.textPrimary,
                    tooltip: 'Decrease by 0.5',
                  ),
                  Expanded(
                    child: SliderTheme(
                      data: SliderTheme.of(sheetContext).copyWith(
                        activeTrackColor: AppColors.warning,
                        inactiveTrackColor:
                            AppColors.warning.withValues(alpha: 0.20),
                        thumbColor: AppColors.warning,
                        activeTickMarkColor:
                            const Color(0xFF101216).withValues(alpha: 0.55),
                        inactiveTickMarkColor:
                            AppColors.warning.withValues(alpha: 0.65),
                        valueIndicatorColor: AppColors.warning,
                        valueIndicatorTextStyle: const TextStyle(
                          fontSize: 12.0,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF101216),
                        ),
                        overlayColor: Colors.transparent,
                      ),
                      child: Slider(
                        key: const Key('rating-slider'),
                        value: outOfTen,
                        min: 0,
                        max: 10,
                        divisions: 20,
                        onChanged: (v) => setSteps((v * 10).round()),
                      ),
                    ),
                  ),
                  IconButton(
                    key: const Key('rating-increment'),
                    onPressed: draftScore100 < 100
                        ? () => setSteps(draftScore100 + 5)
                        : null,
                    icon: const Icon(Icons.add_circle_outline_rounded),
                    color: colors.textPrimary,
                    tooltip: 'Increase by 0.5',
                  ),
                ],
              ),
              const SizedBox(height: 6),
              // Quick-pick whole-number chips
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  for (final whole in const [6, 7, 8, 9, 10]) ...[
                    Material(
                      color: draftScore100 == whole * 10
                          ? AppColors.warning.withValues(alpha: 0.20)
                          : colors.surfaceHigh,
                      borderRadius: BorderRadius.circular(999),
                      child: InkWell(
                        key: Key('rating-quick-$whole'),
                        borderRadius: BorderRadius.circular(999),
                        onTap: () => setSteps(whole * 10),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 13,
                            vertical: 6,
                          ),
                          child: Text(
                            '$whole',
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: draftScore100 == whole * 10
                                  ? AppColors.warning
                                  : colors.textPrimary,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (whole != 10) const SizedBox(width: 8),
                  ],
                ],
              ),
              if (!isBookmarked) ...[
                const SizedBox(height: 12),
                CheckboxListTile(
                  value: saveToLibrary,
                  contentPadding: EdgeInsets.zero,
                  dense: true,
                  activeColor: colors.primary,
                  checkColor: colors.onPrimary,
                  title: Text(
                    'Add to Saved Library',
                    style: sheetContext.komaText.bodyStrong,
                  ),
                  subtitle: Text(
                    'Syncs your rating across devices',
                    style: sheetContext.komaText.bodySmall,
                  ),
                  onChanged: (val) {
                    setSheetState(() => saveToLibrary = val ?? true);
                  },
                ),
              ],
              const SizedBox(height: 16),
              Row(
                children: [
                  if (currentScore100 > 0) ...[
                    OutlinedButton(
                      key: const Key('rating-clear-button'),
                      style: OutlinedButton.styleFrom(
                        minimumSize: const Size(0, 46),
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: () {
                        Navigator.of(sheetContext).pop();
                        onSave(0, false);
                      },
                      child: const Text('Clear'),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: FilledButton(
                      key: const Key('rating-save-button'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 46),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      onPressed: draftScore100 == 0 && currentScore100 == 0
                          ? null
                          : () {
                              Navigator.of(sheetContext).pop();
                              onSave(draftScore100, saveToLibrary);
                            },
                      child: const Text('Save rating'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// Empty or failed Suggestions rail.
///
/// The section keeps its place on the page instead of disappearing: "nothing
/// recommended yet" and "the lookup didn't finish" are both states a reader
/// can act on, and a vanished section reads as a missing feature. One muted
/// icon, one sentence, one action - no error colour, nothing failed on the
/// device.
class _SuggestionsEmptyCard extends StatelessWidget {
  const _SuggestionsEmptyCard({
    required this.hasError,
    required this.onRetry,
  });

  final bool hasError;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final headline =
        hasError ? "Suggestions didn't load" : 'No suggestions for this title';
    final enabled = SuggestionsPreferences.instance.orderedEnabledProviders;
    final supporting = hasError
        ? 'The lookup timed out or the service is unreachable. Your library '
            'and chapters are unaffected.'
        : (enabled.length == 1 && enabled.first == TrackerServiceId.anilist)
            ? 'AniList lists nothing recommended or related for it yet.'
            : 'None of your enabled suggestion sources list recommendations '
                'or related titles for it yet.';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        key: const ValueKey('suggestions_empty'),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        decoration: BoxDecoration(
          color: colors.surface.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: context.komaHairline(
              Colors.white.withValues(alpha: 0.05),
            ),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  hasError
                      ? Icons.cloud_off_rounded
                      : Icons.explore_off_outlined,
                  size: 20,
                  color: colors.textMuted,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        headline,
                        style: context.komaText.bodySmallStrong.copyWith(
                          color: colors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        supporting,
                        style: context.komaText.meta.copyWith(
                          color: colors.textMuted,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              key: const ValueKey('suggestions_empty_retry'),
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 17),
              label: const Text('Check again'),
            ),
          ],
        ),
      ),
    );
  }
}

class _SuggestionsRail extends StatefulWidget {
  const _SuggestionsRail({
    required this.suggestions,
    required this.preferredSourceId,
    this.loadingMore = false,
  });

  final List<MangaSuggestion> suggestions;
  final String preferredSourceId;
  final bool loadingMore;

  @override
  State<_SuggestionsRail> createState() => _SuggestionsRailState();
}

class _SuggestionsRailState extends State<_SuggestionsRail> {
  int _visibleLimit = 10;

  Map<String, Bookmark> _watchBookmarksByTitle(BuildContext context) {
    try {
      final items = context.watch<BookmarkProvider>().items.values;
      final byTitle = <String, Bookmark>{};
      for (final b in items) {
        final norm = normalizeTitleForMatch(b.title);
        if (norm.isEmpty) continue;
        final existing = byTitle[norm];
        if (existing == null ||
            (existing.sourceId.isEmpty && b.sourceId.isNotEmpty)) {
          byTitle[norm] = b;
        }
      }
      return byTitle;
    } on ProviderNotFoundException {
      return const {};
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final savedByTitle = _watchBookmarksByTitle(context);
    final total = widget.suggestions.length;
    final displayCount = total < _visibleLimit ? total : _visibleLimit;
    final trailingSkeletons = widget.loadingMore ? 2 : 0;

    return SizedBox(
      height: 256,
      child: NotificationListener<ScrollNotification>(
        onNotification: (notification) {
          if (displayCount < total &&
              notification.metrics.pixels >=
                  notification.metrics.maxScrollExtent - 280) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && _visibleLimit < total) {
                setState(() => _visibleLimit += 10);
              }
            });
          }
          return false;
        },
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: 20),
          itemCount: displayCount + trailingSkeletons,
          separatorBuilder: (_, _) => const SizedBox(width: 14),
          itemBuilder: (context, index) {
            if (index >= displayCount) {
              return const SizedBox(
                key: ValueKey('suggestions_rail_loading_more_card'),
                width: 132,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SkeletonCover(
                      width: 132,
                      height: 192,
                      borderRadius: 12,
                    ),
                    SizedBox(height: 8),
                    SkeletonLine(width: 96, height: 10),
                  ],
                ),
              );
            }
            final item = widget.suggestions[index];
            final badge = (item.relationLabel != null &&
                    item.relationLabel!.isNotEmpty)
                ? item.relationLabel
                : null;
            final savedBookmark = findBookmarkedSuggestion(item, savedByTitle);
            final inLibrary = savedBookmark != null;
            return SizedBox(
              width: 132,
              child: PressableScale(
                onTap: () {
                  MangaMetadataService.instance.seedMetadata(item.metadata);
                  Navigator.of(context).pushNamed(
                    '/detail',
                    arguments: detailArgsForSuggestion(
                      item,
                      preferredSourceId: widget.preferredSourceId,
                      savedBookmark: savedBookmark,
                    ),
                  );
                },
                semanticLabel: item.title,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: 132,
                      height: 192,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          CoverImage(
                            url: item.coverUrl,
                            borderRadius: 12,
                          ),
                          if (inLibrary)
                            const Positioned(
                              left: 6,
                              top: 6,
                              child: SuggestionInLibraryBadge(),
                            ),
                          if (badge != null)
                            Positioned(
                              left: 6,
                              right: 6,
                              bottom: 6,
                              child: Row(
                                children: [
                                  Flexible(
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.black
                                            .withValues(alpha: 0.72),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: Colors.white
                                              .withValues(alpha: 0.14),
                                          width: 0.7,
                                        ),
                                      ),
                                      child: Text(
                                        badge,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: context.komaText.meta.copyWith(
                                          color: Colors.white,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: context.komaText.bodySmallStrong.copyWith(
                        color: colors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
