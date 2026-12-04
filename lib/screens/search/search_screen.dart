import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/detail_args.dart';
import '../../providers/catalog_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/mihon/mihon_extension_model.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../services/mihon/mihon_source_adapter.dart';
import '../../services/recent_search_store.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/app_top_bar.dart';
import '../../widgets/cover_hero.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/infinite_source_grid.dart';
import '../../widgets/pressable.dart';
import '../../widgets/shell_metrics.dart';
import '../../widgets/source_entry_card.dart';
import '../../widgets/source_logo.dart';
import '../../widgets/stagger_in.dart';
import '../../widgets/standalone_onboarding_card.dart';
import 'global_source_rail.dart';
import 'mihon_filter_list.dart';
import 'recent_search_bar.dart';

part 'search_widgets.dart';
part 'search_filter_sheet.dart';
part 'search_filter_widgets.dart';

class _SearchCatalog {
  const _SearchCatalog({
    required this.trending,
    required this.newReleases,
    required this.sources,
    required this.extensionCount,
  });

  final List<SourceEntry> trending;
  final List<SourceEntry> newReleases;
  final List<ChapterSource> sources;
  final int extensionCount;

  @override
  bool operator ==(Object other) =>
      other is _SearchCatalog &&
      other.trending == trending &&
      other.newReleases == newReleases &&
      other.sources == sources &&
      other.extensionCount == extensionCount;

  @override
  int get hashCode =>
      Object.hash(trending, newReleases, sources, extensionCount);
}

/// Debounced unified search across LocalSource and installed community
/// extensions.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, this.initialQuery});

  final String? initialQuery;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focus = FocusNode();
  Timer? _debounce;
  String _scope = 'all';
  final Map<String, List<Map<String, dynamic>>> _mihonFilters = {};
  final ValueNotifier<Map<String, int>> _mihonCounts = ValueNotifier(const {});
  String _debouncedQuery = '';
  int _searchVersion = 0;
  final RecentSearchStore _recents = RecentSearchStore();
  List<String> _recentQueries = const [];

  @override
  void initState() {
    super.initState();
    final initial = widget.initialQuery?.trim();
    if (initial != null && initial.isNotEmpty) {
      _controller.text = initial;
      _debouncedQuery = initial;
      _searchVersion = 1;
      unawaited(_recents.add(initial));
    }
    () async {
      await _recents.load();
      if (mounted) setState(() => _recentQueries = _recents.queries);
    }();
    final mihon = MihonExtensionService.instance;
    if (mihon.installed.any((e) => e.iconBytes == null)) {
      unawaited(mihon.loadInstalled(includeIcons: true));
    }
  }

  bool get _hasActiveFilters => _activeFilterCount > 0;
  bool get _isSearching =>
      _debouncedQuery.isNotEmpty || _activeFilterCount > 0 || _scope != 'all';

  int get _activeFilterCount {
    if (_scope.startsWith('mihon_')) {
      return _mihonCounts.value[_scope] ?? 0;
    }
    // Filtering requires a specific source; All Sources does not apply filters.
    return 0;
  }

  void _bumpSearch({String? query}) {
    if (query != null) {
      _debouncedQuery = query.trim();
      if (_debouncedQuery.isNotEmpty) {
        unawaited(_recents.add(_debouncedQuery));
        _recentQueries = _recents.queries;
      }
    }
    setState(() => _searchVersion++);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    _focus.dispose();
    _mihonCounts.dispose();
    super.dispose();
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      _bumpSearch(query: value);
    });
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.select<CatalogProvider, _SearchCatalog>(
      (provider) => _SearchCatalog(
        trending: provider.homeTrending,
        newReleases: provider.homeNewReleases,
        sources: provider.orderedSources,
        extensionCount: provider.extensionSources.length,
      ),
    );
    final colors = context.komaColors;
    final browsingItems = catalog.trending.isNotEmpty
        ? catalog.trending
        : catalog.newReleases;
    final showSearch = _isSearching;
    final route = ModalRoute.of(context);
    final showBack = route != null && !route.isFirst && route.isCurrent;

    return Scaffold(
      backgroundColor: colors.background,
      resizeToAvoidBottomInset: false,
      body: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () => _focus.unfocus(),
        child: SafeArea(
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
                child: Row(
                  children: [
                    if (showBack) ...[
                      GlassIconButton(
                        icon: Icons.arrow_back_rounded,
                        size: 38,
                        onTap: () => Navigator.of(context).maybePop(),
                      ),
                      const SizedBox(width: 12),
                    ],
                    Text('Search',
                        style: Theme.of(context).textTheme.headlineMedium),
                    const Spacer(),
                    if (_hasActiveFilters)
                      PressableScale(
                        onTap: () {
                          setState(() {
                            _mihonFilters.clear();
                            _mihonCounts.value = const {};
                            _searchVersion++;
                          });
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: colors.primary.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                                color: colors.primary.withValues(alpha: 0.2)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.clear_all_rounded,
                                  size: 14, color: colors.primary),
                              const SizedBox(width: 4),
                              Text(
                                'Clear',
                                style: context.komaText.label.copyWith(
                                  fontWeight: FontWeight.w700,
                                  color: colors.primary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: BorderRadius.circular(28),
                          border: Border.all(
                              color: context.komaHairline(
                                  Colors.white.withValues(alpha: 0.06))),
                          boxShadow: [
                            BoxShadow(
                                color: Colors.black.withValues(alpha: 0.08),
                                blurRadius: 12,
                                offset: const Offset(0, 4))
                          ],
                        ),
                        child: TextField(
                          controller: _controller,
                          focusNode: _focus,
                          scrollPadding: EdgeInsets.zero,
                          onChanged: _onChanged,
                          textInputAction: TextInputAction.search,
                          style: context.komaText.body.copyWith(
                            fontWeight: FontWeight.w500,
                          ),
                          decoration: InputDecoration(
                            filled: false,
                            hintText: 'Search the catalog...',
                            hintStyle: context.komaText.body.copyWith(
                              color: colors.textMuted.withValues(alpha: 0.8),
                            ),
                            prefixIcon: Icon(Icons.search_rounded,
                                color: colors.textMuted),
                            suffixIcon: _controller.text.isEmpty
                                ? null
                                : IconButton(
                                    icon: Icon(Icons.close_rounded,
                                        size: 19, color: colors.textMuted),
                                    onPressed: () {
                                      _controller.clear();
                                      _debounce?.cancel();
                                      _bumpSearch(query: '');
                                      _focus.requestFocus();
                                      setState(() {});
                                    },
                                  ),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            errorBorder: InputBorder.none,
                            disabledBorder: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 16, vertical: 14),
                          ),
                          onSubmitted: (v) {
                            _debounce?.cancel();
                            _bumpSearch(query: v);
                          },
                        ),
                      ),
                    ),
                    if (_scope.startsWith('mihon_')) ...[
                      const SizedBox(width: 8),
                      PressableScale(
                        key: const ValueKey('search_filter_button'),
                        onTap: () => _openFilterSheet(),
                        child: Container(
                          width: 52,
                          height: 52,
                          decoration: BoxDecoration(
                            color: _activeFilterCount > 0
                                ? colors.primary
                                : colors.surface,
                            borderRadius: BorderRadius.circular(26),
                            border: Border.all(
                                color: _activeFilterCount > 0
                                    ? colors.primary
                                    : context.komaHairline(
                                        Colors.white.withValues(alpha: 0.06))),
                            boxShadow: _activeFilterCount > 0
                                ? [
                                    BoxShadow(
                                        color: colors.primary
                                            .withValues(alpha: 0.25),
                                        blurRadius: 10,
                                        offset: const Offset(0, 4))
                                  ]
                                : null,
                          ),
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Icon(
                                Icons.tune_rounded,
                                size: 20,
                                color: _activeFilterCount > 0
                                    ? colors.onPrimary
                                    : colors.textMuted,
                              ),
                              if (_activeFilterCount > 0)
                                Positioned(
                                  right: 6,
                                  top: 6,
                                  child: Container(
                                    width: 16,
                                    height: 16,
                                    decoration: BoxDecoration(
                                      color: colors.onPrimary,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: colors.primary,
                                        width: 1.5,
                                      ),
                                    ),
                                    child: Center(
                                      child: Text(
                                        '$_activeFilterCount',
                                        style: context.komaText.badge.copyWith(
                                          color: colors.primary,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (_debouncedQuery.isEmpty && _recentQueries.isNotEmpty) ...[
                const SizedBox(height: 10),
                RecentSearchBar(
                  queries: _recentQueries,
                  onTap: (q) {
                    _controller.text = q;
                    _debounce?.cancel();
                    _bumpSearch(query: q);
                    _focus.unfocus();
                  },
                  onRemove: (q) {
                    unawaited(_recents.remove(q));
                    setState(() => _recentQueries = _recents.queries);
                  },
                  onClear: () {
                    unawaited(_recents.clear());
                    setState(() => _recentQueries = const []);
                  },
                ),
              ],
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    _SourceDropdownTrigger(
                      key: const ValueKey('search_source_dropdown'),
                      label: _scope == 'all'
                          ? 'All Sources'
                          : catalog.sources
                                  .where((s) => s.id == _scope)
                                  .map((s) => s.name)
                                  .firstOrNull ??
                              'All Sources',
                      leading: _scope == 'all'
                          ? Icon(
                              Icons.public_rounded,
                              size: 16,
                              color: colors.textMuted,
                            )
                          : SourceLogo(sourceId: _scope, size: 16),
                      isAllSources: _scope == 'all',
                      onTap: () => _openSourcePicker(catalog),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: showSearch
                    ? (_scope == 'all'
                        ? _buildGlobalAsyncResults(catalog)
                        : _buildInfiniteResults())
                    : browsingItems.isEmpty
                        ? (catalog.extensionCount == 0
                            ? SingleChildScrollView(
                                padding: EdgeInsets.only(
                                  bottom: MediaQuery.paddingOf(context).bottom +
                                      kShellBottomClearance,
                                ),
                                child: const StandaloneOnboardingCard(),
                              )
                            : const _EmptySearch(query: ''))
                        : _Trending(items: browsingItems),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openSourcePicker(_SearchCatalog catalog) async {
    _focus.unfocus();
    await showKomaSheetModal<void>(
      context: context,
      builder: (_) => _SourcePickerSheet(
        selectedScope: _scope,
        sources: catalog.sources,
        filterCounts: _mihonCounts.value,
        onSelect: (scope) {
          if (scope == _scope) return;
          setState(() => _scope = scope);
          _bumpSearch();
        },
      ),
    );
  }

  Future<void> _openFilterSheet() async {
    _focus.unfocus();
    final catalog = context.read<CatalogProvider>();

    await showKomaSheetModal<void>(
      context: context,
      builder: (_) => _FilterSheet(
        scope: _scope,
        mihonSources: catalog.extensionSources,
        mihonFilters: _mihonFilters,
        mihonCounts: _mihonCounts,
        onApply: (scope, mihonFilters, mihonActiveCounts) {
          setState(() {
            _scope = scope;
            _mihonFilters.clear();
            _mihonFilters.addAll(mihonFilters);
            final counts = <String, int>{};
            for (final entry in mihonFilters.entries) {
              if (entry.value.isNotEmpty) {
                final active = mihonActiveCounts[entry.key] ??
                    mihonActiveFilterCount(entry.value);
                if (active > 0) counts[entry.key] = active;
              }
            }
            _mihonCounts.value = Map.unmodifiable(counts);
            _debouncedQuery = _controller.text.trim();
            _searchVersion++;
          });
        },
      ),
    );
  }

  Widget _buildGlobalAsyncResults(_SearchCatalog catalog) {
    final sources = catalog.sources.where(_railCanProduceResults).toList();
    final bottomInset = MediaQuery.paddingOf(context).bottom + 84;

    return ListView.builder(
      key: ValueKey('global-search-$_searchVersion'),
      padding: EdgeInsets.only(bottom: bottomInset),
      physics: const BouncingScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: sources.length,
      itemBuilder: (context, index) {
        final source = sources[index];
        return GlobalSourceRail(
          key: ValueKey('rail-${source.id}'),
          source: source,
          query: _debouncedQuery,
          mihonFilters: const {},
          onOpenSource: () {
            setState(() {
              _scope = source.id;
              _searchVersion++;
            });
          },
        );
      },
    );
  }

  bool _railCanProduceResults(ChapterSource source) {
    if (source is MihonSourceAdapter &&
        !MihonExtensionService.instance
            .isIncludedInGlobalSearch(source.sourceId)) {
      return false;
    }
    if (_debouncedQuery.isNotEmpty) return true;
    if (source is MihonSourceAdapter) {
      return _mihonCounts.value.containsKey(source.id);
    }
    return false;
  }

  Widget _buildInfiniteResults() {
    final query = _debouncedQuery;
    final scope = _scope == 'all' ? null : {_scope};
    return InfiniteSourceGrid(
      key: ValueKey('search-$_searchVersion'),
      loader: (page) => context.read<CatalogProvider>().searchPage(
            query,
            page: page,
            mihonFilters: _mihonFilters,
            scope: scope,
          ),
      emptyIcon: Icons.search_off_rounded,
      emptyText: query.isEmpty
          ? 'No titles match your filters'
          : 'No titles matched "$query"',
      emptyAction: (_scope != 'all' || _activeFilterCount > 0)
          ? Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (_scope != 'all')
                    ActionChip(
                      avatar: const Icon(Icons.public_rounded, size: 16),
                      label: const Text('Search across All Sources'),
                      onPressed: () {
                        setState(() {
                          _scope = 'all';
                          _searchVersion++;
                        });
                      },
                    ),
                  if (_activeFilterCount > 0)
                    ActionChip(
                      avatar: const Icon(Icons.clear_all_rounded, size: 16),
                      label: const Text('Clear all filters'),
                      onPressed: () {
                        setState(() {
                          _mihonFilters.clear();
                          _mihonCounts.value = const {};
                          _searchVersion++;
                        });
                      },
                    ),
                ],
              ),
            )
          : null,
    );
  }
}
