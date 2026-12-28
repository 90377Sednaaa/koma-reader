/// Manga Preferences: global browse-filter toggles (spec "Feature A").
///
/// Type and genre chips write straight into the injected
/// [MangaPreferencesStore]; the optional [catalog] receives
/// [CatalogProvider.notifyMangaPreferencesChanged] after every edit so the
/// provider's filtered getters re-emit against their raw caches. The store
/// must be the SAME live instance CatalogProvider holds (Profile passes
/// `catalog.mangaPreferences`) - a private copy would filter nothing.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../providers/catalog_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/manga_preferences.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/glass/glass.dart';

class MangaPreferencesScreen extends StatefulWidget {
  const MangaPreferencesScreen({
    super.key,
    required this.store,
    this.catalog,
  });

  final MangaPreferencesStore store;
  final CatalogProvider? catalog;

  @override
  State<MangaPreferencesScreen> createState() => _MangaPreferencesScreenState();
}

class _MangaPreferencesScreenState extends State<MangaPreferencesScreen> {
  /// Fallback vocabulary when no catalog is available. The live path uses
  /// [CatalogProvider.preferenceGenresForSource] - adaptive to every installed
  /// source's native genre tags merged with genres actually seen.
  static const List<String> _baseGenres = [
    'Action',
    'Adventure',
    'Comedy',
    'Drama',
    'Fantasy',
    'Horror',
    'Romance',
    'Sci-Fi',
    'Slice of Life',
    'Sports',
    'Supernatural',
    'Thriller',
  ];

  static final Map<String, String> _defaultLabelByKey = {
    for (final label in CatalogProvider.defaultPreferenceGenres)
      MangaPreferencesStore.normalizeGenreKey(label): label,
  };

  static const List<({String format, String label})> _types = [
    (format: 'manga', label: 'Manga'),
    (format: 'manhwa', label: 'Manhwa'),
    (format: 'manhua', label: 'Manhua'),
  ];

  /// Optional source filter for the Genres card (`null` = all active sources).
  String? _selectedSourceId;
  final TextEditingController _genreSearchController = TextEditingController();
  String _genreQuery = '';
  Set<String> _warmedExtensionIds = const {};
  bool _didInitialWarm = false;

  @override
  void initState() {
    super.initState();
    _syncExtensionGenres();
    widget.catalog?.addListener(_onCatalogChanged);
  }

  void _onCatalogChanged() {
    if (!mounted) return;
    _syncExtensionGenres();
  }

  void _syncExtensionGenres() {
    final catalog = widget.catalog;
    if (catalog == null) return;
    final currentIds = {
      for (final s in catalog.visibleExtensionSources) s.id,
    };
    final hasNew = currentIds.any((id) => !_warmedExtensionIds.contains(id));
    if (!_didInitialWarm || hasNew) {
      _didInitialWarm = true;
      _warmedExtensionIds = currentIds;
      unawaited(catalog.warmSourceGenreTags());
    }
  }

  @override
  void dispose() {
    widget.catalog?.removeListener(_onCatalogChanged);
    _genreSearchController.dispose();
    super.dispose();
  }

  String get _typeStatusText {
    final shown = _types
        .where((t) => !widget.store.hiddenTypes.contains(t.format))
        .map((t) => t.label)
        .toList();
    final hidden = _types
        .where((t) => widget.store.hiddenTypes.contains(t.format))
        .map((t) => t.label)
        .toList();
    if (hidden.isEmpty) {
      return 'Showing all formats (Manga, Manhwa, Manhua)';
    }
    if (shown.length == 1) {
      final shownName = shown.first;
      final hiddenNames = hidden.join(' and ');
      return 'Showing $shownName only ($hiddenNames are hidden)';
    }
    final shownNames = shown.join(', ');
    final hiddenNames = hidden.join(', ');
    final verb = hidden.length > 1 ? 'are' : 'is';
    return 'Showing: $shownNames ($hiddenNames $verb hidden)';
  }

  void _toggleType(String format) {
    final currentlyHidden = widget.store.hiddenTypes.contains(format);
    if (!currentlyHidden) {
      final shownCount = _types
          .where((t) => !widget.store.hiddenTypes.contains(t.format))
          .length;
      if (shownCount <= 1) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('At least one format must remain enabled'),
            duration: Duration(seconds: 2),
            behavior: SnackBarBehavior.floating,
          ),
        );
        return;
      }
    }
    widget.store.setTypeHidden(format, hidden: !currentlyHidden);
    setState(() {});
    widget.catalog?.notifyMangaPreferencesChanged();
    // Known caveat: the Recommended rail rebuilds on the next Home load.
  }

  void _toggleGenre(String genre) {
    // Store canonicalizes the key; check with the same normalization so
    // chips stay in sync regardless of spelling ('Sci-Fi' vs 'Sci Fi').
    final key = MangaPreferencesStore.normalizeGenreKey(genre);
    final hidden = !widget.store.hiddenGenres.contains(key);
    widget.store.setGenreHidden(genre, hidden: hidden);
    setState(() {});
    widget.catalog?.notifyMangaPreferencesChanged();
  }

  void _showAllGenres() {
    for (final genre in widget.store.hiddenGenres.toList()) {
      widget.store.setGenreHidden(genre, hidden: false);
    }
    setState(() {});
    widget.catalog?.notifyMangaPreferencesChanged();
  }

  void _toggleShowNsfw(bool value) {
    unawaited(widget.store.setShowNsfw(value));
    unawaited(MihonExtensionService.instance.setShowNsfw(value));
    setState(() {});
    widget.catalog?.notifyMangaPreferencesChanged();
  }

  Future<void> _resetAll() async {
    await widget.store.reset();
    unawaited(MihonExtensionService.instance.setShowNsfw(false));
    if (!mounted) return;
    setState(() {});
    widget.catalog?.notifyMangaPreferencesChanged();
  }

  String _labelForHiddenKey(String normalizedKey) {
    final defaultLabel = _defaultLabelByKey[normalizedKey];
    if (defaultLabel != null) return defaultLabel;
    if (normalizedKey.isEmpty) return normalizedKey;
    return normalizedKey[0].toUpperCase() + normalizedKey.substring(1);
  }

  List<String> _resolveGenreVocabulary(
    CatalogProvider? catalog,
    String? effectiveSourceId,
  ) {
    final base = catalog?.preferenceGenresForSource(effectiveSourceId) ??
        _baseGenres;
    if (effectiveSourceId != null) return base;

    // In "All sources", keep any previously hidden genre reachable so a user
    // can always unhide a tag even after removing/switching a source.
    final byKey = <String, String>{
      for (final g in base) MangaPreferencesStore.normalizeGenreKey(g): g,
    };
    var addedHidden = false;
    for (final hiddenKey in widget.store.hiddenGenres) {
      if (hiddenKey.isEmpty || byKey.containsKey(hiddenKey)) continue;
      byKey[hiddenKey] = _labelForHiddenKey(hiddenKey);
      addedHidden = true;
    }
    if (!addedHidden) return base;
    return byKey.values.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
  }

  String _genreSubtitle({
    required CatalogProvider? catalog,
    required List<ChapterSource> tagSources,
    required String? effectiveSourceId,
    required int tagCount,
  }) {
    if (catalog == null) {
      return 'Hidden genres disappear from Home and search results.';
    }
    if (effectiveSourceId != null) {
      final source = catalog.sourceFor(effectiveSourceId);
      final name = source?.name ?? effectiveSourceId;
      return 'Showing $tagCount tags from $name. Hiding a tag applies globally across Home and search.';
    }
    if (catalog.hasSourceNativeGenres && tagSources.isNotEmpty) {
      final names = tagSources.map((s) => s.name).toList();
      final sourceSummary = names.length == 1
          ? names.first
          : names.length == 2
              ? '${names[0]} & ${names[1]}'
              : '${names.length} sources';
      return 'Adapted from $sourceSummary ($tagCount tags). Hidden genres disappear from Home and search.';
    }
    return 'Hidden genres disappear from Home and search results.';
  }

  @override
  Widget build(BuildContext context) {
    final catalog = widget.catalog;
    if (catalog == null) {
      return _buildContent(context, null);
    }
    return ListenableBuilder(
      listenable: catalog,
      builder: (context, _) => _buildContent(context, catalog),
    );
  }

  Widget _buildContent(BuildContext context, CatalogProvider? catalog) {
    final colors = context.komaColors;
    final hiddenGenreCount = widget.store.hiddenGenres.length;
    final isDefault = widget.store.isDefault;

    final tagSources = catalog?.genreTagSources ?? const <ChapterSource>[];
    final effectiveSourceId = (_selectedSourceId != null &&
            tagSources.any((s) => s.id == _selectedSourceId))
        ? _selectedSourceId
        : null;
    final allGenres = _resolveGenreVocabulary(catalog, effectiveSourceId);
    final query = _genreQuery.trim().toLowerCase();
    final filteredGenres = query.isEmpty
        ? allGenres
        : [
            for (final g in allGenres)
              if (g.toLowerCase().contains(query)) g,
          ];
    final showGenreSearch = allGenres.length > 24 || query.isNotEmpty;
    final loadingGenres = catalog?.loadingSourceGenres ?? false;

    return Scaffold(
      backgroundColor: colors.background,
      body: KomaFrostedPageLayout(
        topBar: const AppTopBar(title: 'Comic Preferences', plainBack: true),
        bodyBuilder: (context, topInset) => ListView(
          clipBehavior: Clip.none,
          physics: const BouncingScrollPhysics(),
          padding: EdgeInsets.fromLTRB(
            16,
            topInset + 8,
            16,
            MediaQuery.paddingOf(context).bottom + 24,
          ),
          children: [
                  KomaGlassCard(
                    child: SwitchListTile(
                      key: const Key('manga_prefs_show_nsfw_switch'),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 4,
                      ),
                      title: Text(
                        'Show NSFW contents',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: colors.textPrimary,
                        ),
                      ),
                      subtitle: Text(
                        'Include 18+ titles, suggestions, and NSFW extensions',
                        style: TextStyle(
                          fontSize: 12,
                          color: colors.textMuted,
                        ),
                      ),
                      value: widget.store.showNsfw,
                      onChanged: _toggleShowNsfw,
                    ),
                  ),
                  const SizedBox(height: 14),
                  KomaGlassCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const _SectionLabel('FORMATS & TYPE'),
                        const SizedBox(height: 4),
                        Text(
                          'Hide entire formats from Home and search.',
                          style: TextStyle(fontSize: 12, color: colors.textMuted),
                        ),
                        const SizedBox(height: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 9,
                          ),
                          decoration: BoxDecoration(
                            color: colors.surfaceHigh.withValues(alpha: 0.45),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: context.komaHairline(
                                colors.surfaceHigh,
                              ),
                            ),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.info_outline_rounded,
                                size: 15,
                                color: colors.textMuted,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _typeStatusText,
                                  style: context.komaText.bodySmall.copyWith(
                                    fontWeight: FontWeight.w500,
                                    color: colors.textPrimary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final item in _types)
                              KomaGlassPill(
                                key: ValueKey(
                                  'comic_pref_type_${item.format}',
                                ),
                                label: item.label,
                                compact: true,
                                selected: !widget.store.hiddenTypes
                                    .contains(item.format),
                                onTap: () => _toggleType(item.format),
                              ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              Icons.info_outline_rounded,
                              size: 14,
                              color: colors.textMuted,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                "Some community extensions don't publish format or "
                                'genre tags. Those titles stay visible - Koma only '
                                'hides what a source actually labels.',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  height: 1.35,
                                  color: colors.textMuted,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  KomaGlassCard(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          height: 22,
                          child: Row(
                            children: [
                              const _SectionLabel('GENRES'),
                              if (loadingGenres) ...[
                                const SizedBox(width: 8),
                                SizedBox(
                                  width: 11,
                                  height: 11,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.8,
                                    color: colors.textMuted,
                                  ),
                                ),
                              ] else if (catalog != null &&
                                  catalog.visibleExtensionSources
                                      .isNotEmpty) ...[
                                const SizedBox(width: 4),
                                Tooltip(
                                  message: 'Refresh source tags',
                                  child: InkWell(
                                    key: const ValueKey(
                                      'comic_pref_refresh_genres',
                                    ),
                                    borderRadius: BorderRadius.circular(12),
                                    onTap: () => unawaited(
                                      catalog.warmSourceGenreTags(
                                        forceRefresh: true,
                                      ),
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.all(3),
                                      child: Icon(
                                        Icons.refresh_rounded,
                                        size: 14,
                                        color: colors.textMuted,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                              const Spacer(),
                              if (hiddenGenreCount > 0)
                                GestureDetector(
                                  onTap: _showAllGenres,
                                  behavior: HitTestBehavior.opaque,
                                  child: Padding(
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 2),
                                    child: Text(
                                      '$hiddenGenreCount hidden · Show all',
                                      style: TextStyle(
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                        color: colors.primary,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _genreSubtitle(
                            catalog: catalog,
                            tagSources: tagSources,
                            effectiveSourceId: effectiveSourceId,
                            tagCount: allGenres.length,
                          ),
                          key: const ValueKey('comic_pref_genre_subtitle'),
                          style: TextStyle(fontSize: 12, color: colors.textMuted),
                        ),
                        if (tagSources.length > 1) ...[
                          const SizedBox(height: 12),
                          SingleChildScrollView(
                            key: const ValueKey('comic_pref_source_strip'),
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                KomaGlassPill(
                                  key: const ValueKey('comic_pref_source_all'),
                                  label: 'All sources',
                                  compact: true,
                                  selected: effectiveSourceId == null,
                                  onTap: () =>
                                      setState(() => _selectedSourceId = null),
                                ),
                                for (final source in tagSources) ...[
                                  const SizedBox(width: 6),
                                  KomaGlassPill(
                                    key: ValueKey(
                                      'comic_pref_source_${source.id}',
                                    ),
                                    label: source.name,
                                    compact: true,
                                    selected: effectiveSourceId == source.id,
                                    onTap: () => setState(
                                      () => _selectedSourceId = source.id,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                        if (showGenreSearch) ...[
                          const SizedBox(height: 12),
                          TextField(
                            key: const ValueKey('comic_pref_genre_search'),
                            controller: _genreSearchController,
                            onChanged: (value) =>
                                setState(() => _genreQuery = value),
                            style: TextStyle(
                              fontSize: 13,
                              color: colors.textPrimary,
                            ),
                            decoration: InputDecoration(
                              isDense: true,
                              hintText: 'Filter ${allGenres.length} genre tags...',
                              hintStyle: TextStyle(
                                fontSize: 12.5,
                                color: colors.textMuted,
                              ),
                              prefixIcon: Icon(
                                Icons.search_rounded,
                                size: 17,
                                color: colors.textMuted,
                              ),
                              prefixIconConstraints: const BoxConstraints(
                                minWidth: 36,
                                minHeight: 34,
                              ),
                              suffixIcon: query.isEmpty
                                  ? null
                                  : IconButton(
                                      icon: Icon(
                                        Icons.close_rounded,
                                        size: 16,
                                        color: colors.textMuted,
                                      ),
                                      padding: EdgeInsets.zero,
                                      constraints: const BoxConstraints(
                                        minWidth: 32,
                                        minHeight: 32,
                                      ),
                                      onPressed: () {
                                        _genreSearchController.clear();
                                        setState(() => _genreQuery = '');
                                      },
                                    ),
                              filled: true,
                              fillColor: colors.surfaceHigh.withValues(alpha: 0.45),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: context.komaHairline(colors.surfaceHigh),
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: context.komaHairline(colors.surfaceHigh),
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12),
                                borderSide: BorderSide(
                                  color: colors.primary.withValues(alpha: 0.6),
                                ),
                              ),
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                        if (filteredGenres.isEmpty)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Text(
                              'No genre tags match "$_genreQuery".',
                              style: TextStyle(
                                fontSize: 12.5,
                                color: colors.textMuted,
                              ),
                            ),
                          )
                        else
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final genre in filteredGenres)
                                KomaGlassPill(
                                  key: ValueKey(
                                    'comic_pref_genre_${MangaPreferencesStore.normalizeGenreKey(genre)}',
                                  ),
                                  label: genre,
                                  compact: true,
                                  selected: !widget.store.hiddenGenres.contains(
                                    MangaPreferencesStore.normalizeGenreKey(
                                      genre,
                                    ),
                                  ),
                                  onTap: () => _toggleGenre(genre),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 20),
                  Center(
                    child: OutlinedButton.icon(
                      onPressed: isDefault ? null : _resetAll,
                      style: OutlinedButton.styleFrom(
                        foregroundColor: colors.primary,
                        disabledForegroundColor:
                            colors.textMuted.withValues(alpha: 0.45),
                        side: BorderSide(
                          color: isDefault
                              ? colors.surfaceHigh
                              : colors.primary.withValues(alpha: 0.4),
                        ),
                      ),
                      icon: const Icon(Icons.restart_alt_rounded, size: 18),
                      label: const Text('Reset to defaults'),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.title);

  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: TextStyle(
        color: context.komaColors.textMuted,
        fontSize: 10.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.8,
      ),
    );
  }
}

