import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/bookmark.dart';
import '../../models/detail_args.dart';
import '../../providers/bookmark_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/metadata/manga_metadata_service.dart';
import '../../services/metadata/suggestions_preferences.dart';
import '../../services/metadata/suggestions_service.dart';
import '../../services/title_normalizer.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../tracker/tracker_service_id.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/cover_image.dart';
import '../../widgets/glass/koma_segmented_control.dart';
import '../../widgets/koma_expressive_progress.dart';
import '../../widgets/koma_motion_widgets.dart';
import '../../widgets/pressable.dart';
import '../../widgets/suggestion_sources_sheet.dart';
import '../search/search_screen.dart';

/// All candidate titles (primary, English, Romaji, userPreferred, synonyms)
/// normalized via [normalizeTitleForMatch] for matching against the library.
Iterable<String> _suggestionTitleCandidates(MangaSuggestion suggestion) => [
      suggestion.title,
      suggestion.metadata.titleEnglish,
      suggestion.metadata.titleRomaji,
      suggestion.metadata.titleUserPreferred,
      ...suggestion.metadata.synonyms,
    ];

/// Returns true when any localized title or synonym on [suggestion] matches an
/// entry in [savedNormalizedTitles] (normalized via [normalizeTitleForMatch]).
bool isSuggestionInLibrary(
  MangaSuggestion suggestion,
  Set<String> savedNormalizedTitles,
) {
  if (savedNormalizedTitles.isEmpty) return false;
  for (final candidate in _suggestionTitleCandidates(suggestion)) {
    final norm = normalizeTitleForMatch(candidate);
    if (norm.isNotEmpty && savedNormalizedTitles.contains(norm)) {
      return true;
    }
  }
  return false;
}

/// Finds a saved [Bookmark] matching any localized title or synonym of
/// [suggestion] in [bookmarksByNormalizedTitle].
Bookmark? findBookmarkedSuggestion(
  MangaSuggestion suggestion,
  Map<String, Bookmark> bookmarksByNormalizedTitle,
) {
  if (bookmarksByNormalizedTitle.isEmpty) return null;
  for (final candidate in _suggestionTitleCandidates(suggestion)) {
    final norm = normalizeTitleForMatch(candidate);
    if (norm.isEmpty) continue;
    final found = bookmarksByNormalizedTitle[norm];
    if (found != null) return found;
  }
  return null;
}

/// Builds [DetailArgs] for opening a suggested title. When [savedBookmark]
/// already points to an installed source entry, opens that exact saved entry
/// directly instead of running a multi-source title search.
DetailArgs detailArgsForSuggestion(
  MangaSuggestion suggestion, {
  String? preferredSourceId,
  Bookmark? savedBookmark,
}) {
  final anilistId = suggestion.id > 0 ? suggestion.id : null;
  final savedSourceId = savedBookmark?.sourceId ?? '';
  final savedSourceKey = savedBookmark?.sourceKey ?? '';
  if (savedBookmark != null &&
      savedSourceId.isNotEmpty &&
      savedSourceKey.isNotEmpty) {
    return DetailArgs(
      entry: SourceEntry(
        sourceId: savedSourceId,
        key: savedSourceKey,
        title: savedBookmark.title.isNotEmpty
            ? savedBookmark.title
            : suggestion.title,
        coverUrl: savedBookmark.coverUrl.isNotEmpty
            ? savedBookmark.coverUrl
            : suggestion.coverUrl,
      ),
      anilistId: anilistId,
    );
  }
  return DetailArgs(
    manga: suggestion.toManga(),
    preferredSourceId: preferredSourceId,
    anilistId: anilistId,
  );
}

/// Quiet monochrome badge anchored over suggested covers that are already
/// saved in the user's library (respecting DESIGN.md's No-Neon guardrail).
class SuggestionInLibraryBadge extends StatelessWidget {
  const SuggestionInLibraryBadge({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.74),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(
            Icons.bookmark_rounded,
            size: 11,
            color: Colors.white,
          ),
          const SizedBox(width: 3),
          Text(
            'In library',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.komaText.meta.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

/// Full-screen Komikku-style Suggestions browser displaying community/tag
/// recommendations and franchise relations across AniList, MyAnimeList, and
/// Kitsu side by side.
class SuggestionsScreen extends StatefulWidget {
  const SuggestionsScreen({
    super.key,
    required this.baseTitle,
    this.initialBundle,
    this.anilistId,
    this.preferredSourceId,
    this.sourceEntry,
    this.suggestionsService,
    this.suggestionsPreferences,
    this.metadataService,
  });

  final String baseTitle;
  final MangaSuggestionsBundle? initialBundle;
  final int? anilistId;
  final String? preferredSourceId;
  final SourceEntry? sourceEntry;
  final SuggestionsService? suggestionsService;
  final SuggestionsPreferences? suggestionsPreferences;
  final MangaMetadataService? metadataService;

  @override
  State<SuggestionsScreen> createState() => _SuggestionsScreenState();
}

class _SuggestionsScreenState extends State<SuggestionsScreen> {
  late MangaSuggestionsBundle _bundle;
  bool _loading = false;
  bool _loadingMore = false;
  int _visibleLimit = 18;
  SuggestionKind _activeKind = SuggestionKind.recommended;
  TrackerServiceId? _activeProvider;
  late String _loadedProviderSig;
  late final PageController _pageController;

  SuggestionsService get _service =>
      widget.suggestionsService ?? SuggestionsService.instance;

  SuggestionsPreferences get _prefs =>
      widget.suggestionsPreferences ?? SuggestionsPreferences.instance;

  MangaMetadataService get _metadata =>
      widget.metadataService ?? MangaMetadataService.instance;

  @override
  void initState() {
    super.initState();
    _bundle = widget.initialBundle ?? const MangaSuggestionsBundle.empty();
    _loadedProviderSig = _prefs.cacheSignature;
    if (_bundle.recommended.isEmpty && _bundle.related.isNotEmpty) {
      _activeKind = SuggestionKind.related;
    }
    _pageController = PageController(
      initialPage: _activeKind == SuggestionKind.related ? 1 : 0,
    );
    _prefs.addListener(_onPreferencesChanged);
    if (_bundle.isEmpty) {
      _load();
    }
  }

  @override
  void dispose() {
    _prefs.removeListener(_onPreferencesChanged);
    _pageController.dispose();
    super.dispose();
  }

  void _onPreferencesChanged() {
    final nextSig = _prefs.cacheSignature;
    if (!mounted || nextSig == _loadedProviderSig) return;
    _loadedProviderSig = nextSig;
    if (_activeProvider != null && !_prefs.isEnabled(_activeProvider!)) {
      _activeProvider = null;
    }
    _load(forceRefresh: false);
  }

  List<TrackerServiceId> _filterProviders() {
    final hasMultiBundle = _bundle.queriedProviders.length > 1;
    if (hasMultiBundle) {
      return [
        for (final p in TrackerServiceId.values)
          if (_bundle.queriedProviders.contains(p)) p,
      ];
    }
    if (widget.initialBundle != null && _bundle.isNotEmpty) {
      return [
        for (final p in TrackerServiceId.values)
          if (_bundle.queriedProviders.contains(p)) p,
      ];
    }
    return _prefs.orderedEnabledProviders;
  }

  void _selectKind(SuggestionKind next) {
    if (_activeKind == next) return;
    setState(() => _activeKind = next);
    final page = next == SuggestionKind.related ? 1 : 0;
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        page,
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
      );
    }
  }

  Future<void> _load({bool forceRefresh = false, bool showSpinner = true}) async {
    if (showSpinner && mounted) {
      setState(() {
        _loading = true;
        _loadingMore = false;
        _visibleLimit = 18;
      });
    }
    final result = await _service.loadSuggestions(
      title: widget.baseTitle,
      anilistId: widget.anilistId,
      entry: widget.sourceEntry,
      forceRefresh: forceRefresh,
      onPartial: (partial) {
        if (!mounted || partial.isEmpty) return;
        setState(() {
          _bundle = partial;
          _loading = false;
          _loadingMore = true;
        });
      },
    );
    if (!mounted) return;
    final nextActive =
        (_activeProvider != null && !result.queriedProviders.contains(_activeProvider))
            ? null
            : _activeProvider;
    final recs = result.recommendedFor(nextActive);
    final rels = result.relatedFor(nextActive);
    final shouldSwitchToRelated = _activeKind == SuggestionKind.recommended &&
        recs.isEmpty &&
        rels.isNotEmpty;
    setState(() {
      _bundle = result;
      _activeProvider = nextActive;
      _loading = false;
      _loadingMore = false;
      if (shouldSwitchToRelated) {
        _activeKind = SuggestionKind.related;
      }
    });
    final targetPage = _activeKind == SuggestionKind.related ? 1 : 0;
    void syncPage() {
      if (!mounted || !_pageController.hasClients) return;
      if (_pageController.page?.round() != targetPage) {
        _pageController.jumpToPage(targetPage);
      }
    }
    if (_pageController.hasClients) {
      syncPage();
    } else {
      // PageView is not mounted while `_loading` was true; sync once it mounts.
      WidgetsBinding.instance.addPostFrameCallback((_) => syncPage());
    }
  }

  void _openSuggestion(MangaSuggestion suggestion, Bookmark? savedBookmark) {
    _metadata.seedMetadata(suggestion.metadata);
    Navigator.of(context).pushNamed(
      '/detail',
      arguments: detailArgsForSuggestion(
        suggestion,
        preferredSourceId: widget.preferredSourceId,
        savedBookmark: savedBookmark,
      ),
    );
  }

  void _openManageSources() {
    showSuggestionSourcesSheet(context, preferences: _prefs);
  }

  void _openGlobalSearch() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SearchScreen(initialQuery: widget.baseTitle),
      ),
    );
  }

  Map<String, Bookmark> _savedBookmarksByTitle(BuildContext context) {
    try {
      final items = context.watch<BookmarkProvider>().items.values;
      final byTitle = <String, Bookmark>{};
      for (final b in items) {
        final norm = normalizeTitleForMatch(b.title);
        if (norm.isEmpty) continue;
        // Prefer an entry with a real sourceId+sourceKey if duplicates exist.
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
    final savedByTitle = _savedBookmarksByTitle(context);
    final filterProviders = _filterProviders();
    final showProviderFilter = filterProviders.length > 1;
    final activeProvider =
        (_activeProvider != null && filterProviders.contains(_activeProvider))
            ? _activeProvider
            : null;
    final recommendedItems = _bundle.recommendedFor(activeProvider);
    final relatedItems = _bundle.relatedFor(activeProvider);

    return Scaffold(
      backgroundColor: colors.background,
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppTopBar(
              title: 'Suggestions',
              plainBack: true,
              showDownloads: false,
              actions: [
                IconButton(
                  key: const ValueKey('suggestions_sources_button'),
                  tooltip: 'Suggestion sources',
                  onPressed: _openManageSources,
                  icon: Icon(
                    Icons.tune_rounded,
                    color: colors.textPrimary,
                  ),
                ),
                IconButton(
                  tooltip: 'Search "${widget.baseTitle}" across sources',
                  onPressed: _openGlobalSearch,
                  icon: Icon(
                    Icons.search_rounded,
                    color: colors.textPrimary,
                  ),
                ),
              ],
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 2, 20, 12),
              child: Text(
                'Based on ${widget.baseTitle}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: context.komaText.bodySmall.copyWith(
                  color: colors.textMuted,
                ),
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(20, 0, 20, showProviderFilter ? 10 : 14),
              child: KomaSegmentedControl<SuggestionKind>(
                value: _activeKind,
                showCheckmark: false,
                onChanged: _selectKind,
                segments: const [
                  KomaSegment(
                    value: SuggestionKind.recommended,
                    label: 'Recommended',
                  ),
                  KomaSegment(
                    value: SuggestionKind.related,
                    label: 'Related',
                  ),
                ],
              ),
            ),
            if (showProviderFilter)
              _ProviderFilterStrip(
                key: const Key('suggestions_provider_filter'),
                providers: filterProviders,
                selected: activeProvider,
                onSelected: (next) {
                  if (_activeProvider == next) return;
                  setState(() {
                    _activeProvider = next;
                    _visibleLimit = 18;
                  });
                },
              ),
            if (_loadingMore)
              SizedBox(
                height: 2,
                child: LinearProgressIndicator(
                  key: const Key('suggestions_loading_more_bar'),
                  backgroundColor: colors.surfaceHigh.withValues(alpha: 0.3),
                  color: colors.primary,
                ),
              ),
            Expanded(
              child: KomaFadeThroughSwitcher(
                child: _loading
                    ? Center(
                        key: const ValueKey('suggestions_loading'),
                        child: KomaCircularProgressIndicator(
                          size: 28,
                          strokeWidth: 2.8,
                          wavy: false,
                          color: colors.primary,
                        ),
                      )
                    : PageView(
                        key: const ValueKey('suggestions_content'),
                        controller: _pageController,
                      onPageChanged: (index) {
                        final next = index == 1
                            ? SuggestionKind.related
                            : SuggestionKind.recommended;
                        if (next != _activeKind) {
                          setState(() => _activeKind = next);
                        }
                      },
                      children: [
                        _buildSuggestionTab(
                          context,
                          kind: SuggestionKind.recommended,
                          items: recommendedItems,
                          savedByTitle: savedByTitle,
                          activeProvider: activeProvider,
                        ),
                        _buildSuggestionTab(
                          context,
                          kind: SuggestionKind.related,
                          items: relatedItems,
                          savedByTitle: savedByTitle,
                          activeProvider: activeProvider,
                        ),
                      ],
                    ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSuggestionTab(
    BuildContext context, {
    required SuggestionKind kind,
    required List<MangaSuggestion> items,
    required Map<String, Bookmark> savedByTitle,
    required TrackerServiceId? activeProvider,
  }) {
    final colors = context.komaColors;
    if (items.isEmpty) {
      return _EmptySuggestionsState(
        hasError: _bundle.hasErrorFor(activeProvider),
        kind: kind,
        activeProvider: activeProvider,
        onRetry: () => _load(forceRefresh: true),
        onSearch: _openGlobalSearch,
      );
    }

    final displayCount =
        items.length < _visibleLimit ? items.length : _visibleLimit;

    return LayoutBuilder(
      builder: (context, constraints) {
        final cols = constraints.maxWidth < 360 ? 2 : 3;
        const spacing = 12.0;
        final cardWidth =
            (constraints.maxWidth - 40 - spacing * (cols - 1)) / cols;
        final titleLineHeight = MediaQuery.textScalerOf(context).scale(
              KomaText.sizeBodySmall,
            ) *
            1.25;
        final mainAxisExtent =
            (cardWidth * 1.48) + (titleLineHeight * 2) + 14;
        return RefreshIndicator(
          color: colors.primary,
          onRefresh: () => _load(
            forceRefresh: true,
            showSpinner: false,
          ),
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              if (displayCount < items.length &&
                  notification.metrics.pixels >=
                      notification.metrics.maxScrollExtent - 400) {
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (mounted && _visibleLimit < items.length) {
                    setState(() => _visibleLimit += 18);
                  }
                });
              }
              return false;
            },
            child: GridView.builder(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                mainAxisSpacing: 16,
                crossAxisSpacing: spacing,
                mainAxisExtent: mainAxisExtent,
              ),
              itemCount: displayCount,
              itemBuilder: (context, index) {
                final item = items[index];
                final savedBookmark =
                    findBookmarkedSuggestion(item, savedByTitle);
                return _SuggestionGridCard(
                  suggestion: item,
                  inLibrary: savedBookmark != null,
                  onTap: () => _openSuggestion(item, savedBookmark),
                );
              },
            ),
          ),
        );
      },
    );
  }
}

class _ProviderFilterStrip extends StatelessWidget {
  const _ProviderFilterStrip({
    super.key,
    required this.providers,
    required this.selected,
    required this.onSelected,
  });

  final List<TrackerServiceId> providers;
  final TrackerServiceId? selected;
  final ValueChanged<TrackerServiceId?> onSelected;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
        children: [
          _ProviderChip(
            key: const Key('suggestions_filter_all'),
            label: 'All',
            selected: selected == null,
            onTap: () => onSelected(null),
          ),
          for (final provider in providers) ...[
            const SizedBox(width: 8),
            _ProviderChip(
              key: Key('suggestions_filter_${provider.id}'),
              label: provider.shortLabel,
              selected: selected == provider,
              onTap: () => onSelected(provider),
            ),
          ],
        ],
      ),
    );
  }
}

class _ProviderChip extends StatelessWidget {
  const _ProviderChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final isLight = Theme.of(context).brightness == Brightness.light;
    final bg = selected
        ? colors.primary.withValues(alpha: isLight ? 0.16 : 0.24)
        : colors.surfaceHigh;
    final borderColor = selected
        ? colors.primary.withValues(alpha: isLight ? 0.45 : 0.52)
        : context.komaHairline(
            isLight
                ? Colors.black.withValues(alpha: 0.08)
                : Colors.white.withValues(alpha: 0.08),
          );

    return Material(
      color: bg,
      shape: StadiumBorder(side: BorderSide(color: borderColor, width: 1)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Center(
            child: Text(
              label,
              maxLines: 1,
              style: context.komaText.meta.copyWith(
                color: selected ? colors.textPrimary : colors.textMuted,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SuggestionGridCard extends StatelessWidget {
  const _SuggestionGridCard({
    required this.suggestion,
    required this.inLibrary,
    required this.onTap,
  });

  final MangaSuggestion suggestion;
  final bool inLibrary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final badge = (suggestion.relationLabel != null &&
            suggestion.relationLabel!.isNotEmpty)
        ? suggestion.relationLabel
        : null;

    return PressableScale(
      onTap: onTap,
      semanticLabel: suggestion.title,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                CoverImage(
                  url: suggestion.coverUrl,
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
                          child: _CoverPill(label: badge),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Text(
            suggestion.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: context.komaText.bodySmallStrong.copyWith(
              color: colors.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _CoverPill extends StatelessWidget {
  const _CoverPill({
    required this.label,
  });

  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.74),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.14),
          width: 0.7,
        ),
      ),
      child: Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: context.komaText.meta.copyWith(
          color: Colors.white,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}

class _EmptySuggestionsState extends StatelessWidget {
  const _EmptySuggestionsState({
    required this.hasError,
    required this.kind,
    required this.activeProvider,
    required this.onRetry,
    required this.onSearch,
  });

  final bool hasError;
  final SuggestionKind kind;
  final TrackerServiceId? activeProvider;
  final VoidCallback onRetry;
  final VoidCallback onSearch;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final String message;
    if (hasError) {
      message = activeProvider == null
          ? 'Could not load suggestions right now.'
          : 'Could not load suggestions from ${activeProvider!.displayName}.';
    } else if (kind == SuggestionKind.recommended) {
      message = switch (activeProvider) {
        TrackerServiceId.anilist =>
          'No community recommendations listed on AniList.',
        TrackerServiceId.mal =>
          'No community recommendations listed on MyAnimeList.',
        TrackerServiceId.kitsu => 'No similar manga found on Kitsu.',
        TrackerServiceId.mangaupdates =>
          'No recommendations listed on MangaUpdates.',
        null => 'No recommendations listed by your enabled sources.',
      };
    } else {
      message = switch (activeProvider) {
        TrackerServiceId.anilist => 'No related manga entries listed on AniList.',
        TrackerServiceId.mal =>
          'No related manga entries listed on MyAnimeList.',
        TrackerServiceId.kitsu => 'No related manga entries listed on Kitsu.',
        TrackerServiceId.mangaupdates =>
          'No related manga entries listed on MangaUpdates.',
        null => 'No related manga entries listed by your enabled sources.',
      };
    }

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              hasError ? Icons.cloud_off_rounded : Icons.explore_off_outlined,
              size: 36,
              color: colors.textMuted,
            ),
            const SizedBox(height: 12),
            Text(
              message,
              textAlign: TextAlign.center,
              style: context.komaText.body.copyWith(color: colors.textMuted),
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              alignment: WrapAlignment.center,
              children: [
                if (hasError)
                  FilledButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded, size: 17),
                    label: const Text('Retry'),
                  ),
                OutlinedButton.icon(
                  onPressed: onSearch,
                  icon: const Icon(Icons.search_rounded, size: 17),
                  label: const Text('Search all sources'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
