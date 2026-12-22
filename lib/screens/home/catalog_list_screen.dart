import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../../providers/bookmark_provider.dart';
import '../../providers/catalog_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/mihon/mihon_source_adapter.dart';
import '../../theme/app_theme.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/infinite_source_grid.dart';
import '../search/mihon_filter_sheet.dart';

/// See-All page title for a home section.
String catalogSectionTitle(CatalogSection section) => switch (section) {
      CatalogSection.popularWeek ||
      CatalogSection.topMonth ||
      CatalogSection.topRated =>
        'Trending',
      CatalogSection.recommended => 'Recommended Picks',
      CatalogSection.newReleases => 'Latest Updates',
      CatalogSection.recentlyAdded => 'Recently Added',
    };

/// Full-page, infinitely scrolling listing behind a home rail's "See all".
class CatalogListScreen extends StatefulWidget {
  const CatalogListScreen({
    super.key,
    required this.title,
    required this.provider,
    required this.section,
  });

  final String title;
  final CatalogProvider provider;
  final CatalogSection section;

  @override
  State<CatalogListScreen> createState() => _CatalogListScreenState();
}

class _CatalogListScreenState extends State<CatalogListScreen> {
  List<Map<String, dynamic>>? _appliedFilters;

  /// How many of the source's filters are actually set. The serialized list is
  /// always full, so it can never answer "is the reader filtering?".
  int _activeFilterCount = 0;
  int _version = 0;

  Widget _buildFilterAction(BuildContext context, ChapterSource source) {
    if (source is! MihonSourceAdapter) return const SizedBox.shrink();
    final hasFilters = _activeFilterCount > 0;
    final colors = context.komaColors;

    return Stack(
      alignment: Alignment.center,
      children: [
        IconButton(
          icon: Icon(
            Icons.tune_rounded,
            size: 22,
            color: colors.textPrimary,
          ),
          tooltip: 'Filters',
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints.tightFor(width: 40, height: 40),
          onPressed: () async {
            unawaited(HapticFeedback.selectionClick());
            // The sheet opens immediately and loads the native filter list
            // itself, behind a spinner with Retry - never a dead button.
            final result = await showMihonFilterSheet(
              context: context,
              sourceName: source.name,
              sourceId: source.sourceId,
              lang: source.lang,
              applied: _appliedFilters ?? const [],
            );
            if (!mounted || result == null) return;
            setState(() {
              _appliedFilters = result.isActive ? result.applied : null;
              _activeFilterCount = result.activeCount;
              _version++;
            });
          },
        ),
        if (hasFilters)
          Positioned(
            top: 4,
            right: 4,
            child: IgnorePointer(
              child: Container(
                width: 8,
                height: 8,
                decoration: BoxDecoration(
                  color: colors.primary,
                  shape: BoxShape.circle,
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<SourceFeedPage> _loadPage(int page) async {
    final source = widget.provider.primarySource;
    if (source is MihonSourceAdapter && _appliedFilters != null) {
      return widget.provider.searchPage(
        '',
        page: page,
        mihonFilters: {source.id: _appliedFilters!},
        scope: {source.id},
      );
    }
    return widget.provider.loadSection(
      widget.section,
      page,
      bookmarks: context.read<BookmarkProvider>().all,
    );
  }

  @override
  Widget build(BuildContext context) {
    final source = widget.provider.primarySource;
    return Scaffold(
      backgroundColor: context.komaColors.background,
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            AppTopBar(
              title: widget.title,
              plainBack: true,
              actions: [
                _buildFilterAction(context, source),
              ],
            ),
            Expanded(
              child: InfiniteSourceGrid(
                key: ValueKey('catalog-list-$_version'),
                loader: _loadPage,
                emptyIcon: Icons.explore_off_rounded,
                emptyText: 'No titles found in this section.',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Opens the See-All page for a home section.
void openCatalogSection(BuildContext context, CatalogSection section) {
  final provider = context.read<CatalogProvider>();
  Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => CatalogListScreen(
        title: catalogSectionTitle(section),
        provider: provider,
        section: section,
      ),
    ),
  );
}
