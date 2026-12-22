import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../../models/bookmark.dart';
import '../../models/detail_args.dart';
import '../../providers/bookmark_provider.dart';
import '../../providers/catalog_provider.dart';
import '../../services/chapter_source.dart';
import '../../services/feed_config_store.dart';
import '../../services/mihon/mihon_extension_model.dart';
import '../../services/mihon/mihon_extension_service.dart';
import '../../services/mihon/mihon_source_adapter.dart';
import '../../services/recent_search_store.dart';
import '../../services/saved_search_store.dart';
import '../../theme/app_theme.dart';
import '../../theme/koma_typography.dart';
import '../../widgets/cover_hero.dart';
import '../../widgets/glass/glass.dart';
import '../../widgets/infinite_source_grid.dart';
import '../../widgets/pressable.dart';
import '../../widgets/shell_metrics.dart';
import '../../widgets/source_entry_card.dart';
import '../../widgets/source_logo.dart';
import '../../widgets/stagger_in.dart';
import '../../widgets/standalone_onboarding_card.dart';
import 'global_search_controller.dart';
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
  const SearchScreen({
    super.key,
    this.initialQuery,
    this.embedded = false,
    this.externalFocusNode,
    this.openRequest,
  });

  final String? initialQuery;

  /// When true, omits the standalone `"Search"` title bar and top `SafeArea`
  /// inset because `HomeScreen` owns the shared `Feed | Discover` header.
  final bool embedded;

  /// Optional caller-owned focus node so Home's quick-search icon can focus
  /// the search field right after sliding to Discover.
  final FocusNode? externalFocusNode;

  /// Optional trigger to jump Discover directly to a specific source and
  /// saved search (used when tapping "See all" on a pinned Feed rail).
  final ValueNotifier<({String sourceId, SavedSearch? savedSearch})?>?
      openRequest;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final TextEditingController _controller = TextEditingController();
  FocusNode? _ownedFocus;
  FocusNode get _focus => widget.externalFocusNode ?? (_ownedFocus ??= FocusNode());
  Timer? _debounce;
  String _scope = 'all';
  final Map<String, List<Map<String, dynamic>>> _mihonFilters = {};
  final ValueNotifier<Map<String, int>> _mihonCounts = ValueNotifier(const {});
  String _debouncedQuery = '';
  int _searchVersion = 0;
  final RecentSearchStore _recents = RecentSearchStore();
  List<String> _recentQueries = const [];
  final GlobalSearchController _globalSearch = GlobalSearchController();
  final SavedSearchStore _savedSearches = SavedSearchStore.instance;
  final FeedConfigStore _feedConfig = FeedConfigStore.instance;
  bool _didInitialGlobalSync = false;
  String _lastGlobalSearchSignature = '';

  void _handleOpenRequest() {
    final req = widget.openRequest?.value;
    if (req == null || !mounted) return;
    widget.openRequest!.value = null;
    final saved = req.savedSearch;
    if (saved != null) {
      _applySavedSearch(saved);
      return;
    }
    setState(() {
      _scope = req.sourceId;
      _searchVersion++;
    });
  }

  @override
  void initState() {
    super.initState();
    unawaited(_globalSearch.loadPreferences());
    unawaited(_savedSearches.load());
    unawaited(_feedConfig.load());
    widget.openRequest?.addListener(_handleOpenRequest);
    if (widget.openRequest?.value != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _handleOpenRequest());
    }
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

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final catalog = Provider.of<CatalogProvider>(context, listen: false);
    _globalSearch.attachCatalog(catalog);
    if (!_didInitialGlobalSync) {
      _didInitialGlobalSync = true;
      if (_scope == 'all' && _debouncedQuery.isNotEmpty) {
        _triggerGlobalSearch(catalog.visibleOrderedSources);
      }
    }
  }

  void _triggerGlobalSearch(List<ChapterSource> allSources) {
    if (_scope != 'all' || _debouncedQuery.isEmpty) {
      _lastGlobalSearchSignature = '';
      _globalSearch.clear();
      return;
    }
    final eligible = allSources.where(_railCanProduceResults).toList();
    final sig = '$_searchVersion|$_debouncedQuery|${eligible.map((s) => s.id).join(",")}';
    if (sig == _lastGlobalSearchSignature) return;
    _lastGlobalSearchSignature = sig;
    unawaited(_globalSearch.search(_debouncedQuery, eligible));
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
    if (mounted) {
      final catalog = Provider.of<CatalogProvider>(context, listen: false);
      _triggerGlobalSearch(catalog.visibleOrderedSources);
    }
  }

  @override
  void didUpdateWidget(SearchScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.openRequest != widget.openRequest) {
      oldWidget.openRequest?.removeListener(_handleOpenRequest);
      widget.openRequest?.addListener(_handleOpenRequest);
    }
  }

  @override
  void dispose() {
    widget.openRequest?.removeListener(_handleOpenRequest);
    _debounce?.cancel();
    _controller.dispose();
    _ownedFocus?.dispose();
    _mihonCounts.dispose();
    _globalSearch.dispose();
    super.dispose();
  }

  Future<void> _promptSaveSearch({
    required String sourceId,
    required List<Map<String, dynamic>> filters,
  }) async {
    final nameCtrl = TextEditingController(
      text: _controller.text.trim(),
    );
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Save search'),
        content: TextField(
          controller: nameCtrl,
          autofocus: true,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            hintText: 'Name this search',
          ),
          onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(nameCtrl.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    if (name == null || name.isEmpty || !mounted) return;
    final saved = SavedSearch(
      id: 'ss_${DateTime.now().microsecondsSinceEpoch}',
      sourceId: sourceId,
      name: name,
      query: _controller.text.trim(),
      filters: filters,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    await _savedSearches.save(saved);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Saved "$name"')),
    );
  }

  void _applySavedSearch(SavedSearch saved) {
    final activeCount =
        saved.filters.isNotEmpty ? mihonActiveFilterCount(saved.filters) : 0;
    setState(() {
      _scope = saved.sourceId;
      _controller.text = saved.query;
      _debouncedQuery = saved.query.trim();
      if (saved.filters.isNotEmpty) {
        _mihonFilters[saved.sourceId] = List<Map<String, dynamic>>.from(
          saved.filters,
        );
      } else {
        _mihonFilters.remove(saved.sourceId);
      }
      final counts = Map<String, int>.from(_mihonCounts.value);
      if (activeCount > 0) {
        counts[saved.sourceId] = activeCount;
      } else {
        counts.remove(saved.sourceId);
      }
      _mihonCounts.value = Map.unmodifiable(counts);
      _searchVersion++;
    });
    _focus.unfocus();
  }

  Future<void> _showSavedSearchActions(SavedSearch saved) async {
    final colors = context.komaColors;
    await showKomaSheetModal<void>(
      context: context,
      builder: (ctx) => KomaGlassSheet(
        title: saved.name,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Material(
              color: Colors.transparent,
              child: ListTile(
                leading: Icon(Icons.dynamic_feed_rounded, color: colors.textMuted),
                title: const Text('Pin to Feed'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  final added = await _feedConfig.add(
                    FeedEntryConfig(
                      id: '${saved.sourceId}:savedSearch:${saved.id}',
                      sourceId: saved.sourceId,
                      kind: FeedKind.savedSearch,
                      savedSearchId: saved.id,
                      label: saved.name,
                    ),
                  );
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        added
                            ? 'Pinned "${saved.name}" to Feed'
                            : (_feedConfig.canAdd
                                ? 'Already pinned to Feed'
                                : 'Feed limit reached (${FeedConfigStore.maxFeeds} max)'),
                      ),
                    ),
                  );
                },
              ),
            ),
            Material(
              color: Colors.transparent,
              child: ListTile(
                leading: const Icon(
                  Icons.delete_outline_rounded,
                  color: AppColors.danger,
                ),
                title: const Text(
                  'Delete saved search',
                  style: TextStyle(color: AppColors.danger),
                ),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await _savedSearches.delete(saved.id);
                  await _feedConfig.removeBySavedSearchId(saved.id);
                },
              ),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
  }

  void _onChanged(String value) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () {
      _bumpSearch(query: value);
    });
  }

  @override
  Widget build(BuildContext context) {
    final catalog = context.select<CatalogProvider, _SearchCatalog>(
      (provider) => _SearchCatalog(
        trending: provider.homeTrending,
        newReleases: provider.homeNewReleases,
        sources: provider.visibleOrderedSources,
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
          top: !widget.embedded,
          bottom: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!widget.embedded) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                  child: Row(
                    children: [
                      if (showBack) ...[
                        IconButton(
                          icon: Icon(
                            Icons.arrow_back_rounded,
                            size: 24,
                            color: colors.textPrimary,
                          ),
                          tooltip: 'Back',
                          onPressed: () => Navigator.of(context).maybePop(),
                        ),
                        const SizedBox(width: 4),
                      ],
                      Text(
                        'Search',
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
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
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: colors.primary.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(
                                color: colors.primary.withValues(alpha: 0.2),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.clear_all_rounded,
                                  size: 14,
                                  color: colors.primary,
                                ),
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
                const SizedBox(height: 10),
              ] else
                const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 42,
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color: colors.surface,
                          borderRadius: BorderRadius.circular(21),
                          border: Border.all(
                            color: context.komaHairline(
                              Colors.white.withValues(alpha: 0.08),
                            ),
                          ),
                        ),
                        child: TextField(
                          controller: _controller,
                          focusNode: _focus,
                          scrollPadding: EdgeInsets.zero,
                          onChanged: _onChanged,
                          textInputAction: TextInputAction.search,
                          style: context.komaText.bodySmall.copyWith(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: colors.textPrimary,
                          ),
                          decoration: InputDecoration(
                            filled: false,
                            isDense: true,
                            hintText: 'Search the catalog...',
                            hintStyle: context.komaText.bodySmall.copyWith(
                              fontSize: 14,
                              color: colors.textMuted.withValues(alpha: 0.8),
                            ),
                            prefixIcon: Icon(
                              Icons.search_rounded,
                              size: 19,
                              color: colors.textMuted,
                            ),
                            prefixIconConstraints: const BoxConstraints(
                              minWidth: 38,
                              minHeight: 42,
                            ),
                            suffixIcon: ValueListenableBuilder<TextEditingValue>(
                              valueListenable: _controller,
                              builder: (context, value, _) {
                                if (value.text.isEmpty) {
                                  return const SizedBox.shrink();
                                }
                                return IconButton(
                                  icon: Icon(
                                    Icons.close_rounded,
                                    size: 18,
                                    color: colors.textMuted,
                                  ),
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints.tightFor(
                                    width: 36,
                                    height: 42,
                                  ),
                                  onPressed: () {
                                    _controller.clear();
                                    _debounce?.cancel();
                                    _bumpSearch(query: '');
                                    _focus.requestFocus();
                                  },
                                );
                              },
                            ),
                            suffixIconConstraints: const BoxConstraints(),
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            errorBorder: InputBorder.none,
                            disabledBorder: InputBorder.none,
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 11,
                            ),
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
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: _activeFilterCount > 0
                                ? colors.primary
                                : colors.surface,
                            borderRadius: BorderRadius.circular(21),
                            border: Border.all(
                              color: _activeFilterCount > 0
                                  ? colors.primary
                                  : context.komaHairline(
                                      Colors.white.withValues(alpha: 0.08),
                                    ),
                            ),
                          ),
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Icon(
                                Icons.tune_rounded,
                                size: 18,
                                color: _activeFilterCount > 0
                                    ? colors.onPrimary
                                    : colors.textMuted,
                              ),
                              if (_activeFilterCount > 0)
                                Positioned(
                                  right: 3,
                                  top: 3,
                                  child: Container(
                                    width: 15,
                                    height: 15,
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
                const SizedBox(height: 8),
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
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: ListenableBuilder(
                  listenable: _globalSearch,
                  builder: (context, _) {
                    final showGlobalToggles =
                        _scope == 'all' && _debouncedQuery.isNotEmpty;
                    return Row(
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
                        if (showGlobalToggles) ...[
                          const SizedBox(width: 8),
                          _GlobalTogglePill(
                            key: const ValueKey('search_hide_empty_toggle'),
                            label: 'Hide empty',
                            icon: _globalSearch.hideEmpty
                                ? Icons.visibility_off_rounded
                                : Icons.visibility_off_outlined,
                            active: _globalSearch.hideEmpty,
                            onTap: () => unawaited(
                              _globalSearch
                                  .setHideEmpty(!_globalSearch.hideEmpty),
                            ),
                          ),
                          const SizedBox(width: 8),
                          _GlobalTogglePill(
                            key: const ValueKey('search_pinned_only_toggle'),
                            label: 'Pinned',
                            icon: _globalSearch.pinnedOnly
                                ? Icons.push_pin_rounded
                                : Icons.push_pin_outlined,
                            active: _globalSearch.pinnedOnly,
                            onTap: () => unawaited(
                              _globalSearch
                                  .setPinnedOnly(!_globalSearch.pinnedOnly),
                            ),
                          ),
                        ],
                      ],
                    );
                  },
                ),
              ),
              const SizedBox(height: 8),
              if (_scope.startsWith('mihon_'))
                ListenableBuilder(
                  listenable: _savedSearches,
                  builder: (context, _) {
                    final saved = _savedSearches.forSource(_scope);
                    final canSave =
                        _debouncedQuery.isNotEmpty || _activeFilterCount > 0;
                    if (saved.isEmpty && !canSave) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Row(
                          children: [
                            if (canSave)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: ActionChip(
                                  key: const ValueKey('search_save_chip'),
                                  avatar: Icon(
                                    Icons.bookmark_add_outlined,
                                    size: 16,
                                    color: colors.textPrimary,
                                  ),
                                  label: const Text('Save search'),
                                  onPressed: () => unawaited(
                                    _promptSaveSearch(
                                      sourceId: _scope,
                                      filters: List<Map<String, dynamic>>.from(
                                        _mihonFilters[_scope] ?? const [],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            for (final item in saved)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: GestureDetector(
                                  onLongPress: () =>
                                      unawaited(_showSavedSearchActions(item)),
                                  child: ActionChip(
                                    avatar: Icon(
                                      Icons.bookmark_rounded,
                                      size: 15,
                                      color: colors.textMuted,
                                    ),
                                    label: Text(item.name),
                                    onPressed: () => _applySavedSearch(item),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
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
        mihonSources: catalog.visibleExtensionSources,
        mihonFilters: _mihonFilters,
        mihonCounts: _mihonCounts,
        onSaveSearch: (sourceId, filters) {
          unawaited(_promptSaveSearch(sourceId: sourceId, filters: filters));
        },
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
    final eligible = catalog.sources.where(_railCanProduceResults).toList();
    final expectedSig =
        '$_searchVersion|$_debouncedQuery|${eligible.map((s) => s.id).join(",")}';
    if (expectedSig != _lastGlobalSearchSignature) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _triggerGlobalSearch(catalog.sources);
      });
    }

    final bottomInset = MediaQuery.paddingOf(context).bottom + 84;
    final colors = context.komaColors;

    return ListenableBuilder(
      listenable: _globalSearch,
      builder: (context, _) {
        final ordered = _globalSearch.orderedSources;
        if (ordered.isEmpty) {
          if (_globalSearch.pinnedOnly &&
              _globalSearch.pinnedSourceIds.isEmpty) {
            return _buildGlobalFilterEmpty(
              colors: colors,
              icon: Icons.push_pin_outlined,
              title: 'No pinned sources yet',
              subtitle:
                  'Tap the pin button on any source rail to keep your favorites here.',
              actionLabel: 'Show all sources',
              onAction: () => unawaited(_globalSearch.setPinnedOnly(false)),
              bottomInset: bottomInset,
            );
          }
          if (_globalSearch.hideEmpty && _globalSearch.hiddenEmptyCount > 0) {
            final hidden = _globalSearch.hiddenEmptyCount;
            return _buildGlobalFilterEmpty(
              colors: colors,
              icon: Icons.search_off_rounded,
              title: 'No titles matched "$_debouncedQuery"',
              subtitle:
                  '$hidden ${hidden == 1 ? 'source' : 'sources'} returned no results.',
              actionLabel: 'Show empty sources',
              onAction: () => unawaited(_globalSearch.setHideEmpty(false)),
              bottomInset: bottomInset,
            );
          }
          return _EmptySearch(query: _debouncedQuery);
        }

        return Column(
          children: [
            if (_globalSearch.isSearching)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          'Searching ${_globalSearch.completedCount} / ${_globalSearch.totalCount} sources',
                          style: context.komaText.label.copyWith(
                            color: colors.textMuted,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: _globalSearch.totalCount > 0
                            ? _globalSearch.completedCount /
                                _globalSearch.totalCount
                            : null,
                        minHeight: 3,
                        backgroundColor: colors.surfaceHigh,
                        valueColor: AlwaysStoppedAnimation(colors.primary),
                      ),
                    ),
                  ],
                ),
              ),
            Expanded(
              child: ListView.builder(
                key: ValueKey('global-search-$_searchVersion'),
                padding: EdgeInsets.only(bottom: bottomInset),
                physics: const BouncingScrollPhysics(),
                keyboardDismissBehavior:
                    ScrollViewKeyboardDismissBehavior.onDrag,
                itemCount: ordered.length,
                itemBuilder: (context, index) {
                  final source = ordered[index];
                  return GlobalSourceRail(
                    key: ValueKey('rail-${source.id}'),
                    source: source,
                    query: _debouncedQuery,
                    result: _globalSearch.resultFor(source.id),
                    isPinned: _globalSearch.isPinned(source.id),
                    onTogglePin: () =>
                        unawaited(_globalSearch.togglePinSource(source.id)),
              onRetry: () => unawaited(_globalSearch.retrySource(source)),
              onOpenSource: () {
                setState(() {
                  _scope = source.id;
                  _searchVersion++;
                });
                _triggerGlobalSearch(catalog.sources);
              },
            );
          },
        ),
      ),
    ],
  );
      },
    );
  }

  Widget _buildGlobalFilterEmpty({
    required KomaColors colors,
    required IconData icon,
    required String title,
    required String subtitle,
    required String actionLabel,
    required VoidCallback onAction,
    required double bottomInset,
  }) {
    return Center(
      child: Padding(
        padding: EdgeInsets.fromLTRB(32, 0, 32, bottomInset),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 32, color: colors.textMuted),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: context.komaText.body.copyWith(
                fontWeight: FontWeight.w600,
                color: colors.textPrimary,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: context.komaText.bodySmall.copyWith(
                color: colors.textMuted,
              ),
            ),
            const SizedBox(height: 14),
            PressableScale(
              onTap: onAction,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: colors.surface,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: colors.primary.withValues(alpha: 0.35),
                  ),
                ),
                child: Text(
                  actionLabel,
                  style: context.komaText.bodySmallStrong.copyWith(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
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
                        _triggerGlobalSearch(
                          context.read<CatalogProvider>().visibleOrderedSources,
                        );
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
