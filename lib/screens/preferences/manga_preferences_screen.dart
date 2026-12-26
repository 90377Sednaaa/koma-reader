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
  /// [CatalogProvider.preferenceGenres] - every source's static tag list
  /// merged with genres actually seen - so chips exist for content the
  /// user has not browsed yet.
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

  static const List<({String format, String label})> _types = [
    (format: 'manga', label: 'Manga'),
    (format: 'manhwa', label: 'Manhwa'),
    (format: 'manhua', label: 'Manhua'),
  ];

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

  List<String> get _genreVocabulary =>
      widget.catalog?.preferenceGenres ?? _baseGenres;

  @override
  Widget build(BuildContext context) {
    final colors = context.komaColors;
    final hiddenGenreCount = widget.store.hiddenGenres.length;
    final isDefault = widget.store.isDefault;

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
                          'Hidden genres disappear from Home and search results.',
                          style: TextStyle(fontSize: 12, color: colors.textMuted),
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final genre in _genreVocabulary)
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

